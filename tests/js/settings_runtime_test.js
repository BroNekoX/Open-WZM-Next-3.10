// 离线行为测试：把 src/js/settings_runtime.js 当成泵里的那个块，套上假的 Frida 全局
// （Process/Memory 指针模型 + File + log + 定时器）跑起来，验证注册表直写的语义。
//   node tests/js/settings_runtime_test.js
// 覆盖：类型 0/1/5/9、int lo/hi、enum count、latched 只在 lat==cur 时跟写、值没变不写、
//       引擎改回后维持、负值恢复覆盖前的值、0 是真值、节点晚到自动接上、类型不支持不写、
//       节点换代时绝不把上一代 orig 写进新节点、空闲时 tick 不查模块、
//       boot 不被先到的 settings-save 覆盖、labgfx/labfps 共用同一次读盘的 gfx。
'use strict';
const fs = require('fs'), path = require('path'), assert = require('assert');
const SRC = fs.readFileSync(path.join(__dirname, '..', '..', 'src', 'js', 'settings_runtime.js'), 'utf8');
const FPS_SRC = fs.readFileSync(path.join(__dirname, '..', '..', 'src', 'js', 'fps_cap.js'), 'utf8');

const TAB_OFF = 0x626ccd8, TAB_AT = 0x4000, SHIFT = TAB_AT - TAB_OFF;
const TABLE = [...SRC.matchAll(/\{k:'([a-z_]+)',h:'([0-9a-f]+)',b:(0x[0-9a-f]+)\}/g)]
  .map(m => ({ k: m[1], h: m[2], b: Number(m[3]) }));

class Mem {
  constructor(n) { this.u8 = new Uint8Array(n); this.dv = new DataView(this.u8.buffer); }
  u64(o) { return (BigInt(this.dv.getUint32(o + 4, true)) << 32n) | BigInt(this.dv.getUint32(o, true)); }
  w64(o, v) {
    this.dv.setUint32(o, Number(v & 0xffffffffn), true);
    this.dv.setUint32(o + 4, Number((v >> 32n) & 0xffffffffn), true);
  }
}
class U {
  constructor(v) { this.v = v; }
  compare(o) { return this.v === o.v ? 0 : 1; }
  toString(r) { return this.v.toString(r || 10); }
}
class Ptr {
  constructor(m, o) { this.m = m; this.o = o; }
  add(n) { return new Ptr(this.m, this.o + n); }
  isNull() { return this.o === 0; }
  equals(p) { return !!p && p.o === this.o; }
  readPointer() { return new Ptr(this.m, Number(this.m.u64(this.o))); }
  writePointer(p) { this.m.w64(this.o, BigInt(p.o)); return this; }
  readU64() { return new U(this.m.u64(this.o)); }
  readU8() { return this.m.u8[this.o]; }
  writeU8(v) { this.m.u8[this.o] = v & 0xff; return this; }
  readU32() { return this.m.dv.getUint32(this.o, true); }
  writeU32(v) { this.m.dv.setUint32(this.o, v >>> 0, true); return this; }
  readS32() { return this.m.dv.getInt32(this.o, true); }
  writeS32(v) { this.m.dv.setInt32(this.o, v | 0, true); return this; }
  readFloat() { return this.m.dv.getFloat32(this.o, true); }
  writeFloat(v) { this.m.dv.setFloat32(this.o, v, true); return this; }
}

let step = 0;
function ok(name, cond, extra) {
  step++;
  if (!cond) { console.error('FAIL ' + name + (extra !== undefined ? ' ' + JSON.stringify(extra) : '')); process.exit(1); }
  console.log('PASS ' + name);
}
function setVal(mem, off, ty, v) {
  if (ty === 0) mem.u8[off] = v ? 1 : 0;
  else if (ty === 1) mem.dv.setFloat32(off, v, true);
  else mem.dv.setInt32(off, v, true);
}
function getVal(mem, off, ty) {
  if (ty === 0) return mem.u8[off];
  if (ty === 1) return mem.dv.getFloat32(off, true);
  return mem.dv.getInt32(off, true);
}

