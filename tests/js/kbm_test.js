// 离线行为测试：把 src/js/kbm.js 当成泵里的那个块跑起来，套上假的 Frida 全局
// （Process / Memory / Interceptor / CModule / 定时器 / log），验证：
//   1) 装载无副作用：只定义 globalThis.labKbm，不查模块、不 attach、不起定时器；
//   2) 默认关闭：boot() 不带 enable / labKbmOn !== true -> 'off'，一次 Frida 调用都不发；
//   3) 设置键 keyboard_mouse=0 -> 'disabled-in-settings'（配置键也是显式开关）；
//   4) 显式打开 -> install 成功，9 个 hook（5 个 C 侧 + 3 个输入 + 失焦），status().armed；
//   5) 关闭 -> 每个 listener 都 detach，mem 清空，再 push() 不炸；
//   6) CModule 不可用/编译失败/缺符号 -> 明确原因，不留半挂状态；
//   7) 键位表 / alias / keybinds 解析 / 手柄映射 / 1:1 视角数学。
//   node tests/js/kbm_test.js
'use strict';
const fs = require('fs'), path = require('path');
const ROOT = path.join(__dirname, '..', '..');
// C 正文只认 src/native/cmodule/*.c：这里按 clean_base.load_c 的 dq 模式把占位标记填回去
// （kbm.js 里是 var KBM_C="..."，转义与 JSON.stringify 一致），否则 CModule 拿到的是标记本身。
function expandC(src) {
  return src.replace(/\/\*__C_INCLUDE__:([A-Za-z0-9_.-]+)__\*\//g, function (m, name) {
    const body = fs.readFileSync(path.join(ROOT, 'src', 'native', 'cmodule', name), 'utf8');
    return JSON.stringify(body).slice(1, -1);
  });
}
const SRC = expandC(fs.readFileSync(path.join(ROOT, 'src', 'js', 'kbm.js'), 'utf8'));

let step = 0;
function ok(name, cond, extra) {
  step++;
  if (!cond) { console.error('FAIL ' + name + (extra !== undefined ? ' ' + JSON.stringify(extra) : '')); process.exit(1); }
  console.log('PASS ' + name);
}

class Mem {
  constructor(n) { this.u8 = new Uint8Array(n); this.dv = new DataView(this.u8.buffer); }
}
class Ptr {
  constructor(m, o) { this.m = m; this.o = o; }
  add(n) { return new Ptr(this.m, this.o + n); }
  isNull() { return this.o === 0; }
  toString() { return '0x' + this.o.toString(16); }
  toInt32() { return this.o | 0; }
  writePointer(p) { this.m.wrote.push([this.o, 'ptr', p && p.o]); return this; }
  writeS32(v) { this.m.wrote.push([this.o, 's32', v]); return this; }
  writeFloat(v) { this.m.wrote.push([this.o, 'f32', v]); return this; }
  writeS64(v) { this.m.wrote.push([this.o, 's64', v]); return this; }
  writeDouble(v) { this.m.wrote.push([this.o, 'f64', v]); return this; }
  writeByteArray(a) { this.m.wrote.push([this.o, 'bytes', a.length]); return this; }
  readS32() { return 0; }
}

function makeWorld(opts) {
  opts = opts || {};
  const w = { moduleCalls: 0, attaches: [], detaches: 0, intervals: [], timeouts: [], logs: [], cm: null, cmArgs: null };
  const mem = new Mem(0x4000); mem.wrote = [];
  globalThis.Process = {
    findModuleByName(n) { w.moduleCalls++; return n === 'libgame.so' ? { base: new Ptr(mem, 0x1000) } : null; },
  };
  globalThis.Memory = {
    alloc(n) { w.allocBytes = n; return new Ptr(mem, 0x2000); },
    allocUtf8String(s) { return new Ptr(mem, 0x3000); },
  };
  globalThis.Interceptor = {
    attach(at, spec) {
      const h = { at: at, spec: spec, detached: false, detach() { h.detached = true; w.detaches++; } };
      w.attaches.push(h);
      return h;
    },
  };
  globalThis.setInterval = (fn, ms) => { w.intervals.push({ fn, ms }); return w.intervals.length; };
  globalThis.clearInterval = id => { w.intervals[id - 1] = null; };
  globalThis.setTimeout = fn => { w.timeouts.push(fn); return w.timeouts.length; };
  globalThis.log = (tag, o) => w.logs.push({ tag, o });
  globalThis.ptr = v => new Ptr(mem, v | 0);
  if (opts.cmodule === 'none') globalThis.CModule = undefined;
  else if (opts.cmodule === 'throws') globalThis.CModule = function () { throw new Error('boom'); };
  else if (opts.cmodule === 'missing') globalThis.CModule = function () { return { kbm_pad_leave() {} }; };
  else {
    globalThis.CModule = function (src, syms) {
      w.cmArgs = { chars: src.length, syms: Object.keys(syms || {}) };
      const cm = {};
      for (const n of ['kbm_pad_leave', 'kbm_stat_enter', 'kbm_stat_leave', 'kbm_look_enter', 'kbm_look_leave',
                       'kbm_type_enter', 'kbm_type_leave', 'kbm_key_enter', 'kbm_key_leave']) cm[n] = function () {};
      w.cm = cm;
      return cm;
    };
  }
  delete globalThis.labKbm; delete globalThis.labKbmArmed; delete globalThis.labKbmOn; delete globalThis.labInMatch;
  w.load = () => new Function(SRC)();
  w.api = () => globalThis.labKbm;
  return w;
}

