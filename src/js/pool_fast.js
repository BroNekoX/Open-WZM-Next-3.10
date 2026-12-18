/* pool_fast.js — 字符串池位图分配器：只改查找方式，不改布局语义。结构/证据见 pool_fast.c。
 * 硬约束：CModule 数据段只读，位图由 JS 分配并在 cfg.mutex 内改；基线已 replaceFast 三个入口，
 * 不能再次 replaceFast，只能改基线 CModule 的入口函数头，失败时 32 字节逐字节写回并禁用。
 * 配置 labGpu.json 的 pool 默认 1；安装后第一次真实调用在锁内重建位图，配置只在 setTimeout 读一次。 */
if(!globalThis.labPoolFastArmed){
 globalThis.labPoolFastArmed=1;
 (function(){
  const L='wzm-pool';
  const MEDIA='/sdcard/Android/media/com.activision.callofduty.wzm310x/';
  /* 三个池入口 + 原始 prologue（static：基线 1975 行，同一份 libgame.so）。装前逐个核对，
     谁不符就整个不装 —— 换了别的函数比不生效更糟。 */
  const ENTRY=[[0x259afc4,0xd10183ff],[0x259b634,0xd10143ff],[0x259ba18,0xd101c3ff]];
  const N=524288;   /* 池单元数：lengths/meta/origins/texts 的容量 */
  const W=8192;     /* 位图字数 = N/64 个 64 位字 */
  /* Config 字段偏移：与基线 1737 行、与下面 C 的 Config 逐字段一致。
     tests/python/test_pool_fast.py 用三份文本互相核对。 */
  const CO={base:0,meta:8,lengths:16,counter:24,mutex:32,next:40,used:44,allocations:48,
            failures:52,bad_frees:56,string_caller:64,compact_allocations:72,origins:80,texts:88,
            external_bytes:96,external_count:100,external_enable:104,external_threshold:108};
  const POOL_C=`/*__C_INCLUDE__:pool_fast.c__*/`;

  /* 运行期引用：CModule、位图、统计单元、入口 stub 的代码页必须一直被引用住 —— CModule 被
     GC 回收后代码页就消失，stub 会跳进空洞（src/native/README.md 的硬约束）。stats() 通过
     RT 读统计，所以 RT 一定活着。 */
  const RT={cm:null,cfg:null,cell:null,tcfg:null,bits:null,stat:null};
  const S={state:'pending',err:''};
  S.stats=function(){
   const s=i=>RT.stat?RT.stat.add(i*4).readU32():0;
   const c=RT.cfg;
   return {allocs:s(0),frees:s(1),resizes:s(2),stale:s(3),rebuilds:s(4),
           used:c?c.add(CO.used).readU32():0,failures:c?c.add(CO.failures).readU32():0,
           externalCount:c?c.add(CO.external_count).readU32():0,
           externalBytes:c?c.add(CO.external_bytes).readU32():0};
  };
  globalThis.labPoolFast=S;

  function skipped(why){S.state='skipped';S.err=why;log(L,{state:'skipped',why:why});}
  /* CModule 只被 RT 引用；放弃时放掉，别留一个没人调的代码模块。已经改过的函数头另算 ——
     只有确认回滚干净了才允许调它（函数头的 br 目标就是 CModule）。 */
  function drop(){RT.cm=null;RT.cell=null;RT.tcfg=null;RT.bits=null;RT.stat=null;RT.cfg=null;}

  /* 把一个函数头改成绝对跳转（ldr x16, 字面量; br x16），返回改之前的 32 字节用于回滚。
     为什么不用第二次 replaceFast：真机实测（2026-12-14，对一个已经 replaceFast 过的 libc getpid
     再 replaceFast）会抛 "already replaced this function"。所以二次替换这条路走不通，
     改成直接改基线 CModule 里那三个函数的函数头 —— 引擎入口此刻正指向它们，
     x2（调用者返回地址）也仍由基线的 entry stub 设好，语义不变。 */
  function patchEntry(entry,dest){
   const saved=entry.readByteArray(32);
   Memory.patchCode(entry,32,code=>{
    const w=new Arm64Writer(code,{pc:entry});
    w.putLdrRegAddress('x16',dest);
    w.putBrReg('x16');
    if(w.flush()===false)throw Error('patchEntry flush failed');
   });
   return saved;
  }

  function install(){
   const pool=globalThis.labCompactPoolState;
   if(!pool||!pool.cfg||!pool.mutex||!pool.failure){skipped('no-compact-pool');return;}
   const mod=Process.findModuleByName('libgame.so');
   if(!mod){skipped('no-libgame');return;}
   const libc=Process.findModuleByName('libc.so');
   if(!libc){skipped('no-libc');return;}
   if(typeof CModule!=='function'||typeof Arm64Writer!=='function'||typeof Memory.patchCode!=='function'){skipped('no-native-api');return;}
   const base=mod.base;
   /* 入口的前 4 字节现在已经是基线 replaceFast 写进去的跳转，不再是原始 prologue
      （ENTRY 里的 word 只用来记录“基线确实动过这一处”）。偏移是否可信由 labCompactPoolState
      本身证明：基线在 1975 行核对过 prologue 才会建出这个状态。这里只把两边的字记下来供分诊。 */
   const prologue=ENTRY.map(([off,word])=>off.toString(16)+':0x'+base.add(off).readU32().toString(16)+'/0x'+word.toString(16));
   /* 配置只读这一次：读失败或缺键都按默认开（'0' 才关）。 */
   let raw='1',cfgErr='';
   try{
    const cf=JSON.parse(File.readAllText(MEDIA+'labGpu.json'))||{};
    raw=(cf.pool===undefined||cf.pool===null)?'1':String(cf.pool);
   }catch(e){cfgErr=String((e&&e.message)||e).slice(0,80);}
   if(raw==='0'){S.state='off';S.err='off';log(L,{state:'off'});return;}

   /* RT.cell 是 C 里 `extern Config *pool_cfg` 的那个指针单元（8 字节，C 读的是 *pool_cfg）：
      不能把 Config 字段写进它 —— 那会写穿 8 字节的分配、把指针本身也冲掉。
      自检用的 Config 单独开 128 字节并清零（external_* / string_caller 等也必须确定），
      测试数组填进去，再把 cell 指向它；自检完 cell 指回引擎的 Config。 */
   RT.cell=Memory.alloc(8);
   RT.tcfg=Memory.alloc(128);
   RT.tcfg.writeByteArray(new Uint8Array(128));
   RT.cell.writePointer(RT.tcfg);
   RT.bits=Memory.alloc(N/8);
   RT.stat=Memory.alloc(64);
   RT.bits.writeByteArray(new Uint8Array(N/8));   /* 全 0 = 还没建图 */
   RT.stat.writeByteArray(new Uint8Array(64));
   const sym=n=>libc.getExportByName(n);
   RT.cm=new CModule(POOL_C,{pool_cfg:RT.cell,pool_bits:RT.bits,pool_stat:RT.stat,
    lock:sym('pthread_mutex_lock'),unlock:sym('pthread_mutex_unlock'),memset:sym('memset'),
    memcpy:sym('memcpy'),malloc:sym('malloc'),free:sym('free'),failure:pool.failure});

   /* 自检：一块独立 mmap（约 23.5 MB 匿名零页）里跑上游 pool_selftest，跑完立刻 munmap。
      绝不能拿引擎正在用的数组试 —— 自检的第一件事就是整体 reset()。 */
   const mapSize=0xd00000+0x80000+N*4+N*8+N*8+8+64;   /* base + meta + lengths + origins + texts + counter + mutex */
   const page=Process.pageSize, size=Math.ceil(mapSize/page)*page;
   const mmap=new NativeFunction(sym('mmap'),'pointer',['pointer','ulong','int','int','int','long']);
   const munmap=new NativeFunction(sym('munmap'),'int',['pointer','ulong']);
   const arena=mmap(ptr(0),size,3,0x22,-1,0);   /* PROT_READ|PROT_WRITE, MAP_PRIVATE|MAP_ANONYMOUS */
   if(arena.equals(ptr('0xffffffffffffffff')))throw Error('selftest mmap failed');
   let at=0;
   const take=n=>{const p=arena.add(at);at+=n;return p;};
   const tBase=take(0xd00000),tMeta=take(0x80000),tLengths=take(N*4),tOrigins=take(N*8),
         tTexts=take(N*8),tCounter=take(8),tMutex=take(64);   /* counter 只要 4 字节，按 8 切好给 mutex 对齐 */
   RT.tcfg.add(CO.base).writePointer(tBase);
   RT.tcfg.add(CO.meta).writePointer(tMeta);
   RT.tcfg.add(CO.lengths).writePointer(tLengths);
   RT.tcfg.add(CO.counter).writePointer(tCounter);
   RT.tcfg.add(CO.mutex).writePointer(tMutex);
   RT.tcfg.add(CO.origins).writePointer(tOrigins);
   RT.tcfg.add(CO.texts).writePointer(tTexts);
   const self=new NativeFunction(RT.cm.pool_selftest,'uint',[])();
   munmap(arena,size);   /* 23.5 MB 立刻还回去（自检失败也一样） */
   RT.cell.writePointer(pool.cfg);   /* 先指回真引擎的 Config：CModule 不能指着已经 munmap 的数组 */
   if(self!==0){S.state='selftest:'+self;S.err='pool_selftest '+self;log(L,{state:S.state});drop();return;}
   /* 自检那次 pool_alloc 不算生产计数；未建图标志清 0，交给第一次真实调用的锁内重建。 */
   RT.stat.writeByteArray(new Uint8Array(64));
   new NativeFunction(RT.cm.pool_reset_ready,'void',[])();

   /* 三个入口改成跳到本 CModule：基线 CModule 的函数头（引擎入口现在指向它们）。 */
   const cm=pool.cm;
   if(!cm||!cm.pool_alloc||!cm.pool_free||!cm.pool_resize){skipped('no-pool-functions');return;}
   const plan=[[cm.pool_alloc,RT.cm.pool_alloc,'alloc'],[cm.pool_free,RT.cm.pool_free,'free'],
               [cm.pool_resize,RT.cm.pool_resize,'resize']];
   const saved=[];
   let failed=null;
   /* 改函数头要持池锁：否则正在进/出分配器的线程可能恰好执行到被覆盖的那几条指令。
      持锁期间基线/本块的 pool_* 都进不来（它们第一件事就是 lock(cfg.mutex)）。 */
   const pthreadLock=new NativeFunction(sym('pthread_mutex_lock'),'int',['pointer']);
   const pthreadUnlock=new NativeFunction(sym('pthread_mutex_unlock'),'int',['pointer']);
   pthreadLock(pool.mutex);
   try{
    for(const [at,rep,name] of plan){
     try{saved.push([at,patchEntry(at,rep)]);}
     catch(e){failed={name:name,e:e};break;}
    }
   }finally{pthreadUnlock(pool.mutex);}
   if(failed){
    /* 回滚：把改过的函数头逐字节写回去（从最后一个往前），然后放弃，不留半装状态。 */
    let undo='';
    for(let i=saved.length-1;i>=0;i--){
     try{const [at,buf]=saved[i];Memory.patchCode(at,32,c=>c.writeByteArray(buf));}
     catch(e){undo+=String((e&&e.message)||e).slice(0,80);}
    }
    S.state='unavailable';
    S.err=String((failed.e&&failed.e.message)||failed.e).slice(0,160);
    log(L,{state:'unavailable',at:failed.name,err:S.err,undo:undo||null});
    if(!undo)drop();   /* 回滚干净了才能放掉 CModule：函数头现在指向它 */
    return;
   }
   hooked=1;
   RT.cfg=pool.cfg;
   S.state='installed';
   log(L,{state:'installed',selftest:0,units:pool.cfg.add(CO.used).readU32(),words:W,
          external:pool.cfg.add(CO.external_enable).readU32(),
          allocations:pool.cfg.add(CO.allocations).readU32(),cfg:raw,cfgErr:cfgErr||null,
          prologue:prologue.join(' ')});
  }

  /* 只在 JS 定时器线程装一次：改代码页（Memory.patchCode）/ CModule 都不在泵的引擎线程里做
     （fps_cap.js 同一个理由：改代码页会暂停其它线程）。 */
  let hooked=0;
  setTimeout(function(){
   try{install();}
   catch(e){
    S.state='failed';S.err=String((e&&e.message)||e).slice(0,160);log(L,{state:'failed',err:S.err});
    if(!hooked)drop();
   }
  },0);
 })();
}