/* 每个 env 是一份独立的进程内状态：假模块基址、假注册表、假盘、假定时器。 */
function makeEnv(bootGfx) {
  const mem = new Mem(0x200000);
  const logs = [], intervals = [], timeouts = [], NODES = {};
  let reads = 0, baseCalls = 0, nextOff = 0x20000;
  globalThis.Process = { findModuleByName: n => { if (n !== 'libgame.so') return null; baseCalls++; return { base: new Ptr(mem, SHIFT) }; } };
  globalThis.File = { readAllText: () => { reads++; return JSON.stringify({ settings: { gfx: bootGfx } }); } };
  globalThis.log = (tag, o) => logs.push({ tag, o });
  globalThis.uint64 = s => new U(BigInt(s));
  globalThis.setInterval = (fn, ms) => { intervals.push({ fn, ms }); return intervals.length; };
  globalThis.clearInterval = id => { intervals[id - 1] = null; };
  globalThis.setTimeout = fn => { timeouts.push(fn); return timeouts.length; };
  delete globalThis.labGfx; delete globalThis.labGfxArmed; delete globalThis.labGfxBootGfx;
  delete globalThis.labFps; delete globalThis.labFpsArmed; delete globalThis.labFpsPendingGfx;
  const env = {
    mem, logs, intervals, timeouts, NODES,
    reads: () => reads,
    baseCalls: () => baseCalls,
    start() { new Function('status', 'result', SRC)(1, ''); },
    boot() { assert.strictEqual(timeouts.length, 1, 'boot timer queued'); timeouts.shift()(); },
    tick() { assert.ok(intervals[0], 'tick timer'); intervals[0].fn(); },
    state: () => globalThis.labGfx.state(),
    mkNode(key, ty, lo, hi, cur, lat) {
      const e = TABLE.find(x => x.k === key);
      const off = nextOff; nextOff += 0x100;
      mem.w64(off, BigInt('0x' + e.h));
      mem.w64(off + 8, 0n);
      mem.u8[off + 0x15] = ty;
      if (ty === 9) mem.dv.setUint32(off + 0x18, lo >>> 0, true);
      else { mem.dv.setInt32(off + 0x18, lo, true); mem.dv.setInt32(off + 0x1c, hi, true); }
      setVal(mem, off + 0x28, ty, cur);
      setVal(mem, off + 0x38, ty, lat);
      NODES[key] = { off, ty };
      return NODES[key];
    },
    link(key) {
      const e = TABLE.find(x => x.k === key), n = NODES[key];
      mem.w64(TAB_AT + e.b * 8, BigInt(n.off));
      mem.w64(n.off + 8, 0n);
    },
    cur(key) { const n = NODES[key]; return getVal(mem, n.off + 0x28, n.ty); },
    lat(key) { const n = NODES[key]; return getVal(mem, n.off + 0x38, n.ty); },
    setBoth(key, v) { const n = NODES[key]; setVal(mem, n.off + 0x28, n.ty, v); setVal(mem, n.off + 0x38, n.ty, v); },
    lastLog(key) {
      for (let i = logs.length - 1; i >= 0; i--) if (logs[i].o && logs[i].o.key === key) return logs[i].o;
      return null;
    },
  };
  return env;
}

const BOOT = { ao_mode: 0, lighting: 7, shader_quality: 2, smaa_quality: 0, upscale_quality: 4.0, aa_mode: 1 };

/* ================= 场景 1：类型/锁存/越界/恢复/晚到/换代/空闲 ================= */
const ev = makeEnv(BOOT);
ok('表里 12 个键', TABLE.length === 12, TABLE.length);
ev.mkNode('ao_mode', 9, 4, 0, 1, 1); ev.link('ao_mode');
ev.mkNode('lighting', 5, -1, 7, 5, 5); ev.link('lighting');
ev.mkNode('shader_quality', 5, -1, 2, 0, 5); ev.link('shader_quality');
ev.mkNode('smaa_quality', 0, 0, 0, 1, 1); ev.link('smaa_quality');
ev.mkNode('upscale_quality', 1, 0, 0, 2.5, 2.5); ev.link('upscale_quality');
ev.mkNode('engine_upscaler', 9, 5, 0, 0, 0); ev.link('engine_upscaler');
ev.mkNode('aa_mode', 9, 4, 0, 3, 3);          /* 先不 link：测节点晚到 */