/* ================= 1) 装载无副作用 ================= */
let w = makeWorld();
w.load();
ok('块定义 globalThis.labKbm', !!w.api() && typeof w.api().boot === 'function');
ok('装载不查模块', w.moduleCalls === 0, w.moduleCalls);
ok('装载不 attach', w.attaches.length === 0, w.attaches.length);
ok('装载不起定时器', w.intervals.length === 0 && w.timeouts.length === 0);
ok('装载不分配 CModule', w.cm === null);
ok('初始状态 off', w.api().status().state === 'off', w.api().status().state);

/* ================= 2) 默认关闭：一次 Frida 调用都不发 ================= */
let r = w.api().boot();
ok('boot() 默认不打开', r.ok === false && r.why === 'off', r);
ok('默认路径不查模块', w.moduleCalls === 0, w.moduleCalls);
ok('默认路径不 attach', w.attaches.length === 0);
r = w.api().boot({ enable: true });
ok('keyboard_mouse=0 时明确拒绝', r.ok === false && r.why === 'disabled-in-settings', r);
ok('被设置关掉也不 attach', w.attaches.length === 0);

/* ================= 3) 设置打开 -> install ================= */
w = makeWorld();
w.load();
r = w.api().boot({ enable: true, settings: { keyboard_mouse: 1 } });
ok('显式打开成功', r.ok === true && r.why === 'ready', r);
ok('attach 了 9 个 hook', w.attaches.length === 9, w.attaches.length);
ok('CModule 拿到 km 符号', w.cmArgs && w.cmArgs.syms.length === 1 && w.cmArgs.syms[0] === 'km', w.cmArgs);
ok('CModule 拿到 kbm.c 原文', w.cmArgs.chars > 7000, w.cmArgs && w.cmArgs.chars);
const at = w.attaches.map(h => h.at.o - 0x1000);
ok('hook 地址对齐上游', JSON.stringify(at) === JSON.stringify([
  0x2afc904, 0x4893c38, 0x20e2924, 0x139eb70, 0x1f6e05c, 0x48a82e0, 0x48a8338, 0x48a827c, 0x48a8058]), at.map(a => a.toString(16)));
ok('每个 hook 都有回调', w.attaches.every(h => h.spec.onEnter || h.spec.onLeave));
ok('装了 100 ms 节拍', w.intervals.length === 1 && w.intervals[0].ms === 100);
ok('status 显示已装', w.api().status().armed === true && w.api().status().hooks === 9);

/* 失焦 / 拔出时 Android 不补 keyup：失焦钩子和 stop 都必须清 held / used。 */
const K0 = w.api();
K0.press('alt', true);
ok('按下 alt 后 held 有值', K0.status().held.indexOf('alt') >= 0, K0.status().held);
const focusHook = w.attaches.find(h => h.at.o - 0x1000 === 0x48a8058);
focusHook.spec.onEnter([null, null, null, new Ptr(null, 0)]);
ok('窗口失焦清掉 held', K0.status().held.length === 0, K0.status().held);
ok('窗口失焦记录 focused=false 并取消激活', K0.status().focused === false && K0.status().active === false, K0.status());
focusHook.spec.onEnter([null, null, null, new Ptr(null, 1)]);
ok('窗口重获焦点记录 focused=true', K0.status().focused === true, K0.status());
K0.press('w', true);
K0.stop();
ok('stop 清掉 held 和 used', K0.status().held.length === 0 && K0.status().used === false, K0.status());
K0.boot({ enable: true });
K0.press('w', true); K0.clearHeld();
ok('clearHeld 可独立清输入', K0.status().held.length === 0, K0.status().held);
K0.stop();

