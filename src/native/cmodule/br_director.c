/* BR bot director, Android (Frida CModule, compiled on the phone; loaded by tools/android/wzm_android.js from
 * bundle.brd). Same logic as the PC's runtime/lab_offline.c "BR bot director" block (see the project doc
 * progress-2026-12-06-br-bot-director.md, -android.md, -infil.md); here the game functions are plain native calls.
 *
 * First-drop ground anchors are shared within a squad. After death, only arena-local
 * enemy goals are allowed in staging. The game owns later redeployments.
 *
 * The JS prepends:  #define IMG(x) ((unsigned char *)(<libgame base>UL + (x)))
 * Symbols from JS:  config (the Lab's fixed-squad cfg: [0] = BR map on, row state at [16 + id * 8], 3 = landed),
 *                   brd_mx (a GMutex), brd_st (BrdState, zeroed, brd_state_size() bytes at least), memset, memcpy.
 *                   All mutable state lives in brd_st: a CModule's own data is read-only on the phone.
 * Exports:          brd_on_enter (Interceptor on 0x40789c0, per client each server frame), brd_reset, brd_state_size,
 *                   brd_set_diff (BR difficulty 0..4 from the match start; 4 = ELITE),
 *                   brd_goals_enter (Interceptor on 0x2e7ee64, [goalq]: the queued goals are set on the server thread),
 *                   brd_circle_tick (main thread), brd_srv_get (frame counter), brd_pop (log events),
 *                   brd_upgrade_ok (asked by the JS upgrade-gun hook on 0x4070928). */
#include <gum/guminterceptor.h>
#include <glib.h>

extern unsigned int config[];
extern GMutex brd_mx;
extern void *memset(void *, int, unsigned long);
extern void *memcpy(void *, const void *, unsigned long);

typedef unsigned long long u64;
#define RD64(a) (*(volatile u64 *)(a))
#define I32(a) (*(volatile int *)(a))
#define U8(a) (*(volatile unsigned char *)(a))

typedef void (*teleport_fn)(void *, void *, float *, float *);
typedef int (*goal_fn)(void *bot, float *origin, float radius, int type, void *yaw, float s1, int w4);   /* x0 x1 s0 w2 x3 s1 w4 */
typedef void (*clear_fn)(void *bot);
typedef int (*circle_fn)(void *cg, u64 a, u64 b, float *out);

/* ---- log events, popped by the JS on the main thread: v[0] = kind, the rest ints ---- */
#define EVN 128
/* static: lab310FixedSquads allocates 120 client rows. The following words are team slots. */
#define MAXC 120
typedef struct { int dead, deployed, prev_pm, deploy_t, drop_wait, stage_t, rival, next_t, mode, mode_until, last_move_t, upgraded, stg, stg_t, jumped, skill_t;
                 float last[3], goal[3]; } BrBot;
/* [humanbots] per-bot state of the human-like layer on the bot's user command (hb_* below) */
typedef struct { int t, fire_t, fire_start, nofire_t, sprint_t, next_jump, next_crouch, crouch_until, slide_t, cal_bit, cal_t, cal_f0, cal_f1;
                 float cal_z0, cal_vz, cal_sp; int flick, os_t, mskill_t; float raw[2], acc[2], o[2], v[2], d[2], dv[2];
                 int run_t, tac_t, strafe_t, strafe_dir, strafe_n, idle_t; } HbBot;   /* run_t..: [hbcombat]; idle_t: [tune] next out-of-fight habit */
typedef struct { short id; unsigned char n; float pos[3]; unsigned char desc[3][0x60]; } BrDrop;   /* bot death drop queue */
/* [goalq] Setting or clearing a bot's goal notifies the scripts. brd_on_enter runs on several worker threads at once
 * and the script VM is for one thread: with many bots the VM's stack was overwritten (crashes on the PC, 2026-12-18,
 * upstream runtime/lab_offline.c). So the goals go into a queue and brd_goals_enter (Interceptor on 0x2e7ee64, the
 * queue drain the server frame runs before the waiting scripts) sets them on the server thread.
 * Sizes: 256 * 32 B * 2 arrays = 16 KiB added to BrdState; brd_state_size() is checked against the JS STATE buffer
 * at init (a CModule's own data is read-only on the phone, the state lives in the JS-allocated brd_st). */
#define GOALQ 256
typedef struct { int id, kind, type, retry; float p[3], r; } BrGoal;   /* [goalq] kind 0 goal, 1 clear */
typedef struct {
    int ev[EVN][10]; volatile int ev_head, ev_tail;
    volatile float brc_c[9]; volatile int brc_valid;
    volatile int box_n, box_logged; volatile float box_v[6];   /* the path nodes' box, for the log */
    volatile int last_frame_time;
    volatile int srv;   /* bumped on every per-client call: the JS sees a match running */
    BrBot brb[MAXC]; float spot[MAXC][3];   /* spot: where each client was dropped (its position follows once the teleport ran) */
    int used[MAXC]; int nused; int last_eject;
    /* Only read/write under brd_mx. drop_node[id] = index + 1; zero means no ground reservation. */
    u64 drop_table; int drop_count, drop_node[MAXC];
    int diff, nskill_log;   /* BR bot difficulty 0..4 (4 = ELITE); ELITE log lines written */
    int dd_on;   /* [dropcost] 1 = death-drop scan on (only when drops are enabled; default 0 = zero per-bot work) */
    unsigned long long rng;
    int ndiag, lastdiag, nlog; float lr[2]; float out[16];   /* brd_circle_tick */
    unsigned long long ka; int kn; float bb[6];               /* brd_staging cache */
    int nd_n, nd_t;                                            /* [tune 2026-12-14] brd_nodes cache (brd_nodes_live) */
    unsigned char dd_desc[MAXC][3][0x60]; unsigned char dd_n[MAXC]; int dd_t[MAXC];   /* bot death drop: guns of each living bot */
    BrDrop dq[32]; int dqn; int dd_logs;
    BrGoal gq[GOALQ], gr[GOALQ]; volatile int gqn;   /* [goalq] waiting goals, and the copy being set */
    HbBot hb[MAXC]; int hb_cfg[12]; int hb_hist[48]; int hb_hist_n, hb_hist_t, hb_cal_n, hb_logs, hb_stat[8], hb_stat_t; int hb_cst[10];   /* [humanbots], hb_cst: [hbcombat] stats */
} BrdState;
extern BrdState brd_st;
#define S brd_st
int brd_state_size(void) { return (int)sizeof(BrdState); }
/* [dropcost] drops off means no death-drop scanning at all: dd_snap walks up to 15 weapon slots per bot per second
 * on the server thread (0x3f97164 / 0x46c5720 / dd_model) for a feature that is not even installed. */
int brd_dd_enable(int v) { S.dd_on = v ? 1 : 0; return S.dd_on; }
int brd_server_time(void) { return S.last_frame_time; }
int brd_srv_get(void) { return S.srv; }
static void evt(int kind, int a, int b, int c, int d, int e, int f, int g, int h) {
    g_mutex_lock(&brd_mx);
    if (S.ev_head - S.ev_tail < EVN) { int *v = S.ev[S.ev_head % EVN]; v[0] = kind; v[1] = a; v[2] = b; v[3] = c; v[4] = d; v[5] = e; v[6] = f; v[7] = g; v[8] = h; S.ev_head++; }
    g_mutex_unlock(&brd_mx);
}
/* A batch holds at most two contiguous runs across the ring wrap. Do not hold
 * brd_mx across a JS call or read queue payloads after returning the slots. */
int brd_drain(int *out, int capacity) {
    if (capacity <= 0) return 0;
    g_mutex_lock(&brd_mx);
    int pending = S.ev_head - S.ev_tail;
    int count = pending < capacity ? pending : capacity;
    if (count > 0) {
        int tail = S.ev_tail % EVN, first = EVN - tail;
        if (first > count) first = count;
        memcpy(out, S.ev[tail], sizeof S.ev[0] * first);
        if (count > first) memcpy(out + 10 * first, S.ev[0], sizeof S.ev[0] * (count - first));
        S.ev_tail += count;
    }
    g_mutex_unlock(&brd_mx);
    return count;
}
int brd_pop(int *out) { return brd_drain(out, 1); }

/* ---- state ---- */
static unsigned brd_rand(void) {
    unsigned long long x = (S.rng += 0x9e3779b97f4a7c15ULL);
    x ^= x >> 30; x *= 0xbf58476d1ce4e5b9ULL; x ^= x >> 27; x *= 0x94d049bb133111ebULL; x ^= x >> 31; return (unsigned)(x >> 1);
}
void brd_reset(void) {
    g_mutex_lock(&brd_mx);
    memset(S.brb, 0, sizeof S.brb); for (int i = 0; i < MAXC; i++) S.brb[i].prev_pm = -1;
    memset(S.hb, 0, sizeof S.hb); memset(S.hb_hist, 0, sizeof S.hb_hist); S.hb_hist_n = 0; S.hb_hist_t = 0; S.hb_cal_n = 0; S.hb_logs = 0; memset(S.hb_stat, 0, sizeof S.hb_stat); S.hb_stat_t = 0; memset(S.hb_cst, 0, sizeof S.hb_cst);
    memset(S.spot, 0, sizeof S.spot); S.nused = 0; S.last_eject = -1; S.brc_valid = 0;
    memset(S.drop_node, 0, sizeof S.drop_node);
    if (!S.rng) S.rng = 0x9e3779b97f4a7c15ULL;
    S.lr[0] = S.lr[1] = -1.f; S.nlog = 0; S.ndiag = 0; S.lastdiag = 0;
    S.nd_t = 0; S.nd_n = 0;   /* [tune] a new match must not reuse the previous match's path-node cache */
    S.ka = 0; S.kn = 0; S.box_n = 0; S.box_logged = 0;   /* the staging bbox is tied to the previous level's node array */
    S.drop_table = 0; S.drop_count = 0;
    S.last_frame_time = 0; S.ev_head = S.ev_tail = 0;
    S.dqn = 0; memset(S.dd_n, 0, sizeof S.dd_n); memset(S.dd_t, 0, sizeof S.dd_t);
    S.gqn = 0;   /* [goalq] goals queued for the match that just ended belong to nobody (upstream leaves them) */
    g_mutex_unlock(&brd_mx);
}
static int br_now(void) { u64 lv = RD64(IMG(0x5657e08)); return lv ? I32(lv + 0x74) : 0; }

