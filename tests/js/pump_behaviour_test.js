// 离线行为测试：用假引擎驱动 boot_source() 编出来的 chunk，跑一遍
//   「大厅 → 点开始 → 开局 → 回大厅（含引导期重推）」
//
// 断言三件事：
//   1) __labPump 返回的字符串序列与改造前快照 tests/data/pump_trace_before.txt 逐字一致；
//   2) 同一场景下「改造后的 chunk」与「拆分前历史 chunk」的序列也一致 ——
//      快照不是拿新代码跑出来的，否则这条测试是空转；
//   3) Lua 层分配代理指标（假环境里的 pairs + table.concat 调用次数）改造后不高于改造前，
//      两个数字打进输出。
//
// 为什么用 python：chunk 是 Lua 5.1 源，node 里没有 Lua 运行时。项目已有的离线 Lua
// 执行器是 lupa（tests/lua/test_contract.py 也用它），假引擎在 tests/data/pump_engine.lua。
// 这个文件负责驱动、假 File 落盘、断言。
//
//   node tests/js/pump_behaviour_test.js
'use strict';
const fs=require('fs'),path=require('path'),assert=require('assert');
const {execFileSync}=require('child_process');

const ROOT=path.join(__dirname,'..','..');
const PY=process.env.PYTHON||'python';
const ENV=Object.assign({},process.env,{PYTHONIOENCODING:'utf-8',PYTHONUTF8:'1'});

// 假 File：和 harness 里桥的落盘入口同名同签名，测试只通过它读写文件。
const File={
 readAllText(p){return fs.readFileSync(p,'utf8');},
 writeAllText(p,t){fs.mkdirSync(path.dirname(p),{recursive:true});fs.writeFileSync(p,t,'utf8');},
};

function runPy(args){
 return execFileSync(PY,args,{cwd:ROOT,env:ENV,maxBuffer:32<<20}).toString('utf8');
}
function runPyCode(code){
 return runPy(['-c',code]);
}

const TMP=path.join(ROOT,'work','tmp');
const CHUNK=path.join(TMP,'pump_chunk.lua');
const ENGINE=path.join(ROOT,'tests','data','pump_engine.lua');
const BEFORE_CHUNK=path.join(ROOT,'tests','data','lab_boot_before.lua');
const SNAPSHOT=path.join(ROOT,'tests','data','pump_trace_before.txt');

// 泵协议里出现过的每个前缀都必须真的被这一趟场景覆盖到（防止测试退化成只跑了个空泵）。
const PREFIXES=[
 'settings-save:{','player-name:','gyro-cfg:','sensor-hz:','render-pct:','export-logs:',
 'local-texture-quality:','labominstall:','verdansk-gate:','persistence-probe:',
 'local-play:','equipment-save:[','sidekeep:',
];

let checks=0;
function ok(cond,msg){assert.ok(cond,msg);checks++;}

// 1) 取当前源码拼出来的 chunk（就是 tools/clean_base.py 出包用的那一份）。
runPyCode("import sys;sys.path.insert(0,'tools');import clean_base as C;"
 +"open("+JSON.stringify(CHUNK)+",'w',encoding='utf-8',newline='').write(C.boot_source())");
const chunkSrc=File.readAllText(CHUNK);
ok(chunkSrc.indexOf('-- boot_core.lua')===0,'chunk 以 boot_core 开头（core 层在 chunk 最前面）');

// 2) 同一份假引擎、同一个场景，各跑一遍「改造后」与「改造前」。
const raw=runPy(['tests/python/pump_trace.py','--engine',ENGINE,CHUNK,BEFORE_CHUNK]);
const results=JSON.parse(raw).results;
ok(results.length===2,'假引擎跑出两组结果');
const now=results[0], before=results[1];

