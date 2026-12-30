    /* labres：启动页资源页的泵。源码 src/js/resource_pump.js（拼接点 JS_ANCHOR_SETTINGS）。
       读 Lua 的状态 JSON（boot_page 的 wzm-resource tick），把桥上的命令写回
       _G.ProjectWZMResCmd，再把合并后的状态交给原生 wzm 桥。泵在引擎线程上，
       WebView 线程只跑原生的 C 桥；这里绝不直接碰 JNI。 */
    if(globalThis.labRes&&!globalThis.labRes.idle()){
     try{
      var labResJson=null;
      if(globalThis.labBooted){
       if(!globalThis.labResName)globalThis.labResName=Memory.allocUtf8String('ProjectWZMResJson');
       var labResTop=getTop(L);
       try{
        getField(L,-10002,globalThis.labResName);
        var labResV=toString(L,-1,ptr(0));
        if(!labResV.isNull())labResJson=labResV.readUtf8String();
       }finally{try{setTop(L,labResTop);}catch(_){}}
      }
      globalThis.labRes.pump(labResJson,globalThis.labVmEval?function(src){return globalThis.labVmEval(L,src);}:null);
     }catch(e){
      if(!globalThis.labResPumpErr||Date.now()-globalThis.labResPumpErr>10000){
       globalThis.labResPumpErr=Date.now();
       try{log('wzm-res',{error:'pump: '+String(e&&e.message||e).slice(0,140)});}catch(_){}
      }
     }
    }
