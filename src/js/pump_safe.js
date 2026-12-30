/* runtime: docs/PUMP-SAFE.md. Keep only one dispatch owner on WZM_Main. */
(function(){
  'use strict';
  const S = globalThis.labPumpSafe || (globalThis.labPumpSafe = {});
  if (S.armed) return;
  S.armed = false; S.due = 0; S.errors = 0; S.lastError = ''; S.mode = 'wzm-main-frame-end';
  const base = Process.getModuleByName('libgame.so').base;
  const state = Memory.alloc(32), calls = state.add(8), last = state.add(16), enabled = state.add(24);
  state.writeU64(0); calls.writeU64(0); last.writeU64(0); enabled.writeU64(0);
  Object.defineProperties(S, {
    calls: {enumerable:true, configurable:true, get:function(){ return Number(calls.readU64()); }},
    lastDue: {enumerable:true, configurable:true, get:function(){ return Number(last.readU64()); }},
    deadline: {enumerable:true, configurable:true, get:function(){ return Number(state.readU64()); }}
  });
  const pump = new NativeCallback(function(L){
    S.due++;
    try { labPumpAt(L); }
    catch (e) { S.errors++; S.lastError = String(e && e.stack || e).slice(0, 200); }
    return labFrameDelay;
  }, 'uint', ['pointer']);
  try {
    const cm = new CModule(`/*__C_INCLUDE__:pump_safe.c__*/`, {
      frame_state:state, frame_ui:base.add(0xb7e0958), frame_pump:pump,
      frame_field:base.add(0x47dd3f4), frame_call:base.add(0x47ded18),
      frame_clock:Process.getModuleByName('libc.so').getExportByName('clock_gettime')
    });
    /* The native callback, C text and external storage must outlive the listener. */
    Object.defineProperty(S, 'native', {value:{cm:cm,state:state,pump:pump}, configurable:true});
    S.invoke = new NativeFunction(cm.frame_invoke,'int',['pointer','pointer']);
    S.hook = Interceptor.attach(base.add(0x144c29c), {onLeave:cm.frame_leave});
  } catch (e) {
    S.lastError = String(e && e.stack || e).slice(0, 200);
    log('pump-safe-install-error', {error:S.lastError});
    return;
  }
  S.armed = true;
  enabled.writeU64(1);
  log('pump-safe-armed', {mode:S.mode,site:'0x144c29c',native:true});
})();
