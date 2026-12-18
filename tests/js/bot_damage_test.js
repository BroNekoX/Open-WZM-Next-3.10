// 离线行为测试：bot_damage.js 只对「多人、attacker 1..63 → 本地玩家」的伤害参数 x5 乘 1.5。
'use strict';
const fs=require('fs'), path=require('path');
const ROOT=path.join(__dirname,'..','..');
const SRC=fs.readFileSync(path.join(ROOT,'src','js','bot_damage.js'),'utf8');
let step=0;
function ok(n,c,x){step++;if(!c){console.error('FAIL '+n+(x!==undefined?' '+JSON.stringify(x):''));process.exit(1);}console.log('PASS '+n);}
class NP{constructor(v){this.v=v;} add(n){return new NP((this.v||0)+n);} isNull(){return this.v===0;} readU16(){return this.v;} toInt32(){return this.v|0;} equals(o){return o===this;}}
let hooks=[],timers=[],logs=[];
globalThis.Process={getModuleByName(n){return {base:new NP(0)};}};
globalThis.Interceptor={attach(at,spec){hooks.push({at,spec});}};
globalThis.setTimeout=function(fn){timers.push(fn);return timers.length;};
globalThis.ptr=function(v){return new NP(v);};
globalThis.log=function(tag,o){logs.push({tag,o});};
globalThis.lab310MatchMap='mp_mgl_rust';
const victim=new NP(1);
globalThis.labCombatState={ok:true,ent:victim,ps:victim};
globalThis.labCombatLocate=function(){ globalThis.labCombatState.ok=true; };
new Function(SRC)();
ok('装载只排队不立刻 attach',hooks.length===0&&timers.length===1);
timers.shift()();
ok('安装后 attach 唯一 damage 入口',hooks.length===1&&hooks[0].at.v===0x40a4a90,hooks.map(h=>h.at.v));
const enter=hooks[0].spec.onEnter;
function hit(atk,v,dmg){const args=[v,new NP(0),atk,new NP(0),new NP(0),new NP(dmg)];enter(args);return args[5].v;}
const other=new NP(2);
ok('多人 bot → 本地玩家 40→60',hit(new NP(5),victim,40)===60);
ok('本地玩家 attacker(id 0) 不动',hit(new NP(0),victim,40)===40);
ok('打其它实体 id=5 的伤害不动',hit(new NP(5),other,40)===40);
ok('id 64 不是人机范围',hit(new NP(64),victim,40)===40);
ok('0 伤害保持 0',hit(new NP(5),victim,0)===0);
ok('结果封顶 2000',hit(new NP(5),victim,1500)===2000);
const e4=globalThis.lab310MatchMap; globalThis.lab310MatchMap='mp_mgl_escape4';
ok('BR 重生岛不乘',hit(new NP(5),victim,40)===40);
globalThis.lab310MatchMap='mp_mgl_verdansk';
ok('BR 佛丹斯科不乘',hit(new NP(5),victim,40)===40);
globalThis.lab310MatchMap=e4;
let located=0;const origLoc=globalThis.labCombatLocate;globalThis.labCombatState.ok=false;globalThis.labCombatLocate=function(){located++;globalThis.labCombatState.ok=true;};
ok('未定位时调用一次 labCombatLocate 后仍乘',hit(new NP(7),victim,30)===45&&located===1,located);
globalThis.labCombatLocate=origLoc;
ok('armed/applied 计数',globalThis.labBotDamage.armed===true&&globalThis.labBotDamage.multiplier===1.5&&globalThis.labBotDamage.applied===3,globalThis.labBotDamage);
ok('armed 与首次 applied 日志各一条',logs.filter(x=>x.tag==='wzm-botdamage').length===2,logs);
console.log('OK '+step+' checks');
