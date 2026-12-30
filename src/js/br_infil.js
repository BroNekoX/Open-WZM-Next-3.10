// 战区进场场景 dvar —— 用引擎自己的注册/设值函数，不再手造 bucket-only 节点。
// 由 tools/clean_base.py 的 JS_BRINFIL 拼进 harness 的 labPumpAt 消息分派。
//
// 证据（static，capstone）见 docs/BR-INFIL-PORT.md：
//   0x1440590  脚本字符串 dvar get-or-register：x0 未用，x1=hash，x2=默认串，返回池节点；
//              未注册时按 type=0x0a、flags=0x00080100 调 0x143de28（0x1440668）。
//   0x143f1b0  脚本字符串 dvar 设值：x0=节点，x1=C 串，w2=1（脚本设置路径 0x4787d04）。
//   0x143e398  int dvar 注册/更新：x0=hash，w1=value，w2=min，w3=max，w4=flags；
//              脚本 int 路径 0x4787a24 用 flags=0x00080100、min=0x80000000、max=0x7fffffff。
//   0x143e700  int dvar 设值：x0=节点，w1=value，w2=1（脚本设置路径 0x4787cd8）。
// 节点由引擎池 0x62884b8 + 活动数组 0x62543d0 管理；释放/计数/关机都走引擎，不碰 Memory.alloc 假节点。
//
// 默认开启（测试包）：启动第一拍在 dvar 注册表就绪后注册两个真实节点；起图那一拍按图设场景。
// 场景本身是否真的在 3.10 CN 两图播放仍需真机验证；可用 labinfil.txt 写 off/auto/场景名覆盖。
/* BRINFIL:BEGIN */
/* 这一段被拼进 labPumpAt 的消息分派里，泵每一拍都会再执行一次；模块只定义一次，状态留在闭包。 */
if(!globalThis.labBrInfil){
 globalThis.labBrInfilOn=true;
 globalThis.labBrInfil=(function(){
  const TABV=0x626ccd8;                           /* dvar 桶表，0x36fc 桶（ABI dvar_bucket_table） */
  const NODE_ARRAY=0x62543d0;                     /* 活动/空闲节点指针数组（ABI dvar_node_array） */
  const NODE_COUNT=0x62543a8;                     /* 活动节点数（ABI dvar_node_count） */
  const INIT_WORD=0x6413140;                      /* dvar 初始化字；+2 字节：1=已初始化，0=未初始化/已关机（ABI dvar_init_word） */
  const H_INFIL=uint64('0x2f5821f46995d1e2');      /* br_infils_common.gsc 读的进场场景串 */
  const B_INFIL=642;                               /* hash % 0x36fc */
  const H_LEGACY=uint64('0x0c4a4576c5ca4960');     /* br_infils_legacy.gsc 的 C130 旧开关 */
  const B_LEGACY=3544;                             /* hash % 0x36fc */
  /* [noapache] 老外 2026-12-13：br_plunder.gsc 的撤离点开关。撤离点会生成
     veh_apache_plunder_mp（没有 WZM 地图加载它），触发 DEV ERROR 1244 结束对局。
     离线注册为 int 0 = 隐藏/移除撤离点；现金、购买站、买回都不受影响。 */
  const H_PLUNDER=uint64('0x98ad200418c78f99');    /* br_plunder isplunderextractionenabled() */
  const B_PLUNDER=0x2185;                          /* hash % 0x36fc */
  const H_LOCALE=uint64('0x06beec004cdf37c0');     /* multiplayer area locale read by getlocaleid() */
  const B_LOCALE=0x2814;                           /* hash % 0x36fc */
  /* Static: foreign build 202612242334 registers the same script dvars offline. Contracts on phones stay off
     (br_contracts default 0: Verdansk GSC variables reach DEV ERROR 5225 with them on). */
  const BR_DVARS=[
   {k:'vest_plates',h:'734001c752ad4a12',b:0x46e,v:3,str:false},
   {k:'death_plates',h:'28d450f7f28644b7',b:0x21ff,v:3,str:false},
   {k:'no_backpack',h:'19fae1aad58e8c50',b:0x1dc4,v:1,str:false},
   {k:'end_splash',h:'dd208e4b059eae0f',b:0x12f3,v:1,str:false},
   {k:'cash_goal',h:'163241713430bfed',b:0x132d,v:1000000,str:false},
   {k:'buy_items',h:'f8e5c3daa6c01012',b:0x1db6,v:'purchases',str:true},
   {k:'zombie_players',h:'58125dd5024d18ca',b:0x319e,v:0,str:false},
   {k:'zombie_variant',h:'fefb45cfe22d12aa',b:0x1792,v:0,str:false}
  ];
  for(const d of BR_DVARS)d.hash=uint64('0x'+d.h);
  const F_GET_STR=0x1440590, F_SET_STR=0x143f1b0;  /* 字符串 dvar 取/建、设值 */
  const F_REG_INT=0x143e398, F_SET_INT=0x143e700;  /* int dvar 注册/更新、设值 */
  const FLAGS=0x00080100;                          /* 脚本 dvar flags：+0x11=1 / +0x12=8 */
  const IMIN=-2147483648, IMAX=2147483647;         /* 0x80000000 / 0x7fffffff */
  const TYPE_STRING=0x0a, TYPE_INT=5;              /* +0x15 类型 */
  const STR={};                                   /* 传给引擎的 C 串，保持引用 */
  const S={strNode:null,intNode:null,scene:'',legacy:null,mode:'auto',fixed:'',
           plNode:null,plunder:'',plunderSet:false,
           map:'',file:false,done:false,fatal:false,fns:null,calls:0,matches:0,
           locNode:null,locWant:0,locale:'',why:'',lastLog:'',supDone:false,supNext:0,sup:{}};
 function base(){
  /* libgame 的基址在一次进程里不会变；findModuleByName 每次都要遍历模块表，而 pump() 每拍
     都会走到这里。缓存一次即可（第一次调用时模块可能还没加载：那时不写缓存，下次再找）。 */
  if(S.base)return S.base;
  const m=Process.findModuleByName('libgame.so');
  return m&&m.base?(S.base=m.base):null;
 }
  /* 桶链上按 hash 找节点：节点 +0x08 next，+0x15 type。 */
  function walk(b,hash,bi){
   let p=b.add(TABV).add(bi*8).readPointer(), g=0;
   while(!p.isNull()&&g++<256){
    if(p.readU64().compare(hash)===0)return p;
    p=p.add(8).readPointer();
   }
   return null;
  }
  function strFor(v){ if(!STR[v])STR[v]=Memory.allocUtf8String(v); return STR[v]; }
  /* 就绪判据（static）：0x14408e0 把 0x6413140+2 置 1，并把 0x62543d0 数组按 0x30e0 项填满池指针；
     头尾都非空 = 填充已完成。泵和初始化同线程，不会在初始化中途重入。 */
  function ready(b){
   if(b.add(INIT_WORD).add(2).readU8()!==1)return false;
   if(b.add(NODE_ARRAY).readPointer().isNull())return false;
   return !b.add(NODE_ARRAY+0x30df*8).readPointer().isNull();
  }
  function ensureFns(){
   if(S.fns)return true;
   const b=base(); if(!b)return false;
   S.fns={
    getStr:new NativeFunction(b.add(F_GET_STR),'pointer',['pointer','uint64','pointer']),
    setStr:new NativeFunction(b.add(F_SET_STR),'void',['pointer','pointer','int']),
    regInt:new NativeFunction(b.add(F_REG_INT),'pointer',['uint64','int','int','int','int']),
    setInt:new NativeFunction(b.add(F_SET_INT),'void',['pointer','int','int'])
   };
   return true;
  }
  function logOnce(key,obj){
   if(S.lastLog===key)return;
   S.lastLog=key;
   try{log('br-infil',obj);}catch(_){}
  }
  /* 取已有节点或让引擎注册；已存在但类型不符就停，不覆盖别人的 dvar。 */
  function adoptOrRegister(b,hash,bi,type,reg){
   const p=walk(b,hash,bi);
   if(p){
    if(p.add(0x15).readU8()!==type){S.fatal=true;S.why='type-mismatch';return null;}
    return p;
   }
   if(b.add(NODE_COUNT).readS32()>=0x30e0){S.fatal=true;S.why='pool-full';return null;}
   const n=reg();
   if(!n||n.isNull()){S.fatal=true;S.why='register-null';return null;}
   if(n.add(0x15).readU8()!==type){S.fatal=true;S.why='registered-type-mismatch';return null;}
   return n;
  }
  function applyLocale(){
   if(!S.locNode||!S.fns)return false;
   const v=S.locWant>0?String(S.locWant):'';
   try{S.fns.setStr(S.locNode,strFor(v),1);S.locale=v;return true;}catch(e){S.lastLog='';logOnce('locale-set',{error:String(e).slice(0,100)});return false;}
  }
  /* Register only when a map actually asks for an area: 201 is Nuketown running on Hardhat, 0 clears on return. */
  function ensureLocale(b){
   if(S.locNode)return applyLocale();
   if(S.locWant<=0)return true;
   const p=walk(b,H_LOCALE,B_LOCALE);
   if(p){
    if(p.add(0x15).readU8()!==TYPE_STRING){logOnce('locale-type',{type:p.add(0x15).readU8()});return false;}
    S.locNode=p;
   }else{
    if(b.add(NODE_COUNT).readS32()>=0x30e0){logOnce('locale-pool',{why:'pool-full'});return false;}
    const n=S.fns.getStr(ptr(0),H_LOCALE,strFor(''));
    if(!n||n.isNull()||n.add(0x15).readU8()!==TYPE_STRING){logOnce('locale-register',{why:'register-failed'});return false;}
    S.locNode=n;
   }
   return applyLocale();
  }
  /* Register/adopt the offline BR support dvars once the registry is ready; never overwrite a node of another type. */
  function ensureSupport(b){
   if(S.supDone||!S.fns)return;
   const wall=Date.now(); if(wall<S.supNext)return;
   let all=true;
   for(const d of BR_DVARS){
    if(S.sup[d.k]==='ok'||S.sup[d.k]==='type-skip')continue;
    try{
     let p=walk(b,d.hash,d.b);
     if(p){if(p.add(0x15).readU8()!==(d.str?TYPE_STRING:TYPE_INT)){S.sup[d.k]='type-skip';continue;}}
     else{
      if(b.add(NODE_COUNT).readS32()>=0x30e0){S.sup[d.k]='pool-full';all=false;continue;}
      p=d.str?S.fns.getStr(ptr(0),d.hash,strFor(d.v)):S.fns.regInt(d.hash,d.v,IMIN,IMAX,FLAGS);
     }
     if(!p||p.isNull()){S.sup[d.k]='failed';all=false;continue;}
     if(d.str)S.fns.setStr(p,strFor(d.v),1);else S.fns.setInt(p,d.v,1);
     S.sup[d.k]='ok';
    }catch(e){S.sup[d.k]='error:'+String(e).slice(0,48);all=false;}
   }
   if(all){S.supDone=true;S.supNext=0;}else S.supNext=Date.now()+5000;
   logOnce('support',{dvars:S.sup,done:S.supDone});
  }
  function ensureNodes(){
   if(S.fatal)return false;
   /* 先确认注册表填充完成，再追桶链：refresh() 会读 0x626ccd8 的桶头和 next 指针，
      注册表没建好或正在重建时这些指针没有意义。 */
   const b=base(); if(!b){S.why='no-libgame';return false;}
   if(!ready(b)){S.why='registry-not-ready';return false;}
   refresh();
   if(S.strNode&&S.strNode.add(0x15).readU8()!==TYPE_STRING){S.fatal=true;S.why='string-type-mismatch';return false;}
   if(S.intNode&&S.intNode.add(0x15).readU8()!==TYPE_INT){S.fatal=true;S.why='int-type-mismatch';return false;}
  if(S.strNode&&S.intNode&&S.plNode){S.done=true;if(S.locWant>0||S.locNode)ensureLocale(b);ensureSupport(b);return true;}
   if(!ensureFns()){S.fatal=true;S.why='no-native';return false;}
   try{
    if(!S.strNode){
     S.strNode=adoptOrRegister(b,H_INFIL,B_INFIL,TYPE_STRING,function(){
      return S.fns.getStr(ptr(0),H_INFIL,strFor('chopper'));
     });
     if(!S.strNode)return false;
     S.scene='chopper';
    }
    if(!S.intNode){
     S.intNode=adoptOrRegister(b,H_LEGACY,B_LEGACY,TYPE_INT,function(){
      return S.fns.regInt(H_LEGACY,0,IMIN,IMAX,FLAGS);
     });
     if(!S.intNode)return false;
     S.legacy=0;
    }
    /* 撤离点 dvar：类型不符/注册失败只记一次、不影响进场模块（它不是进场必需项）。 */
    if(!S.plNode&&S.plunder!=='type-skip'&&S.plunder!=='register-failed'&&S.plunder!=='pool-full'){
     const have=walk(b,H_PLUNDER,B_PLUNDER);
     if(have){
      if(have.add(0x15).readU8()===TYPE_INT){S.plNode=have;S.plunder='adopted';}
      else S.plunder='type-skip';
     }else if(b.add(NODE_COUNT).readS32()>=0x30e0){
      S.plunder='pool-full';
     }else{
      const n=S.fns.regInt(H_PLUNDER,0,0,1,FLAGS);
      if(n&&!n.isNull()&&n.add(0x15).readU8()===TYPE_INT){S.plNode=n;S.plunder='registered';}
      else S.plunder='register-failed';
     }
     logOnce('noapache',{plunder:S.plNode?S.plNode.toString():null,how:S.plunder,value:0});
    }
    if(S.plNode&&!S.plunderSet){
     S.fns.regInt(H_PLUNDER,0,0,1,FLAGS);
     S.plunderSet=true;
    }
    if(S.locWant>0||S.locNode)ensureLocale(b);
    ensureSupport(b);
    S.done=true; S.why='registered';
    logOnce('registered',{scene:'chopper',legacy:0,
                          str:S.strNode.toString(),num:S.intNode.toString()});
    return true;
   }catch(e){
    S.fatal=true; S.why='engine-call:'+String(e).slice(0,120);
    logOnce('fatal',{error:S.why});
    return false;
   }
  }
  /* 起图/重开前确认节点还挂在桶链上；注册表重建后旧指针会失效，
     若引擎重新注册了同名节点则改用它（指针不等 = 旧节点已不是当前节点）。 */
  function refresh(){
   const b=base(); if(!b)return;
   if(S.strNode){
    const p=walk(b,H_INFIL,B_INFIL);
    if(!p||!p.equals(S.strNode)){S.strNode=p;S.done=false;S.why='string-node-refresh';}
   }
  if(S.intNode){
    const p=walk(b,H_LEGACY,B_LEGACY);
    if(!p||!p.equals(S.intNode)){S.intNode=p;S.done=false;S.why='int-node-refresh';}
   }
  if(S.plNode){
   const p=walk(b,H_PLUNDER,B_PLUNDER);
   if(!p||!p.equals(S.plNode)){S.plNode=p;S.plunderSet=false;}
  }
  if(S.locNode){const p=walk(b,H_LOCALE,B_LOCALE);if(!p||!p.equals(S.locNode)){S.locNode=p;S.locale='';}}
   }
  /* Zombie Royale switch: script ints for zombie players and the night/zombie map variant. */
  function setZombie(on){
   const b=base();if(!b||!ready(b))return {ok:false,why:'registry-not-ready'};
   if(!S.fns&&!ensureFns())return {ok:false,why:'no-native'};
   ensureSupport(b);
   let ok=true,out={};
   for(const d of BR_DVARS){
    if(d.k!=='zombie_players'&&d.k!=='zombie_variant')continue;
    try{const p=walk(b,d.hash,d.b);if(!p||p.add(0x15).readU8()!==TYPE_INT){ok=false;out[d.k]='missing';continue;}S.fns.setInt(p,on?1:0,1);out[d.k]=on?1:0;}catch(e){ok=false;out[d.k]=String(e).slice(0,50);}
   }
   logOnce('zombie:'+String(out.zombie_players)+':'+String(out.zombie_variant),{zombie:out,zxp:on?1:0});
   return {ok:ok,zxp:on?1:0,dvars:out};
  }
  function setLocale(id){
   id=Number(id)|0;S.locWant=id>0?id:0;
   const b=base();if(!b||!ready(b))return {ok:false,why:'registry-not-ready',locale:S.locale,want:S.locWant};
   if(!S.fns&&!ensureFns())return {ok:false,why:'no-native',locale:S.locale,want:S.locWant};
   const ok=ensureLocale(b);
   return {ok:ok,locale:S.locale,want:S.locWant,node:S.locNode?S.locNode.toString():null};
  }
  function setScene(v){
   if(!S.strNode)return false;
   if(!S.fns&&!ensureFns())return false;
   S.fns.setStr(S.strNode,strFor(v),1);
   S.scene=v;
   return true;
  }
  function setLegacy(v){
   if(!S.intNode)return false;
   if(!S.fns&&!ensureFns())return false;
   S.fns.setInt(S.intNode,v?1:0,1);
   S.legacy=v?1:0;
   return true;
  }
  /* 起图那一拍：auto = 佛丹斯科 ac130_v0+legacy 1，其它 chopper+legacy 0。 */
  function tick(m){
   if(globalThis.labBrInfilOn!==true)return {ok:false,why:'switch-off'};
   S.matches++;
   const ms=(m===undefined||m===null)?String(globalThis.lab310MatchMap||''):String(m);
   if(!ensureNodes())return {ok:false,why:S.why,map:ms};
   let scene,legacy;
   if(S.mode==='auto'){
    const vd=ms.indexOf('verdansk')>=0;
    scene=vd?'ac130_v0':'chopper';
    legacy=vd?1:0;
   }else{
    scene=S.fixed||'chopper';
    legacy=scene==='ac130_v0'?1:0;
   }
   try{
    setScene(scene);
    setLegacy(legacy);
   }catch(e){
    S.fatal=true; S.why='set:'+String(e).slice(0,120);
    logOnce('set-fail',{error:S.why,scene:scene});
    return {ok:false,why:S.why,map:ms};
   }
   S.map=ms;
   return {ok:true,why:'match',map:ms,scene:scene,legacy:legacy,
           str:S.strNode.toString(),num:S.intNode.toString()};
  }
  /* off/auto/固定场景名；文件或手调都走这里。 */
  function apply(v){
   S.calls++;
   let s=String(v===undefined?'auto':v).trim().toLowerCase();
   if(s==='off'||s==='0'){globalThis.labBrInfilOn=false;S.mode='off';return {ok:true,why:'off'};}
   if(!/^[a-z0-9_]{1,24}$/.test(s))s='auto';
   if(s==='auto'){S.mode='auto';S.fixed='';}
   else{S.mode='fixed';S.fixed=s;}
   return {ok:true,why:'mode',mode:S.mode,fixed:S.fixed};
  }
  /* 泵每拍调用：第一次读文件覆盖，之后只在未注册时做就绪/注册。 */
  function pump(){
   if(globalThis.labBrInfilOn!==true)return {ok:false,why:'switch-off'};
   if(!S.file){
    S.file=true;
    try{
     const p='/sdcard/Android/media/com.activision.callofduty.wzm310x/labinfil.txt';
     let t=''; try{t=File.readAllText(p)||'';}catch(_){t='';}
     t=String(t).trim().toLowerCase();
     if(t){
      const r=apply(t);
      try{log('br-infil-file',{value:t,mode:S.mode,fixed:S.fixed,ok:r&&r.ok});}catch(_){}
     }
    }catch(_){}
   }
   if(globalThis.labBrInfilOn!==true)return {ok:false,why:'switch-off'};
   /* Settled nodes still get revalidated by tick() at each match boundary. Re-walking the registry on
      every pump only adds native reads while the scene and values are already installed. */
   if(S.done&&S.supDone&&S.locale===(S.locWant>0?String(S.locWant):''))
    return {ok:true,why:S.why,scene:S.scene,legacy:S.legacy,done:true,fatal:false};
   const ok=ensureNodes();
   return {ok:ok,why:S.why,scene:S.scene,legacy:S.legacy,done:S.done,fatal:S.fatal};
  }
  /* 设备自检：默认查进场串；legacy 用 find('0c4a4576c5ca4960',3544)。 */
  function find(hex,bi){
   const b=base();
   if(!b)return 'no-libgame';
   const s=hex===undefined?'2f5821f46995d1e2':String(hex);
   const p=walk(b,uint64('0x'+s),bi===undefined?B_INFIL:(bi|0));
   return p?p.toString():'absent';
  }
  function state(){
  return {on:globalThis.labBrInfilOn===true,mode:S.mode,fixed:S.fixed,scene:S.scene,legacy:S.legacy,
          map:S.map,file:S.file,done:S.done,fatal:S.fatal,why:S.why,calls:S.calls,matches:S.matches,plunder:S.plunder,locale:S.locale,localeWant:S.locWant,support:S.sup,
           strNode:S.strNode?S.strNode.toString():null,intNode:S.intNode?S.intNode.toString():null,
           bucket:B_INFIL,legacyBucket:B_LEGACY};
  }
  return {apply:apply,pump:pump,tick:tick,state:state,find:find,setLocale:setLocale,setZombie:setZombie};
 })();
}
if(status===0&&typeof result==='string'&&result.startsWith('labzxp:')){
 try{result='labzxp-ack:'+JSON.stringify(globalThis.labBrInfil.setZombie(result.slice(7)==='1'));}
 catch(e){result='labzxp-error:'+String(e&&e.message||e).slice(0,80);}
}
/* 泵里每拍一次：未注册且就绪就注册；已注册立即返回。失败不挡泵（下一次起图还会再试）。 */
if(globalThis.labBrInfil&&globalThis.labBrInfilOn!==false){
 try{globalThis.labBrInfil.pump();}
 catch(e){globalThis.labBrInfilOn=false;try{log('br-infil-pump',{error:String(e).slice(0,160)});}catch(_){}}
}
/* 起图那一拍：在基线 lab310CreateMatch() 之前按图设场景。失败只记日志，不挡起图。
   局域网主机不重建 party，结果串的 map 位于第 4 段；仍要在 StartPrivateMatch 前选对场景/子模式。 */
