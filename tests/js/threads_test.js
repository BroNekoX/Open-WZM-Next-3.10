// 离线行为测试：threads.js 的线程优先级/自适应亲和性。
//   node tests/js/threads_test.js
// 用假 Frida（Process/File/Memory/NativeFunction/定时器）模拟 /proc 与 /sys/devices/system/cpu。
'use strict';
const fs=require('fs'), path=require('path'), assert=require('assert');
const SRC=fs.readFileSync(path.join(__dirname,'..','..','src','js','threads.js'),'utf8');
const CONFIG='/sdcard/Android/data/com.activision.callofduty.wzm310x/files/config.json';
const LOCAL='/data/user/0/com.activision.callofduty.wzm310x/files/local-settings.json';
let checks=0;
function ok(cond,msg){assert.ok(cond,msg);checks++;}
class Ptr{
 constructor(u8,off){this.u8=u8;this.off=off||0;}
 add(n){return new Ptr(this.u8,this.off+n);}
 writeU8(v){this.u8[this.off]=v&255;return this;}
 readU8(){return this.u8[this.off];}
 writeByteArray(a){for(let i=0;i<a.length;i++)this.u8[this.off+i]=a[i]&255;return this;}
}
function maskCpus(p){const out=[];for(let c=0;c<64;c++)if(p.u8[c>>3]&(1<<(c&7)))out.push(c);return out;}
function makeEnv(sched){
 const env={now:900000, niceCalls:[], affCalls:[], logs:[], timeouts:[], intervals:[], renameCalls:[], writes:[],
   threads:new Map(), hz:100, denyNiceBelow:null, config:{sched:!!sched}, localSettings:null, localTmp:null, setThreadCalls:0,
   freqMax:{0:1800000,1:1800000,2:1800000,3:1800000,4:2400000,5:2400000,6:2400000,7:2400000},
   freqMin:{0:300000,1:300000,2:300000,3:300000,4:1000000,5:1000000,6:1000000,7:1000000},
   freqCur:{0:300000,1:300000,2:300000,3:300000,4:1000000,5:1000000,6:1000000,7:1000000}};
 env.add=(id,name,o)=>{o=o||{};const t={id:id,name:name,start:o.start||id*10+1,nice:o.nice===undefined?0:o.nice,
   ticks:o.ticks===undefined?0:o.ticks,cpu:o.cpu===undefined?0:o.cpu,allowed:(o.allowed||[0,1,2,3,4,5,6,7]).slice()};
   env.threads.set(id,t);return t;};
 env.update=(id,o)=>{const t=env.threads.get(id);for(const k in o)t[k]=o[k];};
 const oldNow=Date.now, realNow=oldNow();
 globalThis.File={
  readAllText(p){
   if(p===CONFIG)return JSON.stringify(env.config);
   if(p===LOCAL){if(env.localSettings===null)throw Error('ENOENT');return env.localSettings;}
   let m=/^\/proc\/self\/task\/(\d+)\/stat$/.exec(p);
   if(m){const t=env.threads.get(Number(m[1]));if(!t)throw Error('ENOENT');
    const f=new Array(37).fill('0');f[0]='S';f[11]=String(t.ticks);f[12]='0';f[16]=String(t.nice);f[19]=String(t.start);f[36]=String(t.cpu);
    return t.id+' ('+t.name+') '+f.join(' ')+'\n';}
   m=/^\/proc\/self\/task\/(\d+)\/status$/.exec(p);
   if(m){const t=env.threads.get(Number(m[1]));if(!t)throw Error('ENOENT');return 'Name:\t'+t.name+'\nCpus_allowed_list:\t'+t.allowed.join(',')+'\n';}
   m=/^\/proc\/self\/task\/(\d+)\/comm$/.exec(p);
   if(m){const t=env.threads.get(Number(m[1]));if(!t)throw Error('ENOENT');return t.name+'\n';}
   if(p==='/sys/devices/system/cpu/online')return '0-7\n';
   m=/^\/sys\/devices\/system\/cpu\/cpu(\d+)\/cpufreq\/(cpuinfo_max_freq|scaling_cur_freq|cpuinfo_min_freq|scaling_min_freq|cpuinfo_cur_freq)$/.exec(p);
   if(m){const c=Number(m[1]),k=m[2];
    if(k==='cpuinfo_max_freq'&&env.freqMax[c])return env.freqMax[c]+'\n';
    if(k==='scaling_cur_freq'&&env.freqCur[c])return env.freqCur[c]+'\n';
    if(k==='cpuinfo_min_freq'&&env.freqMin[c])return env.freqMin[c]+'\n';
    throw Error('ENOENT');}
   m=/^\/sys\/devices\/system\/cpu\/cpu(\d+)\/cpu_capacity$/.exec(p);
   if(m){const c=Number(m[1]);if(env.freqMax[c])return env.freqMax[c]+'\n';throw Error('ENOENT');}
   throw Error('ENOENT '+p);
  },
  writeAllText(p,t){env.writes.push([p,t]);if(p===LOCAL+'.tmp')env.localTmp=t;else if(p===LOCAL)env.localSettings=t;}
 };
 globalThis.Memory={alloc(n){return new Ptr(new Uint8Array(n),0);},allocUtf8String(s){return {str:String(s)};}};
 globalThis.NativeFunction=function(sym){
  if(sym==='libc:setpriority')return (which,tid,nice)=>{env.niceCalls.push({tid:tid,nice:nice});
   if(which!==0)return -1;if(env.denyNiceBelow!==null&&nice<env.denyNiceBelow)return -1;
   const t=env.threads.get(tid);if(t)t.nice=nice;return 0;};
  if(sym==='libc:sched_setaffinity')return (tid,size,p)=>{const cpus=maskCpus(p);env.affCalls.push({tid:tid,cpus:cpus});
   const t=env.threads.get(tid);if(t)t.allowed=cpus.slice();return 0;};
  if(sym==='libc:sysconf')return (name)=>name===6?env.hz:-1;
  if(sym==='libc:rename')return (a,b)=>{env.renameCalls.push([a.str,b.str]);
   if(b.str===LOCAL&&env.localTmp!==null){env.localSettings=env.localTmp;env.localTmp=null;}return 0;};
  throw Error('unexpected export '+sym);
 };
 globalThis.Process={
  findModuleByName(n){if(n==='libc.so')return {getExportByName(name){return 'libc:'+name;}};return null;},
  enumerateThreads(){return [...env.threads.values()].map(t=>({id:t.id,name:t.name}));}
 };
 globalThis.labSetThreadSetting=(v)=>{env.setThreadCalls++;env.config.sched=(v===1);return v===1?1:0;};
 globalThis.log=(tag,o)=>env.logs.push({tag:tag,o:o});
 globalThis.setTimeout=(fn,ms)=>{env.timeouts.push(fn);return env.timeouts.length;};
 globalThis.setInterval=(fn,ms)=>{env.intervals.push(fn);return env.intervals.length;};
 globalThis.clearInterval=(id)=>{if(id)env.intervals[id-1]=null;};
 Date.now=()=>env.now;
 delete globalThis.labThrArmed; delete globalThis.labThreads;
 env.boot=()=>{ while(env.timeouts.length)env.timeouts.shift()(); };
 env.realNow=realNow; env.oldNow=oldNow;
 env.restore=()=>{Date.now=oldNow;};
 return env;
}
function load(){new Function(SRC)();}

