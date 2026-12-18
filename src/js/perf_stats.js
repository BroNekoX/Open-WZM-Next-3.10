/* labperf — present 帧时间只读遥测 + 可选 ADPF 会话（默认关闭）。
 * 偏移与证据见 docs/PERF-CMODULE.md；C 布局必须与 perf_stats.c 逐项一致（test_perf_stats.py 逐字节对账）。
 * 硬约束：只读采样；ADPF 只在 opts.adpf=true 时创建；取不到全部导出即返回 no-adpf，不装半截。 */
    if(!globalThis.labPerfArmed){
     globalThis.labPerfArmed=1;
     globalThis.labPerf=(function(){
      'use strict';
      var L='wzm-perf';
      /* libgame.so 的虚拟地址（IMAGE 相对）。全部与 docs/PERF-CMODULE.md 的证据表一致。 */
      var A={present:0x2e15268,renderer:0x5657488,fps:0x567e3e4,
             dv_auto_swap:0x5667ae8,dv_auto_pipe:0x5667af0,dv_stats:0x5667af8,dv_manual_fps:0x5667b18};
      /* PS / PSEntry 的字节偏移；与 perf_stats.c 的 #define PS_OFF_* / PS_E_* 逐项一致。 */
      var PSO={base:0x0,presents:0x8,last:0x10,writes:0x18,fps_limit:0x20,adpf_on:0x24,adpf_target:0x28,
               adpf_session:0x30,adpf_manager:0x38,adpf_reports:0x40,adpf_err:0x48,adpf_tids:0x4c,adpf_last:0x50,
               adpf_get:0x58,adpf_create:0x60,adpf_set:0x68,adpf_update:0x70,adpf_report:0x78,adpf_close:0x80,ring:0x100};
      var PSE={seq:0,t:8,dt:16,fps:24,dv:28,dt4:44,sw:48,ok:49,size:64};
      var PSTAT={present:0,writes:1,fps_limit:2,adpf_on:3,adpf_target:4,adpf_reports:5,adpf_err:6,adpf_last:7,adpf_tids:8};
      var PS_SIZE=PSO.ring+256*PSE.size;
      var S={state:'off',why:'off',mem:null,cm:null,FN:null,hooks:[],out:null,timer:0,
             adpf:false,tids:null,tidsPtr:null,syms:null,settings:null};
      var PS_C=`/*__C_INCLUDE__:perf_stats.c__*/`;
      /* ---------------- 生命周期 ---------------- */
      function fail(why){ S.state='failed'; S.why=why; log(L,{error:why}); return {ok:false,why:why}; }
      function unsupported(why){ S.state='unsupported'; S.why=why; log(L,{error:why}); return {ok:false,why:why}; }
      function u64n(v){ return (v&&typeof v.toNumber==='function')?v.toNumber():Number(v); }
      function s32n(v){ v=u64n(v); return v>=0x80000000?v-0x100000000:v; }
      function pct(a,q){
       if(!a.length)return 0;
       var k=Math.round(q*(a.length-1));
       if(k<0)k=0; if(k>=a.length)k=a.length-1;
       return a[k];
      }
      /* fps_limit 只从 ctx 拿：fps_cap 已经把设置值写进 labFpsTarget，本块不读 dvar。 */
      function fpsLimit(){
       var v=Number(globalThis.labFpsTarget);
       if(!(isFinite(v)&&v>0)&&S.settings&&isFinite(Number(S.settings.fps_limit)))v=Number(S.settings.fps_limit);
       return (isFinite(v)&&v>0)?Math.trunc(v):60;
      }
      function syncFps(){ if(S.mem)S.mem.add(PSO.fps_limit).writeS32(fpsLimit()); }
      /* ---------------- /proc/self/task（只在 boot 时扫一次，不在热路径） ---------------- */
      function threadApi(){
       var libc=Process.findModuleByName('libc.so');
       if(!libc)return null;
       try{
        return {opendir:new NativeFunction(libc.getExportByName('opendir'),'pointer',['pointer']),
                readdir:new NativeFunction(libc.getExportByName('readdir'),'pointer',['pointer']),
                closedir:new NativeFunction(libc.getExportByName('closedir'),'int',['pointer']),
                open:new NativeFunction(libc.getExportByName('open'),'int',['pointer','int','int']),
                read:new NativeFunction(libc.getExportByName('read'),'int',['int','pointer','int']),
                close:new NativeFunction(libc.getExportByName('close'),'int',['int']),
                buf:Memory.alloc(4096)};
       }catch(e){ return null; }
      }
      function readText(a,path,max){
       var fd=a.open(Memory.allocUtf8String(path),0,0);
       if(fd<0)return '';
       var n=a.read(fd,a.buf,max||4095);
       a.close(fd);
       return n>0?a.buf.readUtf8String(n):'';
      }
      /* 名字命中 WZM_Main / WorkerN / Backend / RenderThread 的 tid + 主线程；
         一个名字都读不到时只返回主线程（不猜、不降级到别的线程集）。 */
      function adpfThreads(){
       var main=Process.id||Process.getCurrentThreadId();
       var out=[main],seen={},named=0;
       seen[main]=1;
       var a=threadApi();
       if(!a)return out;
       var d=a.opendir(Memory.allocUtf8String('/proc/self/task'));
       if(d.isNull())return out;
       var e,nm,tid,comm;
       for(e=a.readdir(d);!e.isNull();e=a.readdir(d)){
        nm=e.add(19).readUtf8String();
        if(!/^[0-9]+$/.test(nm))continue;
        tid=parseInt(nm,10);
        if(!tid||seen[tid])continue;
        comm=readText(a,'/proc/self/task/'+tid+'/comm',64).replace(/\s+$/,'');
        if(/^(WZM_Main|Worker[0-9]+|Backend|RenderThread)$/.test(comm)){ out.push(tid); seen[tid]=1; named++; }
       }
       a.closedir(d);
       return named?out:[main];
      }
      /* libandroid.so 的 ADPF 导出。五个核心符号缺一个就返回 null（调用方转成 no-adpf）；
         setThreads 是 API 34+ 才有的可选符号：Android 13 上 createSession 已经定下线程集。 */
      function adpfSymbols(){
       var la=Process.findModuleByName('libandroid.so');
       if(!la)return null;
       var core=['APerformanceHint_getManager','APerformanceHint_createSession',
                 'APerformanceHint_updateTargetWorkDuration',
                 'APerformanceHint_reportActualWorkDuration','APerformanceHint_closeSession'];
       var out={},i,p;
       for(i=0;i<core.length;i++){
        p=null;
        try{ p=la.getExportByName(core[i]); }catch(e){ p=null; }
        if(!p)return null;
        out[core[i]]=p;
       }
       p=null;
       try{ p=la.getExportByName('APerformanceHint_setThreads'); }catch(e){ p=null; }
       if(p)out.APerformanceHint_setThreads=p;
       return out;
      }
      /* 一条 PSEntry（64 B）-> JS 对象；只读 JS 自己的内存块，不碰引擎。 */
      function readEntry(o){
       var dv=[],dt4=[],i;
       for(i=0;i<4;i++){ dv.push(o.add(PSE.dv+4*i).readU32()); dt4.push(o.add(PSE.dt4+i).readU8()); }
       return {seq:u64n(o.add(PSE.seq).readU64()),t:u64n(o.add(PSE.t).readU64()),
         dt:u64n(o.add(PSE.dt).readU64()),fps:o.add(PSE.fps).readU32(),
         dv:dv,dt4:dt4,sw:o.add(PSE.sw).readU8(),ok:o.add(PSE.ok).readU8()};
      }
      function install(wantAdpf){
       if(S.mem)return {ok:true,why:'already'};
       if(typeof Process==='undefined'||typeof Memory==='undefined'||typeof Interceptor==='undefined')return fail('no-frida');
       if(typeof CModule!=='function')return fail('no-cmodule');
       var mod=Process.findModuleByName('libgame.so');
       if(!mod)return fail('no-libgame');
       /* clock_gettime 由 JS 从 libc.so 取；C 侧只调用，不自己实现时钟。 */
       var libc=Process.findModuleByName('libc.so'),clock=null;
       if(libc){ try{ clock=libc.getExportByName('clock_gettime'); }catch(e){ clock=null; } }
       if(!clock)return fail('no-frida');
       /* ADPF 是 Android 13+ 的公开 API：符号不全就在建 CModule / 挂 hook 之前退出。 */
       var syms=null;
       if(wantAdpf){
        syms=adpfSymbols();
        if(!syms)return unsupported('no-adpf');
       }
       var mem=Memory.alloc(PS_SIZE);
       mem.writeByteArray(new Uint8Array(PS_SIZE));
       mem.add(PSO.base).writePointer(mod.base);
       if(syms){
        mem.add(PSO.adpf_get).writePointer(syms.APerformanceHint_getManager);
        mem.add(PSO.adpf_create).writePointer(syms.APerformanceHint_createSession);
        if(syms.APerformanceHint_setThreads)mem.add(PSO.adpf_set).writePointer(syms.APerformanceHint_setThreads);
        mem.add(PSO.adpf_update).writePointer(syms.APerformanceHint_updateTargetWorkDuration);
        mem.add(PSO.adpf_report).writePointer(syms.APerformanceHint_reportActualWorkDuration);
        mem.add(PSO.adpf_close).writePointer(syms.APerformanceHint_closeSession);
       }
       var cm=null;
       try{ cm=new CModule(PS_C,{ps:mem,ps_clock_gettime:clock}); }
       catch(e){ return fail('cmodule-failed: '+String((e&&e.message)||e).slice(0,160)); }
       var need=['ps_enter','ps_leave','ps_size','ps_count','ps_read','ps_reset','ps_stat',
                 'adpf_start','adpf_threads','adpf_stop'];
       var miss=[],i;
       for(i=0;i<need.length;i++)if(!cm[need[i]])miss.push(need[i]);
       if(miss.length)return fail('cmodule-missing: '+miss.join(','));
       var FN;
       try{
        FN={size:new NativeFunction(cm.ps_size,'int',[]),
            count:new NativeFunction(cm.ps_count,'uint64',[]),
            read:new NativeFunction(cm.ps_read,'int',['pointer','int','pointer']),
            reset:new NativeFunction(cm.ps_reset,'void',[]),
            stat:new NativeFunction(cm.ps_stat,'uint64',['pointer','int']),
            adpfStart:new NativeFunction(cm.adpf_start,'int',['pointer','pointer','int','int']),
            adpfThreads:new NativeFunction(cm.adpf_threads,'int',['pointer','pointer','int']),
            adpfStop:new NativeFunction(cm.adpf_stop,'int',['pointer'])};
        if(FN.size()!==PS_SIZE)return fail('cmodule-missing: size '+FN.size()+'/'+PS_SIZE);
        FN.reset();
       }catch(e){ return fail('cmodule-failed: '+String((e&&e.message)||e).slice(0,160)); }
       var out=Memory.alloc(PSE.size);
       var tids=null,tp=null;
       if(wantAdpf){
        tids=adpfThreads();
        tp=Memory.alloc(4*tids.length);
        for(i=0;i<tids.length;i++)tp.add(4*i).writeS32(tids[i]);
        mem.add(PSO.fps_limit).writeS32(fpsLimit());
        var rc=FN.adpfStart(mem,tp,tids.length,fpsLimit());
        if(rc<0){
         FN.adpfStop(mem);
         if(rc===-2||rc===-5)return unsupported('no-adpf');
         return fail('adpf-failed: '+rc);
        }
       }
       var hooks=[];
       try{
        hooks.push(Interceptor.attach(mod.base.add(A.present),{onEnter:cm.ps_enter,onLeave:cm.ps_leave}));
       }catch(e){
        for(i=0;i<hooks.length;i++){ try{hooks[i].detach();}catch(e2){ log(L,{detach:String(e2).slice(0,80)}); } }
        if(wantAdpf)FN.adpfStop(mem);
        return fail('attach-failed: '+String((e&&e.message)||e).slice(0,160));
       }
       S.mem=mem; S.cm=cm; S.FN=FN; S.hooks=hooks; S.out=out;
       S.adpf=!!wantAdpf; S.tids=tids; S.tidsPtr=tp; S.syms=syms;
       S.state='ready'; S.why='ready';
       if(S.adpf){ S.timer=setInterval(syncFps,500); syncFps(); }
       log(L,{state:'ready',img:mod.base.toString(),hooks:hooks.length,size:PS_SIZE,
              adpf:S.adpf,tids:S.adpf?S.tids.length:0});
       return {ok:true,why:'ready'};
      }
      function stop(){
       var i;
       if(S.timer){ clearInterval(S.timer); S.timer=0; }
       if(S.mem&&S.FN)S.FN.adpfStop(S.mem);
       for(i=0;i<S.hooks.length;i++){ try{S.hooks[i].detach();}catch(e){ log(L,{detach:String(e).slice(0,80)}); } }
       S.hooks=[]; S.mem=null; S.cm=null; S.FN=null; S.out=null;
       S.adpf=false; S.tids=null; S.tidsPtr=null; S.syms=null;
       S.state='off'; S.why='off';
       log(L,{state:'off'});
       return {ok:true,why:'off'};
      }
      /* 清空样本与计数；base、fps_limit、ADPF 会话都保留。 */
      function reset(){
       if(!S.mem||!S.FN)return {ok:false,why:'off'};
       S.FN.reset();
       return {ok:true,why:'reset'};
      }
      function status(){
       if(!S.mem||!S.FN)return {ok:false,state:S.state,why:S.why,samples:0};
       var total=u64n(S.FN.count());
       var n=Math.min(total,256);
       var out=S.out,dts=[],last=null,i;
       for(i=0;i<n;i++){
        if(!S.FN.read(S.mem,i,out))continue;
        var e=readEntry(out);
        if(e.dt>0)dts.push(e.dt);
        if(i===0)last=e;
       }
       dts.sort(function(a,b){return a-b;});
       var p50=pct(dts,0.5),p95=pct(dts,0.95),mx=dts.length?dts[dts.length-1]:0;
       var target=last?last.fps:0;
       var frame=target>0?Math.round(1e9/target):p50;
       var jankCount=0;
       for(i=0;i<dts.length;i++)if(dts[i]>frame*1.5)jankCount++;
       var jank=dts.length?jankCount/dts.length:0;
       return {ok:true,state:S.state,why:S.why,samples:total,window:n,frames:dts.length,
        p50_us:p50/1000,p95_us:p95/1000,max_us:mx/1000,jank:jank,jank_pct:jank*100,
        target_fps:target,
        dvar:last?{auto_swap:{v:last.dv[0],t:last.dt4[0]},auto_pipe:{v:last.dv[1],t:last.dt4[1]},
                   stats:{v:last.dv[2],t:last.dt4[2]},manual_fps:{v:last.dv[3],t:last.dt4[3]}}:null,
        renderer:last?{ok:!!(last.ok&0x01),sw:last.sw}:null,
        adpf:{on:!!u64n(S.FN.stat(S.mem,PSTAT.adpf_on)),
              target_ns:u64n(S.FN.stat(S.mem,PSTAT.adpf_target)),
              reports:u64n(S.FN.stat(S.mem,PSTAT.adpf_reports)),
              err:s32n(S.FN.stat(S.mem,PSTAT.adpf_err)),
              last_ns:u64n(S.FN.stat(S.mem,PSTAT.adpf_last)),
              tids:u64n(S.FN.stat(S.mem,PSTAT.adpf_tids)),
              fps_limit:u64n(S.FN.stat(S.mem,PSTAT.fps_limit))}};
      }
      /* 唯一入口：显式打开才安装。默认（labPerfOn 不是 true、也没传 enable）什么都不做。 */
      function boot(opts){
       opts=opts||{};
       S.settings=opts.settings||null;
       var want=(opts.enable!==undefined)?!!opts.enable:(globalThis.labPerfOn===true);
       if(!want){ S.state='off'; S.why='off'; return {ok:false,why:'off'}; }
       if(S.mem)return {ok:true,why:'already'};
       var wantAdpf=(opts.adpf!==undefined)?!!opts.adpf:(globalThis.labPerfAdpf===true);
       return install(wantAdpf);
      }
      return {boot:boot,install:install,stop:stop,status:status,reset:reset,
              adpfThreads:adpfThreads,A:A,PSO:PSO,PSE:PSE,PSTAT:PSTAT,PS_SIZE:PS_SIZE};
     })();
    }