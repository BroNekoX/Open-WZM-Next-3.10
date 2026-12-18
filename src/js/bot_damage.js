/* bot_damage.js —— 多人模式：人机对本地玩家的伤害 ×1.5。
 *
 * 用户指定的产品行为（不是逆向默认）：多人（非 BR 两图）里 attacker clientNum 1..63
 * 打本地玩家时，把 0x40a4a90 的 x5 伤害值乘 1.5。基线 combat 钩子只对 clientNum===0（玩家
 * 输出）乘 c.dmg；本块只改人机指向本地玩家的那一条，避免改到人机互打或其它模式。
 * 只挂已在 runtime 验证过的 0x40a4a90，且 setTimeout(0) 排在基线 prologue 签名检查之后，
 * 不能抢先改写首字（6.6.0 combat-hook-skip 的教训）。本地玩家定位沿用 labCombatState。
 */
(function(){
 if(globalThis.labBotDamageArmed)return;
 globalThis.labBotDamageArmed=1;
 var st={armed:false,multiplier:1.5,applied:0,err:''};
 globalThis.labBotDamage=st;
 var lastLocate=0;
 function isMP(){var m=globalThis.lab310MatchMap; return !!m&&m!=='mp_mgl_escape4'&&m!=='mp_mgl_verdansk';}
 function localState(){
  var q=globalThis.labCombatState;
  if(q&&!q.ok&&Date.now()-lastLocate>1000&&typeof globalThis.labCombatLocate==='function'){
   lastLocate=Date.now();try{globalThis.labCombatLocate();}catch(_){}
  }
  return q;
 }
 setTimeout(function(){
  try{
   var base=Process.getModuleByName('libgame.so').base;
   Interceptor.attach(base.add(0x40a4a90),{onEnter:function(a){
    try{
     if(!isMP()||a[0].isNull()||a[2].isNull())return;
     var id=a[2].readU16(); if(id<1||id>63)return;
     var q=localState(); if(!q||!q.ok)return;
     if(!a[0].equals(q.ent)&&!a[0].equals(q.ps))return;
     var d=a[5].toInt32(); if(d<=0)return;
      var out=Math.round(d*1.5); if(out>2000)out=2000;
     if(out<=0||out===d)return;
     a[5]=ptr(out); st.applied++;
     if(st.applied===1)log('wzm-botdamage',{on:'mp',id:id,before:d,after:out});
    }catch(_){}
   }});
    st.armed=true; log('wzm-botdamage',{armed:true,multiplier:1.5});
  }catch(e){st.err=String(e&&e.message||e).slice(0,160);log('wzm-botdamage',{error:st.err});}
 },0);
})();
