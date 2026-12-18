/* labsndrep: MW2023 hit / kill confirmation audio.
 *  - PCM is embedded below (s16 48k mono, normalized) and played on a private AAudio
 *    stream; no /sdcard audio files or config are needed at runtime.
 *  - 0x250b2f0 is the only alias->voice site; replacing it with snd_alias_voice lets
 *    us drop only the HUD hit/kill layers while leaving the weapon fire layers alone.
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
  const state={ok:false,hit:hit,kill:kill};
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
  const PN=['pthread_create','pthread_detach'];
  for(let i=0;i<PN.length;i++)P[PN[i]]=lc.getExportByName(PN[i]);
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
   pth_create:P['pthread_create'],
   pth_detach:P['pthread_detach']
  });
  state.cm=cm;
  const setPcm=new NativeFunction(cm.snd_set_pcm,'void',['pointer','int','pointer','int']);
  const addMute=new NativeFunction(cm.snd_add_mute,'void',['uint32','uint32']);
  const setOrig=new NativeFunction(cm.snd_set_orig,'void',['pointer']);
  const start=new NativeFunction(cm.snd_start,'int',[]);
  const playHit=new NativeFunction(cm.snd_hit,'void',[]);
  const playKill=new NativeFunction(cm.snd_kill,'void',[]);
  nativeOn=new NativeFunction(cm.snd_set_on,'void',['int']);
  setPcm(hit.p,hit.n,kill.p,kill.n);
  for(let i=0;i<MUTES.length;i++){
   const s=MUTES[i];
   addMute(parseInt(s.slice(8,16),16),parseInt(s.slice(0,8),16));
  }
  const rc=start();
  if(rc!==0)throw Error('aaudio-start '+rc);
  nativeOn(wantOn?1:0);
  if(typeof Interceptor==='undefined'||typeof Interceptor.replaceFast!=='function')throw Error('no-replaceFast');
  const base=Process.getModuleByName('libgame.so').base;
  const orig=Interceptor.replaceFast(base.add(0x250b2f0),cm.snd_alias_voice);
  if(!orig)throw Error('no-orig-alias-voice');
  setOrig(orig);
  /* 基线 combat 块稍后会对 0x40a4a90 的原始首字做 readU32 签名检查。这里先 attach 会把
     入口改成 trampoline，使 damage 钩子（无限血量/伤害/倒地保护）整块跳过（6.6.0 现场
     combat-hook-skip）。等本轮脚本的同步安装都跑完再挂，两个钩子就能共存。 */
  setTimeout(function(){
   let lastHit=0,lastKill=0;
   /* v6.7 snd_out.c 的 aa_write<0 会把 cell+0x74 stop 置 1，worker 退出；设置仍 enabled，
      于是无声。2026-12-18 runtime：stop=1 后调用同一个 snd_start 返回 0，stop 回 0。
      下一次确认命中/击杀前把已经退出的 worker 拉起来，不改原有判定。 */
   function ensureLive(){
    if(api.enabled&&state.cell.add(0x74).readS32()===1){
     if(start()!==0)return false;
     state.restarts=(state.restarts||0)+1;
    }
    return true;
   }
   /* runtime 2026-12-18：同一局换过 UI VM 后 localClientNum 从 3 变 1、单机是 0。
      不能缓存它，也不能假定本机永远是 0（0 是 host 的编号）。 */
   function localClientNum(){
    try{
     const c=base.add(0xe9b48d8).readPointer();
     if(c.isNull())return -1;
     return c.add(0x107a70).add(0x2c0).readS32();
    }catch(e){return -1;}
   }
   /* LAN 客机命中：原版命中别名经 0x250b2f0 进入这个 C 替换函数；它在被静音前
      就是“本机打中了”的可靠信号（只服务本地命中层）。同一命中的多层用 12ms
      窗口只放一次，免得一个 hit 多播。 */
   Interceptor.attach(cm.snd_alias_voice,{
    onEnter:function(args){
     try{
      if(!api.enabled)return;
      const al=args[0];
      if(!al||al.isNull())return;
      const asset=al.add(8).readPointer();
      if(asset.compare(ptr(0x10000))<=0)return;
      const id=asset.add(8).readU64().toString(16);
      if(HIT_ALIASES.indexOf(id)<0)return;
      const now=Date.now();
      if(now-lastHit<12)return;
      if(!ensureLive())return;
      lastHit=now;
      state.aliasHits=(state.aliasHits||0)+1;
      playHit();
     }catch(e){}
    }
   });
   Interceptor.attach(base.add(0x40a4a90),{
    onEnter:function(args){
     try{
      const now=Date.now();
      if(now-lastHit<12)return;
      const ent=args[2];
      if(!ent||ent.isNull())return;
      const ps=ent.add(0x168).readPointer();
      if(ps.isNull()||ps.add(0x2c0).readS32()!==localClientNum())return;
      if(!ensureLive())return;
      lastHit=now;
      playHit();
     }catch(e){}
    }
   });
   const KH=[0x1caa2b8,0x1cab868];
   for(let i=0;i<KH.length;i++){
    Interceptor.attach(base.add(KH[i]),{
     onEnter:function(){
      try{
       const now=Date.now();
       if(this.context.x1.toInt32()!==localClientNum())return;
       if(now-lastKill<80)return;
       if(!ensureLive())return;
       lastKill=now;
       playKill();
      }catch(e){}
     }
    });
   }
  },0);
  state.ok=true;
  report({ok:true,hitFrames:hit.n,killFrames:kill.n});
 }catch(e){
  try{report({ok:false,err:String((e&&e.message)||e).slice(0,180)});}catch(_e){}
 }
})();