ev.start();
ok('定义模块后未读盘', ev.reads() === 0);
ev.boot();
let st = ev.state();
ok('冷启动只读一次盘', ev.reads() === 1, ev.reads());
ok('启动状态 partial（aa_mode 节点还没挂）', st.state === 'partial' && st.missing.join() === 'aa_mode', st);
ok('enum 写 0（0 是真值）', ev.cur('ao_mode') === 0);
ok('int 写 7', ev.cur('lighting') === 7);
ok('int 写 2、锁存值不动（lat 5 != cur 0）', ev.cur('shader_quality') === 2 && ev.lat('shader_quality') === 5);
ok('bool 写 0', ev.cur('smaa_quality') === 0);
ok('float 写 4', ev.cur('upscale_quality') === 4);
ok('写入计数 = 5', st.writes === 5, st.writes);

ev.tick();
st = ev.state();
ok('值没变不重复写', st.writes === 5 && ev.cur('lighting') === 7, st.writes);

ev.link('aa_mode');
ev.tick();
st = ev.state();
ok('节点晚到 -> ready', st.state === 'ready' && ev.cur('aa_mode') === 1, st);

ev.setBoth('ao_mode', 2);
ev.tick();
ok('引擎改回后维持', ev.cur('ao_mode') === 0 && ev.lat('ao_mode') === 0 && ev.state().writes === 7);

const w0 = ev.state().writes;
globalThis.labGfx.apply(Object.assign({}, BOOT, { lighting: 9 }));
ev.tick();
ok('int 越界不写（-2）', ev.cur('lighting') === 7 && ev.lastLog('lighting').result === -2, ev.lastLog('lighting'));
ok('越界不计写入', ev.state().writes === w0);

ev.NODES.engine_upscaler.ty = 3; ev.mem.u8[ev.NODES.engine_upscaler.off + 0x15] = 3;
globalThis.labGfx.apply(Object.assign({}, BOOT, { engine_upscaler: 2 }));
ev.tick();
ok('类型不支持不写（-3）', ev.lastLog('engine_upscaler').result === -3, ev.lastLog('engine_upscaler'));
ev.mem.u8[ev.NODES.engine_upscaler.off + 0x15] = 9; ev.NODES.engine_upscaler.ty = 9;

ev.setBoth('smaa_quality', 1); ev.setBoth('upscale_quality', 1.5);
ev.tick();
ok('bool 维持 0', ev.cur('smaa_quality') === 0);
ok('float 维持 4', ev.cur('upscale_quality') === 4);

globalThis.labGfx.apply({});
ev.tick();
st = ev.state();
ok('负值/缺键 -> idle + 全部恢复', st.state === 'idle' && Object.keys(st.want).length === 0, st);
ok('恢复 ao_mode 1/1', ev.cur('ao_mode') === 1 && ev.lat('ao_mode') === 1);
ok('恢复 lighting 5/5', ev.cur('lighting') === 5 && ev.lat('lighting') === 5);
ok('恢复 shader_quality 0/5（原锁存值）', ev.cur('shader_quality') === 0 && ev.lat('shader_quality') === 5);
ok('恢复 smaa_quality 1/1', ev.cur('smaa_quality') === 1 && ev.lat('smaa_quality') === 1);
ok('恢复 upscale_quality 2.5/2.5', ev.cur('upscale_quality') === 2.5 && ev.lat('upscale_quality') === 2.5);
ok('恢复 aa_mode 3/3', ev.cur('aa_mode') === 3 && ev.lat('aa_mode') === 3);

