/* Dev and embedded Lua must use identical slice boundaries. The developer
 * workflow publishes both files before process start, never in the frame hook. */
const labUiBoot = (function(){
  const devBody=labDevSource('adb_dev_body.lua'), devPage=labDevSource('adb_dev_page.lua');
  const body=devBody||defaultLua;
  globalThis.labDevMode=!!(devBody||devPage);
  if(globalThis.labDevMode)log('dev-override',{body:!!devBody,page:!!devPage,bytes:(devBody||'').length});
  const name=Memory.allocUtf8String('__labUiTarget');
  const probes=[];
  let recipe=null;
  function matchEvent(result){
    const prefix='local-play:rules-applied:';
    if(result.startsWith(prefix)){
      recipe=Memory.allocUtf8String(result.slice(prefix.length));
    }else if(result==='local-play:ready-again'||result==='local-play:reset-idle'||
             result.startsWith('local-play:started:false')||
             (result.startsWith('boot-ok:')&&result!=='boot-ok:in-match'))recipe=null;
  }
  /* Named chunks keep debug.info from retaining large source strings as filenames. */
  const labels=['probe','prepare','match','lobby'].map(s=>Memory.allocUtf8String('@wzm_'+s+'.lua'));
  let installed=false, prepared=false, page=null, early=null;
  function boundary(marker){
    const n=body.indexOf('-- LAB_UI_'+marker);
    if(n<0)throw Error('Missing UI boundary '+marker);
    return n;
  }
  function classifier(){
    const hint=globalThis.labInMatch===1?1:0;
    const slot=hint+(recipe?2:0);
    if(!probes[slot]){
      let code=body.slice(boundary('TARGET_BEGIN'),boundary('TARGET_END'));
      if(recipe)code+=body.slice(boundary('LOADING_BEGIN'),boundary('LOADING_END'))+
        '\nrawset(_G,"__labLoadingTick",makeLoadingCover(...))\n';
      probes[slot]=Memory.allocUtf8String(code+
        '\nlocal function classify()\nlocal target=labUiTarget(true,'+(hint?'true':'false')+')\n'+(recipe?
        'local tick=rawget(_G,"__labLoadingTick") if tick and tick(target=="lobby") then rawset(_G,"__labLoadingTick",nil) end\n':'')+
        'return target end\n'+
        'rawset(_G,"__labUiTarget",classify)\nreturn classify()');
    }
    return probes[slot];
  }
  function run(L,top,src,label,arg){
    getField(L,-10002,loader);
    pushString(L,src);
    pushString(L,label);
    /* loadstring returns (nil, message) on a parse error even when pcall succeeded. */
    const rc=call(L,2,2,0);
    if(rc!==0)return rc;
    if(!toString(L,-1,ptr(0)).isNull())return 1;
    setTop(L,top+1);
    if(arg)pushString(L,arg);
    return call(L,arg?1:0,1,0);
  }
  function load(L,top){
    let rc;
    if(installed){
      rc=globalThis.labPumpSafe.invoke(L,name);
      if(rc===-1){
        setTop(L,top);
        prepared=false;
        globalThis.labVmAt=Date.now();
        globalThis.labWaitN=0;globalThis.labErrN=0;
        rc=run(L,top,classifier(),labels[0],recipe);
      }
    }else rc=run(L,top,classifier(),labels[0],recipe);
    installed=rc===0;
    if(rc!==0)return rc;
    const target=toString(L,-1,ptr(0)).readUtf8String();
    if(target==='waiting-mobile-boot'&&!prepared){
      /* Install popup filters and the heartbeat before MainMenuMobile. */
      if(!early)early=Memory.allocUtf8String(body.slice(0,boundary('PREPARE_END'))+'\nreturn "waiting-mobile-boot"');
      setTop(L,top);
      rc=run(L,top,early,labels[1]);
      prepared=rc===0;
      return rc;
    }
    if(target!=='match'&&target!=='lobby')return 0;
    setTop(L,top);
    globalThis.labPushN++;
    if(target==='match'){
      const text=(globalThis.labSettingsLua||'')+'\nrawset(_G,"__labInMatch",1)\n'+
        body.slice(0,boundary('MATCH_END'))+'\nreturn "waiting-ui-transition"';
      globalThis.labBootBytes=text.length;
      return run(L,top,Memory.allocUtf8String(text),labels[2]);
    }
    if(!page)page=Memory.allocUtf8String(devPage||LAB_PAGE_LUA);
    rc=run(L,top,labBuildBootSource(devBody),labels[3],page);
    if(rc===0)globalThis.labBootFn=true;
    return rc;
  }
  function reset(){installed=false;prepared=false;}
  function invalidate(entry){
    reset();
    log('ui-vm-changed',{entry:entry,previous:String(globalThis.labLastResult||'').slice(0,90),
      age:Date.now()-globalThis.labVmAt});
    globalThis.labBooted=false;globalThis.labBootFn=false;
    globalThis.labVmPtr=null;globalThis.labVmSeen='';
    globalThis.labLastResult='waiting-ui-vm:'+entry;
  }
  return {load:load,reset:reset,invalidate:invalidate,matchEvent:matchEvent};
})();
