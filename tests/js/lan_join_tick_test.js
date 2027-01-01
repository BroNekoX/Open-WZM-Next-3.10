const fs=require('fs'),path=require('path'),vm=require('vm'),assert=require('assert');
const ROOT=path.join(__dirname,'..','..');
const patches=JSON.parse(fs.readFileSync(path.join(ROOT,'src/harness/patches.json'),'utf8')).patches;
let baseline=fs.readFileSync(path.join(ROOT,'unpacked/harness/baseline.js'),'utf8');
for(const id of ['lan-request-state','lan-state-party-signals','lan-party-host-state','lan-reset-vm-state','lan-search-full-reset','lan-join-inline-clean-record-check','lan-join-drop-dead-retry']){
 const p=patches.find(x=>x.id===id);assert.ok(p,'missing '+id);
 assert.strictEqual(baseline.split(p.evidence.before).length-1,1,'before '+id);
 baseline=baseline.replace(p.evidence.before,p.evidence.after);
}
const start=baseline.indexOf('const labLan=(function(){');const end=baseline.indexOf('globalThis.labLan=labLan;',start);
assert.ok(start>=0&&end>start);const segment=baseline.slice(start,end);
function make(){
 let now=10000,serversInfo=[],info='',command='',seq=0,sessionMode='good',prepResult={ok:true};
 const events={snapshots:[],net:0,join:[],prep:[],reset:[],scan:[],ambiguous:[],logs:[]};
 function buf(){return {data:new Uint8Array(2048),add(){return this;},writePointer(){},writeS32(){},
  writeByteArray(a){this.data.fill(0);this.data.set(a.subarray(0,this.data.length));},
  readUtf8String(){return info;},readByteArray(n){return Uint8Array.from(this.data.slice(0,n));}};}
 function native(offset){
  if(offset===0xf464e0)return function(){events.reset.push(offset);serversInfo=[];};
  if(offset===0xf45d64)return function(){events.reset.push(offset);};
  if(offset===0x14c6b14)return function(){events.scan.push(serversInfo.length);};
  if(offset===0xf45f04)return function(){return serversInfo.length;};
  if(offset===0xf45f6c)return function(i){const x=serversInfo[i];info=x?'\\hostname\\'+x.host+'\\mapname\\'+x.map+'\\gametype\\'+x.mode+'\\clients\\1\\islobby\\1':'';};
  if(offset===0xf45f1c)return function(i,s){if(sessionMode==='false')return 0;if(sessionMode==='two')return 2;if(sessionMode==='good')s.data.fill(7,0,0x54);return 1;};
  if(offset===0x14c76f8)return function(i,s){events.join.push({idx:i,session:Array.from(s.data.slice(0,0x54))});};
  if(offset===0x3568ac0)return function(){return 0;};
  throw Error('unexpected native '+offset);
 }
 const ctx={now,serversInfo,events,prepResult,sessionMode,loader:1,
  fn:native,ptr:n=>n,b:{add(){return {readU32(){return 0;},add(){return {readU32(){return 0;}};}};}},
  Process:{getModuleByName(){return {getExportByName(n){return n;}};}},NativeFunction:function(n){return function(){if(n==='getifaddrs')events.net++;return -1;};},
  Memory:{alloc:()=>buf(),allocUtf8String:s=>s,patchCode(){}},getTop(){return 0;},setTop(){},
  getField(){},pushString(_,s){events.snapshots.push(s);},call(_,n){return events.fail===n?1:0;},
  toString(){return {isNull:()=>!command,readUtf8String:()=>command};},
  log(ev,o){events.logs.push([ev,o]);if(o&&o.why==='ambiguous')events.ambiguous.push(o);},
  setInterval(){throw Error('background engine callback');},clearInterval(){},setTimeout(){throw Error('background callback');}
 };
 ctx.Date={now:()=>now};vm.createContext(ctx);ctx.globalThis=ctx;ctx.labLanJoinPrepare=function(rec){events.prep.push(Array.from(rec.data.slice(0,0x54)));return prepResult;};
 const lan=vm.runInContext('(function(){'+segment+';return labLan;})()',ctx);
 return {ctx,events,lan,servers(...xs){serversInfo=xs.map(([host,map,mode])=>({host,map:map||'mp_ship',mode:mode||'war'}));},
  clock(t){now=t;},prep(v){prepResult=v;},session(v){sessionMode=v;},step(t,cmd){now=t;if(cmd==='join|0')cmd+='|'+(lan.info().servers[0]||{}).choice;if(cmd)command=(++seq)+'|'+cmd;lan.tick({});}};
}
// Exercise the installed background tick, including startup before the bridge is assigned.
{
 const a=make(),c=a.ctx, timers=[];let stats=0,sound=0;
 const fix=fs.readFileSync(path.join(ROOT,'src/js/lan_fix.js'),'utf8');
 assert.ok(!fix.includes('setInterval(labGs.tick,'));
 c.setInterval=(fn,ms)=>{assert.strictEqual(ms,500);timers.push(fn);};
 vm.runInContext(fix.slice(fix.indexOf('if(!globalThis.labLanProbeArmed)'),fix.indexOf('/* 10)')),c);
 assert.strictEqual(timers.length,1);
 c.labLan=a.lan;c.labLanGuestStats={tick(){stats++;}};c.labSndRep={refreshCN(){sound++;}};
 const background=t=>{a.clock(t);timers[0]();};
 background(9500);c.labBooted=true;a.step(10000);a.step(11000);assert.strictEqual(a.events.net,0);
 background(11000);background(13000);assert.strictEqual(a.events.net,1);
 background(13500);assert.strictEqual(a.events.net,2);
 c.labInMatch=1;background(17000);assert.strictEqual(a.events.net,2);
 c.labInMatch=0;background(17500);assert.strictEqual(a.events.net,3);
 assert.strictEqual(stats,6);assert.strictEqual(sound,6);assert.strictEqual(a.events.scan.length,0);
}
let checks=0;function check(x,msg){assert.ok(x,msg);checks++;}
function started(a){a.step(10000,'scan|');a.servers(['Host A','mp_ship','war']);a.step(10250);a.step(10500,'join|0');check(a.events.join.length===0&&a.ctx.labLanPendingJoin,'join arms request without native call');}
// Same hostname on another map is not the selected room; delayed scan result joins only the exact identity on the scan tick.
{const a=make();started(a);a.step(10750);check(a.events.join.length===0,'wait for fresh scan');
 a.servers(['Host A','mp_other','war']);a.step(11000);check(a.events.join.length===0&&a.ctx.labLanPendingJoin,'same name on another map cannot join');
 a.servers(['Host B','mp_ship','war']);a.step(11250);check(a.events.join.length===0&&a.ctx.labLanPendingJoin,'another hostname cannot join');
 a.servers(['Host A','mp_ship','war']);a.step(11500);check(a.events.join.length===1&&a.events.prep.length===1&&!a.ctx.labLanPendingJoin,'fresh exact record invokes join once');}
