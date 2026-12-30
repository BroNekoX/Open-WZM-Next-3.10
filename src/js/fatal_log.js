
/* labfatal：把引擎 fatal-error 的文本带进现有 crash-ctx（只读引擎缓冲 + 只写内存）。
 *
 * 为什么：libgame 的致命错误路径在 0x25f6794 先把 "e%s" 格式化进 obj+0x2f4（0x384 字节），
 * 再在 0x25f6798 / 0x25f67a0 写地址 0x13 制造 SIGSEGV 并 exit。我们一直只拿到那个自杀点，
 * 所以所有 0x25f67a0 闪退都没有错误文本（reverse/crashes/ANALYSIS-2026-12-12.md、
 * reverse/findings/crash-6.6.0-20261217.md、work/subagents/stability-671/REPORT.md 的共同缺口）。
 *
 * 证据 static（python reverse/engine/tools/adat.py 0x25f6780 0x28）：
 *   025f6784  add  x0, x0, #0x2f4     ; dst（到调用点时 x0 已经是 obj+0x2f4）
 *   025f6788  add  x2, x2, #0xd45     ; fmt "e%s"
 *   025f6790  mov  w1, #0x384        ; size = 900
 *   025f6794  bl   0x1187e9c         ; 格式化写
 *   025f6798  mov  w8, #0x13
 *   025f67a0  str  wzr, [x8]         ; 写 0x13 → SIGSEGV（故意）
 * 同址旧 tombstone 的 fault 正是 0x13（reverse/crashes/reports/20261207-185132.md），与此一致。
 *
 * 怎么落盘：不新增任何日志通道、不新增文件。文本只写三个内存槽，由基线自己的异常处理器
 * （globalThis.labCrashRec 的 last <- labLastResult、ring <- labRing）和 200 ms 的 labLogFlush
 * 写进 files/crash-last.json。所以导出里既不会多事件，也不会占“最近 300 条”窗口。
 *
 * 硬约束（不要改）：
 *  1) 只读引擎缓冲；不改寄存器、不改返回值、不改控制流。指令字不是 0x97ae45c2 就整块跳过，
 *     防的是引擎更新后挂错位置（与 labfix 同一套守卫思路）。
 *  2) 这个回调里只允许写内存：绝不做文件 I/O（docs/PITFALLS.md §22）。
 *  3) 槽位有界：labFatal 单槽 last-wins；labRing 维持 <=10 条；call site 一处日志都不打。
 *  4) 启动期只打一条 fatal-hook 用来确认 hook 有没有装上（每进程 1 条，不是洪泛）。
 */
if(!globalThis.labFatalHook){
 (function(){
  'use strict';
  var TRIES=40;   /* libgame 还没映射时最多等 40 x 250 ms（实测脚本起跑时早已映射，这里只防顺序变化）。 */
  globalThis.labFatalHook='init';
  function done(state,extra){
   globalThis.labFatalHook=state;
   try{
    var o={ok:state==='on'};
    if(extra)for(var k in extra)o[k]=extra[k];
    log('fatal-hook',o);
   }catch(_){}
  }
  function arm(tries){
   var M=null;
   try{M=Process.findModuleByName('libgame.so');}catch(_){M=null;}
   if(!M){
    if(tries>0){setTimeout(function(){arm(tries-1);},250);return;}
    done('no-module',null);
    return;
   }
   var site=null,w=0;
   try{site=M.base.add(0x25f6794);w=site.readU32();}catch(e){
    done('site-error',{e:String(e&&e.message||e).slice(0,80)});
    return;
   }
   if(w!==0x97ae45c2){done('skip',{w:'0x'+(w>>>0).toString(16)});return;}
   Interceptor.attach(site,{
    onEnter:function(a){
     /* 0x25f6784 已经把 x0 加成 obj+0x2f4，所以这里的 a[0] 就是缓冲区首址（不要再加 0x2f4）。 */
     try{this.dst=a[0];}catch(_){this.dst=null;}
    },
    onLeave:function(){
     try{
      if(!this.dst)return;
      var s=String(this.dst.readCString(0x384)||'');
      s=s.replace(/[\u0000-\u0008\u000b-\u001f]+/g,' ').replace(/\s+/g,' ').trim();
      if(s.length<3)return;
      var t=s.slice(0,300);
      /* 格式串是 "e%s"：首字母 e 是级别标记，只有后面紧跟大写/空格/括号时才去掉，避免吃掉正文。 */
      var clean=/^e[A-Z(\[ ]/.test(t)?t.slice(1):t;
      globalThis.labFatal=clean;
      globalThis.labFatalN=(globalThis.labFatalN||0)+1;
      globalThis.labLastResult='engine-fatal:'+clean.slice(0,120);
      var R=globalThis.labRing||(globalThis.labRing=[]);
      R.push('0ms engine-fatal '+clean.slice(0,90));
      if(R.length>10)R.splice(0,R.length-10);
     }catch(_){}
    }
   });
   done('on',{site:'0x25f6794'});
  }
  arm(TRIES);
 })();
}