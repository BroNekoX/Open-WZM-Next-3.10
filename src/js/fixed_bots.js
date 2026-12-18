/* fixed_bots.js —— 「固定人机」：多人模式里冻结人机的移动/按键输入。
 *
 * 本地对局页「对局」子的开关写 globalThis.labCombatCfg.freezeBots。0x4070b64 是每条
 * bot usercmd 的入口（同一地址在 baseline installBattleRoyaleBotWeapons / 第三人称里已用），
 * args[0]=客户端实体（readS16()=clientNum：0 是本地玩家），args[1]=0x258 字节 usercmd。
 * 只对 1..63 的人机清 buttons / cmd+0xf4 前移 / cmd+0xf5 侧移；这些字段的语义来自
 * src/native/cmodule/br_director.c:571,618-620,731，只清输入，不改速度/AI。
 * 覆盖 BattleRoyale 与其它多人模式的分界：lab310MatchMap 是 BR 两张图就跳过。
 */
(function(){
 if(globalThis.labFixedBotsArmed)return;
 globalThis.labFixedBotsArmed=1;
 const base=Process.getModuleByName('libgame.so').base;
 const st={armed:true,frozen:0};
 globalThis.labFixedBots=st;
 Interceptor.attach(base.add(0x4070b64),{onEnter(args){
  const c=globalThis.labCombatCfg;
  if(!c||!c.freezeBots)return;
  const map=globalThis.lab310MatchMap;
  if(map==='mp_mgl_escape4'||map==='mp_mgl_verdansk')return;
  const id=args[0].readS16();
  if(id<1||id>63)return;
  args[1].writeU64(0);
  args[1].add(0xf4).writeS8(0);
  args[1].add(0xf5).writeS8(0);
  if(!st.frozen){st.frozen=1;log('wzm-fixed-bots',{state:'on',id:id});}
 }});
 log('wzm-fixed-bots',{state:'armed'});
})();