const baseIdle = ev.baseCalls();
ev.tick();
ok('空闲 tick 不查模块', ev.baseCalls() === baseIdle && ev.state().state === 'idle', ev.baseCalls() - baseIdle);

globalThis.labGfx.apply({ ao_mode: 0 });
ev.tick();
ok('0 照写', ev.cur('ao_mode') === 0 && ev.state().state === 'ready');
globalThis.labGfx.apply({ ao_mode: -1 });
ev.tick();
ok('-1 恢复成覆盖前的 1', ev.cur('ao_mode') === 1 && ev.lat('ao_mode') === 1);

/* 引擎在覆盖后自己改值：不能拿覆盖前的旧原始值把它盖回去 */
globalThis.labGfx.apply({ ao_mode: 0 }); ev.tick();
ev.setBoth('ao_mode', 7);                  /* 模拟设备 profile 迟写 */
globalThis.labGfx.apply({ ao_mode: -1 }); ev.tick();
ok('引擎改过值后不回写旧原值', ev.cur('ao_mode') === 7 && ev.lat('ao_mode') === 7);
ok('跳恢复有日志', ev.lastLog('ao_mode').restoreSkip === 'engine-changed', ev.lastLog('ao_mode'));
globalThis.labGfx.apply({ ao_mode: 1 }); ev.tick();
globalThis.labGfx.apply({ ao_mode: -1 }); ev.tick();
ok('再次覆盖后恢复的是引擎的新值 7', ev.cur('ao_mode') === 7 && ev.lat('ao_mode') === 7);

/* 节点换代：旧 orig 绝不能写进新节点 */
globalThis.labGfx.apply({ ao_mode: 0 });
ev.tick();
ok('换代前 orig 抓到 1/1', ev.cur('ao_mode') === 0);
const oldAo = { off: ev.NODES.ao_mode.off, ty: ev.NODES.ao_mode.ty };
const newAo = ev.mkNode('ao_mode', 9, 4, 0, 9, 9);   /* 同哈希的新节点，值 9/9 */
ev.link('ao_mode');
globalThis.labGfx.apply({});
const logN = ev.logs.length;
ev.tick();
ok('换代后不把旧 orig 写进新节点', getVal(ev.mem, newAo.off + 0x28, newAo.ty) === 9 && getVal(ev.mem, newAo.off + 0x38, newAo.ty) === 9);
ok('换代不记 restore 日志', !ev.logs.slice(logN).some(l => l.o && l.o.key === 'ao_mode' && l.o.restore));
ok('旧节点没被动过', getVal(ev.mem, oldAo.off + 0x28, oldAo.ty) === 0);
globalThis.labGfx.apply({ ao_mode: 2 });
ev.tick();
ok('新 want 写进新节点', getVal(ev.mem, newAo.off + 0x28, newAo.ty) === 2);
globalThis.labGfx.apply({});
ev.tick();
ok('恢复的是新节点覆盖前的 9/9', getVal(ev.mem, newAo.off + 0x28, newAo.ty) === 9 && getVal(ev.mem, newAo.off + 0x38, newAo.ty) === 9);
ok('apply 不读盘', ev.reads() === 1, ev.reads());

assert.strictEqual(globalThis.labGfx.stop(), 'stopped');
ok('stop 后状态 off', ev.state().state === 'off' && !ev.state().timer);
assert.strictEqual(globalThis.labGfx.start(), 'armed');
ok('start 重新挂上', ev.state().timer === true);

/* ================= 场景 2：boot 竞态（settings-save 先到） ================= */
const ev2 = makeEnv({ ao_mode: 0 });
ev2.mkNode('ao_mode', 9, 4, 0, 1, 1); ev2.link('ao_mode');
ev2.start();
globalThis.labGfx.apply({ ao_mode: 2 });          /* 提交先到 */
ok('提交先到：还没读盘', ev2.reads() === 0);
ev2.boot();
ok('提交先到：boot 不读盘', ev2.reads() === 0, ev2.reads());
ev2.tick();
ok('提交先到：boot 不用旧盘覆盖', ev2.cur('ao_mode') === 2 && ev2.state().want.ao_mode === 2);