// readServers substitutes 'LAN Host' for a missing hostname; that fallback is not an identity.
{const a=make();a.step(10000,'scan|');a.servers(['','mp_ship','war']);a.step(10250);a.step(10500,'join|0');check(!a.ctx.labLanPendingJoin&&a.events.join.length===0,'unnamed room cannot arm a join');}
// Two indistinguishable rooms must never pick an arbitrary index.
{const a=make();started(a);a.servers(['Host A','mp_ship','war'],['Host A','mp_ship','war']);a.step(11000);check(a.events.join.length===0&&a.events.ambiguous.length===1&&!a.ctx.labLanPendingJoin,'duplicate identity is ambiguous');}
// lanSession may return true with an empty packet; that must not reach lanJoin or cleanup.
{const a=make();started(a);a.session('zero');a.servers(['Host A','mp_ship','war']);a.step(11000);check(a.events.join.length===0&&a.events.prep.length===0&&a.ctx.labLanPendingJoin,'empty session stays pending');
 a.session('good');a.step(11500);check(a.events.join.length===1&&a.events.prep.length===1,'non-empty session retries on a later tick');}
// Cleanup failure never calls join. Already in the same party never calls join.
{const a=make();started(a);a.prep({ok:false});a.servers(['Host A','mp_ship','war']);a.step(11000);check(a.events.join.length===0&&!a.ctx.labLanPendingJoin,'prep failure aborts');}
{const a=make();started(a);a.prep({ok:true,same:1});a.servers(['Host A','mp_ship','war']);a.step(11000);check(a.events.join.length===0&&!a.ctx.labLanPendingJoin,'same party does not invoke join');}
// Timeout uses the same scan tick, rather than leaving a request behind the early scan return.
{const a=make();started(a);a.step(18750);check(!a.ctx.labLanPendingJoin&&a.events.join.length===0,'deadline clears request');}
// A new scan and host intent both cancel an older join.
{const a=make();started(a);a.step(10750,'scan|');check(!a.ctx.labLanPendingJoin,'scan supersedes pending');a.servers(['Host A','mp_ship','war']);a.step(11000);check(a.events.join.length===0,'cancelled request cannot late-join');}
{const a=make();started(a);a.servers(['Host A','mp_ship','war']);a.ctx.globalThis.labLanHostWanted=true;a.step(10750);check(!a.ctx.labLanPendingJoin&&a.events.join.length===0,'host intent cancels pending');}
{const a=make();started(a);a.servers(['Host A','mp_ship','war']);a.ctx.globalThis.labInMatch=1;a.step(10750);check(!a.ctx.labLanPendingJoin&&a.events.join.length===0,'in-match boundary cancels pending');}
// The engine reports a 0/1 bool in w0. Even a nonzero even return is not a valid session.
{const a=make();started(a);a.session('two');a.servers(['Host A','mp_ship','war']);a.step(11000);check(a.events.join.length===0&&a.events.prep.length===0&&a.ctx.labLanPendingJoin,'low bit is required for session validity');}
function auto(a,time,address){a.step(time,'joinip|'+(address||'192.168.1.2'));}
// A joinip scan waits for one candidate and shares the exact same session/cleanup validation.
{const a=make();auto(a,10000);a.servers(['Room','mp_ship','war']);a.step(10300);check(a.events.join.length===1&&a.events.prep.length===1,'single autoIp candidate joins through validated helper');}
{const a=make();auto(a,10000);a.session('two');a.servers(['Room','mp_ship','war']);a.step(10300);check(a.events.join.length===0&&a.events.prep.length===0,'autoIp rejects even session return');a.session('good');a.step(10800);check(a.events.join.length===1,'autoIp retries valid session on tick');}
{const a=make();auto(a,10000);a.servers(['A','mp_ship','war'],['B','mp_ship','war']);a.step(10300);check(a.events.join.length===0,'multiple autoIp candidates never join');a.servers(['A','mp_ship','war']);a.step(11000);check(a.events.join.length===0,'ambiguous autoIp request is cleared');}
{const a=make();auto(a,10000);a.prep({ok:false});a.servers(['Room','mp_ship','war']);a.step(10300);check(a.events.join.length===0,'autoIp cleanup failure does not join');a.prep({ok:true});a.step(11000);check(a.events.join.length===0,'failed autoIp request is cleared');}
{const a=make();auto(a,10000);a.step(15000);a.servers(['Room','mp_ship','war']);a.step(15500);check(a.events.join.length===0,'autoIp expires before a later response');}
{const a=make();auto(a,10000);a.ctx.globalThis.labLanHostWanted=true;a.servers(['Room','mp_ship','war']);a.step(10300);a.ctx.globalThis.labLanHostWanted=false;a.step(11000);check(a.events.join.length===0,'host intent cancels autoIp');}
{const a=make();auto(a,10000);a.ctx.globalThis.labInMatch=1;a.servers(['Room','mp_ship','war']);a.step(10300);a.ctx.globalThis.labInMatch=0;a.step(11000);check(a.events.join.length===0,'match start cancels autoIp');}
{const a=make();auto(a,10000);a.servers(['Room','mp_ship','war']);a.step(10250);a.step(10500,'join|0');check(a.ctx.labLanPendingJoin&&a.events.join.length===0,'explicit selection replaces autoIp');a.ctx.globalThis.labLanPendingJoin=null;a.servers(['Room','mp_ship','war']);a.step(11500);check(a.events.join.length===0,'old autoIp cannot join after explicit selection');}
{const a=make();auto(a,10000);a.servers(['Room','mp_ship','war']);a.step(10250,'scan|');a.servers(['Room','mp_ship','war']);a.step(11000);check(a.events.join.length===0,'scan cancels autoIp');}
// Cancel wins over an answer already visible to this tick, via either entry point.
for(const list of [true,false]){
 const a=make();if(list){a.step(10000,'scan|');a.servers(['A']);a.step(10250);a.step(10500,'join|0');}else auto(a,10500);
 a.servers(['A']);a.step(11000,'cancel|');a.step(13000);
 assert.strictEqual(a.events.prep.length,0);assert.strictEqual(a.events.join.length,0);
 assert.ok(a.events.snapshots.at(-1).includes('st.joinBusy=false;st.joinAck='));
}
// A submitted request survives a Lua reset, but cannot be submitted again by re-entering the page.
{const a=make();auto(a,10000);a.servers(['A']);a.step(10300);a.lan.resetVm();auto(a,14000);a.step(14700,'cancel|');
 assert.ok(a.events.snapshots.at(-1).includes('st.joinBusy=true'));assert.strictEqual(a.events.join.length,1);
 assert.strictEqual(a.events.scan.length,1);a.step(22400);assert.ok(a.events.snapshots.at(-1).includes('st.joinBusy=false'));
 auto(a,24000);a.servers(['A']);a.step(24500);assert.strictEqual(a.events.join.length,2);}