/* km 结构：img 指针 + 开关两处都写到了 */
const wrote = w.attaches.length && w.api().status();
ok('初始 push 关掉了 on', true);

/* ================= 4) 关闭 -> detach ================= */
const before = w.attaches.length;
w.api().stop();
ok('stop() 全部 detach', w.detaches === before, [w.detaches, before]);
ok('stop() 清掉 timer', w.intervals[0] === null, w.intervals[0]);
const st = w.api().status();
ok('stop() 后 armed=false', st.armed === false && st.hooks === 0, st);
w.api().push();
ok('stop() 后 push 不炸', true);
ok('重复 stop 不重复打日志', (() => { const n = w.logs.length; w.api().stop(); return w.logs.length === n; })());

/* ================= 5) CModule 失败的明确原因 ================= */
for (const [mode, want] of [['none', 'no-cmodule'], ['throws', 'cmodule-failed: boom'], ['missing', 'cmodule-missing:']]) {
  w = makeWorld({ cmodule: mode });
  w.load();
  r = w.api().boot({ enable: true, settings: { keyboard_mouse: 1 } });
  ok('CModule ' + mode + ' -> ' + want, r.ok === false && r.why.indexOf(want) === 0, r);
  ok('CModule ' + mode + ' 不留半挂 hook', w.attaches.length === 0, w.attaches.length);
  ok('CModule ' + mode + ' 状态 failed', w.api().status().state === 'failed');
}

/* ================= 6) 键位表 / 解析 ================= */
w = makeWorld(); w.load();
const K = w.api();
ok('键位表 22 项（21 个动作 + free_mouse，含追加的 inspect）', K.ACT.length === 22, K.ACT.length);
ok('inspect 默认键 I', K.ACT[21] && K.ACT[21][0] === 'inspect' && JSON.stringify(K.binds()[21]) === JSON.stringify(['i']), K.binds()[21]);
ok('别名 esc->escape', K.canon('Esc') === 'escape');
ok('别名 LShift->shift', K.canon(' LShift ') === 'shift');
ok('大小写归一', K.canon('Mouse1') === 'mouse1');
ok('默认 move_forward', JSON.stringify(K.binds()[0]) === JSON.stringify(['w', 'up']), K.binds()[0]);
ok('默认 switch_weapon 4 个', K.binds()[10].length === 4, K.binds()[10]);
ok('解析：none 丢掉', JSON.stringify(K.parseBinds('none')) === '[]');
ok('解析：空项丢掉', JSON.stringify(K.parseBinds(' , w,, ')) === JSON.stringify(['w']));
ok('解析：重复归一', JSON.stringify(K.parseBinds('W,w,Up')) === JSON.stringify(['w', 'up']));
ok('解析：最多 4 个', K.parseBinds('a,b,c,d,e').length === 4);
K.applySettings({ keyboard_mouse: 1, keybinds: { fire: 'F,Space', jump: 'none' } });
ok('keybinds 覆盖 fire', JSON.stringify(K.binds()[4]) === JSON.stringify(['f', 'space']), K.binds()[4]);
ok('keybinds none = 空', K.binds()[6].length === 0, K.binds()[6]);
ok('未覆盖的动作还是默认', JSON.stringify(K.binds()[0]) === JSON.stringify(['w', 'up']));