/* ---- path nodes (the points the bots' hunt goals use): G = *(img+0x5657f30), count G+8, array G+0x10, stride 0xc8 ---- */
static u64 brd_nodes(int *n) {
    u64 g = RD64(IMG(0x5657f30)); if (!g) { *n = 0; return 0; }
    int k = I32(g + 8); u64 a = RD64(g + 0x10);
    /* pathnode_get accepts 0..0x249ef (reverse/engine/docs/ai-bots.md §6.1). The old 20000 guard
     rejected an entire large map; spatial scans below subsample instead of reading every allowed node. */
    if (!a || k <= 0 || k > 0x249ef) { *n = 0; return 0; }
    *n = k; return a;
}
/* [tune 2026-12-14] the path-node table only changes when a level loads, but brd_on_enter runs once per client
 * per server frame and used to read it (3 dependent loads through IMG, one after the other) on every call. It is now
 * read at most every 200 ms and the count is cached; the callers that really need the array (brd_staging, the 2.5 s
 * decision block) still call brd_nodes() themselves, so a table that vanished is seen there first (worst case this
 * check is 200 ms stale). Evidence: static (same offsets / accessors the rest of the file already uses). */
static int brd_nodes_live(int now) {
    if (!S.nd_t || now < S.nd_t || now - S.nd_t >= 200) { int n; S.nd_t = now ? now : 1; brd_nodes(&n); S.nd_n = n; }
    return S.nd_n;
}
#define BRD_NODE_SCAN_MAX 20000
static int brd_node_step(int n) { return n > BRD_NODE_SCAN_MAX ? (n + BRD_NODE_SCAN_MAX - 1) / BRD_NODE_SCAN_MAX : 1; }
static float *brd_node(u64 a, int i) { return (float *)(a + (u64)i * 0xc8 + 0x20); }
static float brd_d2(const float *a, const float *b) { float dx = a[0] - b[0], dy = a[1] - b[1]; return dx * dx + dy * dy; }
/* A nearest-node index belongs only to the array and count used by this decision. */
static int brd_nearest(u64 a, int n, const float *p) {
    int best = -1, st = brd_node_step(n); float bd = 3.4e38f;
    for (int i = 0; i < n; i += st) { float d = brd_d2(brd_node(a, i), p); if (d < bd) { bd = d; best = i; } }
    return best;
}
/* ---- safe circle: the next one (B) when known, else the closing one (A) ---- */
static int brd_circle(float *cx, float *cy, float *r) {
    if (!S.brc_valid) return 0;
    float rb = S.brc_c[7], ra = S.brc_c[6];
    if (rb > 100.f && rb < 200000.f) { *cx = S.brc_c[2]; *cy = S.brc_c[3]; *r = rb; return 1; }
    if (ra > 100.f && ra < 200000.f) { *cx = S.brc_c[0]; *cy = S.brc_c[1]; *r = ra; return 1; }
    return 0;
}
static int brd_inside(const float *p, float cx, float cy, float r2) {
    float dx = p[0] - cx, dy = p[1] - cy;
    return dx * dx + dy * dy <= r2;
}
void brd_circle_tick(int gate) {
    if (S.box_n && S.box_n != S.box_logged) { S.box_logged = S.box_n; evt(6, S.box_n, (int)S.box_v[0], (int)S.box_v[3], (int)S.box_v[1], (int)S.box_v[4], (int)S.box_v[2], (int)S.box_v[5], 0); }
    if (!config[0] || !gate) { S.brc_valid = 0; return; }
    u64 tab = RD64(IMG(0x56581f0)); u64 cg = tab ? RD64(tab) : 0;
    if (!cg) { if (S.ndiag < 12 && (unsigned)(br_now() - S.lastdiag) > 10000u) { S.ndiag++; S.lastdiag = br_now(); evt(7, 0, br_now(), 0, 0, 0, 0, 0, 0); } return; }
    float *out = S.out; memset(out, 0, sizeof S.out);
    u64 f = RD64(IMG(0xebe03e8)); int alt = f && (U8(f + 0x28) & 1);
    int ok = ((circle_fn)IMG(alt ? 0x4359fd4 : 0x435a108))((void *)cg, 0, 0, out) & 1;
    if (!ok) {   /* keep the last circle of this match: a read can fail now and then */
        if (S.ndiag < 12 && (unsigned)(br_now() - S.lastdiag) > 10000u) { S.ndiag++; S.lastdiag = br_now(); evt(7, 1, br_now(), alt, 0, 0, 0, 0, 0); }
        return;
    }
    for (int i = 0; i < 9; i++) S.brc_c[i] = out[i];
    S.brc_valid = 1;
    if ((out[6] != S.lr[0] || out[7] != S.lr[1]) && S.nlog++ < 40) {
        S.lr[0] = out[6]; S.lr[1] = out[7];
        evt(5, (int)out[0], (int)out[1], (int)out[6], (int)out[2], (int)out[3], (int)out[7], (int)out[8], 0);
    }
}

/* ---- clients ---- */
static int brd_maxc(void) {   /* the server's client slots (*(*(img+0x5657ea0)), as the bot natives check), at most MAXC */
    u64 p = RD64(IMG(0x5657ea0)); int n = p ? I32(p) : 64;
    return n < 1 ? 1 : n > MAXC ? MAXC : n;
}
void brd_set_diff(int d) { S.diff = d; }
static int brd_elite(void) { return S.diff >= 4; }
/* ELITE: the game's own per-bot difficulty settings (VETERAN base) sharpened through 0x21ef5d8(bot, name, value)
 * (= botsetdifficultysetting; same table as the PC's lab_offline.c), re-applied every 20 s */
typedef int (*skill_fn)(void *bot, const char *name, const char *value);
static const char *const brd_skill[][2] = {
    { "minInaccuracy", "0.1" }, { "maxInaccuracy", "0.35" }, { "minAimResponse", "20" }, { "maxAimResponse", "60" },
    { "minNonAutoFireDelay", "80" }, { "maxNonAutoFireDelay", "180" }, { "adsDelayFireTime", "25" }, { "adsDelayFireTimeScoped", "150" },
    { "minBurstFireTime", "700" }, { "maxBurstFireTime", "1000" }, { "minTimeBetweenBursts", "250" }, { "maxTimeBetweenBursts", "400" },
    { "averageEnemySightTime", "100" }, { "sightTurnAroundPenalty", "0.2" }, { "reactionTime", "50" },
    { "yawSpeed", "9" }, { "yawSpeedAds", "8" }, { "pitchSpeed", "8" }, { "pitchSpeedAds", "7" }, { "awareViewAngle", "60" },
    { "slideChance", "0.8" }, { "chanceToSeekOutKiller", "1" }, { "grenadeThrowbackChance", "0.5" },
    { "absoluteMaxWeapRangeScale_Rifle", "2" }, { "absoluteMaxWeapRangeScale_SMG", "2" }, { "absoluteMaxWeapRangeScale_Sniper", "2" },
    { "absoluteMaxWeapRangeScale_MG", "2" }, { "absoluteMaxWeapRangeScale_Pistol", "2" }, { "absoluteMaxWeapRangeScale_Spread", "2" },
};
/* [humanbots] the game's own movement settings for every BR bot (any difficulty): strafe in fights, sprint on its
 * own way (intelligentSprintLevel >= 1 turns on the sprint logic at 0x21fbed8), corner jumps, slides */
static const char *const hb_skill[4][2] = { { "strafeChance", "0.6" }, { "intelligentSprintLevel", "1" }, { "cornerJumpChance", "0.3" }, { "slideChance", "0.5" } };
/* [humanbots] more aggressive shooting (2026-12-10, user: "add more aggressive shooting"; hb_cfg[8], default on): every bot
 * that is not ELITE (BR ELITE has the sharper brd_skill set above) sees and answers faster, fires longer bursts with short
 * pauses, shoots from further away and goes after its killer. Accuracy stays a bit looser than ELITE: the misses come
 * from the human-like overshoot / drift of hb_apply. */
static const char *const hb_fire[][2] = {
    { "reactionTime", "80" }, { "averageEnemySightTime", "150" }, { "minAimResponse", "30" }, { "maxAimResponse", "90" },
    { "minInaccuracy", "0.15" }, { "maxInaccuracy", "0.45" }, { "sightTurnAroundPenalty", "0.3" }, { "awareViewAngle", "55" },
    { "minBurstFireTime", "600" }, { "maxBurstFireTime", "1000" }, { "minTimeBetweenBursts", "250" }, { "maxTimeBetweenBursts", "450" },
    { "minNonAutoFireDelay", "100" }, { "maxNonAutoFireDelay", "220" }, { "adsDelayFireTime", "40" }, { "chanceToSeekOutKiller", "1" },
    { "absoluteMaxWeapRangeScale_Rifle", "1.5" }, { "absoluteMaxWeapRangeScale_SMG", "1.5" }, { "absoluteMaxWeapRangeScale_MG", "1.5" },
    { "absoluteMaxWeapRangeScale_Pistol", "1.5" }, { "absoluteMaxWeapRangeScale_Spread", "1.5" },
};
static void hb_apply_fire(u64 bs) { for (int i = 0; i < (int)(sizeof hb_fire / sizeof hb_fire[0]); i++) ((skill_fn)IMG(0x21ef5d8))((void *)bs, hb_fire[i][0], hb_fire[i][1]); }
/* [hbcombat] (2026-12-11, user: "bots should tackle sprint and aim down sights when shoot, ... quickly move left to right and
 * back when shooting and when shooting they should not stop until their target is dead"). hb_cfg[11] bits: 1 tactical
 * sprint, 2 ADS when shooting, 4 strafe left/right while shooting, 8 keep firing (no pauses between bursts).
 * The game's own settings for it: aim down sights at every distance (fireFromHipDist 0) and one long burst per target. */