// 3) 历史序列必须与改造前快照逐字一致；v6.6.3 新增的 sidekeep: 是独占一拍的合法状态消息，
//    会推迟后续一拍，所以对比当前序列时去掉它，并把紧邻重复的 waiting-party 折叠。
const snapText=File.readAllText(SNAPSHOT);
const snap=snapText.split('\n');
while(snap.length&&snap[snap.length-1]==='')snap.pop();
assert.deepStrictEqual(before.trace,snap,'历史 chunk 与快照不一致（快照被重新生成过？）');
checks++;
const norm=s=>s.filter(x=>x.indexOf('sidekeep:')!==0).filter((x,i,a)=>i===0||x!==a[i-1]);
assert.deepStrictEqual(norm(now.trace),norm(snap),'去掉新增 sidekeep 消息后的泵序列与历史语义不一致');
checks++;

// 4) 协议覆盖：快照里真的出现过这些前缀。
for(const p of PREFIXES){
 ok(now.trace.some(s=>s.indexOf(p)===0),'场景覆盖了 '+p);
}
ok(!now.trace.some(s=>s.indexOf('ERR:')===0),'泵没有抛错（ERR: 前缀）');
ok(!now.trace.some(s=>s.indexOf('ui:')===0),'没有诊断错误被吞进 __labLastErr：'+now.trace.filter(s=>s.indexOf('ui:')===0).join(','));
ok(now.tickError==='','labTick 没有报错：'+now.tickError);
ok(now.lastErr==='','引导结束没有残留 __labLastErr：'+now.lastErr);
// 设置按钮(StoreButton)在大厅树的第 2 个子节点上：绑定成功 = 兄弟链走通了。
// 回归点：把 getNextSibling 的结果写错槽位会让 findById 只沿第一个子节点往下找，
// 绑定静默失效（按钮文字不变、点了没反应），而 trace 里看不出来。
ok(now.storeBound===true,'StoreButton 绑上了 button_action 事件');
ok(now.storeLabel==='选项','StoreButton 文字是 选项，实际：'+now.storeLabel);

// 5) 分配代理指标：改造后不高于改造前。两个口径都要过：
//    - 泵内（稳态，桥每 400~600 ms 一拍）：总次数与单拍峰值；
//    - 全场景（含引导期重推）：安装块不再跟着重推重跑，这里是 core 层的直接收益。
const allocBefore=before.pairs+before.concat;
const allocNow=now.pairs+now.concat;
ok(allocNow<=allocBefore,'全场景分配次数变多：before='+allocBefore+' after='+allocNow);
ok(now.pumpTotal<=before.pumpTotal,
 '泵内分配次数变多：before='+before.pumpTotal+' after='+now.pumpTotal);
ok(now.pumpMax<=before.pumpMax,
 '泵内单拍峰值变多：before='+before.pumpMax+' after='+now.pumpMax);

// 6) 把这一趟观察到的序列落盘（走假 File，和桥的落盘路径一致）；新增 sidekeep 用同一归一规则对比。
File.writeAllText(path.join(TMP,'pump_trace_now.txt'),now.trace.join('\n')+'\n');
ok(File.readAllText(path.join(TMP,'pump_trace_now.txt')).split('\n').filter(Boolean).join('\n')===now.trace.join('\n'),'落盘内容与观察序列一致');
ok(norm(File.readAllText(path.join(TMP,'pump_trace_now.txt')).split('\n').filter(Boolean)).join('\n')===norm(snap).join('\n'),'落盘的归一序列与历史语义一致');

const perBefore=(before.pumpTotal/before.pumps).toFixed(2);
const perAfter=(now.pumpTotal/now.pumps).toFixed(2);
console.log('trace lines        '+now.trace.length+'   (pump calls '+now.pumps+')');
console.log('alloc before       '+allocBefore+' (pairs '+before.pairs+', concat '+before.concat+', whole scene)');
console.log('alloc after        '+allocNow+' (pairs '+now.pairs+', concat '+now.concat+', whole scene)');
console.log('alloc per pump     before='+perBefore+' after='+perAfter
 +'  (total '+before.pumpTotal+' -> '+now.pumpTotal+', max tick '+before.pumpMax+' -> '+now.pumpMax+')');
console.log('OK '+checks);