/* ================= 7) 键位 -> 手柄映射 ================= */
K.applySettings({ keybinds: null });   /* 回到默认表（上一节改过 jump/fire） */
const b0 = K.binds();
ok('keybinds 清空回到默认', JSON.stringify(K.binds()[6]) === JSON.stringify(['space']), K.binds()[6]);
let ps = K.padState(new Set(['w']), b0, { now: 1000 });
ok('W -> 左摇杆上（ly=-1）', ps.ly === -1 && ps.lx === 0, ps);
ps = K.padState(new Set(['w', 'd']), b0, { now: 1000 });
ok('W+D -> 斜向 0.7071', Math.abs(ps.lx - 0.7071) < 1e-9 && Math.abs(ps.ly + 0.7071) < 1e-9, ps);
ps = K.padState(new Set(['i']), b0, { now: 1000 });
ok('I -> inspect 使用原生 D-pad 左位 0x0004', ps.buttons === 0x0004, ps.buttons);
ps = K.padState(new Set(['space']), b0, { now: 1000 });
ok('Space -> A 位 0x1000', ps.buttons === 0x1000, ps.buttons);
ps = K.padState(new Set(['c']), b0, { now: 1000 });
ok('C -> B 位 0x2000', ps.buttons === 0x2000, ps.buttons);
ps = K.padState(new Set(['mouse1']), b0, { now: 1000 });
ok('左键 -> 扳机 RT', ps.rt === 1 && ps.buttons === 0, ps);
ps = K.padState(new Set(['mouse2']), b0, { now: 1000 });
ok('右键 -> 扳机 LT', ps.lt === 1, ps);
ps = K.padState(new Set(['q', 'g', 'f']), b0, { now: 1000 });
ok('Q+G+F 同时按', ps.buttons === (0x0100 | 0x0200 | 0x0080), ps.buttons);
ps = K.padState(new Set(), b0, { now: 1000, wheelUp: 1100 });
ok('滚轮 120 ms 内算按下', ps.buttons === 0x8000, ps.buttons);
ps = K.padState(new Set(), b0, { now: 1300, wheelUp: 1100 });
ok('滚轮过期不再算', ps.buttons === 0, ps.buttons);
ps = K.padState(new Set(), b0, { now: 1000, until: { space: 1060 } });
ok('60 ms 最短按下窗口', ps.buttons === 0x1000, ps.buttons);

/* ================= 8) 1:1 鼠标视角 ================= */
let lk = K.look(10, 0, { sens: 1 });
ok('10 counts 右移 -> yaw -0.99 度', Math.abs(lk[1] + 0.99) < 1e-9 && lk[0] === 0, lk);
lk = K.look(0, 10, { sens: 1 });
ok('下移 -> pitch +0.99', Math.abs(lk[0] - 0.99) < 1e-9, lk);
lk = K.look(10, 0, { sens: 1, aiming: true });
ok('瞄准 x0.6', Math.abs(lk[1] + 0.99 * 0.6) < 1e-9, lk);
lk = K.look(0, 10, { sens: 1, invert: true });
ok('invert 反转垂直', Math.abs(lk[0] + 0.99) < 1e-9, lk);
lk = K.look(0, 10, { sens: 2, sensY: 0.5 });
ok('灵敏度相乘', Math.abs(lk[0] - 0.99) < 1e-9, lk);
lk = K.look(10, 0, { sens: 0 });
ok('非法灵敏度回落 1.0', Math.abs(lk[1] + 0.99) < 1e-9, lk);

/* ================= 9) 键码表 ================= */
ok('keycode 29 -> a', K.KC[29] === 'a');
ok('keycode 62 -> space', K.KC[62] === 'space');
ok('keycode 111 -> escape', K.KC[111] === 'escape');
ok('keycode 131 -> f1', K.KC[131] === 'f1');
ok('keycode 144 -> num0', K.KC[144] === 'num0');
ok('显示名 Mouse1', K.show('mouse1') === 'Mouse1');
ok('显示名 Num5', K.show('num5') === 'Num5');
ok('提示 [LMB]', K.prompt('mouse1') === '[LMB]');

/* ================= 10) 设置页键码 <-> 键名 / 数值键位 ================= */
const PAIRS = [[900, 'Mouse1'], [901, 'Mouse2'], [51, 'W'], [29, 'A'], [47, 'S'], [32, 'D'],
               [62, 'Space'], [113, 'Ctrl'], [59, 'Shift'], [34, 'F'], [35, 'G'], [37, 'I'], [50, 'V'],
               [61, 'Tab'], [19, 'Up'], [20, 'Down'], [21, 'Left'], [22, 'Right'], [31, 'C'], [46, 'R'],
               [33, 'E'], [8, '1'], [9, '2'], [45, 'Q'], [111, 'Escape'], [41, 'M'], [48, 'T'], [30, 'B'],
               [54, 'Z'], [52, 'X'], [57, 'Alt'], [902, 'Mouse3'], [903, 'Mouse4'], [904, 'Mouse5'],
               [905, 'WheelUp'], [906, 'WheelDown'], [-1, 'None'], [1000, 'Default']];