/* ================= 场景 3：两个消费者共用同一次读盘的 gfx ================= */
const ev3 = makeEnv({ fps_limit: 60, ao_mode: 0 });
const shared = [];
globalThis.labFps = { apply: g => shared.push(g) };
ev3.mkNode('ao_mode', 9, 4, 0, 1, 1); ev3.link('ao_mode');
ev3.start(); ev3.boot();
ok('两个消费者只读一次盘', ev3.reads() === 1, ev3.reads());
ok('labfps 直接收到同一个 gfx 对象', shared.length === 1 && shared[0].fps_limit === 60 && shared[0].ao_mode === 0 && shared[0] === globalThis.labGfxBootGfx);

const ev4 = makeEnv({ fps_limit: 90 });
ev4.start(); ev4.boot();
ok('labfps 尚未定义 -> pending', !!globalThis.labFpsPendingGfx && globalThis.labFpsPendingGfx.fps_limit === 90);
new Function(FPS_SRC)();
ok('fps 从 labgfx 缓存冷启动（不读盘）', globalThis.labFps.target === 90 && ev4.reads() === 1, [globalThis.labFps.target, ev4.reads()]);
ok('fps 消费 pending 后清空', globalThis.labFpsPendingGfx === null);

/* ================= 场景 4：settings-save 的 gfx 交给 labKbm ================= */
const ev5 = makeEnv({ fps_limit: 60, keyboard_mouse: 1, kbm_fire: 62, mouse_sensitivity: 1.5 });
ev5.mkNode('ao_mode', 9, 4, 0, 1, 1); ev5.link('ao_mode');
const kbmGfx = [];
let kbmBoots = 0, kbmStops = 0, kbmArmed = false;
let kbmCfg = { keyboard_mouse: 1, kbm_fire: 62, mouse_sensitivity: 1.5 };
globalThis.labKbm = {
  applySettings(g) { kbmGfx.push(g); Object.assign(kbmCfg, g); return kbmCfg; },
  status() { return { armed: kbmArmed, cfg: kbmCfg }; },
  boot(o) { kbmBoots++; kbmArmed = true; return { ok: true, why: 'ready' }; },
  stop() { kbmStops++; kbmArmed = false; return { ok: true, why: 'off' }; },
};
ev5.start(); ev5.boot();
ok('冷启动把 gfx 交给 labKbm.applySettings',
   kbmGfx.length === 1 && kbmGfx[0] === globalThis.labGfxBootGfx &&
   kbmGfx[0].keyboard_mouse === 1 && kbmGfx[0].kbm_fire === 62, kbmGfx);
ok('键鼠 boot 不在引擎线程同步做（先排队）', kbmBoots === 0, kbmBoots);
const flushKbm = () => { while (ev5.timeouts.length) ev5.timeouts.shift()(); };
flushKbm();
ok('keyboard_mouse=1 且未启动 -> boot 一次', kbmBoots === 1 && kbmArmed, kbmBoots);
globalThis.labGfx.apply({ keyboard_mouse: 1, kbm_fire: 62 });
ok('已启动不重复 boot', kbmBoots === 1, kbmBoots);
ok('settings-save 的 gfx 再次送达 applySettings', kbmGfx.length === 2, kbmGfx.length);
ok('已启动不再排队 boot', ev5.timeouts.length === 0, ev5.timeouts.length);
globalThis.labGfx.apply({ keyboard_mouse: 0 });
ok('停用也不在泵里 detach（先排队）', kbmStops === 0, kbmStops);
flushKbm();
ok('keyboard_mouse=0 -> stop', kbmStops === 1 && !kbmArmed, [kbmStops, kbmArmed]);
ok('关掉后不再 boot', kbmBoots === 1, kbmBoots);

