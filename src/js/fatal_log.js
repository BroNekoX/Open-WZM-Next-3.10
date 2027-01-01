/* static: reverse/engine/tools/adat.py 0x25f656c 0x240. The 1024-byte string
 * at sp+0xe0 is argument x3 of the formatting call, not its output x0. The
 * containing function faults at 0x25f67a0, so there is no function return.
 * Keep this path memory-only: crash capture owns serialization and flushing. */
if(!globalThis.labFatalHook){
 (function(){
  'use strict';
  var TRIES=40;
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
     try{
      var text=a[3].readCString(0x400);
      if(!text)return;
      var clean=text.split('\0',1)[0].replace(/[\x01-\x1f\s]+/g,' ').trim().slice(0,300);
      if(!clean)return;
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