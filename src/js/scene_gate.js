/* scene_gate.js — P0-3: scene_gate@0x134febc 的 JS onEnter/onLeave 换成 CModule.
 * 证据 static: unpacked/harness/baseline.js:2201-2204 (只在 returnAddress==base+0x1f64688,
 * x0 low32==0, x1 low32==0x2000 时于 onLeave 把返回值替换为 1); 调用点 0x1f64410←0x144a248.
 * baseline 在当前脚本更后面的位置才定义 globalThis.lab310SceneGate, 所以必须 setTimeout(0) 等它.
 * 先 attach 新 C hook 再 detach 旧 JS hook; 两者并存的极小窗口内行为相同. 新 hook/cm/ra 槽挂在
 * globalThis.lab310SceneGateC 上保活 (CModule 代码页与 Memory.alloc 都会被 GC 回收). */
if(!globalThis.lab310SceneGateC){
 setTimeout(function(){
  if(globalThis.lab310SceneGateC)return;
  var old=globalThis.lab310SceneGate;
  if(!old){log('scene-gate-c',{skip:'no-old-hook'});return;}
  try{
   var b=Process.getModuleByName('libgame.so').base;
   var ra=Memory.alloc(8);ra.writePointer(b.add(0x1f64688));
   var cm=new CModule(`/*__C_INCLUDE__:scene_gate.c__*/`,{sg_ra:ra});
   var hook=Interceptor.attach(b.add(0x134febc),{onEnter:cm.scene_gate_enter,onLeave:cm.scene_gate_leave});
   globalThis.lab310SceneGateC={cm:cm,hook:hook,ra:ra};
   try{old.detach();}catch(e){log('scene-gate-c',{detach:String(e&&e.message||e).slice(0,120)});}
   globalThis.lab310SceneGate=hook;
   log('scene-gate-c',{replaced:true});
  }catch(e){log('scene-gate-c',{error:String(e&&e.message||e).slice(0,160)});}
 },0);
}
