'use strict';
// otherwzm records 配装存储（JS 补丁 after）的离线行为测试。
// 用 vm + 假 File / libc.rename 执行 src/harness/patches.json 里的 after 原文，不另写实现。
const fs=require('fs'),path=require('path'),vm=require('vm'),assert=require('assert');
const ROOT=path.join(__dirname,'..','..');
const DOC=JSON.parse(fs.readFileSync(path.join(ROOT,'src','harness','patches.json'),'utf8'));
const P=DOC.patches.find(p=>p.id==='equipment-store-otherwzm-records');
assert.ok(P,'未找到 equipment-store-otherwzm-records');
const SRC=P.evidence.after;
const FILE='/data/user/0/com.activision.callofduty.wzm310x/files/local-equipment.json';
const V1='wzm-1797-equipment-v1',V2='wzm-310-equipment-v2';
function env(files){
 const map=new Map(Object.entries(files||{})); const logs=[]; const ctx={};
 ctx.File={readAllText(p){if(!map.has(p))throw Error('missing '+p);return map.get(p);},
           writeAllText(p,t){map.set(p,String(t));}};
 ctx.Process={getModuleByName(){return {getExportByName(){return 1;}};}};
 ctx.NativeFunction=function(){return function(a,b){
  const from=a&&a.path!==undefined?a.path:a,to=b&&b.path!==undefined?b.path:b;
  if(!map.has(from))return -1; map.set(to,map.get(from)); map.delete(from); return 0;};};
 ctx.Memory={allocUtf8String(s){return {path:s};}};
 ctx.log=(ev,o)=>logs.push([ev,o||{}]);
 ctx.console=console;
 vm.createContext(ctx); ctx.globalThis=ctx; vm.runInContext(SRC,ctx);
 return {ctx,map,logs};
}
function op(path,v,group=4,mode=1){return {group,mode,path,value:v};}
function recs(c){return JSON.parse(c.map.get(FILE));}
let n=0; function ok(x,msg){assert.ok(x,msg);n++;}

// 1) 新文件：保存后立即写成 V1 records，下一次调用同值 noop，不同类型可保存。
{
 const c=env(); const key='a';
 ok(c.ctx.labSaveEquipment(JSON.stringify([op([key],'x')]))==='equipment-save-committed','首次保存');
 const j=recs(c); ok(j.version===V1 && j.records.length===1 && j.records[0].value==='x','V1 文件');
 ok(c.ctx.labSaveEquipment(JSON.stringify([op([key],'x')]))==='equipment-save-noop','相同值 noop');
 ok(c.ctx.labSaveEquipment(JSON.stringify([op([key],1072)]))==='equipment-save-committed','类型更改仍保存');
 ok(recs(c).records.length===1 && recs(c).records[0].value===1072,'同 path 最新值覆盖');
 ok(c.ctx.labEquipmentCount()===1,'equipmentCount 保留');
}

// 2) 不设 3 秒节流：连续两次改不同 path 都必须落盘，后一次把改动放到末尾。
{
 const c=env();
 ok(c.ctx.labSaveEquipment(JSON.stringify([op(['a'],1)]))==='equipment-save-committed','第一改');
 ok(c.ctx.labSaveEquipment(JSON.stringify([op(['b'],2)]))==='equipment-save-committed','第二改未被节流吞');
 const r=recs(c).records.map(x=>x.path[0]); ok(r.join(',')==='a,b','顺序 a,b');
}

// 3) 坏 payload 不抛、不写、原子 keep old。
{
 const c=env(); c.ctx.labSaveEquipment(JSON.stringify([op(['a'],1)]));
 const before=c.map.get(FILE);
 ok(c.ctx.labSaveEquipment('{bad')==='equipment-save-bad','坏 JSON 返回 bad');
 ok(c.map.get(FILE)===before,'坏 payload 不落盘');
}

// 4) 旧 v2 树一次性迁到 V1：number path 保留、$v 也保留、迁移即落盘。
{
 const tree={version:V2,groups:{'4':{'1':{a:{'$v':0,b:7},squadMembers:{killstreakSetups:{'0':{killstreak:'uav'}}}}}}};
 const c=env({[FILE]:JSON.stringify(tree)});
 ok(c.logs.some(x=>x[0]==='equipment-migrated'),'有 migration log');
 const j=recs(c); ok(j.version===V1,'迁移后是 V1');
 ok(j.records.length===3,'3 个叶子（$v+child+0 子叶）');
 const got=new Set(j.records.map(x=>JSON.stringify(x.path)));
 ok(got.has(JSON.stringify(['a'])) && got.has(JSON.stringify(['a','b'])),'$v 与子键都保留');
 ok(got.has(JSON.stringify(['squadMembers','killstreakSetups',0,'killstreak'])),'0 仍是数字');
 ok(c.ctx.labSavedEquipmentLua.includes('"squadMembers","killstreakSetups",0,"killstreak"'),'literal 已刷新');
}

// 5) 主文件坏时读 .bak（v1 reader 自带）。
{
 const good=JSON.stringify({version:V1,records:[op(['a'],'frombak')]});
 const c=env({[FILE]:'{bad', [FILE+'.bak']:good});
 ok(c.ctx.labSavedEquipmentLua.includes('frombak'),'坏主文件回退 .bak');
}

console.log('OK '+n);