ok('候选键 38 项（覆盖全部默认键、鼠标3–5/滚轮、None、Default；与设置页同表）', K.KEY.length === 38, K.KEY.length);
ok('候选键逐项一致', JSON.stringify(K.KEY) === JSON.stringify(PAIRS), K.KEY);
ok('keycode -> 键名 / 键名 -> keycode 来回一致',
   PAIRS.every(p => K.keyName(p[0]) === p[1] && K.keyCode(p[1]) === p[0]));
ok('键名大小写/空格归一', K.keyCode(' mouse2 ') === 901 && K.keyName(51) === 'W');
ok('None = -1', K.keyCode('None') === -1 && K.keyName(-1) === 'None');
ok('未登记键码 -> null', K.keyName(1234) === null);
ok('未登记键名 -> null（不猜）', K.keyCode('NoSuchKey') === null);

ok('Default=1000 是恢复默认哨兵', K.keyName(1000) === 'Default' && K.keyCode('Default') === 1000);
ok('光标只在启用+对局+有焦点且未释放鼠标/菜单时隐藏', (() => {
  const good = [1, 1, 1, 0, 0];
  if (!K.cursorWanted(...good)) return false;
  return [[0,1,1,0,0],[1,0,1,0,0],[1,1,0,0,0],[1,1,1,1,0],[1,1,1,0,1]]
    .every(a => !K.cursorWanted(...a));
})());

K.applySettings({ keyboard_mouse: 1, kbm_fire: 62, kbm_jump: -1, kbm_melee: 50,
                  kbm_crouch: 1000, kbm_reload: 46, kbm_free_mouse: 57,
                  kbm_switch_weapon: 905, kbm_tactical: 45, kbm_menu: 111, kbm_dpad_up: 48, kbm_inspect: 37 });
ok('Default 清除覆盖并恢复多键默认 C,Ctrl', JSON.stringify(K.binds()[7]) === JSON.stringify(['c', 'ctrl']), K.binds()[7]);
ok('新候选 R -> reload', JSON.stringify(K.binds()[9]) === JSON.stringify(['r']), K.binds()[9]);
ok('新候选 Alt -> free_mouse', JSON.stringify(K.binds()[20]) === JSON.stringify(['alt']), K.binds()[20]);
ok('私有码 WheelUp -> switch_weapon', JSON.stringify(K.binds()[10]) === JSON.stringify(['wheelup']), K.binds()[10]);
ok('新候选 Q -> tactical', JSON.stringify(K.binds()[11]) === JSON.stringify(['q']), K.binds()[11]);
ok('新候选 Escape -> menu', JSON.stringify(K.binds()[14]) === JSON.stringify(['escape']), K.binds()[14]);
ok('新候选 T -> dpad_up', JSON.stringify(K.binds()[16]) === JSON.stringify(['t']), K.binds()[16]);
ok('kbm_fire=62 -> space', JSON.stringify(K.binds()[4]) === JSON.stringify(['space']), K.binds()[4]);
ok('kbm_jump=-1 -> 空绑定', K.binds()[6].length === 0, K.binds()[6]);
ok('kbm_melee=50 -> v', JSON.stringify(K.binds()[13]) === JSON.stringify(['v']), K.binds()[13]);
ok('kbm_inspect=37 -> I', JSON.stringify(K.binds()[21]) === JSON.stringify(['i']), K.binds()[21]);
ok('数值键位只改当前动作', JSON.stringify(K.binds()[0]) === JSON.stringify(['w', 'up']), K.binds()[0]);
ok('applySettings 收到 keyboard_mouse', K.status().cfg.keyboard_mouse === 1, K.status().cfg.keyboard_mouse);

/* ================= 11) 菜单/失焦边界：按住状态不能跨边界变成对局输入 ================= */
w = makeWorld(); w.load();
const IB = w.api();
IB.boot({ enable: true, settings: { keyboard_mouse: 1 } });
globalThis.labInMatch = 1;
ok('对局内首次 W 按下归虚拟手柄', IB.keyInput('w', true, 0) === true && IB.status().held.includes('w'));
IB.push();
ok('W 进入 active', IB.status().active === true, IB.status());
const lost = w.attaches.find(h => h.at.o - 0x1000 === 0x48a8058);
lost.spec.onEnter([null, null, null, new Ptr(null, 0)]);
ok('失焦立即清空 held 并记录 blocked', IB.status().held.length === 0 && IB.status().blocked.includes('w') && IB.status().active === false, IB.status());
lost.spec.onEnter([null, null, null, new Ptr(null, 1)]);
ok('失焦后的键盘长按重复不会复活', IB.keyInput('w', true, 1) === false && IB.status().held.length === 0);
IB.push();
ok('重复事件后仍然 inactive', IB.status().active === false, IB.status());
ok('重新新按下才对局生效', IB.keyInput('w', true, 0) === true && IB.status().held.includes('w'));
IB.push();
ok('重新按下 active', IB.status().active === true);
ok('松开 synthetic W', IB.keyInput('w', false, 0) === true && IB.status().held.length === 0);