static const char *const hb_ads[][2] = { { "adsAllowed", "1" }, { "fireFromHipDist", "0" } };
static const char *const hb_hold[][2] = {
    { "minBurstFireTime", "6000" }, { "maxBurstFireTime", "10000" }, { "minTimeBetweenBursts", "0" }, { "maxTimeBetweenBursts", "40" },
    { "minNonAutoFireDelay", "70" }, { "maxNonAutoFireDelay", "140" },
};
static void hb_apply_combat(u64 bs, int cm) {
    if (cm & 2) for (int i = 0; i < 2; i++) ((skill_fn)IMG(0x21ef5d8))((void *)bs, hb_ads[i][0], hb_ads[i][1]);
    if (cm & 8) for (int i = 0; i < (int)(sizeof hb_hold / sizeof hb_hold[0]); i++) ((skill_fn)IMG(0x21ef5d8))((void *)bs, hb_hold[i][0], hb_hold[i][1]);
}
static int brd_apply_skill(u64 bs) {
    int ok = 0, n = (int)(sizeof brd_skill / sizeof brd_skill[0]);
    for (int i = 0; i < n; i++) ok += ((skill_fn)IMG(0x21ef5d8))((void *)bs, brd_skill[i][0], brd_skill[i][1]) & 1;
    return ok;
}
static u64 brd_ent(int i) { u64 p = RD64(IMG(0x56579d0)); u64 all = p ? RD64(p) : 0; return all ? all + (u64)i * 0x6d8 : 0; }
static u64 brd_bot(int i) {
    u64 cl = RD64(IMG(0x5657e70)); if (!cl) return 0;
    u64 client = RD64(cl + (u64)i * 8); if (!client) return 0;
    if (I32(client + 0xb360) != 2) return 0;
    return RD64(client + 0x6b0);
}
static int brd_is_bot(int i) { return brd_bot(i) != 0; }
static int brd_alive(int i, u64 *psout) {
    u64 e = brd_ent(i); if (!e) return 0; u64 ps = RD64(e + 0x168); if (!ps) return 0;
    if (I32(e + 0x1d0) <= 0 || I32(ps + 0x10) != 0) return 0;
    if (psout) *psout = ps; return 1;
}
/* the staging area (pre-match / Resurgence respawn holding spot): outside the path nodes' box by 2000, or under its
 * lowest node by 800 (Rebirth's is at sea, x -13000..-14000, z -1400..-1700) */
static int brd_staging_at(u64 a, int n, const float *p) {
    float *bb = S.bb;
    if (!a) return 1;
    if (a != S.ka || n != S.kn) {
        float b0[6] = { 3.4e38f, 3.4e38f, 3.4e38f, -3.4e38f, -3.4e38f, -3.4e38f };
        for (int i = 0; i < n; i++) { float *q = brd_node(a, i); if (q[0] == 0.f && q[1] == 0.f) continue;
            for (int j = 0; j < 3; j++) { if (q[j] < b0[j]) b0[j] = q[j]; if (q[j] > b0[3 + j]) b0[3 + j] = q[j]; } }
        memcpy(bb, b0, sizeof b0); S.ka = a; S.kn = n; S.box_n = n; for (int j = 0; j < 6; j++) S.box_v[j] = bb[j];   /* logged by brd_circle_tick: */
    }                                                                                                       /* the caller may hold brd_mx */
    float m = 2000.f;
    return p[0] < bb[0] - m || p[0] > bb[3] + m || p[1] < bb[1] - m || p[1] > bb[4] + m || p[2] < bb[2] - 800.f;
}
static int brd_staging(const float *p) {
    int n; u64 a = brd_nodes(&n);
    return brd_staging_at(a, n, p);
}
/* A point above the arena can be closer in XY than the other fighter. Keep pursuit
 * within one vertical band, never treating a map node or a downed player as a rival. */
static float *brd_arena_enemy(int j, unsigned team, const float *pos, u64 a, int n) {
    u64 ps;
    if (!brd_alive(j, &ps) || U8(ps + 0x8824) || U8(ps + 0x7bfc) == team) return 0;
    float *q = (float *)(ps + 0x40), dz = q[2] - pos[2];
    if (!(dz >= -64.f && dz <= 64.f && brd_d2(q, pos) < 3500.f * 3500.f)) return 0;
    return brd_staging_at(a, n, q) ? q : 0;
}
/* [goalq] queue a goal (kind 0) or a clear (kind 1) for client id; 1 = queued. Takes brd_mx: the callers run on the
 * engine's worker threads, brd_goals_enter on the server thread. That is the hard constraint of this block: nobody but
 * brd_goals_enter may call 0x2210f9c / 0x21e9e14 (a goal notifies the scripts, and the script VM has one thread). */
static int goalq_add(int id, int kind, const float *p, float radius, int type, int retry) {
    g_mutex_lock(&brd_mx);
    int k = S.gqn < GOALQ ? S.gqn++ : -1;
    if (k >= 0) { BrGoal *q = &S.gq[k]; q->id = id; q->kind = kind; q->type = type; q->retry = retry; q->r = radius; for (int j = 0; j < 3; j++) q->p[j] = p ? p[j] : 0.f; }
    g_mutex_unlock(&brd_mx);
    return k >= 0;
}
static int brd_goal(int id, float *p, float radius, int type, int retry) { return goalq_add(id, 0, p, radius, type, retry); }
static void brd_clear(int id) { goalq_add(id, 1, 0, 0.f, 0, 0); }
static int goalq_set(u64 bot, float *p, float radius, int type) { return ((goal_fn)IMG(0x2210f9c))((void *)bot, p, radius, type, 0, -1.f, 0) & 1; }
static void goalq_clear(u64 bot) { ((clear_fn)IMG(0x21e9e14))((void *)bot); }
void brd_goals_enter(GumInvocationContext *ic) {
    (void)ic;
    if (!S.gqn) return;
    g_mutex_lock(&brd_mx); int n = S.gqn; memcpy(S.gr, S.gq, sizeof(BrGoal) * n); S.gqn = 0; g_mutex_unlock(&brd_mx);
    for (int i = 0; i < n; i++) {
        BrGoal *q = &S.gr[i]; u64 ps, bot = brd_alive(q->id, &ps) ? brd_bot(q->id) : 0;
        /* A dropped goal must not leave mode set: otherwise the next decision waits for its timeout. */
        if (!bot || !RD64(bot)) { if (!q->kind && q->type >= 4) S.brb[q->id].mode = 0; continue; }
        if (q->kind) { goalq_clear(bot); continue; }
        int ok = goalq_set(bot, q->p, q->r, q->type);
        if (!ok && q->retry) { goalq_clear(bot); ok = goalq_set(bot, q->p, q->r, q->type); }
        if (!ok && q->type == 4) S.brb[q->id].mode = 0;
        if (!ok && q->type == 5) S.brb[q->id].mode = 0;   /* a refused return-to-circle goal is retried on the next decision */
    }
}
static void brd_teleport(u64 ent, float *p, float *ang) { ((teleport_fn)IMG(0x407ff18))(0, (void *)ent, p, ang); }

/* 出生点只取静态导航节点。+0x38 是动态节点绑定的实体序号；这类节点需要按实体变换，
 * 不能把节点内坐标直接当世界位置（static: reverse/engine/docs/ai-bots.md §6.1）。
 * 路径点本身就是 AI 可到达的位置；不再叠加水平偏移，避免把可走点推到墙内。 */
static int brd_spawn_node(u64 a, int k, float *out) {
    unsigned char *node = (unsigned char *)a + (u64)k * 0xc8;
    if (*(unsigned short *)(node + 0x38)) return 0;
    float *q = (float *)(node + 0x20);
    for (int j = 0; j < 3; j++) if (!(q[j] == q[j]) || q[j] < -1.0e7f || q[j] > 1.0e7f) return 0;
    if (q[0] == 0.f && q[1] == 0.f) return 0;
    for (int j = 0; j < 3; j++) out[j] = q[j];
    return 1;
}
static int brd_spawn_mark(int k) {
    for (int u = 0; u < S.nused; u++) if (S.used[u] == k) return 0;
    if (S.nused >= MAXC) return 0;
    S.used[S.nused++] = k; return 1;
}
static void brd_spawn_release(int id) {
    int k = S.drop_node[id] - 1; if (k < 0) return;
    for (int u = 0; u < S.nused; u++) if (S.used[u] == k) {
        S.used[u] = S.used[--S.nused];
        break;
    }
    S.drop_node[id] = 0;
}
static void brd_spawn_table(u64 a, int n) {
    if (a != S.drop_table || n != S.drop_count) {
        S.nused = 0; S.drop_table = a; S.drop_count = n;
        memset(S.drop_node, 0, sizeof S.drop_node);
    }
}
/* 取最近静态点与坐标只使用同一份 a/n。随后预留前再核对引擎当前表仍是这份，
 * 不把一个快照的索引交给另一张表解引用。调用方持有 brd_mx。 */
static int brd_spawn_reserve_snapshot(int id, u64 a, int n, int k, float *out) {
    int current_n; u64 current = brd_nodes(&current_n);
    if (!a || !current || current != a || current_n != n || k < 0 || k >= n) return 0;
    if (!brd_spawn_node(a, k, out)) return 0;
    brd_spawn_table(a, n);
    /* 空中玩家只借用地面参考坐标。已占用时沿用原持有者，不能因此把玩家留在海面外。 */
    if (!brd_spawn_mark(k)) return 2;
    S.drop_node[id] = k + 1;
    return 1;
}
/* 越界判定和最近点必须取自同一份静态节点，避免动态坐标误判玩家的正常跳伞。
 * 离可用节点超过 1.5 倍平均间距才做海面外的空中纠偏。 */
