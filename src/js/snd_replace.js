/* labsndrep: MW2023 hit / kill confirmation audio.
 *  - PCM is embedded below (s16 48k mono, normalized) and played on a private AAudio
 *    stream; no /sdcard audio files or config are needed at runtime.
 *  - 0x250b2f0 is the only alias->voice site; the native snd_alias_voice also
 *    filters guest hit layers. 0x40a4a90/0x1caa2b8/0x1cab868 use native Gum
 *    listeners, so no JS callback runs on combat feedback paths.
 *  Evidence: reverse/findings/research/snd-deep.md 6.a/6.b, audio-ui.md 1.5.
 *  2026-12-15 real-device test: 238142/3176/78dc/d15c are local hit layers, fb143 is
 *  the kill confirmation. 3a2f93fd shares weapon_iw9_ar_acharlie300_plr_sup's
 *  source chain and must NOT be muted (it is that gun's fire layer). */
(function(){
 try{
  if(globalThis.labSndRep)return;
  let wantOn=true,nativeOn=null;
  const api={enabled:true,setEnabled:function(v){
   wantOn=!!v; api.enabled=wantOn;
   if(nativeOn)nativeOn(wantOn?1:0);
  }};
  globalThis.labSndRep=api;
  const HIT_B64='/*__B64_INCLUDE__:kf_mw2023_hit.s16__*/';
  const KILL_B64='/*__B64_INCLUDE__:kf_mw2023_kill.s16__*/';
  const MUTES=['2381426184993ea7','3176a4d4211be580','78dc2f3b10c21f66','d15c6989b1613300','fb14386cef72dfa0'];
  /* 这 4 个是本地命中层（runtime 2026-12-15）；房主/单机的 0x40a4a90 因 attacker
     clientNum 被比较后才命中，但 LAN 客机的 0x40a4a90 看不到本机出手（2026-12-18
     runtime: lc=1 时 local-attacker 事件 0 条，而本机命中别名仍被请求），所以客机
     命中要在这个已被替换的 alias 入口自己触发。 */
  const HIT_ALIASES=['2381426184993ea7','3176a4d4211be580','78dc2f3b10c21f66','d15c6989b1613300'];
  function report(o){
   const st=globalThis.labSndRepState;
   if(st&&typeof st==='object'){for(const k in o)st[k]=o[k];}
   else globalThis.labSndRepState=o;
   const ev=o.ok===true?'sndrep-ready':'sndrep-fail';
   try{if(typeof log==='function')log(ev,o);}catch(e){}
  }
  const T=[];
  const AL='ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
  for(let i=0;i<256;i++)T[i]=-1;
  for(let i=0;i<AL.length;i++)T[AL.charCodeAt(i)]=i;
  function b64ToBytes(s){
   const n=s.length;
   const pad=s.charCodeAt(n-1)===61?(s.charCodeAt(n-2)===61?2:1):0;
   const out=new Uint8Array((n>>2)*3-pad);
   let p=0;
   for(let i=0;i<n;i+=4){
    const a=T[s.charCodeAt(i)],b=T[s.charCodeAt(i+1)],c=T[s.charCodeAt(i+2)],d=T[s.charCodeAt(i+3)];
    out[p++]=(a<<2)|(b>>4);
    if(c>=0)out[p++]=((b&15)<<4)|(c>>2);
    if(d>=0)out[p++]=((c&3)<<6)|d;
   }
   return out;
  }
  function loadPcm(b64){
   const bytes=b64ToBytes(b64);
   const frames=bytes.length>>1;
   if(frames<1)throw Error('empty pcm');
   const p=Memory.alloc(bytes.length);
   p.writeByteArray(bytes.buffer);
   return {p:p,n:frames};
  }
  const hit=loadPcm(HIT_B64),kill=loadPcm(KILL_B64);
  const state={ok:false,hit:hit,kill:kill,localCN:-1,localCNVm:0,aliasHits:0,restarts:0,stop:0};
  globalThis.labSndRepState=state;
  let la=null;
  try{la=Process.getModuleByName('libaaudio.so');}catch(e){}
  if(!la)la=Module.load('libaaudio.so');
  let lc=null;
  try{lc=Process.getModuleByName('libc.so');}catch(e){}
  if(!lc)lc=Module.load('libc.so');
  const AN=['AAudio_createStreamBuilder','AAudioStreamBuilder_setSampleRate',
   'AAudioStreamBuilder_setChannelCount','AAudioStreamBuilder_setDirection',
   'AAudioStreamBuilder_setFormat','AAudioStreamBuilder_setSharingMode',
   'AAudioStreamBuilder_setPerformanceMode','AAudioStreamBuilder_openStream',
   'AAudioStreamBuilder_delete','AAudioStream_requestStart','AAudioStream_write'];
  const A={};
  for(let i=0;i<AN.length;i++)A[AN[i]]=la.getExportByName(AN[i]);
  const P={};
  const PN=['pthread_create','pthread_detach','pthread_mutex_init','pthread_mutex_lock','pthread_mutex_unlock'];
  for(let i=0;i<PN.length;i++)P[PN[i]]=lc.getExportByName(PN[i]);
  const CLK=lc.getExportByName('clock_gettime');
  A['AAudioStream_close']=la.getExportByName('AAudioStream_close');
  const cell=Memory.alloc(0x800);
  cell.writeByteArray(new Uint8Array(0x800).buffer);
  state.cell=cell;
  const SND_C=`/*__C_INCLUDE__:snd_out.c__*/`;
  const cm=new CModule(SND_C,{
   snd:cell,
   aa_create:A['AAudio_createStreamBuilder'],
   aa_setRate:A['AAudioStreamBuilder_setSampleRate'],
   aa_setChannels:A['AAudioStreamBuilder_setChannelCount'],
   aa_setDirection:A['AAudioStreamBuilder_setDirection'],
   aa_setFormat:A['AAudioStreamBuilder_setFormat'],
   aa_setSharing:A['AAudioStreamBuilder_setSharingMode'],
   aa_setPerf:A['AAudioStreamBuilder_setPerformanceMode'],
   aa_open:A['AAudioStreamBuilder_openStream'],
   aa_builder_delete:A['AAudioStreamBuilder_delete'],
   aa_start:A['AAudioStream_requestStart'],
   aa_write:A['AAudioStream_write'],
   aa_close:A['AAudioStream_close'],
   pth_create:P['pthread_create'],
   pth_detach:P['pthread_detach'],
   pth_mutex_init:P['pthread_mutex_init'],
   pth_mutex_lock:P['pthread_mutex_lock'],
   pth_mutex_unlock:P['pthread_mutex_unlock'],
   clk_gettime:CLK
  });
  state.cm=cm;
  const init=new NativeFunction(cm.snd_init,'int',[]);
  const setPcm=new NativeFunction(cm.snd_set_pcm,'void',['pointer','int','pointer','int']);
  const addMute=new NativeFunction(cm.snd_add_mute,'void',['uint32','uint32']);
  const addHit=new NativeFunction(cm.snd_add_hit_alias,'void',['uint32','uint32']);
  const setOrig=new NativeFunction(cm.snd_set_orig,'void',['pointer']);
  const setClientNum=new NativeFunction(cm.snd_set_client_num,'void',['int']);
  const aliasCount=new NativeFunction(cm.snd_alias_hit_count,'int',[]);
  const restartCount=new NativeFunction(cm.snd_restart_count,'int',[]);
  const start=new NativeFunction(cm.snd_start,'int',[]);
  nativeOn=new NativeFunction(cm.snd_set_on,'void',['int']);
  const rcInit=init();
  if(rcInit!==0)throw Error('mutex-init '+rcInit);
  setPcm(hit.p,hit.n,kill.p,kill.n);
  for(let i=0;i<MUTES.length;i++){
   const s=MUTES[i];
   addMute(parseInt(s.slice(8,16),16),parseInt(s.slice(0,8),16));
   if(i<HIT_ALIASES.length)addHit(parseInt(s.slice(8,16),16),parseInt(s.slice(0,8),16));
  }
  const rc=start();
  if(rc!==0)throw Error('aaudio-start '+rc);
  nativeOn(wantOn?1:0);
  if(typeof Interceptor==='undefined'||typeof Interceptor.replaceFast!=='function'||typeof Interceptor.attach!=='function')throw Error('no-interceptor');
  const base=Process.getModuleByName('libgame.so').base;
  const orig=Interceptor.replaceFast(base.add(0x250b2f0),cm.snd_alias_voice);
  if(!orig)throw Error('no-orig-alias-voice');
  setOrig(orig);
  /* localClientNum changes with the UI Lua state. Read cg only from the
     existing lan-probe 500ms tick and hand the cached value to native hooks;
     a labVmAt change forces an immediate reread so an old VM cannot pin CN. */
  let cnVal=-1,cnAt=0,cnVm=-1;
  function refreshCN(force){
   const now=Date.now(),vm=Number(globalThis.labVmAt||0);
   if(force||vm!==cnVm||now<cnAt||now-cnAt>=500){
    try{
     const c=base.add(0xe9b48d8).readPointer();
     cnVal=c.isNull()?-1:c.add(0x107a70).add(0x2c0).readS32();
    }catch(e){cnVal=-1;}
    cnVm=vm;cnAt=now;
    state.localCN=cnVal;state.localCNVm=vm;
    setClientNum(cnVal);
   }
   try{
    state.aliasHits=aliasCount();
    state.restarts=restartCount();
    state.stop=state.cell.add(0x74).readS32();
   }catch(_e){}
   return cnVal;
  }
  api.refreshCN=refreshCN;
  api.localClientNum=function(){return cnVal;};
  /* The baseline combat block probes the original word at 0x40a4a90. Install
     native listeners after that synchronous block so its own listener and
     damage controls attach first; listeners leave the entry body untouched. */
  setTimeout(function(){
   try{
    refreshCN(true);
    Interceptor.attach(base.add(0x40a4a90),{onEnter:cm.snd_damage_enter});
    Interceptor.attach(base.add(0x1caa2b8),{onEnter:cm.snd_kill2_enter});
    Interceptor.attach(base.add(0x1cab868),{onEnter:cm.snd_kill4_enter});
    state.triggers='native';
    report({ok:true,hitFrames:hit.n,killFrames:kill.n,triggers:'native'});
   }catch(e){
    state.triggers='error';
    report({ok:false,err:String((e&&e.message)||e).slice(0,180)});
   }
  },0);
 }catch(e){
  try{report({ok:false,err:String((e&&e.message)||e).slice(0,180)});}catch(_e){}
 }
})();