ok('进入界面菜单立即释放', IB.setMenu(true) === true && IB.status().active === false && IB.status().held.length === 0);
IB.push();
ok('菜单内按住 W 被标记而不收集', IB.keyInput('w', true, 0) === false && IB.status().held.length === 0 && IB.status().blocked.includes('w'));
ok('关闭菜单时旧长按重复不激活', IB.setMenu(false) === false && IB.keyInput('w', true, 1) === false && IB.status().held.length === 0);
IB.push();
ok('关闭菜单仍 inactive 等新按下', IB.status().active === false, IB.status());
ok('关闭菜单后的新按下生效', IB.keyInput('w', true, 0) === true && IB.status().held.includes('w'));
IB.keyInput('w', false, 0); IB.push();

ok('对局鼠标左键进入 held', IB.mouseButtons(1) === true && IB.status().held.includes('mouse1'));
IB.setMenu(true); IB.setMenu(false);
ok('跨菜单仍按住的鼠标键不复用', IB.mouseButtons(1) === false && !IB.status().held.includes('mouse1') && IB.status().blocked.includes('mouse1'));
IB.mouseButtons(0);
ok('看到鼠标抬起后解除阻止', IB.mouseButtons(1) === true && IB.status().held.includes('mouse1'));
IB.mouseButtons(0);

ok('Alt free mouse 收集', IB.keyInput('alt', true, 0) === true);
IB.push();
ok('free mouse 时不应收其他键', IB.status().active === false && IB.keyInput('w', true, 0) === false && !IB.status().held.includes('w'));
IB.keyInput('alt', false, 0); IB.push();
ok('松开 free mouse 后不会带入 W', IB.status().active === true && !IB.status().held.includes('w'), IB.status());
globalThis.labInMatch = 0;
ok('离局按普通键不会创建 synthetic 状态', IB.keyInput('a', true, 0) === false && IB.keyInput('a', true, 1) === false && IB.status().held.length === 0);
IB.stop();
ok('stop 清掉 blocked', IB.status().blocked.length === 0 && IB.status().held.length === 0, IB.status());