static int brd_spawn_nearest2d(const float *p, u64 *table, int *count, int *index, int *offmap) {
    int n; u64 a = brd_nodes(&n); if (!a) return 0;
    int best = -1, st = brd_node_step(n), m = 0; float bd = 3.4e38f, q[3];
    float x0 = 3.4e38f, y0 = 3.4e38f, x1 = -3.4e38f, y1 = -3.4e38f;
    for (int i = 0; i < n; i += st) {
        if (!brd_spawn_node(a, i, q)) continue;
        m++;
        if (q[0] < x0) x0 = q[0]; if (q[0] > x1) x1 = q[0];
        if (q[1] < y0) y0 = q[1]; if (q[1] > y1) y1 = q[1];
        float d = brd_d2(q, p); if (d < bd) { bd = d; best = i; }
    }
    if (best < 0) return 0;
    *offmap = m >= 4 && x1 > x0 && y1 > y0 && bd > 2.25f * (x1 - x0) * (y1 - y0) / (float)(m * st);
    *table = a; *count = n; *index = best; return 1;
}
/* 全图取样，从合法样本中选离已有出生点最远的一项。每台人机最多取样 32 次，
 * 不能按表顺序截取前缀，邻近索引的节点可能集中在同一个区域。 */
static int brd_pick_drop(int id, unsigned team, float *out) {
    (void)team;
    int n; u64 a = brd_nodes(&n); if (!a) return 0;
    brd_spawn_table(a, n);
    int best = -1, valid = 0; float best_min = -1.f, best_q[3];
    for (int trial = 0; trial < 32 && valid < 24; trial++) {
        int k = (int)(brd_rand() % (unsigned)n); float q[3];
        if (!brd_spawn_node(a, k, q)) continue;
        float md = 3.4e38f;
        for (int u = 0; u < S.nused; u++) {
            float *other = brd_node(a, S.used[u]); float d = brd_d2(other, q);
            if (d < md) md = d;
            if (md < 1.f) break;
        }
        if (md < 1.f) continue;
        valid++;
        if (md > best_min) { best_min = md; best = k; for (int j = 0; j < 3; j++) best_q[j] = q[j]; }
    }
    if (best < 0 || !brd_spawn_mark(best)) return 0;
    S.drop_node[id] = best + 1;
    for (int j = 0; j < 3; j++) out[j] = best_q[j];
    out[2] += 40.f;   /* 只保留传送离地间隙；水平坐标与节点完全一致 */
    return 1;
}
/* 最近样本必须与已有落点分开，且只在 3500 内；半径外或没有空位时保留原落点。 */
#define BRD_REGROUP_RADIUS2 (3500.f * 3500.f)
static int brd_pick_near(int id, const float *center, float *out) {
    int n; u64 a = brd_nodes(&n); if (!a) return 0;
    brd_spawn_table(a, n);
    int best = -1; float bd = 3.4e38f, best_q[3];
    for (int trial = 0; trial < 256; trial++) {
        int k = (int)(brd_rand() % (unsigned)n), used = 0;
        float q[3]; if (!brd_spawn_node(a, k, q)) continue;
        float d = brd_d2(q, center); if (d >= bd || d > BRD_REGROUP_RADIUS2) continue;
        for (int u = 0; u < S.nused; u++) if (brd_d2(brd_node(a, S.used[u]), q) < 1.f) { used = 1; break; }
        if (used) continue;
        bd = d; best = k; for (int j = 0; j < 3; j++) best_q[j] = q[j];
    }
    if (best < 0 || !brd_spawn_mark(best)) return 0;
    S.drop_node[id] = best + 1;
    for (int j = 0; j < 3; j++) out[j] = best_q[j];
    out[2] += 40.f;
    return 1;
}
static void brd_deploy(int id, u64 ent, u64 ps, int why, int sky) {   /* why: 0 drop, 1 skydive, 2 respawn skydive; sky: from 4500 above */
    unsigned team = U8(ps + 0x7bfc);
    float p[3]; int now = br_now();
    g_mutex_lock(&brd_mx);
    int got = brd_pick_drop(id, team, p);
    if (got) { for (int j = 0; j < 3; j++) S.spot[id][j] = p[j]; S.brb[id].deployed = 1; S.brb[id].dead = 0; S.brb[id].deploy_t = now ? now : 1; }
    g_mutex_unlock(&brd_mx);
    /* A nonempty node table may still contain only zero coordinates during streaming.
     * Keep the plane-exit edge and use the existing 200 ms node refresh cadence. */
    if (!got) { S.brb[id].prev_pm = 1; S.brb[id].drop_wait = now + 200; return; }
    BrBot *b = &S.brb[id];
    b->jumped = 1; b->drop_wait = 0;
    if (b->mode) { u64 bs = brd_bot(id); if (bs) brd_clear(id); }   /* our old zone / hunt / roam goal is void now */
    float ang[3] = { 0, *(float *)(ps + 0x2d0), 0 };
    float ground = p[2];
    if (sky) p[2] += 4500.f;   /* a skydive down (spot keeps the ground point for the squad) */
    brd_teleport(ent, p, ang);
    for (int j = 0; j < 3; j++) *(float *)(ps + 0x4c + 4 * j) = 0;
    b->stage_t = 0; b->stg = 0; b->stg_t = now; b->mode = 0; b->next_t = now + 3000 + id * 97;
    b->last_move_t = now; for (int j = 0; j < 3; j++) b->last[j] = p[j]; b->last[2] = ground;
    config[16 + id * 8] = 3;   /* "landed": the Lab's starter gun / fists swap */
    evt(1, id, why, (int)team, (int)p[0], (int)p[1], (int)p[2], 0, 0);
}

/* per client, every server frame (Interceptor on 0x40789c0, x0 = the entity) */
/* ---- bot death drop (PC: runtime/lab_offline.c brdd_*): a dead bot only left the game's loot bag, empty (bots get
 * their guns natively, never into the game's BR inventory). Its guns now fall to the ground as weapon pickups:
 * Drop_Weapon 0x40ae340, then G_SetOrigin 0x3fcb1a8 at the death spot (the engine's own placement is an empty stub).
 * The guns of every living bot are copied about once a second; a death queues them; brd_drop_enter (on the bot think
 * 0x4070928, where the bot guns are granted) spawns them. Not in this per-client frame: it runs on the server's worker
 * threads, and a new weapon handle there stops the server ("... while processing weapon map workers").
 * The spawner raises DEV ERROR 1128 for a weapon without a world model (def table *(img+0x56579c8), model def+0x38). */
typedef u64 (*map_fn)(void);
typedef int (*wclass_fn)(void *, int);
typedef u64 (*wdrop_fn)(void *, void *, int, int, void *);
typedef void (*setorg_fn)(void *, float *, int, int);
static int dd_model(unsigned wid) { u64 t = RD64(IMG(0x56579c8)); if (!t || !wid) return 0; u64 d = RD64(t + (u64)wid * 8); return d && RD64(d + 0x38) != 0; }
static void dd_snap(int id, u64 ps, int now) {
    if (S.dd_t[id] && now - S.dd_t[id] < 1000 && now >= S.dd_t[id]) return;
    S.dd_t[id] = now ? now : 1;
    u64 map = ((map_fn)IMG(0x3f97164))(); if (!map) return;
    u64 entries = RD64(map + 8); if (!entries) return;
    u64 limits = RD64(IMG(0x5657ea8)); if (!limits) { S.dd_n[id] = 0; return; }
    unsigned lim = *(volatile unsigned short *)limits, wlim = *(volatile unsigned *)IMG(0xe0aabd0); int n = 0;
    for (int i = 0; i < 15 && n < 3; i++) {
        unsigned h = *(volatile unsigned short *)(ps + 0x964 + 2 * i); if (!h || h >= lim) continue;
        u64 o = entries + (u64)h * 96 + 2; unsigned wid = *(volatile unsigned short *)o;
        if (!wid || wid > wlim) continue;
        int k = ((wclass_fn)IMG(0x46c5720))((void *)o, 0); if (k < 1 || k > 6 || !dd_model(wid)) continue;
        memset(S.dd_desc[id][n], 0, 0x60); memcpy(S.dd_desc[id][n], (void *)o, 0x5e); n++;
    }
    S.dd_n[id] = (unsigned char)n;
}
static void dd_died(int id, const float *pos) {
    if (!S.dd_n[id]) return;
    g_mutex_lock(&brd_mx);
    if (S.dqn < 32) { int k = S.dqn++; S.dq[k].id = (short)id; S.dq[k].n = S.dd_n[id];
        for (int j = 0; j < 3; j++) S.dq[k].pos[j] = pos[j]; memcpy(S.dq[k].desc, S.dd_desc[id], sizeof S.dq[k].desc); }
    S.dd_n[id] = 0; S.dd_t[id] = 0;
    g_mutex_unlock(&brd_mx);
}
void brd_drop_enter(GumInvocationContext *ic) {
    (void)ic;
    if (!S.dqn) return;
    static const float off[3][2] = { { 28.f, 0.f }, { -14.f, 24.f }, { -14.f, -24.f } };
    BrDrop q[32]; int n;
    g_mutex_lock(&brd_mx);
    n = S.dqn; memcpy(q, S.dq, sizeof q[0] * n); S.dqn = 0;
    g_mutex_unlock(&brd_mx);
    for (int k = 0; k < n; k++) {
        u64 ent = brd_ent(q[k].id); if (!ent) continue;
        int got = 0;
        for (int j = 0; j < q[k].n; j++) {
            unsigned char *w = q[k].desc[j];
            if (!dd_model(*(unsigned short *)w)) continue;
            u64 item = ((wdrop_fn)IMG(0x40ae340))((void *)ent, w, 0, 0, 0);
            if (!item) continue;
            if (I32(item + 0x14) != 4) {
                float o[3]; o[0] = q[k].pos[0] + off[j][0]; o[1] = q[k].pos[1] + off[j][1]; o[2] = q[k].pos[2] + 20.f;
                ((setorg_fn)IMG(0x3fcb1a8))((void *)item, o, 1, 0);
                I32(item + 0x18) = br_now();
            }
            got++;
            if (S.dd_logs < 60) { S.dd_logs++; evt(10, q[k].id, *(unsigned short *)w, got, 0, 0, 0, 0, 0); }
        }
    }
}
/* [droppath] the bots of a human's squad that the game ejected in the same moment (dropped < 3 s ago, before the human's
 * jump was handled): next to the ground point under the human's jump, as squads jump together */