/* 多次 settings-save 同一轮到达时只有一个排队，执行时按最新 cfg 对账。
   修前：已 armed 时 0→1 会先排 stop，后一条看 st.armed 仍 true 不排 boot，最终设置 1 却 off。 */
{
  const evr = makeEnv({ keyboard_mouse: 1 });
  let armed2 = false, boots2 = 0, stops2 = 0, shot = null;
  let cfg2 = { keyboard_mouse: 1 };
  globalThis.labKbm = {
    applySettings(g) { Object.assign(cfg2, g); return cfg2; },
    status() { return { armed: armed2, cfg: cfg2 }; },
    boot(o) { boots2++; armed2 = true; shot = o.settings; return { ok: true, why: 'ready' }; },
    stop() { stops2++; armed2 = false; return { ok: true, why: 'off' }; },
  };
  evr.start(); evr.boot();
  const drain = () => { while (evr.timeouts.length) evr.timeouts.shift()(); };
  drain();
  ok('kbm 队列基准：冷启动 boot 一次', armed2 && boots2 === 1, [armed2, boots2]);
  const gA = { keyboard_mouse: 0 }, gB = { keyboard_mouse: 1, mouse_sensitivity: 2.5 };
  globalThis.labGfx.apply(gA); globalThis.labGfx.apply(gB);
  ok('同轮 0→1 只排一个 kbm timer', evr.timeouts.length === 1, evr.timeouts.length);
  drain();
  ok('已 armed 同轮 0→1 后仍 armed', armed2 && boots2 === 1 && stops2 === 0, [armed2, boots2, stops2]);
  globalThis.labGfx.apply({ keyboard_mouse: 0 });
  globalThis.labGfx.apply({ keyboard_mouse: 1, mouse_sensitivity: 3.5 });
  drain();
  ok('同轮改回 1 不 stop，仍 armed', armed2 && stops2 === 0, [armed2, stops2]);
  globalThis.labGfx.apply({ keyboard_mouse: 0 });
  globalThis.labGfx.apply({ keyboard_mouse: 0 });
  ok('多条 stop 意图合并成一个 timer', evr.timeouts.length === 1, evr.timeouts.length);
  drain();
  ok('keyboard_mouse=0 -> stop 一次', stops2 === 1 && !armed2, [stops2, armed2]);
  globalThis.labGfx.apply({ keyboard_mouse: 0 });
  ok('已停用后相同意图不再排队', evr.timeouts.length === 0, evr.timeouts.length);
  globalThis.labGfx.apply({ keyboard_mouse: 1 });
  globalThis.labGfx.apply({ keyboard_mouse: 0 });
  drain();
  ok('未 armed 时 1→0 不会用旧 gfx boot', boots2 === 1 && !armed2, [boots2, armed2]);
  globalThis.labGfx.apply({ keyboard_mouse: 1, mouse_sensitivity: 4.5 });
  drain();
  ok('最终 1 的 boot 用最新 gfx', armed2 && boots2 === 2 && shot && shot.mouse_sensitivity === 4.5, shot);
}

/* 失败只 log 一次，且不影响 labgfx 自己的设置 */
const ev6 = makeEnv({ keyboard_mouse: 1 });
globalThis.labKbm = {
  applySettings() { throw new Error('boom'); },
  status() { return { armed: false }; },
  boot() { return { ok: false, why: 'no-cmodule' }; },
  stop() {},
};
ev6.start(); ev6.boot();
globalThis.labGfx.apply({ keyboard_mouse: 1 });
globalThis.labGfx.apply({ keyboard_mouse: 1 });
const kbmErrs = ev6.logs.filter(l => l.tag === 'wzm-gfx' && l.o && l.o.kbm === 'error');
ok('applySettings 抛错只 log 一次', kbmErrs.length === 1, kbmErrs);
ok('抛错不影响 labgfx 的状态', ev6.state().state === 'idle');