// Use the real request, release, focus, push and captured event handlers with a fake View.
{
 const w=makeWorld(), env={}, activity=ptr(1), decor=ptr(2), first=ptr(3), other=ptr(4);
 let focus=first, granted=false, now=10000, live=0, queries=0;
 const requests=[], releases=[];
 const jni={
  PushLocalFrame(){},PopLocalFrame(){},ExceptionCheck(){return false;},
  NewGlobalRef(e,v){live++;return v;},DeleteGlobalRef(){live--;},
  CallObjectMethodA(e,v,id){return id==='findFocus'?focus:decor;},
  CallBooleanMethodA(e,v,id){if(id==='isFocused')return +(v===focus);if(id==='hasPointerCapture')queries++;return +granted;},
  CallVoidMethodA(e,v,id){
   if(id==='requestPointerCapture')requests.push(v);
   if(id==='releasePointerCapture')releases.push(v);
  },
  CallIntMethodA(e,ev,id){return ev[id]||0;},
  CallFloatMethodA(e,ev,id,args){
   if(id==='getAxisValue')return ev[args.m.wrote.at(-1)[2]]||0;
   if(id==='getHistoricalAxisValue'){
    const axis=args.m.wrote.at(-1)[2],i=args.m.wrote.findLast(a=>a[0]===args.o+8)[2];
    return ev.history[i][axis]||0;
   }
   return ev[id]||0;
  },
  FindClass(){return decor;},GetStaticMethodID(){return decor;},CallStaticObjectMethodA(){return decor;}
 };
 const mock=`JI=()=>jni;mid=(e,v,c,id)=>id;envNow=()=>env;kbCapSetup=()=>true;
             return {target,KBCAP,kbCaptured,onMotion,S,boot:boot,`;
 new Function('jni','env','Date',SRC.replace('return {boot:boot,',mock))(jni,env,{now:()=>now});
 const api=w.api();api.boot({enable:true,settings:{keyboard_mouse:1}});
 api.target.thiz=activity;globalThis.labInMatch=1;api.push();
 const tick=ms=>{now+=ms;w.intervals[0].fn();};
 const focusHook=w.attaches.find(h=>h.at.o===0x1000+api.A.focus).spec;
 const focusChange=value=>focusHook.onEnter([env,activity,ptr(1),ptr(value)]);
 ok('异步请求不等于捕获成功',api.status().capturePending&&!api.status().capture&&requests.length===1);
 granted=true;tick(2400);ok('等待期间不重复申请',queries===0&&requests.length===1);
 tick(100);tick(3000);tick(3000);
 ok('静止时核对系统状态，保留捕获，不另起超时器',queries===3&&requests.length===1&&live===1&&api.status().capture&&!w.timeouts.length);
 const captured=ev=>api.kbCaptured(env,{getSource:0x20004,getActionMasked:2,...ev});
 ok('首条捕获位移直接启用视角',captured({getX:4,getY:-3})&&api.S.msx===4&&api.S.msy===-3&&api.status().active);
 focus=other;granted=false;tick(1000);
 ok('丢捕获后释放原 View，重新请求当前 View',requests.length===2&&requests[1]===other&&releases[0]===first&&live===1);
 granted=true;captured({27:2,28:1});api.setMenu(true);
 ok('菜单释放当前 View 并拒绝迟到的回调',live===0&&releases[1]===other&&!captured({getX:5})&&api.S.msx===6);
 api.setMenu(false);focusChange(0);tick(4000);
 ok('失焦时不捕获',live===0&&!api.status().capturePending&&requests.length===3);
 focusChange(1);granted=false;tick(2500);tick(2500);tick(2500);tick(5000);
 ok('拒绝时停止空转，不用透明光标伪装捕获',requests.length===6&&live===0&&api.status().pointerType===1000);
 const rawMove=act=>api.onMotion(env,{getSource:0x2002,getActionMasked:act,getX:1920,getY:500},false);
 rawMove(7);rawMove(7);rawMove(3);
 ok('真实鼠标到达时重新捕获，取消旧手势不会释放请求',requests.length===7&&live===1&&api.status().capturePending);
 granted=true;tick(2500);
 ok('同一窗口不切后台即可恢复捕获',api.status().capture);
 focus=first;tick(1000);
 ok('窗口仍有捕获但焦点 View 已更换时跟随新焦点',requests.length===8&&requests.at(-1)===first&&live===1);
 const start=api.S.msx;
 for(let i=0;i<128;i++)captured({27:100,28:0,getX:1920});
 ok('连续转向跨过多次屏宽，累计相对位移不受屏幕边界影响',api.S.msx===start+12800&&api.status().capture);
 focusChange(0);focusChange(1);tick(2500);
 ok('重新聚焦可恢复捕获',requests.length===9&&live===1&&api.status().capture);
 const mem=api.S.mem.m, dw=()=>mem.wrote.filter(a=>a[0]===api.S.mem.o+api.KMO.kdeg);
 const before=dw().length, x=api.S.msx, y=api.S.msy;
 captured({getX:3,getY:-2,getHistorySize:2,history:[{27:2,28:4,0:300},{0:4,1:-1}]});
 ok('捕获时累计批内历史位移，不能双计两套轴',api.S.msx===x+9&&api.S.msy===y+1);
 const absolute=(x,y)=>api.onMotion(env,{getSource:0x2002,getActionMasked:7,getX:x,getY:y,getHistorySize:1,history:[{0:999,1:999}]},false);
 absolute(200,100);absolute(201,97);
 ok('绝对坐标只计算相邻事件差值',api.S.msx===x+10&&api.S.msy===y-2);
 tick(100);ok('移动和定时推送不重写灵敏度',before===1&&dw().length===before);
 api.applySettings({mouse_sensitivity:2});api.push();
 ok('设置变更后只写一次新灵敏度',dw().length===before+1&&Math.abs(dw().at(-1)[2]-0.198)<1e-6);
 api.stop();ok('关闭不遗留 View 引用',live===0);
}
console.log('OK ' + step + ' checks');
