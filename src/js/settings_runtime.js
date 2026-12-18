/* labgfx — 高级画质统一后端：12 个注册表节点的 gfx 键 + game_* 走 Dvar。
 * 证据/键表见 reverse/findings/research/gfx-mod.md；桶号是静态算术，tests/python/test_settings_runtime.py 逐个核。
 * 硬约束：节点读写只在 Frida 600ms 定时器线程；<0/缺键写回覆盖前原值（仅覆盖过且同代的节点）；
 * 节点按桶缓存，不做全表扫描，不读盘重试。真源是 settings.gfx 的数值。 */
    if(!globalThis.labGfxArmed){
     globalThis.labGfxArmed=1;
     globalThis.labGfx=(function(){
      const L='wzm-gfx';
      const FILE='/data/user/0/com.activision.callofduty.wzm310x/files/local-settings.json';
      const TAB=0x626ccd8, NB=0x36fc, T_TYPE=0x15, T_LO=0x18, T_HI=0x1c, T_CUR=0x28, T_LAT=0x38;
/* 与 UI tick 同为 600 ms：Lua 的 tick 无法直接调 JS，先把两条常驻节拍对齐，
   避免 500/600 两套频率各跑一遍；空闲时 active() 为假，仍然零模块查询。 */
const PERIOD=600;
      /* key = gfx 里的键；h = 上游 dvars 段的 16 位注册表键；b = h % NB（静态算术）。 */
      const KEYS=[
       {k:'shader_quality',h:'b96259c923b7ac85',b:0x2329},
       {k:'lighting',h:'e3f56fe404e467cb',b:0x1e5f},
       {k:'shadow_cascades',h:'6d194d6c7f21172e',b:0x180e},
       {k:'texture_filter',h:'c89d1f42b13d341c',b:0x23b0},
       {k:'aa_mode',h:'d2a2a59552643885',b:0x19a5},
       {k:'smaa_quality',h:'7b374f8d8b8f7d8e',b:0x182},
       {k:'engine_upscaler',h:'fa96a2168c519506',b:0x1e72},
       {k:'upscale_quality',h:'19e76c718fbb7351',b:0x2695},
       {k:'ao_mode',h:'a2745f0302a0d8df',b:0x1ceb},
       {k:'ao_quality',h:'aea2a028c757852f',b:0xae3},
       {k:'reflections',h:'96831d6a7b80c1e0',b:0x370},
       {k:'colorblind',h:'3e3a6b203eb7c47a',b:0xcc6}
      ];
      for(const e of KEYS)e.u=uint64('0x'+e.h);
      const S={state:'boot',submitted:false,want:{},orig:{},node:{},last:{},wrote:{},missing:[],timer:0,saves:0,writes:0,errs:0};
      function base(){ const m=Process.findModuleByName('libgame.so'); return m?m.base:null; }
      /* 只走这一个桶：按哈希找节点。缓存节点掉链/换节点（注册表重建）时丢掉抓过的原值 ——
         新节点上就是引擎默认，不能拿旧节点的值往回写。 */
      function node(b,e){
       let p=b.add(TAB).add(e.b*8).readPointer(),g=0,hit=null;
       while(!p.isNull()&&g++<1024){ if(p.readU64().compare(e.u)===0){hit=p;break;} p=p.add(8).readPointer(); }
       if(!hit){ S.node[e.h]=null; delete S.orig[e.h]; delete S.wrote[e.h]; return null; }
       if(S.node[e.h]&&!S.node[e.h].equals(hit)){delete S.orig[e.h];delete S.wrote[e.h];}
       S.node[e.h]=hit;
       return hit;
      }
      /* 只作“还是我们写的那一代”判断，不参与回放值。bool 只看 1 字节，int/float 看 4 字节。 */
      function curOf(n){ return n.add(T_TYPE).readU8()===0?n.add(T_CUR).readU8():n.add(T_CUR).readU32(); }
      /* 上游 dvWrite 逐条：0=已是该值（不写） 1=写入 -2=越界 -3=类型不支持。 */
      function write(n,val){
       const ty=n.add(T_TYPE).readU8(), cur=n.add(T_CUR), lat=n.add(T_LAT);
       if(ty===1){
        const f=Math.fround(Number(val));
        if(cur.readFloat()===f)return 0;
        if(lat.readU32()===cur.readU32())lat.writeFloat(f);
        cur.writeFloat(f); return 1;
       }
       if(ty===0){
        const v=Number(val)?1:0;
        if(cur.readU8()===v)return 0;
        if(lat.readU8()===cur.readU8())lat.writeU8(v);
        cur.writeU8(v); return 1;
       }
       if(ty===5||ty===9){
        const v=Math.trunc(Number(val));
        if(ty===9){ if(v<0||v>=n.add(T_LO).readU32())return -2; }
        else if(v<n.add(T_LO).readS32()||v>n.add(T_HI).readS32())return -2;
        if(cur.readS32()===v)return 0;
        if(lat.readU32()===cur.readU32())lat.writeS32(v);
        cur.writeS32(v); return 1;
       }
       return -3;
      }
      /* 原值按节点自己的类型宽度抓/写回（bool 只动 1 字节，不碰 +0x29 后面的字段）。 */
      function snap(n){ return {t:n.add(T_TYPE).readU8(),c:n.add(T_CUR).readU32(),l:n.add(T_LAT).readU32()}; }
      function put(n,o){
       if(o.t===0){ n.add(T_CUR).writeU8(o.c&0xff); n.add(T_LAT).writeU8(o.l&0xff); }
       else { n.add(T_CUR).writeU32(o.c); n.add(T_LAT).writeU32(o.l); }
      }
      /* 没有 wanted、也没有待恢复的 orig：直接 idle，不查模块、不跑 12 项循环。 */
      function active(){ for(const h in S.want)return true; for(const h in S.orig)return true; return false; }
      function tick(){
       /* 对局中一律不写注册表：这个定时器跑在 JS 线程，而引擎/连杀面板同一时刻也在读
          这些 dvar。beta2 没有本块，连杀奖励正常；本块加入后出现 libgame 访问违例，先停写。
          回大厅（boot-ok 清掉 labInMatch）后自动恢复，设置仍然生效。 */
       if(globalThis.labInMatch){ if(S.paused!==1){ S.paused=1; log(L,{paused:'in-match'}); } return; }
       S.paused=0;
       if(!active()){ if(S.state!=='idle'){ S.state='idle'; log(L,{state:'idle'}); } return; }
       const b=base();
       if(!b)return;
       let want=0,ok=0,miss=0;
       const missing=[];
       for(const e of KEYS){
        const w=S.want[e.h];
        if(w===undefined){
         const o=S.orig[e.h];
         if(o){
          /* node() 可能因为节点换代已经把 orig 删掉：必须读 S.orig 的最新引用，
             绝不能把上一代节点的值写进新节点。 */
          const n=node(b,e);
          if(n&&S.orig[e.h]===o){
           /* 覆盖后引擎自己也改过这个节点（例如设备 profile 的迟写）：此时再写回我们的旧原值
              会把引擎的新值盖掉。只有节点仍停在我们最后写入的值上才恢复。 */
           if(S.wrote[e.h]!==undefined&&S.wrote[e.h]!==curOf(n)){
            delete S.orig[e.h];delete S.wrote[e.h];log(L,{key:e.k,restoreSkip:'engine-changed'});
           }else{ put(n,o); delete S.orig[e.h]; delete S.wrote[e.h]; log(L,{key:e.k,restore:true}); }
          }
         }
         continue;
        }
        want++;
        const n=node(b,e);
        if(!n){ miss++; missing.push(e.k); continue; }
        if(!S.orig[e.h])S.orig[e.h]=snap(n);
        const r=write(n,w);
        if(r>0)S.writes++;
        if(r>=0)S.wrote[e.h]=curOf(n);
        if(r>=0)ok++;
        const tag=e.k+'='+w+':'+r;
        if(r!==0&&S.last[e.h]!==tag){ S.last[e.h]=tag; log(L,{key:e.k,value:w,result:r}); }
       }
       S.missing=missing;
       const st=want===0?'idle':(miss===0?'ready':(ok>0?'partial':'waiting'));
       if(st!==S.state){ S.state=st; log(L,{state:st,want:want,ok:ok,missing:missing}); }
      }
      /* 宿主/设置提交的 gfx -> wanted。泵（引擎线程）里只改内存里的意图，不碰节点。
         一旦提交过，boot 就不再拿盘上的旧值覆盖（S.submitted）。 */
      function apply(gfx){
       S.submitted=true;
       return applyGfx(gfx);
      }
      /* ---------------- 键鼠（labkbm）：settings-save 的 gfx 原样交给它 ----------------
         settings-save 的唯一 JSON 解析点在 clean_base 的 labfpsget（JSON -> .gfx），本块拿到的
         是 gfx 子树而不是整个 s；键鼠的全部设置（keyboard_mouse / mouse_sensitivity /
         mouse_ads_scale / invert_y / kbm_<action>）都在这棵子树里，等价于 s.gfx。
         默认关闭：缺键 / 0 时只 applySettings（把状态同步成关闭），绝不 install。
         失败只记一条日志、不改变其它设置 —— labgfx 的 wanted 在调用前已经写完。 */
      let kbmLogged=false;
      function kbmErr(e,what){
       if(!kbmLogged){kbmLogged=true;log(L,{kbm:what,e:String((e&&e.message)||e).slice(0,120)});}
      }
      /* 泵（引擎线程）里只同步 applySettings（纯内存）；boot/stop 要编 CModule 并挂/摘 9 个原生
         hook，挂 hook 会暂停其它线程，在泵里做会卡住引擎甚至死锁（fps_cap.js:54 同一条规则）。
         所以开关动作甩到 JS 定时器线程，下一次设置提交前状态由 K.status() 决定。 */
      let kbmTimer=0,kbmGfx=null,kbmWant=false;
      function kbmApply(){
       kbmTimer=0;
       const K=globalThis.labKbm;
       if(!K||!kbmGfx)return;
       let st=null;
       try{ st=K.status(); }catch(e){ kbmErr(e,'status-error'); return; }
       if(!!(st&&st.armed)===kbmWant)return;   /* 排队期间又被新一次 apply 改了意图：只对最新状态动作 */
       try{
        if(kbmWant){
         const r=K.boot({settings:kbmGfx,enable:true});
         if(r&&r.ok===false&&!kbmLogged){ kbmLogged=true; log(L,{kbm:'boot-failed',why:String(r.why||'')}); }
        }else K.stop();
       }catch(e){ kbmErr(e,kbmWant?'boot-error':'stop-error'); }
      }
      function kbmSync(gfx){
       if(!gfx||typeof gfx!=='object')return;
       const K=globalThis.labKbm;
       if(!K||typeof K.applySettings!=='function')return;   /* labkbm 块还没跑到：下一次提交再接 */
       let st=null;
       try{
        K.applySettings(gfx);
        st=(typeof K.status==='function')?K.status():null;
       }catch(e){ kbmErr(e,'error'); return; }
       kbmGfx=gfx;
       /* applySettings 缺键会保留旧值，所以意图只认它返回后的 cfg，不拿 gfx.keyboard_mouse 猜。 */
       kbmWant=!!(st&&st.cfg&&Number(st.cfg.keyboard_mouse)===1);
       if(!st||!!st.armed===kbmWant||kbmTimer)return;   /* 多次提交只留一个排队；执行时看最新 kbmWant */
       kbmTimer=setTimeout(kbmApply,0);
      }
      /* 线程优化（labthr）：settings-save 的 gfx.thread 是页面刚刚提交的值，缺键 = 不动。
         泵在引擎线程，这里不能直接写 FUSE；setTimeout(0) 到 JS 定时器线程里做三件事：
           1) 调基线的 labSetThreadSetting 原子写 config.json（下一次 labGuard 启动用）；
           2) 调 labThreads.persistLocal 把同一个值写进 local-settings 的 thread/gfx.thread，
              两个文件与 UI 立即一致，马上杀进程也不丢开关；
           3) labThreads.apply 启停调度（内部只在定时器线程读 /proc、/sys、改 nice/affinity）。
         boot() 读 local-settings 时跳过：labThreads 自己启动时读 local-settings.gfx.thread
         （没有该键才用 config.sched），并把 config.sched 对齐。 */
      let thrWanted;
      function thrSync(gfx, boot){
       if(boot||!gfx||typeof gfx!=='object')return;
       if(gfx.thread===undefined||gfx.thread===null)return;
       const want=Number(gfx.thread)===1?1:0;
       if(thrWanted===want)return;
       thrWanted=want;
       setTimeout(function(){
        try{
         if(typeof globalThis.labSetThreadSetting==='function'){
          const r=globalThis.labSetThreadSetting(want);
          if(r===-1){ log(L,{threadPersist:'failed',want:want}); thrWanted=undefined; }
         }
        }catch(e){ log(L,{threadPersistError:String((e&&e.message)||e).slice(0,120)}); thrWanted=undefined; }
        const T=globalThis.labThreads;
        if(T&&typeof T.persistLocal==='function'){
         try{ T.persistLocal(want); }catch(e){ log(L,{threadLocalError:String((e&&e.message)||e).slice(0,120)}); }
        }
        if(T&&typeof T.apply==='function'){
         try{ T.apply(want); }catch(e){ log(L,{threadApplyError:String((e&&e.message)||e).slice(0,120)}); }
        }
       },0);
      }
      /* COD20 命中音效：缺键 = 默认开；settings-save 与冷启动拿到的 gfx 都走这里。
         开关只改 labsndrep 的启用位，不重装 hook、不改 CModule。 */
      function sndSync(gfx){
       if(!gfx||typeof gfx!=='object')return;
       const R=globalThis.labSndRep;
       if(!R||typeof R.setEnabled!=='function')return;
       const raw=gfx.hit_sound;
       R.setEnabled(raw===undefined||raw===null||Number(raw)!==0);
      }
      function applyGfx(gfx, boot){
       if(!gfx||typeof gfx!=='object')return S.state;
       S.saves++;
       let set=0,clr=0;
       for(const e of KEYS){
        const raw=gfx[e.k];
        const v=(typeof raw==='number'&&isFinite(raw))?raw:-1;
        const had=S.want[e.h];
        if(v<0){ if(had!==undefined){ delete S.want[e.h]; clr++; } }
        else if(had!==v){ S.want[e.h]=v; S.last[e.h]=''; set++; }
       }
       if(set||clr)log(L,{apply:{set:set,clear:clr,want:Object.keys(S.want).length}});
       kbmSync(gfx);
       thrSync(gfx, boot);
       sndSync(gfx);
       return S.state;
      }
      function start(){
       if(S.timer)return 'already';
       S.timer=setInterval(function(){ try{tick();}catch(e){ if(S.errs++<3)log(L,{tick:String(e).slice(0,120)}); } },PERIOD);
       return 'armed';
      }
      function stop(){ if(S.timer){clearInterval(S.timer);S.timer=0;} S.state='off'; return 'stopped'; }
      /* 冷启动：全进程只在这里读一次 local-settings.json，并把同一个 gfx 对象交给 labfps。
         settings-save 先到（submitted）就完全跳过盘上数据，不会被旧值覆盖。 */
      function boot(){
       if(!S.submitted){
        let gfx=null;
        try{ const j=JSON.parse(File.readAllText(FILE)); gfx=(j&&j.settings&&j.settings.gfx)||null; }
        catch(e){ log(L,{init:'unreadable',e:String(e).slice(0,80)}); }
        if(gfx){
         globalThis.labGfxBootGfx=gfx;
         applyGfx(gfx, true);
         if(globalThis.labFps&&globalThis.labFps.apply)globalThis.labFps.apply(gfx);
         else globalThis.labFpsPendingGfx=gfx;
        }
       }
       start();
       tick();
      }
      function state(){
       const w={};
       for(const e of KEYS)if(S.want[e.h]!==undefined)w[e.k]=S.want[e.h];
       return {state:S.state,timer:!!S.timer,saves:S.saves,writes:S.writes,orig:Object.keys(S.orig).length,
               missing:S.missing.slice(),want:w};
      }
      setTimeout(function(){ try{boot();}catch(e){ log(L,{bootError:String(e).slice(0,120)}); } },0);
      return {apply:apply,state:state,start:start,stop:stop,tick:tick};
     })();
    }
 
