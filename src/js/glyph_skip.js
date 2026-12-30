/* glyph_skip.js —— 局内跳过字体预缓存（PreCacheGlyphs）。源码 src/js/glyph_skip.js，
   由 tools/clean_base.py 的 splice_js 拼成 GENERATED:labglyph 块（锚点 JS_ANCHOR_BOOT，
   和 gpu_batch 一样在脚本求值时执行，早于 UI VM 加载）。

   证据（同一份 libgame.so，sha256 1f2ec35c…）：
     static  —— 0x1cd9e08 是 Lua C 函数 PreCacheGlyphs(lua_State*)：正确 ELF 文件偏移
                （vaddr - 0x1000）反汇编首字 0xfc1c0fe8；函数一进来 bl 0x47d9c6c（ABI 表里
                是 lua_gettop）并 cmp w0,#3，随后是 Lua 库调用；字符串表 0x53d633 是
                "PreCacheGlyphs"。
     runtime —— 上游 Windows 重编译版（ref/thirdparty/otherwzm/WZM-RC52/runtime/rt.c:1909-1923）
                在同一个地址确认：每个地图加载后约 3,500 个字形，每帧渲染一个（FreeType SDF，
                渲染线程），前 40 秒造成 40~60 ms 卡顿；RTX/PC 首分钟 >33ms 帧 94~108 -> 7~10。
                跳过时 C 函数直接返回 0 个 Lua 结果，真正显示到的字按需生成。

   做什么：对局中把 0x1cd9e08 换成 CModule 小函数 `return 0`（Lua CFunction 返回结果个数），
   回前厅时 Interceptor.revert 恢复原函数。只在 globalThis.labInMatch===1 时替换——前厅
   字体预缓存照旧，功能和画面不变（Android 端收益需真机 A/B；hypothesis 只写在这里，
   不进默认逻辑）。失败只 log 一次 state='error'，不重试。
   为什么用替换而不是手动改指令：替换/恢复由 Frida 暂停线程完成，避免 8 字节指令补丁的竞态。 */
if(!globalThis.labGlyphArmed){
 globalThis.labGlyphArmed=1;
 globalThis.labGlyph={state:'pending',err:'',fn:null,cm:null,rep:null,sync:null};
 (function(){
  const L='wzm-glyph';
  const FN=0x1cd9e08;
  const S=globalThis.labGlyph;
  function logx(o){try{log(L,o);}catch(_){}}
  setTimeout(function(){
   try{
    if(typeof Interceptor==='undefined'||typeof Interceptor.replace!=='function')throw Error('Interceptor unavailable');
    if(typeof CModule!=='function')throw Error('CModule unavailable');
    const mod=Process.findModuleByName('libgame.so');
    if(!mod)throw Error('no-libgame');
    const fn=mod.base.add(FN);
    /* Lua CFunction 的 w0 = 返回结果个数；直接返回 0，不碰参数栈。 */
    const cm=new CModule('int glyph_skip(void *L) { return 0; }');
    if(!cm.glyph_skip)throw Error('no-entry');
    var on=false;
    S.fn=fn;S.cm=cm;S.rep=cm.glyph_skip;
    S.sync=function(){
     const want=globalThis.labInMatch===1;
     if(want===on)return;
     if(want){Interceptor.replace(fn,S.rep);S.state='skipping';}
     else{Interceptor.revert(fn);S.state='armed';}
     on=want;logx({state:S.state});
    };
    S.state='armed';
    logx({state:'armed',addr:fn.toString()});
    /* Replacing a hook can suspend other threads. Run off WZM_Main and coalesce VM transitions. */
    S.schedule=function(){
     if(S.pending||S.state==='error'||on===(globalThis.labInMatch===1))return;
     S.pending=true;
     setTimeout(function(){
      S.pending=false;
      try{S.sync();}catch(e){
       S.err=String((e&&e.message)||e).slice(0,120);S.state='error';logx({state:'error',err:S.err});
      }
     },0);
    };
    S.sync();
   }catch(e){S.state='error';S.err=String((e&&e.message)||e).slice(0,160);logx({state:'error',err:S.err});}
  },0);
 })();
}
