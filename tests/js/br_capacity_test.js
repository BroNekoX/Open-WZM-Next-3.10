'use strict';
const assert=require('assert').strict, fs=require('fs'),vm=require('vm'),path=require('path');
const root=path.resolve(__dirname,'../..');
const source=fs.readFileSync(path.join(root,'src/js/br_capacity.js'),'utf8');
const abi=JSON.parse(fs.readFileSync(path.join(root,'abi/3.10-cn.json'),'utf8')).symbols;
const entries=abi.filter(x=>x.name.startsWith('gsc_var_page_')&&x.kind==='code');
const list=abi.find(x=>x.name==='gsc_var_page_list');
assert.equal(entries.length,23);
function run(mode){
 const mem=new Map(entries.map(x=>[Number(x.offset),Number(mode==='expanded'?x.alts[0]:x.sig)]));
 if(mode==='wrong')mem.set(+entries[15].offset,1234);
 if(mode==='partial')mem.set(+entries[3].offset,+entries[3].alts[0]);
 const before=new Map(mem);let patches=0, reads=0, errors=0;
 function ptr(at){return {at,add:n=>ptr(at+n),readU32(){reads++;return mem.get(at)},readPointer(){assert.equal(at,+list.offset);return {isNull:()=>mode!=='live'}},writeU32(v){assert(mem.has(at)); if(mode!=='noWrite')mem.set(at,v)}}}
 const ctx={log(event){assert.equal(event,'br-capacity-error');errors++},labVerdanskRequested:mode!=='default',m:{base:ptr(0)},Memory:{patchCode(p,n,write){patches++;if(mode==='denied')throw Error('denied');assert.equal(reads,23);assert.equal(p.at,+entries[0].offset);assert.equal(p.at+n,+entries[22].offset+4);write(p)}}};
 vm.runInNewContext(source,ctx);
 assert.equal(!!ctx.labVerdanskReady,['expand','expanded'].includes(mode),mode);
 assert.equal(errors,mode==='denied'?1:0);
 assert.equal(patches,['expand','denied','noWrite'].includes(mode)?1:0);
 if(mode==='default')assert.equal(reads,0);
 if(mode==='expand')for(const x of entries)assert.equal(mem.get(+x.offset),+x.alts[0]);else assert.deepEqual(mem,before);
}
for(const mode of ['default','expand','expanded','live','wrong','partial','denied','noWrite'])run(mode);
// Run the assembled settings reader and lobby Lua builder. Nothing reaches a device or a real settings file.
if(process.argv.includes('--assembled')){
 const js=fs.readFileSync(0,'utf8');
 function part(a,b,from=0){
  const i=js.indexOf(a,from),j=js.indexOf(b,i+a.length);
  assert(i>=0&&j>i,a+' -> '+b);return js.slice(i,j);
 }
 const settings=part("const file='/data/user/0/com.activision.callofduty.wzm310x/files/local-settings.json'",'\n})();');
 const observer=part("if(installed||m.name!=='libgame.so')return;installed=true;",'/* GENERATED:labbrcapacity:end */');
 const boot=part('function labBuildBootSource(devBody)','function labTickDelay(');
 const reset=part('const reset=(map,squad=2,players)=>','globalThis.lab310FixedSquads={cm');
 assert(js.indexOf('/* GENERATED:labbrrequest:begin')<js.indexOf(observer));
 assert(js.includes('run(L,top,labBuildBootSource(devBody),labels[3],page)'));
 const result=[];
 for(const n of [32,48,64,96]){
  const mem=new Map(entries.map(x=>[+x.offset,+x.sig]));let patches=0;
  const ptr=at=>({add:d=>ptr(at+d),readU32:()=>mem.get(at),readPointer:()=>({isNull:()=>true}),writeU32:v=>mem.set(at,v)});
  const b=ptr(0), words=new Uint32Array(4);
  let saved, timer;
  const ctx={LAB_CFG:{},log(){},b,labCompactPoolState:true,labDshaBuiltin:()=>'',dir:'',
   Process:{getModuleByName:()=>({getExportByName(){}})},NativeFunction:function(){},
   labCommitSave(_,data){saved=JSON.parse(data)},setTimeout(fn){timer=fn;return 1},
   File:{readAllText(){return JSON.stringify({version:'wzm-1797-settings-v2',settings:{map:'mp_mgl_verdansk',counts:{mp_mgl_verdansk:n},difficulty:1,brDifficulty:3}})}},
   Memory:{allocUtf8String:s=>s,patchCode(p,len,write){patches++;write(p)}},
   blankSquads:[],cfg:{writeByteArray(){words.fill(0)},writeU32:v=>words[0]=v,add:i=>({writeU32:v=>words[i/4]=v})}};
  vm.runInNewContext(`(()=>{${settings}})();let installed=false;function onAdded(m){${observer}}\n${boot}\n${reset}`,ctx);
  ctx.onAdded({name:'libother.so',base:b});assert.equal(patches,0);
  ctx.onAdded({name:'libgame.so',base:b});ctx.onAdded({name:'libgame.so',base:b});
  assert.equal(patches,n===32?0:1);
  for(const squad of [2,3,4]){
   vm.runInNewContext(`reset('mp_mgl_verdansk',${squad},${n})`,ctx);
   assert.deepEqual(Array.from(words),[1,Math.ceil(n/squad),1,n]);
  }
  result.push(ctx.labBuildBootSource('return "ready"'));
  const next={map:'mp_mgl_verdansk',counts:{mp_mgl_verdansk:96},difficulty:2,brDifficulty:1};
  ctx.labSaveSettings(JSON.stringify(next));timer();
  assert.equal(saved.settings.difficulty,2);assert.equal(saved.settings.brDifficulty,1);
  assert(ctx.labSettingsLua.includes('brDifficulty=1,'));
  assert.equal(ctx.labVerdanskRequested,n>32,'save must not change a live process capacity');
  delete next.brDifficulty;
  ctx.labSaveSettings(JSON.stringify(next));timer();
  assert.equal(saved.settings.brDifficulty,0);assert(ctx.labSettingsLua.includes('brDifficulty=0,'));
 }
 process.stdout.write(JSON.stringify(result));
}