// 1) 开关关：装载仍补 File.rename，但不启动线程扫描，也不动 nice。
{
 const env=makeEnv(false);env.add(100,'WZM_Main',{nice:-10,ticks:1000,cpu:1});load();env.boot();
 ok(typeof File.rename==='function','File.rename shim installed even when option off');
 ok(File.rename('a','b')===0&&env.renameCalls.length===1,'File.rename shim calls libc rename');
 ok(globalThis.labThreads.status().on===false,'sched=false does not start');
 ok(env.intervals.length===0&&env.niceCalls.length===0,'no timer/nice work when off');
 env.restore();
}

// 2) 开关开：启动扫描、nice 分级、2 次“重负载+小核+性能核空闲”后自适应绑性能核；关掉恢复。
{
 const env=makeEnv(true);
 env.add(100,'WZM_Main',{nice:-10,ticks:1000,cpu:1,start:100});
 env.add(101,'RenderThread',{nice:-10,ticks:2000,cpu:4,start:101});
 env.add(102,'Worker0',{nice:0,ticks:500,cpu:1,start:102});
 env.add(103,'Thread-12',{nice:-8,ticks:300,cpu:1,start:103});
 env.add(104,'Chrome_IOThread',{nice:0,ticks:300,cpu:1,start:104});
 load();env.boot();
 const T=globalThis.labThreads;
 ok(T.status().on===true,'sched=true starts');
 ok(T.status().topo&&T.status().topo.usable===true,'topology usable on 4+4 device');
 ok(env.intervals.length===1,'one interval registered');
 ok(env.threads.get(100).nice===-15&&env.threads.get(101).nice===-15,'frame threads boosted to -15');
 ok(env.threads.get(102).nice===-10&&env.threads.get(103).nice===-10,'workers and Thread-N boosted to -10');
 ok(env.threads.get(104).nice===0,'non-game Chrome thread untouched');
 ok(T.status().raised===4,'four nice changes counted');
 ok(env.affCalls.length===0,'first sample never pins');
 env.now+=2000;env.update(100,{ticks:1060,cpu:1});T.scan();
 ok(env.affCalls.length===0,'one heavy-on-little sample is not enough');
 env.now+=2000;env.update(100,{ticks:1120,cpu:1});T.scan();
 ok(env.affCalls.length===1&&env.affCalls[0].tid===100,'second sample pins WZM_Main');
 ok(env.affCalls[0].cpus.join(',')==='4,5,6,7','pins to performance cores only');
 ok(T.status().activePins===1&&T.status().pinned===1,'pin counted');
 // RenderThread 重负载在小核，但性能核正在高频工作：不应绑核
 for(const c of [4,5,6,7])env.freqCur[c]=2000000;
 env.now+=2000;env.update(101,{ticks:2060,cpu:1});T.scan();
 env.now+=2000;env.update(101,{ticks:2120,cpu:1});T.scan();
 ok(env.affCalls.length===1,'busy performance cores: no pin');
 for(const c of [4,5,6,7])env.freqCur[c]=1000000;
 env.now+=2000;env.update(101,{ticks:2180,cpu:1});T.scan();
 env.now+=2000;env.update(101,{ticks:2240,cpu:1});T.scan();
 ok(env.affCalls.length===2&&env.affCalls[1].tid===101,'idle performance cores: RenderThread pins');
 ok(T.status().activePins===2,'two active pins');
 T.apply(0);
 ok(T.status().on===false&&env.intervals[0]===null,'apply(0) stops and clears timer');
 const restored=env.affCalls.slice(-2).map(x=>x.tid+':'+x.cpus.join(',')).sort().join('|');
 ok(restored==='100:0,1,2,3,4,5,6,7|101:0,1,2,3,4,5,6,7','affinity restored on stop');
  ok(env.threads.get(100).nice===-10&&env.threads.get(101).nice===-10,'stop restores original nice on frame threads');
  ok(env.threads.get(102).nice===0&&env.threads.get(103).nice===-8,'stop restores original nice on workers/Thread-N');
 env.restore();
}