static void brd_regroup(int id, unsigned team) {
    float *hs = S.spot[id]; if (hs[0] == 0.f && hs[1] == 0.f) return;
    int now = br_now();
    for (int j = 0, mc = brd_maxc(); j < mc; j++) {
        if (j == id || !brd_is_bot(j)) continue;
        BrBot *o = &S.brb[j]; if (!o->jumped || !o->deploy_t || (unsigned)(now - o->deploy_t) > 3000u) continue;
        u64 ps; if (!brd_alive(j, &ps)) continue;
        if (U8(ps + 0x7bfc) != team) continue;
        u64 e = brd_ent(j); if (!e) continue;
        float ang[3] = { 0, *(float *)(ps + 0x2d0), 0 }, p[3];
        g_mutex_lock(&brd_mx);
        u64 table = S.drop_table; int count = S.drop_count;
        int old = S.drop_node[j] - 1; brd_spawn_release(j);
        int got = brd_pick_near(j, hs, p);
        if (!got && old >= 0 && table == S.drop_table && count == S.drop_count && brd_spawn_mark(old)) S.drop_node[j] = old + 1;
        if (got) { for (int k = 0; k < 3; k++) S.spot[j][k] = p[k]; o->deploy_t = now ? now : 1; }
        g_mutex_unlock(&brd_mx);
        if (!got) continue;
        brd_teleport(e, p, ang); for (int k = 0; k < 3; k++) *(float *)(ps + 0x4c + 4 * k) = 0;
        for (int k = 0; k < 3; k++) o->last[k] = p[k];
        evt(1, j, 3, (int)team, (int)p[0], (int)p[1], (int)p[2], 0, 0);
    }
}
void brd_on_enter(GumInvocationContext *ic) {
    S.srv++;
    if (!config[0]) return;
    unsigned char *entp = gum_invocation_context_get_nth_argument(ic, 0); if (!entp) return;
    u64 ent = (u64)entp;
    int mc = brd_maxc(), id = *(short *)entp; if (id < 0 || id >= MAXC || id >= mc) return;
    u64 ps = RD64(ent + 0x168); if (!ps) return;
    BrBot *b = &S.brb[id]; int now = br_now();
    if (id == 0) S.last_frame_time = now;
    if (now + 5000 < S.last_eject) brd_reset();   /* new match: the level clock went back */
    u64 botp = brd_bot(id); int pm = I32(ps + 0x10), hp = I32(ent + 0x1d0), bot = botp != 0;
    float *pos = (float *)(ps + 0x40);
    if (hp <= 0) {
        int first_dead = b->deployed && !b->dead;
        if (S.dd_on && first_dead && bot) dd_died(id, pos);
        if (b->mode) { brd_clear(id); b->mode = 0; b->next_t = now + 500 + (id & 15) * 25; }   /* queued clear follows a goal queued earlier in this frame */
        if (first_dead) { g_mutex_lock(&brd_mx); brd_spawn_release(id); g_mutex_unlock(&brd_mx); }
        if (b->deployed) b->dead = 1; b->prev_pm = pm; b->stage_t = 0; b->last_move_t = now; return;
    }
    if (S.dd_on && bot && b->deployed) dd_snap(id, ps, now);
    int prev = b->prev_pm;
    if (pm == 0 && ((b->drop_wait && now < b->drop_wait) || !brd_nodes_live(now))) return;   /* keep prev_pm=1 until nodes are ready: do not consume the plane-exit edge */
    b->prev_pm = pm;
    if (pm != 0) return;
    if (U8(ps + 0x8824)) return;   /* downed */
    /* The first live position after a death must not use a cached map/arena classification. */
    if (b->dead) { b->stg = brd_staging(pos); b->stg_t = now; }
    if (prev == 1 && !(b->dead && b->stg)) {   /* left the plane */
        if (S.last_eject < now) S.last_eject = now;
        if (!b->jumped && !bot) {
            u64 a = 0; int na = 0, k = -1, offmap = 0; float q[3];
            int found = brd_spawn_nearest2d(pos, &a, &na, &k, &offmap);
            g_mutex_lock(&brd_mx);
            int valid = found && brd_spawn_reserve_snapshot(id, a, na, k, q);
            for (int j = 0; j < 3; j++) S.spot[id][j] = valid ? q[j] : 0.f;
            b->jumped = 1; b->deployed = 1; b->dead = 0; b->deploy_t = now ? now : 1;
            g_mutex_unlock(&brd_mx);
            int rescue = valid && offmap;
            if (rescue) {
                float p[3] = { q[0], q[1], q[2] + 4500.f }, ang[3] = { 0, *(float *)(ps + 0x2d0), 0 };
                brd_teleport(ent, p, ang);
                for (int j = 0; j < 3; j++) *(float *)(ps + 0x4c + 4 * j) = 0;
            }
            b->stage_t = 0; b->stg = 0; b->stg_t = now; b->mode = 0; b->next_t = now + 3000 + id * 97;
            b->last_move_t = now; for (int j = 0; j < 3; j++) b->last[j] = rescue ? q[j] : pos[j];
            config[16 + id * 8] = 3;
            evt(1, id, rescue ? 1 : 2, (int)U8(ps + 0x7bfc), (int)pos[0], (int)pos[1], (int)pos[2], 0, 0);
            brd_regroup(id, U8(ps + 0x7bfc));
            return;
        }
        if (!b->jumped) { brd_deploy(id, ent, ps, 0, 0); return; }   /* the first drop (bots) */
        /* a later plane exit: the game's Resurgence redeploy (a skydive from high above the map) - its own */
        b->deployed = 1; b->dead = 0; b->deploy_t = now ? now : 1; b->mode = 0; b->next_t = now + 3000 + id * 97; b->last_move_t = now;
        g_mutex_lock(&brd_mx);
        brd_spawn_release(id);
        for (int j = 0; j < 3; j++) S.spot[id][j] = 0;
        g_mutex_unlock(&brd_mx);
        for (int j = 0; j < 3; j++) b->last[j] = pos[j];
        config[16 + id * 8] = 3;
        evt(8, id, (int)U8(ps + 0x7bfc), (int)pos[0], (int)pos[1], (int)pos[2], 0, 0, 0);
        return;
    }
    if (S.last_eject < 0) return;   /* pre-match / still in the plane: the game's own behaviour */
    if (now - b->stg_t >= 500 || now < b->stg_t) { b->stg = brd_staging(pos); b->stg_t = now; }
    if (b->stg) {
        /* Path nodes describe the map, not the holding arena. Map goals and their 30 s teleport timer stay off here.
         * A dead bot that becomes alive in this area is a Gulag contender: drive it with the same queued enemy goal
         * (type 4) as the map hunt. The job is refreshed while it moves and cleared when it returns to the map. */
        b->last_move_t = now;
        if (!bot || (!b->dead && !b->stage_t)) {
            b->dead = 0;
            if (b->mode) { brd_clear(id); b->mode = 0; b->next_t = now + 500 + (id & 15) * 25; }
            b->stage_t = 0; return;
        }
        if (!b->stage_t) {
            b->stage_t = now ? now : 1; b->dead = 0; b->rival = -1;
            if (b->mode) { brd_clear(id); b->mode = 0; }
            b->next_t = now + 800 + (id & 15) * 25;
            return;
        }
        if (now < b->next_t) return;
        b->next_t = now + 1000 + (id & 15) * 25;
        int n; u64 a = brd_nodes(&n);
        unsigned team = U8(ps + 0x7bfc);
        int k = b->rival;
        float *target = a && k >= 0 && k < mc ? brd_arena_enemy(k, team, pos, a, n) : 0;
        if (target && b->mode && brd_d2(target, b->goal) < 48.f * 48.f &&
            (now < b->mode_until || brd_d2(target, pos) <= 96.f * 96.f)) return;
        if (!target && a) {
            float best = 3500.f * 3500.f;
            for (int j = 0; j < mc; j++) {
                if (j == id || j == b->rival) continue;
                float *q = brd_arena_enemy(j, team, pos, a, n); if (!q) continue;
                float d = brd_d2(q, pos);
                if (d < best) { best = d; k = j; target = q; }
            }
        }
        if (b->mode) { brd_clear(id); b->mode = 0; }
        b->rival = target ? k : -1;
        if (!target) return;
        for (int j = 0; j < 3; j++) b->goal[j] = target[j];
        if (brd_goal(id, b->goal, 96.f, 4, 0)) { b->mode = 2; b->mode_until = now + 4000; }
        return;
    }
    b->dead = 0;
    if (b->stage_t) {
        if (b->mode) brd_clear(id);
        b->mode = 0; b->stage_t = 0; b->rival = -1;
        b->next_t = now + 500 + (id & 15) * 25;
    }
    if (!b->deployed) { b->deployed = 1; b->deploy_t = now ? now : 1; S.spot[id][0] = S.spot[id][1] = S.spot[id][2] = 0; config[16 + id * 8] = 3; }
    /* [tune 2026-12-14] kept at 20 s per bot on purpose: this block is 1-29 engine setting calls (0x21ef5d8) per bot,
     * so shortening it would cost CPU where the user asked to save it, and it does not change over a match. */
    if (bot && (brd_elite() || S.hb_cfg[0]) && (!b->skill_t || now - b->skill_t > 20000 || now < b->skill_t)) {   /* ELITE skill, [humanbots] movement settings */
        u64 bs0 = botp;
        if (bs0 && brd_elite()) { int ok = brd_apply_skill(bs0); if (S.nskill_log < 3) { S.nskill_log++; evt(9, id, ok, 29, 0, 0, 0, 0, 0); } }
        if (bs0 && S.hb_cfg[0] && S.hb_cfg[7]) for (int i = 0; i < 4; i++) ((skill_fn)IMG(0x21ef5d8))((void *)bs0, hb_skill[i][0], hb_skill[i][1]);
        if (bs0 && S.hb_cfg[0] && S.hb_cfg[8] && !brd_elite()) hb_apply_fire(bs0);
        if (bs0 && S.hb_cfg[0] && S.hb_cfg[11]) hb_apply_combat(bs0, S.hb_cfg[11]);   /* [hbcombat] after ELITE / aggressive: wins */
        b->skill_t = now ? now : 1; }
    /* [tune 2026-12-14] the 2.5 s decision cadence is deliberately unchanged: the user asked for fewer CPU cycles, not
     * faster bots, and shrinking it multiplies the O(path nodes) scans below (the outside-the-circle nearest node, the
     * roam candidates, brd_nearest on a hunt) by the number of bots. The main-thread director tick is a separate
     * 250 ms timer in the wiring shell (it was 200 ms there, not here); no change in this file shortens any interval. */
    if (!bot || now < b->next_t) return;
    b->next_t = now + 2500;
    u64 bs = botp; if (!bs) return;
    /* One circle and one node snapshot per decision, not per candidate. */
    float cx = 0.f, cy = 0.f, r = 0.f;
    int haveC = brd_circle(&cx, &cy, &r);
    float safe = r * 0.9f; safe *= safe;
    int n; u64 a = brd_nodes(&n); int st = brd_node_step(n);
    /* stuck: no progress for 30 s although the goal is away -> a random node 600..3000 away (out of the humans' sight) */
    if (brd_d2(pos, b->last) > 120.f * 120.f) { b->last_move_t = now; for (int j = 0; j < 3; j++) b->last[j] = pos[j]; }
    float *g = (float *)(bs + 0x2a0); int gtype = I32(bs + 0x2d4);
    if (now - b->last_move_t > 30000 && gtype > 0 && brd_d2(pos, g) > 500.f * 500.f) {
        int seen = 0;
        for (int j = 0; j < mc && !seen; j++) { u64 hp2; if (j == id || brd_is_bot(j) || !brd_alive(j, &hp2)) continue;
            if (brd_d2((float *)(hp2 + 0x40), pos) < 3000.f * 3000.f) seen = 1; }
        if (!seen) {
            int k = -1, nc = 0; int cand[512];
            for (int i = 0; i < n && nc < 512; i += st) { float *q = brd_node(a, i); float d = brd_d2(q, pos); if (d > 600.f * 600.f && d < 3000.f * 3000.f && (!haveC || brd_inside(q, cx, cy, safe))) cand[nc++] = i; }
            if (nc) k = cand[brd_rand() % nc];
            if (k >= 0) { float *q = brd_node(a, k); float p[3] = { q[0], q[1], q[2] + 40.f }, ang[3] = { 0, 0, 0 };
                brd_teleport(ent, p, ang); b->last_move_t = now; for (int j = 0; j < 3; j++) b->last[j] = p[j];
                evt(4, id, (int)pos[0], (int)pos[1], (int)pos[2], k, 0, 0, 0); }
        }
    }
    if (haveC && !brd_inside(pos, cx, cy, safe)) {   /* outside the next circle: the nearest node inside it */
        float best = 3.4e38f; int k = -1; float inner = r * 0.6f; inner *= inner;
        for (int i = 0; i < n; i += st) { float *q = brd_node(a, i); if (!brd_inside(q, cx, cy, inner)) continue; float d = brd_d2(q, pos); if (d < best) { best = d; k = i; } }
        if (k >= 0 && (b->mode != 1 || brd_d2(brd_node(a, k), b->goal) > 1.f)) {
            float *q = brd_node(a, k); for (int j = 0; j < 3; j++) b->goal[j] = q[j];
            int ok = brd_goal(id, b->goal, 256.f, 5, 0); b->mode = ok ? 1 : 0;
            evt(3, id, (int)pos[0], (int)pos[1], (int)q[0], (int)q[1], ok, 0, 0);
        }
        return;
    }
    if (b->mode == 1) { brd_clear(id); b->mode = 0; }
    if (b->mode && (now > b->mode_until || brd_d2(pos, b->goal) < 300.f * 300.f)) { brd_clear(id); b->mode = 0; }
    if (b->mode) return;
    gtype = I32(bs + 0x2d4);
    unsigned team = U8(ps + 0x7bfc);
    if ((brd_rand() % (brd_elite() ? 2 : 4)) == 0) {   /* hunt: the nearest enemy inside the circle, within 3500 (ELITE: 5000, every other check) */
        float hr = brd_elite() ? 5000.f : 3500.f, best = hr * hr; int k = -1;
        for (int j = 0; j < mc; j++) { u64 p2; if (j == id || !brd_alive(j, &p2)) continue;
            if (U8(p2 + 0x7bfc) == team) continue;
            float *q = (float *)(p2 + 0x40); float d = brd_d2(q, pos);
            if (d < best && (!haveC || brd_inside(q, cx, cy, safe)) && !brd_staging_at(a, n, q)) { best = d; k = j; } }
        if (k >= 0) {
            u64 p2; if (!brd_alive(k, &p2)) return;
            float *q = (float *)(p2 + 0x40); int kn = brd_nearest(a, n, q);
            float *t = (kn >= 0 && brd_d2(brd_node(a, kn), q) < 800.f * 800.f) ? brd_node(a, kn) : q;
            for (int j = 0; j < 3; j++) b->goal[j] = t[j];
            if (brd_goal(id, b->goal, 300.f, 4, 0)) { b->mode = 2; b->mode_until = now + 25000; evt(2, id, k, (int)best, 0, 0, 0, 0, 0); }
            return;
        }
    }
    if (gtype <= 1 && haveC && (gtype == 0 || !brd_inside(g, cx, cy, safe))) {   /* the game's goal is outside the circle (or none): roam inside */
        int cand2[512]; int nc = 0; float roam = r * 0.8f; roam *= roam;
        for (int i = 0; i < n && nc < 512; i += st) { float *q = brd_node(a, i); if (brd_inside(q, cx, cy, roam) && brd_d2(q, pos) < 4000.f * 4000.f) cand2[nc++] = i; }
        if (!nc) for (int i = 0; i < n && nc < 512; i += st) if (brd_inside(brd_node(a, i), cx, cy, roam)) cand2[nc++] = i;
        if (nc) { float *q = brd_node(a, cand2[brd_rand() % nc]); for (int j = 0; j < 3; j++) b->goal[j] = q[j];
            if (brd_goal(id, b->goal, 256.f, 4, 0)) { b->mode = 3; b->mode_until = now + 45000; } }
    }
}