/* COD20 命中音效开关：缺键默认开；settings-save 立即把 0/1 交给 labsndrep。 */
{
  const ev9 = makeEnv({ fps_limit: 90 });
  const calls = [];
  globalThis.labKbm = undefined;
  globalThis.labSndRep = { setEnabled(v) { calls.push(v); } };
  ev9.start();
  ev9.boot();
  ok('命中音效缺键默认开', calls.length === 1 && calls[0] === true, calls);
  globalThis.labGfx.apply({ hit_sound: 0 });
  ok('命中音效 0 -> 关', calls.length === 2 && calls[1] === false, calls);
  globalThis.labGfx.apply({ hit_sound: 1 });
  ok('命中音效 1 -> 开', calls.length === 3 && calls[2] === true, calls);
  globalThis.labGfx.apply({});
  ok('命中音效缺键再次回落默认开', calls.length === 4 && calls[3] === true, calls);
  delete globalThis.labSndRep;
}

/* 线程优化：boot 不自作主张；settings-save 才立即把 config、local-settings 与运行态一起更新。 */
{
  const ev7 = makeEnv({});
  const calls = [];
  globalThis.labKbm = undefined;
  globalThis.labThreads = {
    apply(v) { calls.push(['apply', v]); },
    persistLocal(v) { calls.push(['local', v]); return true; },
  };
  globalThis.labSetThreadSetting = v => { calls.push(['config', v]); return v; };
  ev7.start(); ev7.boot();
  ok('boot 时 gfx 没有 thread 键 -> 不调度线程优化', calls.length === 0, calls);
  globalThis.labGfx.apply({ thread: 1 });
  ok('settings-save 的 thread 变化排一个定时器', ev7.timeouts.length === 1, ev7.timeouts.length);
  while (ev7.timeouts.length) ev7.timeouts.shift()();
  ok('线程开关按 写 config -> 写 local -> 启停 的顺序落地',
     JSON.stringify(calls) === JSON.stringify([['config', 1], ['local', 1], ['apply', 1]]), calls);
  globalThis.labGfx.apply({ thread: 1 });
  ok('相同 thread 值不重复排定时器', ev7.timeouts.length === 0, ev7.timeouts.length);
  globalThis.labGfx.apply({ thread: 0 });
  while (ev7.timeouts.length) ev7.timeouts.shift()();
  ok('关线程优化同样写盘并停止', calls.slice(-3).every((c, i) => c[0] === ['config', 'local', 'apply'][i] && c[1] === 0), calls);
}
{
  const ev8 = makeEnv({ thread: 1 });
  const calls = [];
  globalThis.labKbm = undefined;
  globalThis.labThreads = {
    apply(v) { calls.push(['apply', v]); },
    persistLocal(v) { calls.push(['local', v]); return true; },
  };
  globalThis.labSetThreadSetting = v => { calls.push(['config', v]); return v; };
  ev8.start(); ev8.boot();
  ok('冷启动 boot() 不拿 local-settings 的 thread 去改运行态', calls.length === 0, calls);
}

/* ================= 场景 5：labInMatch 只由成功的 local-play:started:true 置位 ================= */
{
  const callFps = r => new Function('result', FPS_SRC)(r);
  globalThis.labInMatch = 0; globalThis.labSettingsLua = '';
  callFps('local-play:started:false:boom');
  ok('local-play:started:false 不置对局标记', globalThis.labInMatch === 0, globalThis.labInMatch);
  callFps('local-play:started:true:nil/plan:war');
  ok('local-play:started:true -> labInMatch=1', globalThis.labInMatch === 1, globalThis.labInMatch);
  ok('局内标记追加进下次重建的 Lua', globalThis.labSettingsLua.indexOf('__labInMatch') >= 0, globalThis.labSettingsLua);
  callFps('boot-ok:in-match');
  ok('boot-ok:in-match 不清对局标记', globalThis.labInMatch === 1, globalThis.labInMatch);
  callFps('boot-ok:mp_mgl_rust;lobby=map-choice-ready');
  ok('回大厅 boot-ok:<map> 清对局标记', globalThis.labInMatch === 0, globalThis.labInMatch);
  ok('回大厅撤掉追加的 __labInMatch', globalThis.labSettingsLua.indexOf('__labInMatch') < 0, globalThis.labSettingsLua);
}

console.log('OK ' + step + ' checks');