// 3) -15 无权限时回退 -10；已经在 -10 的不假装成功。
{
 const env=makeEnv(true);env.denyNiceBelow=-10;
 env.add(200,'WZM_Main',{nice:0,ticks:100,cpu:1,start:200});
 load();env.boot();
 ok(env.threads.get(200).nice===-10,'nice falls back to -10 when -15 is denied');
 ok(globalThis.labThreads.status().denied===0,'fallback is not counted as denied');
 env.restore();
}

// 4) 旧存档：UI 最后一次操作在 local-settings.thread，config.sched 可能因缺 File.rename 停旧值。
{
 const env=makeEnv(true);
 env.localSettings=JSON.stringify({version:'wzm-1797-settings-v2',settings:{thread:0,gfx:{thread:0,other:7}}});
 env.add(300,'WZM_Main',{nice:-10,ticks:10,cpu:1,start:300});
 load();env.boot();
 ok(globalThis.labThreads.status().on===false,'saved local thread=0 overrides stale config.sched=true');
 ok(env.config.sched===false,'boot syncs config.sched to local choice');
 ok(env.setThreadCalls===1,'boot hands the saved choice to baseline config writer');
 ok(env.threads.get(300).nice===-10,'off leaves nice untouched');
 env.restore();
}

// 5) local thread=1 反向修正 stale config=false；persistLocal 立即改 local-settings 而不丢其它字段。
{
 const env=makeEnv(false);
 env.localSettings=JSON.stringify({version:'wzm-1797-settings-v2',settings:{thread:1,gfx:{thread:1,other:7}}});
 env.add(310,'WZM_Main',{nice:0,ticks:100,cpu:1,start:310});
 load();env.boot();
 ok(globalThis.labThreads.status().on===true,'saved local thread=1 starts scheduler');
 ok(env.config.sched===true,'boot syncs config.sched=true');
 ok(env.threads.get(310).nice===-15,'scheduler applies nice');
 ok(globalThis.labThreads.persistLocal(0)===true,'persistLocal writes atomically');
 const j=JSON.parse(env.localSettings);
 ok(j.settings.thread===0&&j.settings.gfx.thread===0&&j.settings.gfx.other===7,
   'persistLocal updates both thread fields and preserves other fields');
 globalThis.labThreads.apply(0);
 env.restore();
}

console.log('OK '+checks);