/* the JS upgrade-gun hook (0x4070928) asks: 1 = give this bot its one upgrade gun now (marked as given) */
int brd_upgrade_ok(int id) {
    if (!config[0] || id < 1 || id >= MAXC) return 0;
    BrBot *b = &S.brb[id]; if (b->upgraded || !b->deployed || !b->deploy_t || !brd_is_bot(id)) return 0;
    int now = br_now(); if (now - b->deploy_t < (brd_elite() ? 20000 + (id % 12) * 2500 : 60000 + (id % 12) * 4000)) return 0;
    u64 ps; if (!brd_alive(id, &ps) || U8(ps + 0x8824)) return 0;
    if (brd_staging((float *)(ps + 0x40))) return 0;
    b->upgraded = 1; return 1;
}

/* ===================================================================================================================
 * [humanbots] human-like BR bots, on the bot's user command: Interceptor on 0x21efd58 (the bot's per-frame command
 * builder, x0 = server client, x1 = the command; client+0x6b0 = bot, bot[0] = its entity). After the game filled the
 * command (onLeave) this layer
 *   - aim: adds an offset to the command's view angles (cmd+0x2c pitch, +0x30 yaw: 20-bit sign+magnitude of
 *     degrees/180, encoder 0x154f0c0). A fast turn that stops (the bot snapped onto something) starts a damped spring
 *     in the turn's direction: the view runs past the target and settles back (overshoot, sometimes a small
 *     undershoot). Long sprays drift (random walk + a slow climb), small tremor in fights. The bot's own aim is
 *     untouched, so it keeps firing while the view swings past: misses like a human's.
 *   - movement (only with known button bits, hb_cfg): sprint while travelling, slide (crouch while sprinting) going
 *     into a fight, jump shots and crouch drops in fights.
 *   - calibration (hb_cfg[5]): each bot holds one command bit for 0.4 s in turn and the effect is logged (event 11),
 *     plus which bits the game's own bot logic sets (event 12): that is how the bit numbers are found.
 * Cmd: +0 buttons (u64), +0xf4 forward move (s8), +0xf5 side move. ps (ent+0x168): +0x40 origin, +0x4c velocity. */
void hb_set_cfg(int i, int v) { if (i >= 0 && i < 12) S.hb_cfg[i] = v; }
static float hb_dec(int v) { float m = (float)(v & 0x7ffff) * (180.f / 524287.f); return (v >> 19) & 1 ? -m : m; }
static int hb_enc(float a) {
    while (a > 180.f) a -= 360.f; while (a < -180.f) a += 360.f;
    int neg = a < 0.f; float m = neg ? -a : a; if (m > 180.f) m = 180.f;
    int q = (int)(m * (524287.f / 180.f) + 0.5f); if (q > 524287) q = 524287;
    return (neg << 19) | q;
}
static float hb_wrap(float a) { while (a > 180.f) a -= 360.f; while (a < -180.f) a += 360.f; return a; }
static float hb_u(void) { return (float)(brd_rand() & 0xffff) / 65535.f; }                 /* 0..1 */
static float hb_n(void) { return (hb_u() + hb_u() + hb_u() - 1.5f) * 1.41f; }               /* ~normal, sd ~1 */
static float hb_abs(float x) { return x < 0.f ? -x : x; }
static float hb_clamp(float x, float lo, float hi) { return x < lo ? lo : x > hi ? hi : x; }
static float hb_sqrt(float x) { if (x <= 0.f) return 0.f; union { float f; unsigned u; } v = { x }; v.u = (v.u >> 1) + 0x1fbd1df5; float r = v.f; r = 0.5f * (r + x / r); return 0.5f * (r + x / r); }   /* no libm in the CModule */
#define HB_BIT(c, k) ((k) >= 0 && (k) < 64 && ((c) >> (k)) & 1ULL)
#define HB_SET(c, k) do { if ((k) >= 0 && (k) < 64) (c) |= 1ULL << (k); } while (0)