if(globalThis.labBrInfilOn===true&&globalThis.labBrInfil&&status===0&&typeof result==='string'){
 let labBrInfilMap=null;
 if(result.indexOf('local-create-match-lobby:')===0)labBrInfilMap=result.split(':')[1];
 else if(result.indexOf('local-play:lan-lobby-start:')===0){
  const lp=result.split(':');
  if(lp.length>=7&&(lp[3]==='mp_mgl_escape4'||lp[3]==='mp_mgl_verdansk'))labBrInfilMap=lp[3];
 }
 if(labBrInfilMap){
  try{
   const labBrInfilR=globalThis.labBrInfil.tick(labBrInfilMap);
   log('br-infil-match',labBrInfilR);
  }catch(e){
   try{log('br-infil-match',{error:String(e).slice(0,160)});}catch(_){}
  }
 }
}
/* verdansk-gate：boot_match 在点起步时把 gate 判定用的原值串成
   "ready=<0|1>|type=..,status=..,tot=..,got=..,index=..|..."。这里只消费成一个
   结构化事件（每次起步一次；落盘仍由 log 的 200ms flush 定时器做），不碰 gate。 */
if(status===0&&typeof result==='string'&&result.indexOf('verdansk-gate:')===0){
 const labBrGate={ready:false,packs:[]};
 const labBrGateS=result.slice(14).split('|');
 for(let i=0;i<labBrGateS.length;i++){
  const s=labBrGateS[i];if(!s)continue;
  if(s==='ready'){labBrGate.ready=true;continue;}
  const kv={};const pp=s.split(',');
  for(let j=0;j<pp.length;j++){const k=pp[j].indexOf('=');if(k>0)kv[pp[j].slice(0,k)]=pp[j].slice(k+1);}
  if(kv.ready!==undefined)labBrGate.ready=kv.ready==='1';
  else if(kv.type!==undefined)labBrGate.packs.push({type:+kv.type,status:+kv.status,tot:+kv.tot,got:+kv.got,index:+kv.index});
 }
 const labBrG0=labBrGate.packs.length?labBrGate.packs[0]:null;
 log('br-verdansk-gate',{ready:labBrGate.ready,
  type:labBrG0?labBrG0.type:null,status:labBrG0?labBrG0.status:null,tot:labBrG0?labBrG0.tot:null,
  got:labBrG0?labBrG0.got:null,index:labBrG0?labBrG0.index:null,n:labBrGate.packs.length,packs:labBrGate.packs});
}
/* BRINFIL:END */
