/* frame_gen.js — 真帧生成（GPU 插入帧）的**探针骨架**，默认关闭，本版不产出任何插入帧。
 * 现状：只做 REPORT.md §4 里的 V1~V5（钩子可见性 / 交换链实参 / present 归属 / present·acquire 计数）。
 * 生成路径（改 usage 多要一张 image、预录命令缓冲、compute 插值、连 present 两张）**未实现**，
 * 阻塞与移植清单见 work/subagents/round7/r7-framegen/REPORT-FG-PORT.md。
 * stats() 永远报 impl:'probe'、makes:0 —— 不许把「装上了」说成「在插帧」。
 * 硬约束：默认关（gfx.frame_gen 缺省 0）；只在定时器线程装 hook；CModule/cell 必须保活；
 *          自定义图形驱动（__wzmGD.mod）下不装；失败只 log 一次，不改任何呈现行为。
 * 接线（主线做，不在本文件里）：clean_base.C_INCLUDES 登记 frame_gen.c（mode 'tpl'）+ splice_js 锚点
 *          + check_assembled 的 allowed 集合加 'labfg'。 */
if(!globalThis.labFrameGenArmed){
 globalThis.labFrameGenArmed=1;
 globalThis.labFrameGen=(function(){
  var L='wzm-framegen';
  /* 设置同步周期（只读一个全局布尔，不进引擎热路径）。 */
  var SYNC_MS=500;
  /* 我们接管的四个名字：与 C 侧 FR[] 的下标一一对应。 */
  var NAMES=['vkCreateSwapchainKHR','vkDestroySwapchainKHR','vkAcquireNextImageKHR','vkQueuePresentKHR'];
  var CFF=['fg_csw','fg_dsw','fg_acq','fg_present'];
  /* FG[] 下标（与 src/native/cmodule/frame_gen.c 的头注释逐项一致）。 */
  var FGX={state:0,swapchain:1,on:3,presents:4,acquires:5,makes:6,ours:7,format:8,
           present:9,acquire:10,created:16,usage:17,minImages:18,replaced:19,
           passPresent:20,passAcquire:21,gdpa:22,gipa:23,w:26,h:27,index:28};
  var ST={impl:'probe',state:'off',err:'',made:0,armed:0};
  var FG=null,FR=null,cm=null,W={};
  function logx(o){try{log(L,o);}catch(_){}}
  function u(i){return FG?FG.add(8*i).readU64().toNumber():0;}
  function s64(i){var v=FG.add(8*i).readU64();return v.greaterThan(0x7fffffffffffffffn)?v.sub(0x10000000000000000n).toNumber():v.toNumber();}
  /* 只读摘要：把「装上了」和「在插帧」分开报。 */
  function stats(){
   return {impl:ST.impl,state:ST.state,on:u(FGX.on),made:ST.made,makes:u(FGX.makes),
    presents:u(FGX.presents),acquires:u(FGX.acquires),passPresent:u(FGX.passPresent),
    passAcquire:u(FGX.passAcquire),ourSwapchain:u(FGX.ours),
    format:u(FGX.format),usage:u(FGX.usage),minImages:u(FGX.minImages),w:u(FGX.w),h:u(FGX.h),
    created:u(FGX.created),replaced:u(FGX.replaced),lastIndex:u(FGX.index),
    lastPresent:s64(FGX.present),lastAcquire:s64(FGX.acquire),
    gdpa:u(FGX.gdpa),gipa:u(FGX.gipa),err:ST.err};
  }
  ST.stats=stats;
  ST.wanted=function(){return globalThis.labFrameGenOn===true;};
  function skipped(why){ST.state='skipped';ST.err=why;logx({state:'skipped',why:why});}
  function install(){
   try{
    if(!ST.wanted()){ST.state='off';return;}
    if(typeof CModule!=='function'){skipped('no-cmodule');return;}
    if(typeof Interceptor==='undefined'||typeof Interceptor.attach!=='function'){skipped('no-frida');return;}
    /* 自定义图形驱动的 loader 副本与系统 libvulkan 不是同一个模块（与 gpu_batch 同一条边界）。 */
    if(globalThis.__wzmGD&&globalThis.__wzmGD.mod){skipped('custom-driver');return;}
    var vk=Process.findModuleByName('libvulkan.so');
    if(!vk){skipped('no-libvulkan');return;}
    FG=Memory.alloc(64*8);FG.writeByteArray(new Uint8Array(64*8));
    FR=Memory.alloc(4*8);FR.writeByteArray(new Uint8Array(4*8));
    cm=new CModule(`/*__C_INCLUDE__:frame_gen.c__*/`,{FG:FG,FR:FR});
    for(var i=0;i<CFF.length;i++){
     if(!cm[CFF[i]]){skipped('cmodule-missing:'+CFF[i]);return;}
    }
    W={};NAMES.forEach(function(n,i){W[n]=cm[CFF[i]];});
    /* GC 保活：代码页被回收后引擎下一次调用就是 SEGV（gpu_batch 2026-12-14 的同一教训）。 */
    ST.keep={cm:cm,FG:FG,FR:FR,W:W};
    var exs=['vkGetDeviceProcAddr','vkGetInstanceProcAddr'];
    for(let x=0;x<exs.length;x++){
     var ep=vk.findExportByName(exs[x]);
     if(!ep)continue;
     Interceptor.attach(ep,{
      onEnter:function(a){this.n=a[1].isNull()?'':a[1].readUtf8String();},
      onLeave:function(r){
       if(!this.n)return;
       var k=NAMES.indexOf(this.n);
       if(k<0)return;
       try{
        FG.add(8*(exs[x]==='vkGetDeviceProcAddr'?FGX.gdpa:FGX.gipa)).writeU64(
         u(exs[x]==='vkGetDeviceProcAddr'?FGX.gdpa:FGX.gipa)+1);
        if(r.isNull()||r.equals(W[this.n]))return;   /* 空指针或已经被我们换过：不重复包 */
        FR.add(8*k).writePointer(r);                 /* 原函数（可能是 gpu_batch 的包装） */
        r.replace(W[this.n]);
       }catch(e){ST.err=String(e&&e.message||e).slice(0,120);}
      }
     });
    }
    FG.add(8*FGX.state).writeU64(1);
    ST.state='armed';
    logx({state:'armed',impl:ST.impl,note:'probe only: no frame is generated'});
    ST.sync=function(){FG.add(8*FGX.on).writeU64(ST.wanted()?1:0);};
    ST.sync();
   }catch(e){
    ST.state='error';ST.err=String(e&&e.message||e).slice(0,160);
    logx({state:'error',err:ST.err});
   }
  }
  /* 设置来源（fps_cap 的 labFrameGenOn）由 labfps 块在 SETTINGS 锚点求值时写入；本块挂在 BOOT 锚点，
     可能先求值。等一下是必须的：直接读一次 false/undefined 就永久关掉，正是「开了没反应」。
     有界等待：10 s（20 × 500 ms）拿不到设置来源就报 off 并停手，不重试（与其它块的失败语义一致）。
     注意：钩子只装一次，**赛中打开不生效**，要下次启动 —— UI 文案必须这么说。 */
  var WAIT=20;
  function settingKnown(){return typeof globalThis.labFrameGenOn==='boolean';}
  function tryInstall(){
   if(ST.armed)return;
   if(settingKnown()){ST.armed=1;install();return;}
   if(--WAIT>0){setTimeout(tryInstall,SYNC_MS);return;}
   ST.state='off';
   logx({state:'off',why:'no-frame_gen-setting',waitedMs:20*SYNC_MS});
  }
  ST.install=install;
  setTimeout(tryInstall,0);
  return ST;
 })();
}