static void hb_apply(u64 client, unsigned char *cmd) {
    if (!S.hb_cfg[0]) return;
    /* multiplayer (2026-12-10, user: "add the realistic bot to multiplayer"): config[0] is the Lab's BR switch, so 0 = a
     * multiplayer match. There is no BR director state then (no plane, gulag or deploy tracking): only the alive /
     * normal-movement checks below, and the movement settings (hb_skill) are set here every 20 s per bot. */
    int mp = !config[0];
    if (!mp && S.last_eject < 0) return;
    u64 bot = RD64(client + 0x6b0); if (!bot) return;
    u64 ent = RD64(bot); if (!ent) return;
    int id = *(short *)ent; if (id < 0 || id >= MAXC) return;
    u64 ps = RD64(ent + 0x168); if (!ps) return;
    if (mp && !S.hb_cfg[U8(ps + 0x7bfc) == 2 ? 10 : 9]) return;   /* [realistic] this team's difficulty is not REALISTIC (hb_cfg[9] team 1, [10] team 2) */
    BrBot *b = &S.brb[id]; HbBot *h = &S.hb[id];
    int now = br_now();
    if (I32(ent + 0x1d0) <= 0 || I32(ps + 0x10) != 0 || U8(ps + 0x8824) || (!mp && (!b->deployed || b->dead || b->stg))) { h->t = 0; h->flick = 0; return; }
    if (mp && (S.hb_cfg[7] || S.hb_cfg[8] || S.hb_cfg[11]) && (!h->mskill_t || now - h->mskill_t > 20000 || now < h->mskill_t)) {
        u64 bs0 = brd_bot(id);
        if (bs0 && S.hb_cfg[7]) for (int i = 0; i < 4; i++) ((skill_fn)IMG(0x21ef5d8))((void *)bs0, hb_skill[i][0], hb_skill[i][1]);
        if (bs0 && S.hb_cfg[8]) hb_apply_fire(bs0);
        if (bs0 && S.hb_cfg[11]) hb_apply_combat(bs0, S.hb_cfg[11]);
        h->mskill_t = now ? now : 1;
    }
    int dtm = h->t ? now - h->t : 50; h->t = now;
    if (dtm <= 0) return;   /* same server frame again */
    if (dtm > 200) { dtm = 50; h->o[0] = h->o[1] = h->v[0] = h->v[1] = h->d[0] = h->d[1] = h->dv[0] = h->dv[1] = 0.f; h->flick = 0; h->raw[0] = 999.f; }
    float dt = (float)dtm * 0.001f;
    u64 *btn = (u64 *)cmd; u64 c = *btn;
    int *ang = (int *)(cmd + 0x2c);
    float *vel = (float *)(ps + 0x4c), *pos = (float *)(ps + 0x40);
    float sp = vel[0] * vel[0] + vel[1] * vel[1];

    /* which bits the game's own bot logic sets (event 12 every 30 s, while calibrating) */
    if (S.hb_cfg[5]) {
        for (int k = 0; k < 48; k++) if ((c >> k) & 1ULL) S.hb_hist[k]++;
        S.hb_hist_n++;
        if (!S.hb_hist_t) S.hb_hist_t = now;
        if (now - S.hb_hist_t > 30000 && S.hb_logs < 12) {
            S.hb_logs++;
            int pm[48]; for (int k = 0; k < 48; k++) pm[k] = S.hb_hist_n ? S.hb_hist[k] * 1000 / S.hb_hist_n : 0;   /* per mille of bot frames */
            for (int k = 0; k < 48; k += 8) evt(12, k, S.hb_hist_n, pm[k] << 10 | pm[k + 1], pm[k + 2] << 10 | pm[k + 3], pm[k + 4] << 10 | pm[k + 5], pm[k + 6] << 10 | pm[k + 7], 0, 0);
            memset(S.hb_hist, 0, sizeof S.hb_hist); S.hb_hist_n = 0; S.hb_hist_t = now;
        }
        /* probe: one bit per bot at a time, held 0.4 s, watched 0.8 s */
        if (!h->cal_t) { h->cal_t = now + 1500 + (id % 8) * 200; h->cal_bit = (id * 7 + S.hb_cal_n) % 48; }
        else if (now >= h->cal_t && now < h->cal_t + 400) {
            if (h->cal_f0 == 0 && h->cal_sp == 0.f) { h->cal_z0 = pos[2]; h->cal_f0 = I32(ps + 0x1c); h->cal_f1 = I32(ps + 0x18); h->cal_vz = 0.f; h->cal_sp = sp + 1.f; }
            HB_SET(c, h->cal_bit); *btn = c;
            if (vel[2] > h->cal_vz) h->cal_vz = vel[2];
        } else if (now >= h->cal_t + 400 && now < h->cal_t + 1200) {
            if (vel[2] > h->cal_vz) h->cal_vz = vel[2];
            if (now >= h->cal_t + 600 && h->cal_f0 != -1) {   /* flags a moment after the press */
                int f0 = I32(ps + 0x1c) ^ h->cal_f0, f1 = I32(ps + 0x18) ^ h->cal_f1;
                if (S.hb_cal_n < 400) evt(11, id, h->cal_bit, (int)(h->cal_vz), (int)(pos[2] - h->cal_z0), f0, f1, (int)(sp > 0.f ? sp : 0.f) / 100, (int)h->cal_sp / 100);
                S.hb_cal_n++; h->cal_f0 = -1;
            }
        } else if (now >= h->cal_t + 1200) {
            h->cal_f0 = 0; h->cal_sp = 0.f; h->cal_t = now + 600; h->cal_bit = (h->cal_bit + 5 + (int)(brd_rand() % 3)) % 48;
            if (S.hb_cfg[5] == 2) { static const int few[4] = { 6, 7, 22, 25 }; h->cal_bit = few[brd_rand() % 4]; }   /* stance bits only */
        }
        return;   /* nothing else while calibrating */
    }

    int fb = S.hb_cfg[4];
    int firing = HB_BIT(c, fb);
    if (firing) { if (!h->fire_t || now - h->fire_t > 300) h->fire_start = now; h->fire_t = now; }
    int fight = h->fire_t && now - h->fire_t < 2500;

    S.hb_stat[6]++; if (fight) S.hb_stat[5]++; if (firing) S.hb_stat[7]++;
    if (!S.hb_stat_t) S.hb_stat_t = now;
    else if (now - S.hb_stat_t >= 30000) {   /* event 14: what the layer did in the last 30 s */
        evt(14, S.hb_stat[0], S.hb_stat[1], S.hb_stat[2], S.hb_stat[3], S.hb_stat[4], S.hb_stat[5], S.hb_stat[6], S.hb_stat[7]);
        if (S.hb_cfg[11]) {   /* event 16 [hbcombat]: tactical sprints, ADS frames, strafe turns, speeds (sprint / right after a tactical-sprint tap) */
            int *q = S.hb_cst; evt(16, q[0], q[1], q[2], q[4] ? q[3] / q[4] : 0, q[6] ? q[5] / q[6] : 0, q[7], q[4], q[6]); evt(17, q[9] ? q[8] / q[9] : 0, q[9], S.hb_cfg[11], 0, 0, 0, 0, 0); }
        memset(S.hb_stat, 0, sizeof S.hb_stat); memset(S.hb_cst, 0, sizeof S.hb_cst); S.hb_stat_t = now;
    }
    /* ---- movement ---- */
    if (S.hb_cfg[7]) {
        int sb = S.hb_cfg[1], jb = S.hb_cfg[2], cb = S.hb_cfg[3];
        signed char fwd = (signed char)cmd[0xf4];
        if (!fight && sb >= 0 && fwd > 60 && !HB_BIT(c, cb)) { HB_SET(c, sb); h->sprint_t = now; S.hb_stat[1]++; }   /* travel: sprint */
        if (fight) {
            h->idle_t = 0;   /* [tune] the out-of-fight habit timer restarts once the fight is over */
            /* into the fight while running: slide (crouch while sprinting), once per fight start */
            if (cb >= 0 && h->sprint_t && now - h->sprint_t < 400 && sp > 180.f * 180.f && now - h->slide_t > 4000 && hb_u() < 0.6f) {
                HB_SET(c, sb); HB_SET(c, cb); h->slide_t = now; h->crouch_until = now + 350; S.hb_stat[2]++;
            }
            if (jb >= 0) {   /* jump shots; [tune] the cadence follows the distance to the hunt goal */
                if (!h->next_jump) h->next_jump = now + 1200 + (int)(hb_u() * 2500.f);
                else if (now >= h->next_jump) {
                    /* [tune 2026-12-14] a long jump shot at 2000+ units looks wrong, an up-close one does not: the
                     * wait grows with the distance to b->goal (only valid in mode 2, the hunt; otherwise 750 is
                     * used). Read once per jump, not per frame. Evidence: hypothesis for the look, the bit is the
                     * already confirmed jump bit (hb_cfg[2]). */
                    int jd = 750;
                    if (b->mode == 2) { jd = (int)(hb_sqrt(brd_d2(pos, b->goal)) * 0.5f); if (jd > 3000) jd = 3000; }
                    if (hb_u() < 0.45f && sp > 40.f * 40.f) { HB_SET(c, jb); S.hb_stat[3]++; }
                    h->next_jump = now + 1800 + (int)(hb_u() * 3500.f) + jd;
                }
            }
            if (cb >= 0) {   /* drop / crouch peeks while firing */
                if (!h->next_crouch) h->next_crouch = now + 1500 + (int)(hb_u() * 3000.f);
                else if (now >= h->next_crouch) { if (firing && hb_u() < 0.4f) { h->crouch_until = now + 350 + (int)(hb_u() * 600.f); S.hb_stat[4]++; } h->next_crouch = now + 2500 + (int)(hb_u() * 4000.f); }
            }
        } else {
            h->next_jump = 0; h->next_crouch = 0;
            /* [tune 2026-12-14] out-of-fight habits so a squad does not walk like a row of statues: now and then a
             * crouch (a peek / a reload crouch) or a hop while it travels. Cost per bot frame is one timestamp
             * compare; the action itself reuses the confirmed crouch / jump bits (hb_cfg[3] / hb_cfg[2]) and lasts
             * 0.35 - 0.85 s. Evidence: hypothesis for the look, the bits are the ones the file already uses. */
            if (!h->idle_t) h->idle_t = now + 4000 + (int)(hb_u() * 5000.f);
            else if (now >= h->idle_t) {
                if (cb >= 0 && hb_u() < (fwd > 60 ? 0.45f : 0.75f)) { h->crouch_until = now + 350 + (int)(hb_u() * 500.f); S.hb_stat[4]++; }
                else if (jb >= 0 && fwd > 60 && sp > 120.f * 120.f && hb_u() < 0.35f) { HB_SET(c, jb); S.hb_stat[3]++; }
                h->idle_t = now + 5000 + (int)(hb_u() * 6500.f);
            }
        }
        if (cb >= 0 && now < h->crouch_until) HB_SET(c, cb);
        /* [hbcombat] */
        int cm = S.hb_cfg[11], ab = 9;   /* ads = bit 9 (botpressbutton 6 = ads, stance/cmd code: 0x200) */
        int shooting = firing || (h->fire_t && now - h->fire_t < 500);
        /* [tune 2026-12-14] a short settle after a burst (the reload / re-shoulder pause): the firing flag falling
         * is the only cheap signal for it. While it lasts the layer does not add its own side steps, so the bot
         * stands for a moment instead of strafing straight through the reload. nofire_t was declared but unused. */
        if (firing) h->nofire_t = 0;
        else if (h->fire_t && !h->nofire_t) h->nofire_t = now;
        int reload = h->nofire_t && now - h->nofire_t < 300;
        float spd = hb_sqrt(sp);
        if ((cm & 1) && !fight && sb >= 0 && HB_BIT(c, sb) && !HB_BIT(c, cb)) {
            /* tactical sprint = command bit 44, held (found 2026-12-11 by probing bits while sprinting: speed ~205 -> ~283;
             * a second sprint press does nothing). After 0.3 s of running; the game ends it and recharges it itself. */
            if (!h->run_t) h->run_t = now;
            if (now - h->run_t > 300 && fwd > 60) { HB_SET(c, 44); if (!h->tac_t || now - h->tac_t > 1500) S.hb_cst[0]++; h->tac_t = now; S.hb_cst[5] += (int)spd; S.hb_cst[6]++; }
            else { S.hb_cst[3] += (int)spd; S.hb_cst[4]++; }
            if ((int)spd > S.hb_cst[7]) S.hb_cst[7] = (int)spd;
        } else h->run_t = 0;
        if ((cm & 2) && shooting && now - h->slide_t > 450) { HB_SET(c, ab); if (sb >= 0) c &= ~(1ULL << sb); S.hb_cst[1]++; }
        if (shooting) { S.hb_cst[8] += (int)spd; S.hb_cst[9]++; }   /* speed while shooting: lower with ADS (check that bit 9 is ADS) */
        if ((cm & 4) && shooting && !reload) {   /* quick left / right steps while shooting (not during the reload pause) */
            if (now >= h->strafe_t || now < h->strafe_t - 1000) { h->strafe_dir = h->strafe_dir > 0 ? -1 : 1; h->strafe_t = now + 200 + (int)(hb_u() * 350.f); S.hb_cst[2]++; }
            cmd[0xf5] = (unsigned char)(signed char)(h->strafe_dir > 0 ? 127 : -127);
        }
        *btn = c;
    }

    /* ---- aim ---- */
    if (!S.hb_cfg[6]) return;
    float raw[2] = { hb_dec(ang[0]), hb_dec(ang[1]) };
    if (h->raw[0] > 900.f) { h->raw[0] = raw[0]; h->raw[1] = raw[1]; return; }
    float d0 = hb_wrap(raw[0] - h->raw[0]), d1 = hb_wrap(raw[1] - h->raw[1]);
    h->raw[0] = raw[0]; h->raw[1] = raw[1];
    float rate = (hb_abs(d0) + hb_abs(d1)) / dt;   /* deg/s */
    if (now - h->os_t < 600) { h->flick = 0; }   /* the spring is swinging: the bot may be correcting it, not snapping */
    else if (rate > 90.f) { if (!h->flick) { h->flick = 1; h->acc[0] = h->acc[1] = 0.f; } h->acc[0] += d0; h->acc[1] += d1; }
    else if (h->flick && rate < 30.f) {   /* the turn stopped: snapped onto something */
        h->flick = 0;
        float mag = hb_abs(h->acc[0]) + hb_abs(h->acc[1]);
        if (mag > 8.f && hb_u() < (fight || mag > 25.f ? 0.8f : 0.5f)) {
            float A = hb_clamp(mag * (0.06f + 0.12f * hb_u()) + 0.4f + hb_u(), 0.8f, 7.f);
            /* spring: w0 = 11 rad/s, zeta ~0.45; a velocity kick of ~1.9 * A * w0 peaks near A after ~0.1 s */
            float k = 1.9f * A * 11.f / mag;
            h->v[0] += h->acc[0] * k * 0.5f; h->v[1] += h->acc[1] * k;
            h->os_t = now; S.hb_stat[0]++;
        }
    }
    const float w0 = 11.f, z = 0.45f;
    /* [tune 2026-12-14] the spring is put to sleep once it is visually done: semi-implicit Euler converges towards 0
     * but never reaches it, so without a threshold the integration runs forever. 0.002 deg is ~6 encoder units
     * (180 / 524287 per unit) and 1/40 of the tremor the layer adds anyway; 0.01 deg/s of leftover velocity is the
     * same order. A sleeping spring costs four compares per frame instead of the two integration steps. dtm / dt are
     * untouched: whenever the spring is awake it integrates with the real interval between the bot's two commands. */
    if (h->o[0] != 0.f || h->o[1] != 0.f || h->v[0] != 0.f || h->v[1] != 0.f) {
        if (hb_abs(h->o[0]) < 0.002f && hb_abs(h->o[1]) < 0.002f && hb_abs(h->v[0]) < 0.01f && hb_abs(h->v[1]) < 0.01f) {
            h->o[0] = h->o[1] = h->v[0] = h->v[1] = 0.f;
        } else
            for (int i = 0; i < 2; i++) {   /* semi-implicit Euler (stable at w0 * dt = 0.55) */
                h->v[i] += (-w0 * w0 * h->o[i] - 2.f * z * w0 * h->v[i]) * dt;
                h->o[i] += h->v[i] * dt;
                h->o[i] = hb_clamp(h->o[i], -10.f, 10.f);
            }
    }
    /* spray drift: after 0.35 s of continuous fire a random walk grows; the view creeps up (recoil not fully held) */
    float sprayed = firing && h->fire_start ? (float)(now - h->fire_start) * 0.001f : 0.f;
    float amp = sprayed > 0.35f ? hb_clamp((sprayed - 0.35f) * 1.2f, 0.f, 1.8f) : 0.f;
    /* [tune 2026-12-14] same form of throttle, exact instead of every N frames: with amp == 0 the noise term is
     * multiplied by 0, so it is not drawn at all (that is 6 brd_rand calls per bot frame), and a drift that is
     * already 0 stays 0 (0 * 0.85 == 0), so that branch is skipped too. The drifting state decays with the real dt
     * exactly as before whenever it is non-zero. */
    if (amp > 0.f) {
        for (int i = 0; i < 2; i++) {
            h->dv[i] += (hb_n() * 6.f * amp - 3.f * h->dv[i] - 4.f * h->d[i]) * dt;
            h->d[i] += h->dv[i] * dt;
        }
        h->d[0] -= 0.6f * amp * dt;   /* pitch: negative = up */
        h->d[0] = hb_clamp(h->d[0], -3.f, 2.f); h->d[1] = hb_clamp(h->d[1], -2.5f, 2.5f);
    } else if (h->d[0] != 0.f || h->d[1] != 0.f || h->dv[0] != 0.f || h->dv[1] != 0.f) {
        for (int i = 0; i < 2; i++) {
            h->dv[i] += (-3.f * h->dv[i] - 4.f * h->d[i]) * dt;
            h->d[i] += h->dv[i] * dt;
            h->d[i] *= 0.85f;   /* pulled back between bursts */
        }
        h->d[0] = hb_clamp(h->d[0], -3.f, 2.f); h->d[1] = hb_clamp(h->d[1], -2.5f, 2.5f);
    }
    /* [tune 2026-12-14] no tremor draws out of a fight: hb_n() * 0 == 0, so those two normal draws (6 brd_rand) were
     * pure waste on every non-fight frame. In a fight the draw order is unchanged. */
    float tp = 0.f, ty = 0.f;
    if (fight) { tp = hb_n() * 0.08f; ty = hb_n() * 0.08f; }
    float p = raw[0] + h->o[0] + h->d[0] + tp, y = raw[1] + h->o[1] + h->d[1] + ty;
    /* The upstream pitch-offset patch is not established in our library (two static probes disagree); keep our verified clamp. */
    p = hb_clamp(p, -85.f, 85.f);
    ang[0] = hb_enc(p); ang[1] = hb_enc(y);
    if (S.hb_logs < 6 && (hb_abs(h->o[1]) > 2.f)) { S.hb_logs++; evt(13, id, (int)(raw[0] * 10.f), (int)(raw[1] * 10.f), (int)(h->o[0] * 100.f), (int)(h->o[1] * 100.f), (int)(h->d[1] * 100.f), firing, 0); }
}
/* Interceptor listener on 0x21efd58: onEnter keeps (client, cmd), onLeave applies */
void hb_enter(GumInvocationContext *ic) {
    void **d = (void **)gum_invocation_context_get_listener_invocation_data(ic, 2 * sizeof(void *));
    d[0] = gum_invocation_context_get_nth_argument(ic, 0); d[1] = gum_invocation_context_get_nth_argument(ic, 1);
}
void hb_leave(GumInvocationContext *ic) {
    void **d = (void **)gum_invocation_context_get_listener_invocation_data(ic, 2 * sizeof(void *));
    if (d[0] && d[1]) hb_apply((u64)d[0], (unsigned char *)d[1]);
}
