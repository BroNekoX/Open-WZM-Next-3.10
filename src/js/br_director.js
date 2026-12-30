// 战区机器人导演 + humanbots。C 正文见 br_director.c，偏移证据见 docs/reverse/BR-C-OFFSETS.md 与 BR-DIRECTOR-INTEGRATION.md。
// 硬约束：init() 前先过 offset guard；0x40789c0 的 hook 由集成方先 attach 新 hook 再 detach 旧网格 hook；
// 三块 JS 内存 config/brd_mx/brd_st 有固定大小，CModule 数据段只读；brd_nodes 缓存最多陈旧 200ms，
// 2.5s 决策和 20s 设置重下发不得缩短。观感阈值与 humanbots 参数是 hypothesis（默认可关），不是已验证事实。
// [goalq] 目标只能在服务器线程设：C 侧入队，本文件在 0x2e7ee64 onEnter 里落地（brd_goals_enter），
// 因此 init 里这条 attach 是必需项 —— 挂不上就整块 init 失败，让集成方保留网格投放，不留半装状态。
globalThis.labBrDirector = (function () {
/* ---- 原始 C 源码（work/tmp/foreign_new/brd.txt，734 行，逐字节照抄）---- */
const BRD_C = `/*__C_INCLUDE__:br_director.c__*/`;

/* ---- 偏移表：在 ref/libs/libgame.so 上 static 确认过的首字（docs/reverse/BR-C-OFFSETS.md）----
   'code' 第三项 = 函数首字（小端 u32），init 时逐条核对；'data' 在 .bss / 运行时填，文件里没有字节可核，
   由 C 侧自己的有效性判断兜底（例如 brd_nodes 对 count / array 的检查）。 */
const CODE = [
 ['per_client_frame', 0x40789c0, 0xa9ba7bfd],  // brd_on_enter 挂点（集成方持有 hook）
 ['goal_drain',       0x2e7ee64, 0xa9be7bfd],  // [goalq] brd_goals_enter 挂点：服务器帧里把等待中的脚本队列跑掉的函数
 ['bot_think',        0x4070928, 0xd10203ff],  // 死亡掉落 brd_drop_enter / 升级枪 brd_upgrade_ok 的询问点
 ['goal',             0x2210f9c, 0xd10243ff],  // brd_goal
 ['clear',            0x21e9e14, 0xd10183ff],  // brd_clear
 ['skill_set',        0x21ef5d8, 0xa9bd7bfd],  // botsetdifficultysetting（逐 bot 的 AI 设置表）
 ['user_command',     0x21efd58, 0xd105c3ff],  // hb_enter / hb_leave 挂点（每 bot 每帧 command）
 ['teleport',         0x407ff18, 0xa9bd7bfd],  // brd_teleport
 ['weapon_map',       0x3f97164, 0x90052b68],  // 武器表（升级枪 / 掉落用）
 ['drop_weapon',      0x40ae340, 0xd10383ff],  // Drop_Weapon
 ['set_origin',       0x3fcb1a8, 0xb9401408],  // G_SetOrigin
 ['weapon_class',     0x46c5720, 0xa9bd7bfd],  // 武器类判定
 ['circle_a',         0x4359fd4, 0xd10143ff],  // 安全圈实现 A
 ['circle_b',         0x435a108, 0xd10203ff],  // 安全圈实现 B
];
const DATA = [
 ['level_time',        0x5657e08],  // level +0x74 = 服务器时间（C 的 br_now）
 ['path_nodes',        0x5657f30],  // 路径点表 G：+8 count / +0x10 array / stride 0xc8 / origin +0x20
 ['circle_slot',       0x56581f0],  // *(*(这里)) = 圈对象
 ['client_slots',      0x5657e70],  // client 表（client +0x6b0 -> bot）
 ['entity_array',      0x56579d0],  // 实体数组（stride 0x6d8，ps +0x168）
 ['weapon_defs',       0x56579c8],  // 武器 def 表（def +0x38 = 世界模型）
 ['server_maxclients', 0x5657ea0],  // 服务器 client 槽数
 ['weapon_map_limit',  0x5657ea8],  // 武器表上限（u16）
 ['catalog_limit',     0xe0aabd0],  // 武器 id 上限（u32）
 ['cg_flag',           0xebe03e8],  // 圈实现二选一：+0x28 bit0
];
const HB_DEFAULT = {on: 1, sprint: 1, jump: 8, crouch: 7, fire: 0, cal: 0, aim: 1, move: 1, aggr: 1, combat: 15};
const HB_KEYS = ['on', 'sprint', 'jump', 'crouch', 'fire', 'cal', 'aim', 'move', 'aggr'];   // -> hb_cfg[0..8]
const EVENT_BATCH = 40, EVENT_WORDS = 10;
const MAXC = 120, STATE = 262144, MXD = 64;   /* STATE = brd_st 的 JS 缓冲（C 侧 brd_state_size() 必须 ≤ 它）。
   [goalq] 加了 gq[256] + gr[256] 两个 BrGoal 数组（2 × 256 × 32 B = 16 KiB）；原 131072 仍然够，但按上游取
   262144 留出余量：C 侧只读数据段，结构体再长一点不会踩到别的对象。测试 test_br_director_goalq.py 钉住这一对值。 */
const WHY = ['drop', 'skydive', 'jump where the aircraft was', 'regroup next to its squad human'];
const PROP = {exceptions: 'propagate'};   // 老外对 brd_circle_tick 的 NativeFunction 用这个

const M = {cm: null, base: null, mxp: null, evp: null, stp: null, cfgp: null, size: 0,
            srv: -1, srvAt: 0, n: {}, onlineLast: '', hb: null, hbHook: null, dropHook: null, goalHook: null,
            ck: null, keep: [], FN: {}};
 let LOG = null;

 function log(o) {
  if (LOG) { try { LOG(o); return; } catch (e) { LOG = null; } }
  try { if (typeof globalThis.log === 'function') globalThis.log('br-director', o); } catch (e) {}
 }
 function base() {
  const m = Process.findModuleByName('libgame.so');
  return m && m.base ? m.base : null;
 }
 function media() { return M.media || '/sdcard/Android/media/com.activision.callofduty.wzm310x/'; }

/* 逐条核对代码偏移首字。任何一条不符 = 这不是 3.10 CN 的那颗 libgame.so。 */
/* 已被基线 Interceptor 挂接的入口：Frida 会把入口前几条指令改写成跳板，
   此时读到的首字必然不是文件里的原值。这两条不再比字节，改成核对基线自己的挂接状态
   （0x40789c0 开机就挂；0x4070928 只在战区起图时挂，本模块不开 drops，自己不挂它）。 */
const HOOKED = { per_client_frame: 1, bot_think: 1 };
function guard() {
 const b = base();
 if (!b) return {ok: false, why: 'no-libgame', bad: [], skipped: []};
 const bad = [], skipped = [];
 for (const e of CODE) {
  if (HOOKED[e[0]]) {
   /* 基线把 0x40789c0 挂上后，director 才有意义；钩子不在就是基线没装成，按失败处理。 */
   const fs = globalThis.lab310FixedSquads;
   if (e[0] === 'per_client_frame' && !(fs && fs.hook && fs.cfg)) {
    bad.push({name: e[0], off: e[1], want: e[2], got: 'baseline-hook-missing'});
   } else skipped.push(e[0]);
   continue;
  }
  let got = null;
  try { got = b.add(e[1]).readU32() >>> 0; } catch (x) { bad.push({name: e[0], off: e[1], want: e[2], got: 'read-error: ' + x}); continue; }
  if (got !== e[2]) bad.push({name: e[0], off: e[1], want: e[2], got: got});
 }
 return {ok: bad.length === 0, why: bad.length ? 'offset-mismatch' : 'ok', bad: bad, skipped: skipped,
         code: CODE.length, data: DATA.length};
}

 /* 配置消费：老外用 files/wzm_hb.json，同名字段。文件不存在 = 用默认值；只有 JSON 语法错才报错。 */
 function readCfg(path) {
  if (typeof File === 'undefined' || !File.readAllText) return {ok: true, cfg: null, why: 'no-file-api'};
  let t = null;
  try { t = File.readAllText(path); } catch (e) { return {ok: true, cfg: null, why: 'absent'}; }
  if (t === null || t === '') return {ok: true, cfg: null, why: 'absent'};
  let o;
  try { o = JSON.parse(t); } catch (e) { return {ok: false, why: 'config-json: ' + e}; }
  if (!o || typeof o !== 'object') return {ok: false, why: 'config-not-object'};
  return {ok: true, cfg: o, why: 'file'};
 }

 /* 唯一入口。opts: {mediaDir, config:{...}, cfgPath, hb:{...}, humanbots:bool, drops:bool, log:fn}
    * 永不 attach 0x40789c0。
    * 失败返回 {ok:false,...}，不留下半装状态（下一次 init 会重建）。 */
 function init(opts) {
  opts = opts || {};
  if (M.cm) return {ok: true, why: 'already', stateSize: M.size};
  if (opts.log) LOG = opts.log;
  if (opts.mediaDir) M.media = String(opts.mediaDir);
  const g = guard();
  if (!g.ok) return {ok: false, why: g.why, bad: g.bad};
  if (typeof CModule !== 'function') return {ok: false, why: 'no-cmodule'};
  const b = base();
  let libc = null;
  try { libc = Process.getModuleByName('libc.so'); } catch (e) { libc = null; }
  if (!libc) return {ok: false, why: 'no-libc'};
  let memset = null, memcpy = null;
  try { memset = libc.getExportByName('memset'); memcpy = libc.getExportByName('memcpy'); } catch (e) { return {ok: false, why: 'no-memset/memcpy: ' + e}; }
  M.mxp = Memory.alloc(MXD); M.mxp.writeByteArray(new Uint8Array(MXD).fill(0));
  M.evp = Memory.alloc(EVENT_BATCH * EVENT_WORDS * 4);
  M.stp = Memory.alloc(STATE); M.stp.writeByteArray(new Uint8Array(STATE).fill(0));
  /* config[] 优先用调用方的（基线 lab310FixedSquads.cfg）：C 落地时写 config[16+id*8]=3，
     基线的首发枪 hook（0x4070928，id<32）正是读这一行，换成我们自己的数组它就看不到落地了。 */
  const cfgBytes = (16 + MAXC * 8) * 4;
  if (opts.configPtr) { M.cfgp = opts.configPtr; }
  else { M.cfgp = Memory.alloc(cfgBytes); M.cfgp.writeByteArray(new Uint8Array(cfgBytes).fill(0)); }
  const IMG = '#define IMG(x) ((unsigned char *)(' + b + 'UL + (x)))' + String.fromCharCode(10);
  let cm;
  try {
   cm = new CModule(IMG + BRD_C, {config: M.cfgp, brd_mx: M.mxp, brd_st: M.stp, memset: memset, memcpy: memcpy});
  } catch (e) { return {ok: false, why: 'cmodule: ' + e}; }
  const need = ['brd_on_enter', 'brd_drop_enter', 'brd_drain', 'brd_circle_tick', 'brd_reset', 'brd_upgrade_ok',
                'brd_srv_get', 'brd_server_time', 'brd_set_diff', 'brd_state_size', 'brd_dd_enable', 'brd_goals_enter',
                'hb_set_cfg', 'hb_enter', 'hb_leave'];
  const miss = need.filter(function (k) { return !cm[k]; });
  if (miss.length) return {ok: false, why: 'cmodule-missing-exports', missing: miss};
  const size = new NativeFunction(cm.brd_state_size, 'int', [])();
  if (size > STATE) return {ok: false, why: 'state-too-big', size: size, have: STATE};
  const FN = {};
  FN.drain = new NativeFunction(cm.brd_drain, 'int', ['pointer', 'int']);
  FN.tick = new NativeFunction(cm.brd_circle_tick, 'void', ['int'], PROP);
  FN.reset = new NativeFunction(cm.brd_reset, 'void', []);
  FN.upOk = new NativeFunction(cm.brd_upgrade_ok, 'int', ['int']);
  FN.serverTime = new NativeFunction(cm.brd_server_time, 'int', []);
  FN.srvGet = new NativeFunction(cm.brd_srv_get, 'int', []);
  FN.setDiff = new NativeFunction(cm.brd_set_diff, 'void', ['int']);
  FN.setCfg = new NativeFunction(cm.hb_set_cfg, 'void', ['int', 'int']);
  FN.ddOn = new NativeFunction(cm.brd_dd_enable, 'int', ['int']);
  FN.reset();
  M.cm = cm; M.base = b; M.size = size; M.FN = FN;
  M.keep = [M.mxp, M.evp, M.stp, M.cfgp, cm, FN.drain, FN.tick, FN.reset, FN.upOk, FN.srvGet, FN.setDiff, FN.setCfg];
  /* [goalq] 目标队列的出口。C 侧 brd_on_enter 只入队，真正的 0x2210f9c / 0x21e9e14 调用全在
     brd_goals_enter 里，而它必须跑在服务器线程 —— 0x2e7ee64 就是服务器帧里“把等待中的脚本队列跑掉”
     的那个函数（本库入口 static 确认：fd 7b be a9 / 0xa9be7bfd，函数体是按计数循环 drain）。
     挂不上就没有人落地目标（人机原地不动、不跳伞），所以这里按失败处理：整块 init 返回 false，
     集成方保留网格投放，不留半装状态。 */
  try { M.goalHook = Interceptor.attach(b.add(0x2e7ee64), cm.brd_goals_enter); }
  catch (e) { M.cm = null; M.base = null; M.size = 0; M.FN = {}; M.keep = []; return {ok: false, why: 'goalq-attach: ' + e}; }
  HOOKED.goal_drain = 1;   /* 之后 guard() 复检时不再比首字（这里已被我们挂成跳板） */
  M.keep.push(M.goalHook);
  if (opts.config) apply(opts.config);
  if (opts.cfgPath) { const r = readCfg(opts.cfgPath); if (!r.ok) return {ok: false, why: r.why}; if (r.cfg) apply(r.cfg); }
  if (opts.humanbots) { const h = hbAttach(opts.hb); if (!h.ok) return h; }
  if (opts.drops) { const d = dropsAttach(); if (!d.ok) return d; }
  log({msg: 'init', stateSize: size, humanbots: !!opts.humanbots, drops: !!opts.drops});
  return {ok: true, why: 'ok', stateSize: size, exports: need};
 }

 /* 人形化配置：0..8 逐项 + 11 = combat 位掩码（1 tactical sprint / 2 ADS / 4 strafe / 8 keep firing）。
    传字符串 = 读该路径的 JSON；传对象 = 直接覆盖默认值；字段缺 = 保持默认。 */
 function apply(cfg) {
  if (!M.cm) return {ok: false, why: 'not-init'};
  if (typeof cfg === 'string') { const r = readCfg(cfg); if (!r.ok) return {ok: false, why: r.why}; cfg = r.cfg; }
  const o = {};
  for (const k of Object.keys(HB_DEFAULT)) o[k] = HB_DEFAULT[k];
  if (cfg && typeof cfg === 'object') for (const k of Object.keys(HB_DEFAULT)) if (cfg[k] !== undefined) o[k] = Number(cfg[k]) | 0;
  if (!(o.combat >= 0 && o.combat < 16)) o.combat = HB_DEFAULT.combat;
  HB_KEYS.forEach(function (k, i) { M.FN.setCfg(i, o[k] | 0); });
  M.FN.setCfg(11, o.combat | 0);
  M.hb = o;
  log({msg: 'humanbots cfg', cfg: o});
  return {ok: true, why: 'ok', cfg: o};
 }

 /* MP REALISTIC 门控：hb_cfg[9] / hb_cfg[10]（队伍 1 / 队伍 2） */
 function realistic(t1, t2) {
  if (!M.cm) return {ok: false, why: 'not-init'};
  M.FN.setCfg(9, Number(t1) ? 1 : 0);
  M.FN.setCfg(10, Number(t2) ? 1 : 0);
  return {ok: true, why: 'ok', t1: !!Number(t1), t2: !!Number(t2)};
 }

 /* 起图：重置导演状态 + 设 BR 难度（0..4，4 = ELITE）。集成方在 create-match 之后调一次。 */
 function match(diff, brMapOn) {
  if (!M.cm) return {ok: false, why: 'not-init'};
  const d = isFinite(diff) ? Number(diff) : 4;
  M.FN.reset();
  M.FN.setDiff(d);
  if (brMapOn !== undefined) brMap(brMapOn);
  M.srv = -1; M.srvAt = 0; M.n = {}; M.ck = null; M.wasLive = false; M.capHidden = 0;
  log({msg: 'match', diff: d, elite: d >= 4});
  return {ok: true, why: 'ok', diff: d};
 }

 /* config[] 行状态（C 读 config[0] 决定要不要干活；config[16 + id*8] = 3 表示该 client 已落地） */
 function brMap(on) {
  if (!M.cfgp) return {ok: false, why: 'not-init'};
  M.cfgp.writeU32(on ? 1 : 0);
  return {ok: true, config0: on ? 1 : 0};
 }
 function landed(id, state) {
  if (!M.cfgp) return {ok: false, why: 'not-init'};
  if (!(id >= 0 && id < MAXC)) return {ok: false, why: 'bad-id'};
  M.cfgp.add((16 + id * 8) * 4).writeU32(state === undefined ? 3 : (state | 0));
  return {ok: true, id: id};
 }

 /* 0x40789c0 的回调指针交给集成方；本模块不 attach。 */
 function frameHandler() { return M.cm ? M.cm.brd_on_enter : null; }

 function hbAttach(cfg) {
  if (!M.cm) return {ok: false, why: 'not-init'};
  if (M.hbHook) return {ok: true, why: 'already'};
  if (cfg) { const r = apply(cfg); if (!r.ok) return r; }
  else if (!M.hb) apply(null);
  try { M.hbHook = Interceptor.attach(M.base.add(0x21efd58), {onEnter: M.cm.hb_enter, onLeave: M.cm.hb_leave}); }
  catch (e) { return {ok: false, why: 'hb-attach: ' + e}; }
  log({msg: 'humanbots hook on', cfg: M.hb});
  return {ok: true, why: 'ok'};
 }
 function hbDetach() { if (M.hbHook) { try { M.hbHook.detach(); } catch (e) {} M.hbHook = null; return {ok: true}; } return {ok: true, why: 'not-attached'}; }

 function dropsAttach() {
  if (!M.cm) return {ok: false, why: 'not-init'};
  if (M.dropHook) return {ok: true, why: 'already'};
  try { M.dropHook = Interceptor.attach(M.base.add(0x4070928), M.cm.brd_drop_enter); }
  catch (e) { return {ok: false, why: 'drop-attach: ' + e}; }
  if (M.FN && M.FN.ddOn) M.FN.ddOn(1);
  log({msg: 'bot death drops on'});
  return {ok: true, why: 'ok'};
 }
 function dropsDetach() { if (M.dropHook) { try { M.dropHook.detach(); } catch (e) {} M.dropHook = null; if (M.FN && M.FN.ddOn) M.FN.ddOn(0); return {ok: true}; } return {ok: true, why: 'not-attached'}; }

 /* 升级枪判定：集成方的 0x4070928 hook 问一次 = 1 表示这个 bot 该给枪了（C 内部已标记） */
 function upOk(id) { if (!M.cm) return 0; return M.FN.upOk(id | 0) | 0; }

 /* 命令消费：只做 brd 相关动作（老外 wzm_android.js:3450-3479 里属于导演的那部分）。
    返回 {ok, kind, did:[...]}，lab310* / infil / 人数上限仍归调用方的桥。 */
 function consume(result) {
  if (typeof result !== 'string') return {ok: false, why: 'not-string'};
  if (result.indexOf('local-create-match-lobby:') === 0) {
   const p = result.split(':');
   const diff = p.length > 3 ? Number(p[3]) : 4;
   const r = match(diff);
   const rr = realistic(p[4], p[5]);
   return {ok: r.ok && rr.ok, kind: 'create-lobby', diff: diff, did: ['match', 'realistic'], r: r, rr: rr};
  }
  if (result.indexOf('local-play:lan-lobby-start:') === 0 && result !== M.onlineLast) {
   M.onlineLast = result;
   const p = result.split(':');
   if (p[3] === 'mp') { const r = match(0); const rr = realistic(p[4], p[5]); return {ok: r.ok && rr.ok, kind: 'online-mp', did: ['match', 'realistic']}; }
   if (p.length >= 6) { const r = match(Number(p[5])); return {ok: r.ok, kind: 'online-br', diff: Number(p[5]), did: ['match']}; }
   const r = match(0); return {ok: r.ok, kind: 'online-other', did: ['match']};
  }
  if (result.indexOf('local-play:phase=') === 0) { M.onlineLast = ''; return {ok: true, kind: 'phase', did: []}; }
  return {ok: true, kind: 'ignored', did: []};
 }

 /* 主线程每 200 ms：svclock 诊断 -> 服务器帧门控 -> 跑圈 -> 收事件并格式化（老外 brdTick） */
 function tick() {
  if (!M.cm) return {ok: false, why: 'not-init'};
  const s = M.FN.srvGet(), now2 = Date.now();
  if (s !== M.srv) { M.srv = s; M.srvAt = now2; }
  const live = !!(M.srvAt && now2 - M.srvAt < 2000);
  if (live && (!M.ck || now2 < M.ck.w || now2 - M.ck.w >= 10000)) {
   /* Server time comes from the existing native frame hook. Never dereference
      a disappearing level pointer in JS during a map transition. */
   const t = M.FN.serverTime(), elapsed = M.ck && now2 - M.ck.w;
   if (t > 0 && elapsed > 0 && t >= M.ck.t) {
    log({msg: 'svclock wall ' + elapsed + ' server ' + (t - M.ck.t) + ' ratio ' + Math.round(100 * (t - M.ck.t) / elapsed) + '%'});
   }
   M.ck = {t:t,w:now2};
  }
  if (live || M.wasLive) M.FN.tick(live ? 1 : 0);
  M.wasLive = live;
  const count = M.FN.drain(M.evp, EVENT_BATCH);
  let shown = 0, hidden = 0;
  if (count) {
   const words = new Int32Array(M.evp.readByteArray(count * EVENT_WORDS * 4));
   for (let i = 0; i < words.length; i += EVENT_WORDS) {
    const v = words.subarray(i, i + EVENT_WORDS);
    const msg = line(v);
    if (msg) { log({msg: msg, ev: Array.from(v)}); shown++; } else hidden++;
   }
  }
  M.capHidden = (M.capHidden || 0) + hidden;
  if (M.capHidden && now2 - (M.capAt || 0) >= 30000) {
   M.capAt = now2;
   log({msg: 'br events: ' + M.capHidden + ' suppressed by the per-kind cap'});
   M.capHidden = 0;
  }
  return {ok: true, srv: M.srv, live: live, events: count, shown: shown, hidden: hidden};
 }

 /* 事件 -> 一行人话（老外 brdLine 的原文映射；诊断用） */
 /* 每种事件的日志上限（老外原文的封顶表）。原来写在 line() 里：每来一条事件就重建一张
    17 键的表，一局几千条。表是常量，挪到函数外。 */
 const CAP={17:120,16:120,15:120,1:260,2:60,3:80,4:40,5:40,6:8,7:12,9:3,10:60,11:400,12:60,13:6,14:80};
function line(v) {
  const k = v[0];
  const c = CAP[k] || 20;
  M.n[k] = (M.n[k] || 0) + 1;
  if (M.n[k] > c) return null;
  if (k === 1) return 'br deploy client ' + v[1] + ' (' + (WHY[v[2]] || v[2]) + ', squad ' + v[3] + ') at ' + v[4] + ' ' + v[5] + ' ' + v[6];
  if (k === 2) return 'br bot ' + v[1] + ' hunts client ' + v[2] + ' (' + Math.round(Math.sqrt(Math.max(0, v[3]))) + ' units)';
  if (k === 3) return 'br bot ' + v[1] + ' out of the zone at ' + v[2] + ' ' + v[3] + ' -> node ' + v[4] + ' ' + v[5] + ' (' + (v[6] ? 'ok' : 'refused') + ')';
  if (k === 4) return 'br bot ' + v[1] + ' stuck at ' + v[2] + ' ' + v[3] + ' ' + v[4] + ': moved to node ' + v[5];
  if (k === 5) return 'br circle: A (' + v[1] + ' ' + v[2] + ') r ' + v[3] + ', next B (' + v[4] + ' ' + v[5] + ') r ' + v[6] + ', now r ' + v[7];
  if (k === 6) return 'br nodes: ' + v[1] + ', box x ' + v[2] + '..' + v[3] + ' y ' + v[4] + '..' + v[5] + ' z ' + v[6] + '..' + v[7];
  if (k === 8) return 'br redeploy client ' + v[1] + ' (game, squad ' + v[2] + ') at ' + v[3] + ' ' + v[4] + ' ' + v[5];
  if (k === 10) return 'br bot ' + v[1] + ' died: weapon ' + v[2] + ' dropped';
  if (k === 9) return 'br elite skill: client ' + v[1] + ', ' + v[2] + ' of ' + v[3] + ' settings set';
  if (k === 11) return 'hb probe bot ' + v[1] + ' bit ' + v[2] + ': max vz ' + v[3] + ', dz ' + v[4] + ', ps+1c ^' + (v[5] >>> 0).toString(16) + ', ps+18 ^' + (v[6] >>> 0).toString(16) + ', speed2/100 ' + v[7] + ' (before ' + v[8] + ')';
  if (k === 12) { const u = function (x) { return [(x >>> 10) & 0x3ff, x & 0x3ff]; };
   return 'hb game bits ' + v[1] + '..' + (v[1] + 7) + ' per mille of ' + v[2] + ' bot frames: ' + [].concat(u(v[3]), u(v[4]), u(v[5]), u(v[6])).join(' '); }
  if (k === 13) return 'hb overshoot bot ' + v[1] + ': view ' + (v[2] / 10) + ' ' + (v[3] / 10) + ', offset ' + (v[4] / 100) + ' ' + (v[5] / 100) + ', drift ' + (v[6] / 100) + (v[7] ? ', firing' : '');
  if (k === 14) return 'hb last 30 s: overshoots ' + v[1] + ', sprint frames ' + v[2] + ', slides ' + v[3] + ', jumps ' + v[4] + ', crouches ' + v[5] + ', fight frames ' + v[6] + ' of ' + v[7] + ', firing ' + v[8];
  if (k === 17) return 'hb combat speed while shooting ' + v[1] + ' (' + v[2] + ' frames, combat bits ' + v[3] + ')';
  if (k === 16) return 'hb combat last 30 s: tactical sprints ' + v[1] + ', ads frames ' + v[2] + ', strafe turns ' + v[3] + ', speed sprint ' + v[4] + ' / tactical ' + v[5] + ' (max ' + v[6] + ', frames ' + v[7] + ' / ' + v[8] + ')';
  if (k === 7) return v[1] ? 'br circle: none yet (alt ' + v[3] + ', t ' + v[2] + ')' : 'br circle: no cgame (t ' + v[2] + ')';
  return 'br event ' + v.join(' ');
 }

 /* 诊断：游戏自己的 bot 设置表 / botpressbutton 的按键名（老外 brdTick 里那两段 dump）。
    这三个地址**没有**在 ABI 里、也没在我们库上验过 —— 默认不跑，只在显式调用时读，见文档「未验证项」。 */
 function dumpSettings() {
  const b = base(); if (!b) return {ok: false, why: 'no-libgame'};
  if ((b.add(0xbedf4c2).readU8() & 1) !== 1) return {ok: false, why: 'not-ready'};
  const out = [];
  for (let e = b.add(0xbee2738), i = 0; i < 400; i++, e = e.add(24)) {
   const np = e.readPointer(); if (np.isNull()) break;
   let nm = ''; try { nm = np.readCString() || ''; } catch (x) { nm = '?'; }
   if (!nm) break;
   out.push(nm + '@' + e.add(8).readS32().toString(16) + '/' + e.add(12).readS32() + '/' + (e.add(16).readU32() & 0xffff).toString(16));
  }
  return {ok: true, n: out.length, lines: out};
 }
 function dumpButtons() {
  const b = base(); if (!b) return {ok: false, why: 'no-libgame'};
  const t = b.add(0xbee0e60);
  if (t.readPointer().isNull()) return {ok: false, why: 'not-ready'};
  const out = [];
  for (let i = 0; i < 13; i++) { const q = t.add(i * 8).readPointer(); out.push(i + '=' + (q.isNull() ? '-' : (q.readCString() || '?'))); }
  return {ok: true, n: out.length, lines: out};
 }

 function state() {
  return {inited: !!M.cm, stateSize: M.size, srv: M.srv, live: !!(M.srvAt && Date.now() - M.srvAt < 2000),
          hb: M.hb, hbHook: !!M.hbHook, dropHook: !!M.dropHook, goalHook: !!M.goalHook,
          onlineLast: M.onlineLast, counts: M.n,
          base: M.base ? M.base.toString() : null, config: M.cfgp ? M.cfgp.toString() : null};
 }

 function stop() {
  hbDetach(); dropsDetach();
  if (M.goalHook) { try { M.goalHook.detach(); } catch (e) {} M.goalHook = null; delete HOOKED.goal_drain; }
  M.cm = null; M.FN = {}; M.keep = []; M.hb = null; M.srv = -1; M.srvAt = 0;
  return {ok: true};
 }

 return {version: 'foreign_new/brd.txt@2026-12-12 (734 lines) + [goalq] from 202612242334', code: CODE, data: DATA,
         guard: guard, init: init, apply: apply, realistic: realistic, match: match,
         brMap: brMap, landed: landed, frameHandler: frameHandler,
         hbAttach: hbAttach, hbDetach: hbDetach, dropsAttach: dropsAttach, dropsDetach: dropsDetach,
         upOk: upOk, consume: consume, tick: tick, line: line,
         dumpSettings: dumpSettings, dumpButtons: dumpButtons,
         state: state, stop: stop, configPtr: function () { return M.cfgp; }};
})();
