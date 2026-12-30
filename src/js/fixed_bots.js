/* fixed_bots.js — multiplayer bot freeze policy and native operator skin pool.
 *
 * The per-bot usercmd listener is C (mp_bots.c). JavaScript only updates its
 * freeze policy cell when settings/map objects are assigned. Only an armed
 * skin lookup can cross into JavaScript from bot think.
 *
 * Skin pool (static against ref/libs/libgame.so, otherwzm 202612280205
 * [botrarity]): operators.csv column 8 marks bot operators and column 32 fixes
 * project mgl/shared_iw9_t10; operatorskins.csv column 20 is the game's bot
 * skin flag. At local map selection the real string-dvar registrar 0x1440590
 * is asked for 98c5cadf936aeb15 = "mgl", then asset_load 0xf28f20 resolves
 * the two native CSV tables. Existing rows of already recognised bot operators
 * are opened together so the native chooser can pick among them. Map selection
 * may precede the new zone, so the native bot-think gate resolves the tables
 * once more after that zone loads.
 *
 * No table pointer is cached or restored: zone tables die with their VM. Each
 * match resolves the current table, validates every field, and writes tokens
 * only after all checks pass. Asset lookups run on selection or first bot
 * think, never per bot once the native gate is shut.
 */
(function(){
 if(globalThis.labFixedBotsArmed)return;
 globalThis.labFixedBotsArmed=1;
 const base=Process.getModuleByName('libgame.so').base;
 const st={armed:true,native:'off',error:'',skins:{state:'idle',maps:0,operators:0,writes:0,err:''}};
 globalThis.labFixedBots=st;
 const cfg=globalThis.labBotSkins||(globalThis.labBotSkins={enabled:true});
 const keep=[Memory.allocUtf8String('mgl'),Memory.allocUtf8String('operators.csv'),Memory.allocUtf8String('operatorskins.csv')];
 let cell=null,cm=null,hook=null;
 function isMp(map){return !!map&&map!=='mp_mgl_escape4'&&map!=='mp_mgl_verdansk';}
 /* Bind once per map. A value token can be shared by thousands of skin rows. */
 function column(table,index,text){
  if(index>=table.ncol)throw Error('csv column bounds');
  const c=table.cols.add(index*0x28),type=c.readU8();
  /* text columns are interned strings; flags are int32 (3), byte (4) or a "0"/"1" string (1, as otherwzm skinsWrite reads). */
  if(text?type!==1:type!==1&&type!==3&&type!==4)throw Error('csv column '+index+' type '+type);
  const ids=c.add(0x10).readPointer(),values=c.add(0x20).readPointer(),cache=[];
  if(ids.isNull()||values.isNull())throw Error('csv column storage');
  function token(i){
   const k=ids.add(i*2).readU16();
   if(k>=table.nrow)throw Error('csv value slot');
   return k;
  }
  function value(k){
   if(cache[k]!==undefined)return cache[k];
   let v;
   if(type===3)v=Number(values.add(k*4).readS32());
   else if(type===4)v=Number(values.add(k).readU8());
   else{
    const p=values.add(k*8).readPointer(),s=p.isNull()?'':p.readCString();
    v=text?s:(s==='1'?1:s==='0'||s===''?0:NaN);
   }
   return cache[k]=v;
  }
  return {ids:ids,token:token,value:value,read:i=>value(token(i))};
 }
 function table(t){
  const ncol=t.add(8).readS32(),nrow=t.add(0xc).readS32();
  if(ncol<1||ncol>256||nrow<1||nrow>8192)throw Error('csv dimensions');
  const cols=t.add(0x18).readPointer();
  if(cols.isNull())throw Error('csv columns missing');
  return {cols:cols,ncol:ncol,nrow:nrow};
 }
 function applySkins(){
  const s=st.skins;
  if(cfg.enabled===false){s.state='off';return true;}
  s.state='loading';
  /* static: baseline (unpacked/harness/baseline.js:2827) hooks asset_load before this block.
     The entry word is an interceptor trampoline at runtime; check an interior instruction:
     ref/libs/libgame.so 0xf28f40 = f9000260 (str x0,[x19]), matching ABI offset 0xf28f20. */
  if((base.add(0x1440590).readU32()>>>0)!==0xa9bc7bfd||(base.add(0xf28f20).add(0x20).readU32()>>>0)!==0xf9000260){s.state='signature';return true;}
  const get=new NativeFunction(base.add(0x1440590),'pointer',['pointer','uint64','pointer']);
  const find=new NativeFunction(base.add(0xf28f20),'int',['pointer','pointer']);
  if(get(ptr(0),uint64('0x98c5cadf936aeb15'),keep[0]).isNull())return false;
  const out=Memory.alloc(8);out.writePointer(ptr(0));
  if(!find(keep[1],out)||out.readPointer().isNull())return false;
  /* static: otherwzm G.brBuild and HOP_SKINS use zero-based CSV columns. */
  const ops=table(out.readPointer()),bots=Object.create(null);if(ops.ncol<33)throw Error('operators columns');
  const flag=column(ops,8,false),projects=column(ops,32,true),refs=column(ops,1,true);
  for(let i=0;i<ops.nrow;i++){
   if(flag.read(i)!==1)continue;
   const project=projects.read(i);if(project!=='mgl'&&project!=='shared_iw9_t10')continue;
   const ref=refs.read(i);if(ref)bots[ref]=1;
  }
  const operatorCount=Object.keys(bots).length;
  if(!operatorCount){s.state='no-bot-operators';return true;}
  out.writePointer(ptr(0));
  if(!find(keep[2],out)||out.readPointer().isNull())return false;
  const skins=table(out.readPointer());if(skins.ncol<=20)throw Error('skin columns');
  const col=column(skins,20,false),owners=column(skins,2,true),idxp=col.ids;
  let on=-1,count=0;const chosen=[];
  for(let i=0;i<skins.nrow;i++){
   const tok=col.token(i),v=col.value(tok);
   if(v===1&&on<0)on=tok;
   if(bots[owners.read(i)]===1){
    if(v!==0&&v!==1)throw Error('invalid bot skin flag');
    count++;if(v===0)chosen.push(i);
   }
  }
  if(on<0||!count){s.state='no-skin-flags';return true;}
  let changed=0;
  for(const row of chosen){idxp.add(row*2).writeU16(on);changed++;}
  s.state='active';s.maps++;s.operators=operatorCount;s.writes=changed;
  log('wzm-bot-skins',{state:s.state,operators:operatorCount,skins:count,changed:changed});
  return true;
 }
 function selectSkins(){
  if(!mapValue)return true;
  try{
   if(!applySkins()){st.skins.state='unavailable';return false;}
   return true;
  }catch(e){st.skins.state='disabled';st.skins.err=String(e&&e.message||e).slice(0,120);log('wzm-bot-skins',{error:st.skins.err});return true;}
 }
 st.applySkins=selectSkins;
 try{
  cell=Memory.alloc(32);st.cell=cell;cell.writeByteArray(new Uint8Array(32));
  const skinCallback=new NativeCallback(function(){return selectSkins()?1:0;},'int',[]);
  cell.add(16).writePointer(skinCallback);st.skinCallback=skinCallback;
  cm=new CModule(`/*__C_INCLUDE__:mp_bots.c__*/`,{mp_bots:cell});
  if(!cm.mp_bots_enter||cm.mp_bots_enter.isNull()||!cm.mp_bots_skin_enter||cm.mp_bots_skin_enter.isNull())throw Error('missing mp_bots entry');
  hook=Interceptor.attach(base.add(0x4070b64),{onEnter:cm.mp_bots_enter});
  const skinHook=Interceptor.attach(base.add(0x4070928),{onEnter:cm.mp_bots_skin_enter});
  st.native='attached';
  Object.defineProperty(st,'listener',{value:{cm:cm,hook:hook,skinHook:skinHook,skinCallback:skinCallback}});
 }catch(e){st.native='error';st.error=String(e&&e.message||e).slice(0,160);log('wzm-fixed-bots',{error:st.error});}
 let combatValue=globalThis.labCombatCfg;
 function bindCombat(c){
  if(!c||typeof c!=='object'){if(cell)cell.writeU32(0);return;}
  let value=Number(c.freezeBots)===1;
  Object.defineProperty(c,'freezeBots',{configurable:true,enumerable:true,get:function(){return value?1:0;},set:function(v){value=Number(v)===1;if(cell)cell.writeU32(value?1:0);}});
  if(cell)cell.writeU32(value?1:0);
 }
 Object.defineProperty(globalThis,'labCombatCfg',{configurable:true,enumerable:true,get:function(){return combatValue;},set:function(v){combatValue=v;bindCombat(v);}});
 let mapValue=globalThis.lab310MatchMap;
 function bindMap(v){
  if(cell){cell.add(4).writeU32(isMp(v)?1:0);cell.add(28).writeU32(0);cell.add(24).writeU32(v&&cfg.enabled!==false?1:0);}
  st.skins.operators=0;st.skins.writes=0;st.skins.err='';
  if(v)selectSkins();else st.skins.state='idle';
 }
 Object.defineProperty(globalThis,'lab310MatchMap',{configurable:true,enumerable:true,get:function(){return mapValue;},set:function(v){mapValue=v;bindMap(v);}});
 bindMap(mapValue);if(globalThis.labCombatCfg)bindCombat(globalThis.labCombatCfg);
 log('wzm-fixed-bots',{state:st.native});
})();