for(const key of ['labInMatch','labLanSession']){
 const a=make();auto(a,10000);a.ctx[key]=key==='labInMatch'?1:{guest:true};a.servers(['A']);a.step(10400);auto(a,12000);a.step(13000);
 assert.strictEqual(a.events.prep.length,0);assert.strictEqual(a.events.scan.length,1);
}
{const a=make();auto(a,10000);a.servers(['A']);a.step(10300);a.ctx.labLanSession={guest:true};a.step(10600);
 assert.ok(a.events.snapshots.at(-1).includes('st.joinBusy=false'));assert.ok(a.events.snapshots.at(-1).includes('st.lanGuest=1'));}
// A row can be replaced between its paint and click. Never reinterpret that click as the new room.
{const a=make();a.step(10000,'scan|');a.servers(['A']);a.step(10250);const key=a.lan.info().servers[0].choice;
 a.servers(['A','mp_ship','dom']);a.step(10500);a.step(11000,'join|0|'+key);a.servers(['A','mp_ship','dom']);a.step(12000);
 assert.strictEqual(a.events.prep.length,0);assert.strictEqual(a.events.scan.length,2);}
{const a=make();a.step(10000,'scan|');a.servers(['A']);a.step(10250);a.servers();a.step(10500,'join|0');a.servers(['B'],['A']);a.step(11000);
 assert.strictEqual(a.events.join.length,1);}
