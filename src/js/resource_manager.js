/* resource_manager.js —— 启动页「资源」页的 mod 侧状态桥（顶层块）。
 *
 * 页面侧协议（src/web/index.html）：jsBridge.query('wzm','state',cb) 拿 JSON 字符串；
 * jsBridge.post('wzm', JSON) 下命令。其余命名空间（tos/sysReady/closeWebView…）原样放行。
 * 原生钩子来自 otherwzm 202612150935 的 [bridgec]：只替换 libgame 的 JsBridge.query/post
 * 两个方法，查询/投递都在 CModule 里排队，WebView 线程不运行 JS（老外的冻结记录见
 * work/tmp/otherwzm_js.js:3678-3686）。偏移 static（同一份 libgame.so）。
 *
 * 内容包状态和「高清资源串流」真源在 Lua（boot_page.lua 的 wzm-resource tick），经
 * _G.ProjectWZMResJson 交给这里的泵读取；地图安装状态来自 labOmInstall；
 * ALl GAME CONTENT 在 resource_alldl.js。这里不伪造状态。 */
if(!globalThis.labRes){
 try{
  globalThis.labRes=(function(){
  'use strict';
  var DIR='/sdcard/Android/data/com.activision.callofduty.wzm310x/files/';
  var libc=Process.getModuleByName('libc.so');
  var B=Process.getModuleByName('libgame.so').base;
  function luaQuote(s){
   return '"'+String(s).replace(/\\/g,'\\\\').replace(/"/g,'\\"').replace(/\r/g,'\\r').replace(/\n/g,'\\n').replace(/[\x00-\x1f\x7f]/g,function(c){var h=c.charCodeAt(0).toString(10);while(h.length<3)h='0'+h;return '\\'+h;})+'"';
  }
  function cleanName(v){
   var s=String(v==null?'':v),o='';
   for(var i=0;i<s.length&&o.length<16;i++){
    var c=s.charCodeAt(i),ch=s[i];
    if(c>=32&&c!==127&&ch!=='^'&&ch!=='"'&&ch!=='\\')o+=ch;
   }
   return o.replace(/^ +| +$/g,'');
  }

  var R={ready:false,menu:false,content:null,md:null,name:'',bridge:null,bridgeErr:'',pending:[],lastQ:0,lastQAt:0,
         active:false,activeSent:null,lastState:'',omap:null,omapDirty:true,listAt:0,errAt:{}};
  function noteError(tag,e){
   var now=Date.now();
   if(R.errAt[tag]&&now-R.errAt[tag]<10000)return;
   R.errAt[tag]=now;
   try{log('wzm-res',{error:tag+': '+String(e&&e.message||e).slice(0,160)});}catch(_){}
  }

  function z(n){var m=Memory.alloc(n);m.writeByteArray(new Uint8Array(n));return m;}
  function installBridge(){
   if(R.bridge)return;
   if(typeof CModule!=='function'||typeof Interceptor==='undefined'||typeof Interceptor.replaceFast!=='function')throw Error('CModule/replaceFast unavailable');
   var QUERY=B.add(0x25f4af4),POST=B.add(0x25f4470);
   var SLOTS=32,SLOT=8192;
   var cells={orig_query:z(8),orig_post:z(8),qbuf:z(SLOTS*SLOT),st:z(4*(16+SLOTS)),ptrs:z(32),lock:z(16),
    strlen:libc.getExportByName('strlen'),strcmp:libc.getExportByName('strcmp'),memcpy:libc.getExportByName('memcpy')};
   var cm=new CModule(`/*__C_INCLUDE__:res_bridge.c__*/`,cells);
   var set=new NativeFunction(cm.wzm_set,'void',['int','pointer']);
   var pop=new NativeFunction(cm.wzm_pop,'int',['pointer','int']);
   var stat=new NativeFunction(cm.wzm_stat,'int',['int']);
   /* JavaBridge 线程会直接调这两个方法；otherwzm 与之前稳定版本都用 replaceFast。
      换回 replace 会把 original 变成 Frida 的 trampoline，原指针只存进 native cell 不 root JS 对象，
      实测 14s 后 JavaBridge 线程在 CModule 页执行到非法指令（pc 0x7c357d38a0）。
      replaceFast 的原函数是常驻代码，空 orig 窗口由 C 的 wait_orig 挡住。 */
   cells.orig_query.writePointer(Interceptor.replaceFast(QUERY,cm.query));
   cells.orig_post.writePointer(Interceptor.replaceFast(POST,cm.post));
   R.bridge={cm:cm,cells:cells,set:set,pop:pop,stat:stat,buf:Memory.alloc(SLOT)};
   log('wzm-res',{msg:'bridge on'});
  }
  try{installBridge();}catch(e){R.bridgeErr=String(e&&e.message||e).slice(0,180);log('wzm-res',{error:'bridge: '+R.bridgeErr});}
  function setBridgeState(s){if(R.bridge){R.bridge.set(2,Memory.allocUtf8String(s));}}
  if(R.bridge){try{var init='{"ready":false,"menu":false,"content":null,"name":"","set":null,"alldl":null,"omap":null}';setBridgeState(init);R.lastState=init;}catch(e){noteError('init',e);}}
  function bstat(k){try{return R.bridge?Number(R.bridge.stat(k))|0:0;}catch(e){return 0;}}

  function queueLua(cmd){
   if(!cmd)return;
   if(R.pending.length&&R.pending[R.pending.length-1]===cmd)return;
   if(R.pending.length>=16){R.pending.shift();}
   R.pending.push(cmd);
  }
  function flushLua(evalFn){
   if(!evalFn)return;
   /* UI Lua VM 重建后 _G.ProjectWZMResActive 会丢。基线每次重建都更新 labVmAt，所以以
      (值, VM 代次) 作凭据：同一 VM 稳态不再每拍 loadstring 编译同一个 rawset。 */
   const vm=Number(globalThis.labVmAt||0);
   const ad=globalThis.labResAD;
   const want=R.active||!!(!R.inMatch&&ad&&ad.wantsContent&&ad.wantsContent());
   if(want?(R.activeSent!==true||R.activeVm!==vm):R.activeSent!==false){
    if(evalFn('rawset(_G,"ProjectWZMResActive",'+(want?'true':'false')+')')){
     R.activeSent=want;
     if(want)R.activeVm=vm;
    }
   }
   /* ProjectWZMResCmd 是单槽：一拍只有 resTick 读一次。一次发多条会被下一条覆盖，
      所以一拍只送队首，其余留下拍。 */
   if(R.pending.length){
    if(evalFn('rawset(_G,"ProjectWZMResCmd",'+luaQuote(R.pending[0])+')'))R.pending.shift();
   }
  }

  function omapCmd(v,ref){
   var om=globalThis.labOmInstall;if(!om)return;
   if(v==='list'){
    var now=Date.now();
    if(now-(R.listAt||0)>2000){R.listAt=now;try{if(om.refresh)om.refresh();}catch(e){noteError('omap-list',e);}}
    R.omapDirty=true;
   }else if(v==='install'){try{if(om.start)om.start(ref);}catch(e){noteError('omap-install',e);}R.omapDirty=true;}
   /* remove 会在 /sdcard 上逐个 c_unlink（FUSE，可能几百 ms）；不能在引擎线程的泵里同步跑。 */
   else if(v==='remove'){R.omapDirty=true;setTimeout(function(){try{if(om.remove)om.remove(ref);}catch(e){noteError('omap-remove',e);}},0);}
  }
  function updateOmap(){
   var om=globalThis.labOmInstall;if(!om){R.omapDirty=false;return;}
   try{R.omap=om.state();}catch(e){noteError('omap-state',e);}
   R.omapDirty=false;
  }
  function handlePost(o){
   if(!o||typeof o!=='object')return;
   if(o.a==='content'&&(o.v==='download'||o.v==='pause'))queueLua('content:'+o.v);
   else if(o.a==='set'&&o.k==='map_detail_dl')queueLua('set:map_detail_dl:'+(Number(o.v)===0?'0':'1'));
   else if(o.a==='name'){var nm=cleanName(o.v);if(nm)queueLua('name:'+nm);}
   else if(o.a==='alldl'){if(globalThis.labResAD&&globalThis.labResAD.cmd)globalThis.labResAD.cmd(String(o.v==null?'':o.v));}
   else if(o.a==='omap')omapCmd(String(o.v==null?'':o.v),String(o.ref==null?'':o.ref));
   else if(o.a==='gdrv'){var gd=globalThis.__wzmGD;if(gd&&gd.cmd)gd.cmd(String(o.v==null?'':o.v),String(o.id==null?'':o.id));}
   /* opened：页面已打开。状态只在选项窗口轮询时取，避免启动期空转访问 CDNI。 */
  }
  function drainPosts(){
   if(!R.bridge)return;
   var buf=R.bridge.buf;
   for(var i=0;i<16;i++){
    var len=R.bridge.pop(buf,8192);
    if(len<0)break;
    var s=buf.readUtf8String(len),o=null;
    try{o=JSON.parse(s);}catch(e){noteError('post-json',e);continue;}
    try{handlePost(o);}catch(e){noteError('post',e);}
   }
  }

  function stateSnapshot(){
   var ad=null;
   try{if(globalThis.labResAD&&globalThis.labResAD.state)ad=globalThis.labResAD.state();}catch(e){ad=null;}
   var set=null;
   if(R.md!==null&&R.md!==undefined)set={map_detail_dl:(Number(R.md)===0?'0':'1')};
   var gd=globalThis.__wzmGD&&globalThis.__wzmGD.state?globalThis.__wzmGD.state():null;
   return {ready:!!R.ready,menu:!!R.menu,content:R.content||null,name:R.name||'',set:set,alldl:ad,omap:R.omap||null,gdrv:gd};
  }
  function bridgeJson(){try{return JSON.stringify(stateSnapshot());}catch(e){noteError('state-json',e);return R.lastState||'null';}}

  /* The native lock covers both page ownership and queued commands. A fresh query wakes
     the bridge. VM changes must still publish readiness and arm the content server. */
  function idle(){
   var ad=globalThis.labResAD;
   return R.activeSent===false && R.ready && !!globalThis.labBooted &&
     (R.inMatch || !(ad && ad.needsPump && ad.needsPump())) &&
     R.inMatch===(globalThis.labInMatch===1) && (R.menu||R.inMatch) && R.vm===globalThis.labVmAt &&
     !R.pending.length && !R.omapDirty && !R.omapScheduled && bstat(6)===1;
  }
  function pump(luaJson,evalFn){
   R.vm=globalThis.labVmAt;R.inMatch=globalThis.labInMatch===1;
   var q=bstat(0),closed=bstat(3),now=Date.now();
   if(q!==R.lastQ){R.lastQ=q;R.lastQAt=now;}
   R.active=!!(R.bridge&&q>0&&closed===0&&(now-R.lastQAt<10000));
   if(luaJson && luaJson!==R.luaJson){
    try{
     var j=JSON.parse(luaJson);
     R.luaJson=luaJson;
     R.content=(j&&j.content)||null;
     R.menu=!!(j&&j.menu);
     R.md=(j&&j.set&&j.set.map_detail_dl!==undefined&&j.set.map_detail_dl!==null)?Number(j.set.map_detail_dl):null;
     R.name=cleanName(j&&j.name!==undefined?j.name:globalThis.labPlayerName);
    }catch(e){noteError('lua-json',e);}
   }else if(!luaJson){
    R.luaJson=null;R.content=null;R.menu=false;R.md=null;
   }
   R.ready=!!globalThis.labBooted;
   try{drainPosts();}catch(e){noteError('posts',e);}
   if(globalThis.labResAD){try{if(globalThis.labResAD.tick)globalThis.labResAD.tick();}catch(e){noteError('alldl-tick',e);}}
   /* omap.state() 会做 statvfs + 每个文件一次 access；不能放在引擎线程的泵里。
      挪到 Frida 定时器线程，并最多 2 秒刷新一次。 */
   if((R.active||R.omapDirty)&&!R.omapScheduled&&now-(R.omapAt||0)>=2000){
    R.omapScheduled=true;
    setTimeout(function(){
     R.omapScheduled=false;R.omapAt=Date.now();
     try{updateOmap();}catch(e){noteError('omap-state',e);}
    },0);
   }
   flushLua(evalFn);
   var s=bridgeJson();
   if(s!==R.lastState){R.lastState=s;try{setBridgeState(s);}catch(e){noteError('set',e);}}
  }

  return {
   pump:pump,idle:idle,
   sendLua:queueLua,
   view:function(){return {ready:!!R.ready,menu:!!R.menu,content:R.content||null,dir:DIR,pageOpen:!!R.active};},
   state:function(){return stateSnapshot();},
   paths:{dir:DIR,bridgeErr:R.bridgeErr}
  };
  })();
 }catch(e){
  /* 载入失败只让资源页显示「未连接」：不动 harness 其余部分。 */
  globalThis.labResErr=String(e&&e.message||e).slice(0,180);
  try{log('wzm-res',{error:'init: '+globalThis.labResErr});}catch(_){}
 }
}
