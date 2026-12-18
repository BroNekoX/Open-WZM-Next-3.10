/* labthr — 线程优先级 / 自适应绑核补充层。
 * 真源 = settings.gfx.thread（缺键才 config.sched）；只提优先级、不降级；只在定时器线程读 /proc、/sys；
 * 关闭时恢复原 nice / 亲和性。自适应阈值是 hypothesis（可关）。 */
    if(!globalThis.labThrArmed){
     globalThis.labThrArmed=1;
     /* Frida 的 File 对象没有静态 rename()，而基线写 config.json（线程设置）和 player-name
        时调用 File.rename。不可用时只能返回 -1，线程开关写盘会静默失败，重启后 UI 仍按旧
        config.sched 高亮。这里补一个 POSIX rename：成功 0，失败 -1。 */
     try{
      if(typeof File!=='undefined'&&typeof File.rename!=='function'&&typeof NativeFunction==='function'){
       const libc=Process.findModuleByName('libc.so');
       if(libc){
        const rn=libc.getExportByName('rename');
        if(rn){
         const renameFn=new NativeFunction(rn,'int',['pointer','pointer']);
         File.rename=function(a,b){
          try{return renameFn(Memory.allocUtf8String(String(a)),Memory.allocUtf8String(String(b)));}
          catch(e){return -1;}
         };
        }
       }
      }
     }catch(e){try{log('wzm-thr',{error:'no-file-rename',e:String(e).slice(0,80)});}catch(_){}}

     globalThis.labThreads=(function(){
      'use strict';
      const L='wzm-thr';
      const CONFIG='/sdcard/Android/data/com.activision.callofduty.wzm310x/files/config.json';
      const LOCAL='/data/user/0/com.activision.callofduty.wzm310x/files/local-settings.json';
      const GAME=/^(WZM_Main|Present|Backend|RenderThread|Worker[0-9]+|PSO Worker[0-9]+|Thread-[0-9]+)$/;
      const FRAME=/^(WZM_Main|RenderThread)$/;
      const OWN=/^(gum-js-loop|gmain|gdbus|pool-spawner|frida-gadget|WZM Lab)/;
      /* 5 s 而不是 2 s：每次扫描要 enumerateThreads（100+ 个线程各建一个 JS 对象）+ 读十几个
         /proc/self/task/<tid>/stat，全是 GC 和 syscall。自适应限制要求「连续两个采样都忙」，
         2 s 采样是 4 s 才下决定，5 s 采样是 10 s —— 判定只是晚一点，结论不变。 */
      const PERIOD=5000, LOAD_MIN=0.25, STREAK_MIN=2, IDLE_RATIO=1.25;
      const NICE_FRAME=-15, NICE_NEAR=-12, NICE_WORK=-10;
      const S={on:false,state:'off',why:'',timer:0,period:PERIOD,scans:0,threads:0,raised:0,denied:0,
        pinned:0,activePins:0,topo:null,errs:0,pins:[],tids:{}};
      let A=null, HZ=0;
      function readText(p){try{return File.readAllText(p)||'';}catch(e){return '';}}
      function savedThread(){
       const txt=readText(LOCAL); if(!txt)return null;
       try{
        const j=JSON.parse(txt), s=j&&j.settings;
        if(!s||typeof s!=='object')return null;
        let v=(s.gfx&&typeof s.gfx==='object')?s.gfx.thread:undefined;
        if(typeof v!=='number'||!isFinite(v))v=s.thread;
        if(typeof v!=='number'||!isFinite(v))return null;
        return v===1?1:0;
       }catch(e){return null;}
      }
      function persistLocal(want){
       try{
        const txt=readText(LOCAL); if(!txt)return false;
        const j=JSON.parse(txt), s=j&&j.settings;
        if(!s||typeof s!=='object')return false;
        s.thread=want;
        if(s.gfx&&typeof s.gfx==='object')s.gfx.thread=want;
        File.writeAllText(LOCAL+'.tmp',JSON.stringify(j));
        return typeof File.rename==='function'&&File.rename(LOCAL+'.tmp',LOCAL)===0;
       }catch(e){return false;}
      }
      function api(){
       if(A)return A;
       try{
        const libc=Process.findModuleByName('libc.so'); if(!libc)return null;
        const wrap=(name,ret,args)=>{try{return new NativeFunction(libc.getExportByName(name),ret,args);}catch(e){return null;}};
        const prio=wrap('setpriority','int',['int','int','int']);
        if(!prio)return null;
        A={prio:prio,aff:wrap('sched_setaffinity','int',['int','size_t','pointer']),
           hz:wrap('sysconf','long',['int'])};
       }catch(e){return null;}
       return A;
      }
      function fail(why){ S.state='unsupported'; S.why=why; log(L,{state:S.state,why:why}); return S.state; }
      function ticksPerSecond(){
       if(HZ)return HZ;
       const a=api(); HZ=100;
       /* bionic bits/sysconf.h: _SC_CLK_TCK=0x6；sysconf 返回值无效时用 Android 常态 100。 */
       if(a&&a.hz){try{const v=a.hz(6); if(v>0)HZ=v;}catch(e){}}
       return HZ;
      }
      function parseCpus(s){
       const out=[], parts=String(s||'').trim().split(',');
       for(const p of parts){
        const m=/^(\d+)(?:-(\d+))?$/.exec(p.trim()); if(!m)continue;
        const a=parseInt(m[1],10), b=m[2]!==undefined?parseInt(m[2],10):a;
        for(let c=a;c<=b&&c<256;c++)if(out.indexOf(c)<0)out.push(c);
       }
       return out;
      }
      function maskFor(cpus){
       const m=Memory.alloc(128);
       m.writeByteArray(new Array(128).fill(0));
       for(const c of cpus){
        if(c<0||c>=1024)continue;
        const p=m.add(c>>3);
        p.writeU8(p.readU8()|(1<<(c&7)));
       }
       return m;
      }
      function sameCpus(a,b){ if(a.length!==b.length)return false; for(const c of a)if(b.indexOf(c)<0)return false; return true; }
      function readFreq(c,minOnly,fallback){
       let v=parseInt(readText('/sys/devices/system/cpu/cpu'+c+'/cpufreq/'+minOnly),10);
       if(!(v>0))v=parseInt(readText('/sys/devices/system/cpu/cpu'+c+'/cpufreq/'+fallback),10);
       return v>0?v:0;
      }
      function readTopo(){
       const online=parseCpus(readText('/sys/devices/system/cpu/online'));
       const freq=[];
       for(let i=0;i<32;i++){
        if(online.length&&online.indexOf(i)<0)continue;
        const f=parseInt(readText('/sys/devices/system/cpu/cpu'+i+'/cpufreq/cpuinfo_max_freq'),10);
        if(f>0)freq.push({c:i,f:f});
       }
       if(freq.length<2){
        const cap=[];
        for(let i=0;i<32;i++){
         if(online.length&&online.indexOf(i)<0)continue;
         const f=parseInt(readText('/sys/devices/system/cpu/cpu'+i+'/cpu_capacity'),10);
         if(f>0)cap.push({c:i,f:f});
        }
        freq.length=0; for(const x of cap)freq.push(x);
       }
       if(freq.length<2)return null;
       freq.sort((a,b)=>a.f-b.f||a.c-b.c);
       const groups=[];
       for(const x of freq){
        const g=groups[groups.length-1];
        if(g&&Math.abs(g.f-x.f)*8<g.f)g.cpu.push(x.c);
        else groups.push({f:x.f,cpu:[x.c]});
       }
       if(groups.length<2)return null;
       const little=groups[0].cpu.slice();
       let perf=[];
       for(let i=1;i<groups.length;i++)perf=perf.concat(groups[i].cpu);
       const min={};
       for(const c of perf){
        const v=readFreq(c,'cpuinfo_min_freq','scaling_min_freq');
        if(!(v>0))return {little:little,perf:perf,min:null,usable:false,source:'freq'};
        min[c]=v;
       }
       return {little:little,perf:perf,min:min,usable:perf.length>0,source:'freq'};
      }
      function perfIdle(){
       const t=S.topo;
       if(!t||!t.usable||!t.min)return false;
       for(const c of t.perf){
        const cur=readFreq(c,'scaling_cur_freq','cpuinfo_cur_freq');
        if(!(cur>0)||cur>t.min[c]*IDLE_RATIO)return false;
       }
       return true;
      }
      function statOf(tid){
       const s=readText('/proc/self/task/'+tid+'/stat');
       if(!s)return null;
       const p=s.lastIndexOf(')'); if(p<0)return null;
       const f=s.slice(p+2).split(' '); if(f.length<37)return null;
       const start=Number(f[19]); if(!isFinite(start))return null;
       const ticks=Number(f[11])+Number(f[12]);
       const cpu=Number(f[36]);
       const nice=Number(f[16]);
       if(!isFinite(cpu)||!isFinite(nice))return null;
       return {start:start,ticks:isFinite(ticks)?ticks:0,cpu:cpu,nice:nice};
      }
      function allowedOf(tid){
       const st=readText('/proc/self/task/'+tid+'/status');
       const m=/Cpus_allowed_list:\s*([0-9,\-]+)/.exec(st);
       return m?parseCpus(m[1]):null;
      }
      function niceTarget(name){
       if(FRAME.test(name))return NICE_FRAME;
       if(/^(Present|Backend)$/.test(name))return NICE_NEAR;
       return NICE_WORK;
      }
      function applyNice(e,tid,st,name){
       if(e.niceFail)return;
       const target=niceTarget(name);
       /* settled：这个线程的 nice 已经有定论（本来够高，或已经设过），后面不必每拍再读 /proc。 */
       if(st.nice<=target){e.settled=1;return;}
       const a=api(); if(!a)return;
       let got=target;
       if(a.prio(0,tid,got)!==0){
        if(got<NICE_WORK&&st.nice>NICE_WORK&&a.prio(0,tid,NICE_WORK)===0)got=NICE_WORK;
        else { e.niceFail=true; e.settled=1; S.denied++; if(S.denied<=5)log(L,{thread:name,tid:tid,nice:'denied',old:st.nice}); return; }
       }
       if(e.origNice===undefined)e.origNice=st.nice;
       e.appliedNice=got;
       e.settled=1;
       S.raised++;
       if(S.raised<=12)log(L,{thread:name,tid:tid,nice:{old:st.nice,now:got}});
      }
      function pinThread(e,st,load){
       const topo=S.topo; if(!topo||!topo.usable)return;
       const before=allowedOf(e.tid);
       if(!before){e.pinSkip=true;return;}
       const target=[];
       for(const c of before)if(topo.perf.indexOf(c)>=0)target.push(c);
       let hasLittle=false;
       for(const c of before)if(topo.little.indexOf(c)>=0){hasLittle=true;break;}
       if(!target.length||!hasLittle){e.pinSkip=true;return;}
       const a=api(); if(!a||!a.aff){e.pinSkip=true;return;}
       if(a.aff(e.tid,128,maskFor(target))===0){
        e.pinned=true; e.beforeCpus=before; e.afterCpus=target;
        S.pinned++; S.activePins++;
        S.pins.push({tid:e.tid,thread:e.name,at:Date.now(),before:before,after:target});
        log(L,{state:'pin',thread:e.name,tid:e.tid,nice:st.nice,cpu:st.cpu,load:Math.round(load*100)/100,before:before,after:target});
       }else{
        e.pinSkip=true;
        if(S.errs++<5)log(L,{error:'pin-failed',thread:e.name,tid:e.tid});
       }
      }
      function scan(){
       if(!S.on)return;
       S.scans++;
       const a=api(); if(!a)return;
       let list;
       try{list=Process.enumerateThreads();}catch(e){ if(S.errs++<5)log(L,{error:'enumerate',e:String(e).slice(0,100)}); return; }
       const now=Date.now();
       /* perfIdle 读所有性能核的 scaling_cur_freq（4~8 次 sysfs）。只有真的要去限制某个帧线程时
          才需要它：正常情况下根本没有线程走到那一步，不必每拍付这笔钱。 */
       let idle;
       const seen={}; let gameCount=0, names=[];
       for(const t of list){
        let name=t.name||'';
        if(!name){ name=readText('/proc/self/task/'+t.id+'/comm').trim(); }
        if(!name||OWN.test(name)||!GAME.test(name))continue;
        const frame=FRAME.test(name);
        let e=S.tids[t.id];
        /* 已经定住的后台线程：每 4 次扫描（约 20 s）才复查一次 stat。
           不复查的拍只记账，不读 /proc —— 稳态下这一条把每次扫描的文件读取砍掉九成。 */
        if(e&&e.settled&&!frame&&!e.niceFail&&(S.scans&3)){ seen[t.id]=1; gameCount++; continue; }
        const st=statOf(t.id); if(!st)continue;
        seen[t.id]=1; gameCount++;
        if(names.length<12&&names.indexOf(name)<0)names.push(name);
        if(!e||e.start!==st.start){
         e=S.tids[t.id]={tid:t.id,name:name,start:st.start,ticks:st.ticks,sampleAt:now,streak:0,pinned:false};
        }else{
         e.name=name;
        }
        applyNice(e,t.id,st,name);
        if(frame&&!e.pinned&&!e.pinSkip&&!e.pinFail){
         if(e.sampleAt&&now-e.sampleAt>=500){
          if(idle===undefined)idle=perfIdle();
          const dt=(now-e.sampleAt)/1000;
          const d=Math.max(0,st.ticks-e.ticks);
          const load=d/(ticksPerSecond()*dt);
          const onLittle=S.topo&&S.topo.little.indexOf(st.cpu)>=0;
          const cond=onLittle&&load>=LOAD_MIN&&idle;
          e.streak=cond?(e.streak||0)+1:0;
          if(e.streak>=STREAK_MIN)pinThread(e,st,load);
         }
         e.sampleAt=now; e.ticks=st.ticks;
        }
       }
       for(const k in S.tids){ if(!seen[k])delete S.tids[k]; }
       let act=0; for(const k in S.tids)if(S.tids[k].pinned)act++;
       S.activePins=act; S.threads=list.length;
       if(S.scans===1){ log(L,{state:'scan',threads:list.length,game:gameCount,names:names,topo:S.topo?{little:S.topo.little,perf:S.topo.perf,usable:S.topo.usable}:null}); }
      }
      function start(){
       if(S.timer)return S.state;
       if(typeof Process==='undefined'||typeof Memory==='undefined'||typeof NativeFunction!=='function'||typeof File==='undefined')return fail('no-frida');
       const a=api(); if(!a)return fail('no-libc');
       S.on=true; S.state='on'; S.why=''; S.errs=0; S.scans=0; S.threads=0; S.raised=0; S.denied=0; S.pinned=0; S.activePins=0; S.pins=[]; S.tids={};
       S.topo=readTopo();
       log(L,{state:'on',period:PERIOD,topo:S.topo?{little:S.topo.little,perf:S.topo.perf,usable:S.topo.usable,source:S.topo.source}:null});
       try{scan();}catch(e){ if(S.errs++<5)log(L,{error:String((e&&e.message)||e).slice(0,120)}); }
       S.timer=setInterval(function(){ try{scan();}catch(e){ if(S.errs++<5)log(L,{error:String((e&&e.message)||e).slice(0,120)}); } },PERIOD);
       return S.state;
      }
      function restoreThreads(){
       const a=api(); if(!a)return;
       for(const k in S.tids){
        const e=S.tids[k]; if(!e)continue;
        const st=statOf(e.tid); if(!st||st.start!==e.start)continue;
        if(e.pinned&&e.beforeCpus&&e.afterCpus&&a.aff){
         const cur=allowedOf(e.tid);
         if(cur&&sameCpus(cur,e.afterCpus))a.aff(e.tid,128,maskFor(e.beforeCpus));
        }
        if(e.appliedNice!==undefined&&st.nice===e.appliedNice&&e.origNice!==undefined&&e.origNice>e.appliedNice){
         a.prio(0,e.tid,e.origNice);
        }
       }
      }
      function stop(){
       if(S.timer){clearInterval(S.timer);S.timer=0;}
       restoreThreads();
       S.tids={}; S.activePins=0; S.on=false; S.state='off'; S.why='';
       log(L,{state:'off',raised:S.raised,denied:S.denied,pinned:S.pinned});
       return S.state;
      }
      function apply(v){ const want=Number(v)===1; if(want){ if(!S.on||!S.timer)start(); }else if(S.on)stop(); return S.state; }
      function status(){
       return {state:S.state,why:S.why,on:S.on,scans:S.scans,threads:S.threads,raised:S.raised,denied:S.denied,
        pinned:S.pinned,activePins:S.activePins,period:S.period,
        topo:S.topo?{little:S.topo.little.slice(),perf:S.topo.perf.slice(),usable:S.topo.usable}:null,
        pins:S.pins.slice()};
      }
      setTimeout(function(){
       try{
        const local=savedThread();
        if(local!==null){
         if(typeof globalThis.labSetThreadSetting==='function'){
          try{globalThis.labSetThreadSetting(local);}
          catch(e){log(L,{error:'boot-config',e:String((e&&e.message)||e).slice(0,80)});}
         }
         if(local===1)apply(1);
         return;
        }
        const cfg=JSON.parse(File.readAllText(CONFIG));
        if(cfg&&cfg.sched===true)apply(1);
       }catch(e){}
      },0);
      return {apply:apply,start:start,stop:stop,status:status,scan:scan,persistLocal:persistLocal};
     })();
    }