for(const n of [0,1]){const a=make();a.events.fail=n;a.step(10000);a.events.fail=-1;a.step(11000);a.step(12000);assert.strictEqual(a.events.snapshots.length,2);}
{const a=make();delete a.ctx.labLanJoinPrepare;auto(a,10000);a.servers(['A']);a.step(10300);assert.strictEqual(a.events.join.length,0);}
// Execute the shipping prepare function with a slot invalidated synchronously by leave.
{
 const fix=fs.readFileSync(path.join(ROOT,'src/js/lan_fix.js'),'utf8');
 const old={},fresh={isNull:()=>false};let current=old,leaves=0,checks=0;
 old.isNull=()=>false;
 const c={labLjStat:{left:0,same:0},labLjPartySlot:{readPointer:()=>current},labLjMe:()=>1,
  labLjInParty(p){checks++;assert.strictEqual(p,current);return p===old?1:0;},labLjSameParty:()=>0,
  labLjMk(){},labLjReason:{readU64:()=>0},labLjLeave(){leaves++;current=fresh;},log(){},
  Memory:{alloc:()=>({writeByteArray(){},writeU64(){}})}};
 vm.runInNewContext(fix.slice(fix.indexOf('globalThis.labLanJoinPrepare=function(rec)'),fix.indexOf(' }catch(e){try{log(\'wzm-lan\',{msg:\'join cleanup install failed:')),c);
 assert.strictEqual(c.labLanJoinPrepare({}).ok,true);assert.strictEqual(leaves,1);assert.strictEqual(checks,2);
}
console.log('OK '+checks+' LAN join tick checks');
