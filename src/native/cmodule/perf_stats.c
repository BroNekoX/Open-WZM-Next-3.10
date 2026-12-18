/* perf_stats.c - read-only present telemetry plus an opt-in ADPF hint session.
 *
 * Built on the phone as a CModule by src/js/perf_stats.js (GENERATED:labperf).
 * That JS block embeds this text verbatim; tests/python/test_perf_stats.py
 * fails if the two copies differ.
 *
 * This block is a ruler, not a rendering change: every engine access below is a load.
 * It never modifies game memory. The only external action is the Android ADPF hint
 * session, which is created only when the JS asks for it (default off).
 *
 * State: every mutable field lives in the PS block the JS allocates (extern PS ps);
 * a CModule data segment is read-only on the phone. No heap allocation, no formatted
 * output, no IO, no locks.
 *
 * Evidence (AGENTS.md section 5; same ref/libs/libgame.so sha256 1f2ec35c...):
 *   static  present 0x2e15268, called once per present; its entry takes the lock
 *           0x25f2c8c(0x11) before doing work (upstream capstone review, 2026-12-14).
 *   static  renderer = *(u64 *)(img + 0x5657488); +0x39f bit 3 = Swappy path
 *           (upstream capstone). Only that bit is sampled; no other renderer field is used.
 *   static+runtime  target fps slot img + 0x567e3e4 (fps_cap writes it).
 *   static  dvar nodes, two hops: img + 0x5667ae8 (auto swap), +0x5667af0 (auto pipe),
 *           +0x5667af8 (stats), +0x5667b18 (manual fps); node +0x28 = value,
 *           node +0x15 = type (upstream capstone).
 *   static  libandroid.so ADPF (Android 13+): APerformanceHint_getManager,
 *           APerformanceHint_createSession, APerformanceHint_updateTargetWorkDuration,
 *           APerformanceHint_reportActualWorkDuration, APerformanceHint_closeSession
 *           are required. APerformanceHint_setThreads is API 34+ and optional: on
 *           Android 13 createSession already fixes the thread set.
 *           The JS resolves these exports and stores the pointers in PS; a missing
 *           export makes boot() return {ok:false, why:"no-adpf"} instead of falling back.
 */
#include <gum/guminterceptor.h>
#include <glib.h>
#include <stddef.h>

typedef unsigned long long u64;
typedef unsigned int u32;
typedef unsigned char u8;
typedef signed int s32;
typedef signed long long s64;

/* JS-visible layout. Keep in step with PSO / PSE in src/js/perf_stats.js. */
#define PS_RING_N           256
#define PS_ENTRY_BYTES      64

#define PS_OFF_BASE         0x0000
#define PS_OFF_PRESENTS     0x0008
#define PS_OFF_LAST         0x0010
#define PS_OFF_WRITES       0x0018
#define PS_OFF_FPS_LIMIT    0x0020
#define PS_OFF_ADPF_ON      0x0024
#define PS_OFF_ADPF_TARGET  0x0028
#define PS_OFF_ADPF_SESSION 0x0030
#define PS_OFF_ADPF_MANAGER 0x0038
#define PS_OFF_ADPF_REPORTS 0x0040
#define PS_OFF_ADPF_ERR     0x0048
#define PS_OFF_ADPF_TIDS    0x004c
#define PS_OFF_ADPF_LAST    0x0050
#define PS_OFF_ADPF_GET     0x0058
#define PS_OFF_ADPF_CREATE  0x0060
#define PS_OFF_ADPF_SET     0x0068
#define PS_OFF_ADPF_UPDATE  0x0070
#define PS_OFF_ADPF_REPORT  0x0078
#define PS_OFF_ADPF_CLOSE   0x0080
#define PS_OFF_RING         0x0100
#define PS_SIZE_TOTAL       (PS_OFF_RING + PS_RING_N * PS_ENTRY_BYTES)

#define PS_E_SEQ            0x00
#define PS_E_T              0x08
#define PS_E_DT             0x10
#define PS_E_FPS            0x18
#define PS_E_DV             0x1c
#define PS_E_DT4            0x2c
#define PS_E_SW             0x30
#define PS_E_OK             0x31

/* ps_stat() keys, mirrored by PSTAT in the JS. */
#define PS_ST_PRESENT       0
#define PS_ST_WRITES        1
#define PS_ST_FPS_LIMIT     2
#define PS_ST_ADPF_ON       3
#define PS_ST_ADPF_TARGET   4
#define PS_ST_ADPF_REPORTS  5
#define PS_ST_ADPF_ERR      6
#define PS_ST_ADPF_LAST     7
#define PS_ST_ADPF_TIDS     8

/* One present sample. Newest sample is ps_read(..., 0, ...). */
typedef struct {
    volatile u64 seq;        /* 0x00 present sequence number since reset */
    volatile u64 t_ns;       /* 0x08 CLOCK_MONOTONIC at present entry */
    volatile u64 dt_ns;      /* 0x10 entry-to-entry interval, 0 for the first sample */
    volatile u32 fps;        /* 0x18 img + 0x567e3e4 */
    volatile u32 dv[4];      /* 0x1c auto swap / auto pipe / stats / manual fps, node + 0x28 raw */
    volatile u8  dt4[4];     /* 0x2c the same four nodes, node + 0x15 type */
    volatile u8  sw;         /* 0x30 renderer + 0x39f bit 3 */
    volatile u8  ok;         /* 0x31 which fields above were readable */
    volatile u8  pad[14];    /* 0x32..0x3f */
} PSEntry;

/* All mutable state, owned by the JS block. */
typedef struct {
    volatile u64 base;          /* 0x00 libgame.so base */
    volatile u64 presents;      /* 0x08 presents counted since reset */
    volatile u64 last_ns;       /* 0x10 entry timestamp of the previous present */
    volatile u64 writes;        /* 0x18 total ring writes since reset */
    volatile s32 fps_limit;     /* 0x20 1e9 / this = ADPF target; JS refreshes it */
    volatile s32 adpf_on;       /* 0x24 1 = session created and reporting */
    volatile u64 adpf_target;   /* 0x28 last target work duration, ns */
    volatile u64 adpf_session;  /* 0x30 APerformanceHintSession* */
    volatile u64 adpf_manager;  /* 0x38 APerformanceHintManager* */
    volatile u64 adpf_reports;  /* 0x40 successful reportActualWorkDuration calls */
    volatile s32 adpf_err;      /* 0x48 last negative ADPF return, 0 = none */
    volatile s32 adpf_tids;     /* 0x4c threads in the session */
    volatile u64 adpf_last;     /* 0x50 last actual work duration, ns */
    volatile u64 adpf_get;      /* 0x58 APerformanceHint_getManager */
    volatile u64 adpf_create;   /* 0x60 APerformanceHint_createSession */
    volatile u64 adpf_set;      /* 0x68 APerformanceHint_setThreads */
    volatile u64 adpf_update;   /* 0x70 APerformanceHint_updateTargetWorkDuration */
    volatile u64 adpf_report;   /* 0x78 APerformanceHint_reportActualWorkDuration */
    volatile u64 adpf_close;    /* 0x80 APerformanceHint_closeSession */
    volatile u8  pad_top[0x100 - 0x88];
    PSEntry ring[PS_RING_N];    /* 0x100 */
} PS;

/* Compile-time layout contract: a mismatch stops the CModule build, it never runs wrong. */
typedef char ps_entry_size_check[(sizeof(PSEntry) == PS_ENTRY_BYTES) ? 1 : -1];
typedef char ps_size_check[(sizeof(PS) == PS_SIZE_TOTAL) ? 1 : -1];
typedef char ps_e_seq_check[(offsetof(PSEntry, seq) == PS_E_SEQ) ? 1 : -1];
typedef char ps_e_t_check[(offsetof(PSEntry, t_ns) == PS_E_T) ? 1 : -1];
typedef char ps_e_dt_check[(offsetof(PSEntry, dt_ns) == PS_E_DT) ? 1 : -1];
typedef char ps_e_fps_check[(offsetof(PSEntry, fps) == PS_E_FPS) ? 1 : -1];
typedef char ps_e_dv_check[(offsetof(PSEntry, dv) == PS_E_DV) ? 1 : -1];
typedef char ps_e_dt4_check[(offsetof(PSEntry, dt4) == PS_E_DT4) ? 1 : -1];
typedef char ps_e_sw_check[(offsetof(PSEntry, sw) == PS_E_SW) ? 1 : -1];
typedef char ps_e_ok_check[(offsetof(PSEntry, ok) == PS_E_OK) ? 1 : -1];
typedef char ps_off_base_check[(offsetof(PS, base) == PS_OFF_BASE) ? 1 : -1];
typedef char ps_off_presents_check[(offsetof(PS, presents) == PS_OFF_PRESENTS) ? 1 : -1];
typedef char ps_off_last_check[(offsetof(PS, last_ns) == PS_OFF_LAST) ? 1 : -1];
typedef char ps_off_writes_check[(offsetof(PS, writes) == PS_OFF_WRITES) ? 1 : -1];
typedef char ps_off_fps_limit_check[(offsetof(PS, fps_limit) == PS_OFF_FPS_LIMIT) ? 1 : -1];
typedef char ps_off_adpf_on_check[(offsetof(PS, adpf_on) == PS_OFF_ADPF_ON) ? 1 : -1];
typedef char ps_off_adpf_target_check[(offsetof(PS, adpf_target) == PS_OFF_ADPF_TARGET) ? 1 : -1];
typedef char ps_off_adpf_session_check[(offsetof(PS, adpf_session) == PS_OFF_ADPF_SESSION) ? 1 : -1];
typedef char ps_off_adpf_manager_check[(offsetof(PS, adpf_manager) == PS_OFF_ADPF_MANAGER) ? 1 : -1];
typedef char ps_off_adpf_reports_check[(offsetof(PS, adpf_reports) == PS_OFF_ADPF_REPORTS) ? 1 : -1];
typedef char ps_off_adpf_err_check[(offsetof(PS, adpf_err) == PS_OFF_ADPF_ERR) ? 1 : -1];
typedef char ps_off_adpf_tids_check[(offsetof(PS, adpf_tids) == PS_OFF_ADPF_TIDS) ? 1 : -1];
typedef char ps_off_adpf_last_check[(offsetof(PS, adpf_last) == PS_OFF_ADPF_LAST) ? 1 : -1];
typedef char ps_off_adpf_get_check[(offsetof(PS, adpf_get) == PS_OFF_ADPF_GET) ? 1 : -1];
typedef char ps_off_adpf_create_check[(offsetof(PS, adpf_create) == PS_OFF_ADPF_CREATE) ? 1 : -1];
typedef char ps_off_adpf_set_check[(offsetof(PS, adpf_set) == PS_OFF_ADPF_SET) ? 1 : -1];
typedef char ps_off_adpf_update_check[(offsetof(PS, adpf_update) == PS_OFF_ADPF_UPDATE) ? 1 : -1];
typedef char ps_off_adpf_report_check[(offsetof(PS, adpf_report) == PS_OFF_ADPF_REPORT) ? 1 : -1];
typedef char ps_off_adpf_close_check[(offsetof(PS, adpf_close) == PS_OFF_ADPF_CLOSE) ? 1 : -1];
typedef char ps_off_ring_check[(offsetof(PS, ring) == PS_OFF_RING) ? 1 : -1];

/* Engine addresses (IMG relative). Every access below is a load. */
/* Hook targets; the JS attaches these exact offsets. */
#define PS_PRESENT_FN       0x2e15268ULL
#define PS_RENDERER_SLOT    0x5657488ULL
#define PS_RENDERER_SW      0x39fULL
#define PS_FPS_SLOT         0x567e3e4ULL
#define PS_DV_AUTO_SWAP     0x5667ae8ULL
#define PS_DV_AUTO_PIPE     0x5667af0ULL
#define PS_DV_STATS         0x5667af8ULL
#define PS_DV_MANUAL_FPS    0x5667b18ULL
#define PS_DV_VALUE         0x28ULL
#define PS_DV_TYPE          0x15ULL

/* ps_read() ok bits. */
#define PS_OK_RENDERER      0x01
#define PS_OK_FPS           0x02
#define PS_OK_DV_SWAP       0x04
#define PS_OK_DV_PIPE       0x08
#define PS_OK_DV_STATS      0x10
#define PS_OK_DV_MANUAL     0x20

/* The JS block owns this memory. */
extern PS ps;

/* clock_gettime is supplied by the JS block from libc.so (CLOCK_MONOTONIC = 1).
 * The struct is the arm64 LP64 timespec: 8-byte seconds + 8-byte nanoseconds. */
typedef struct { long sec; long nsec; } PS_Timespec;
extern int ps_clock_gettime(int clock_id, void *tp);

/* libandroid.so ADPF entry points, called through pointers stored in PS. */
typedef void *(*ps_adpf_get_fn)(void);
typedef void *(*ps_adpf_create_fn)(void *, const int *, size_t, long long);
typedef int (*ps_adpf_set_fn)(void *, const int *, size_t);
typedef int (*ps_adpf_update_fn)(void *, long long);
typedef int (*ps_adpf_report_fn)(void *, long long);
typedef void (*ps_adpf_close_fn)(void *);

static u64 ps_rd64(u64 a) { return *(volatile u64 *)a; }
static u32 ps_rd32(u64 a) { return *(volatile u32 *)a; }
static u8  ps_rd8(u64 a)  { return *(volatile u8 *)a; }

/* dvar 节点是两跳：img+slot -> 存节点指针的槽 -> 节点；值在节点 +0x28、类型在 +0x15。 */
static u64 ps_dv_node(u64 img, u64 slot) {
    u64 pp = ps_rd64(img + slot);
    if (!pp) return 0;
    return ps_rd64(pp);
}

static u64 ps_now(void) {
    PS_Timespec t;
    if (ps_clock_gettime(1, &t) != 0) return 0;
    if (t.sec < 0 || t.nsec < 0) return 0;
    return (u64)t.sec * 1000000000ULL + (u64)t.nsec;
}

static void ps_sample(PSEntry *e) {
    u64 img = ps.base;
    u64 p;
    u64 n;
    int i;
    e->fps = 0; e->sw = 0; e->ok = 0;
    for (i = 0; i < 4; i++) { e->dv[i] = 0; e->dt4[i] = 0; }
    if (!img) return;
    p = ps_rd64(img + PS_RENDERER_SLOT);
    if (p) {
        e->sw = (u8)((ps_rd8(p + PS_RENDERER_SW) >> 3) & 1u);
        e->ok |= PS_OK_RENDERER;
    }
    e->fps = ps_rd32(img + PS_FPS_SLOT);
    e->ok |= PS_OK_FPS;
    /* dvar nodes are two hops: img+slot -> slot holding the node -> node. Reading only one hop
     * (the 2026-12-14 first build) put pointer values in status().dvar on the device. */
    n = ps_dv_node(img, PS_DV_AUTO_SWAP);
    if (n) { e->dv[0] = ps_rd32(n + PS_DV_VALUE); e->dt4[0] = ps_rd8(n + PS_DV_TYPE); e->ok |= PS_OK_DV_SWAP; }
    n = ps_dv_node(img, PS_DV_AUTO_PIPE);
    if (n) { e->dv[1] = ps_rd32(n + PS_DV_VALUE); e->dt4[1] = ps_rd8(n + PS_DV_TYPE); e->ok |= PS_OK_DV_PIPE; }
    n = ps_dv_node(img, PS_DV_STATS);
    if (n) { e->dv[2] = ps_rd32(n + PS_DV_VALUE); e->dt4[2] = ps_rd8(n + PS_DV_TYPE); e->ok |= PS_OK_DV_STATS; }
    n = ps_dv_node(img, PS_DV_MANUAL_FPS);
    if (n) { e->dv[3] = ps_rd32(n + PS_DV_VALUE); e->dt4[3] = ps_rd8(n + PS_DV_TYPE); e->ok |= PS_OK_DV_MANUAL; }
}

/* Report one frame to ADPF when a session is on. Target = 1e9 / fps_limit. */
static void ps_adpf_frame(u64 actual_ns) {
    ps_adpf_update_fn update;
    ps_adpf_report_fn report;
    int limit;
    u64 target;
    int rc;
    if (!ps.adpf_on || actual_ns == 0) return;
    update = (ps_adpf_update_fn)ps.adpf_update;
    report = (ps_adpf_report_fn)ps.adpf_report;
    limit = ps.fps_limit;
    target = limit > 0 ? 1000000000ULL / (u64)limit : 0;
    if (target && target != ps.adpf_target && update) {
        rc = update((void *)ps.adpf_session, (long long)target);
        if (rc == 0) ps.adpf_target = target; else ps.adpf_err = -6;
    }
    if (report) {
        rc = report((void *)ps.adpf_session, (long long)actual_ns);
        if (rc == 0) ps.adpf_reports++; else ps.adpf_err = -7;
    }
    ps.adpf_last = actual_ns;
}

/* present 0x2e15268 onEnter: remember the entry timestamp in the invocation slot. */
void ps_enter(GumInvocationContext *ic) {
    u64 *d = (u64 *)gum_invocation_context_get_listener_invocation_data(ic, sizeof(u64));
    u64 t = ps_now();
    if (d) *d = t;
}

/* present 0x2e15268 onLeave: frame interval + one ring sample + optional ADPF report. */
void ps_leave(GumInvocationContext *ic) {
    u64 *d = (u64 *)gum_invocation_context_get_listener_invocation_data(ic, sizeof(u64));
    u64 t0 = d ? *d : 0;
    u64 t1 = ps_now();
    u64 actual = (t0 && t1 > t0) ? (t1 - t0) : 0;
    u64 prev = ps.last_ns;
    u64 idx = ps.writes & (PS_RING_N - 1);
    PSEntry *e = (PSEntry *)&ps.ring[idx];
    e->seq = ps.writes;
    e->t_ns = t0;
    e->dt_ns = (prev && t0 > prev) ? (t0 - prev) : 0;
    ps_sample(e);
    if (t0) ps.last_ns = t0;
    ps.writes++;
    ps.presents++;
    ps_adpf_frame(actual);
}

int ps_size(void) { return (int)sizeof(PS); }

u64 ps_count(void) { return ps.presents; }

/* i = 0 is the newest sample; returns 0 when i is past the samples available. */
int ps_read(PS *s, int i, void *out) {
    u64 n;
    u64 seq;
    volatile u8 *src;
    u8 *dst;
    int k;
    if (!s || !out || i < 0 || i >= PS_RING_N) return 0;
    n = s->writes < PS_RING_N ? s->writes : PS_RING_N;
    if ((u64)i >= n) return 0;
    seq = s->writes - 1 - (u64)i;
    src = (volatile u8 *)&s->ring[seq & (PS_RING_N - 1)];
    dst = (u8 *)out;
    for (k = 0; k < PS_ENTRY_BYTES; k++) dst[k] = src[k];
    return 1;
}

/* Clear samples and telemetry counters; keep base, fps_limit and the ADPF session. */
void ps_reset(void) {
    volatile u8 *p = (volatile u8 *)&ps.ring[0];
    u64 i;
    for (i = 0; i < (u64)PS_RING_N * PS_ENTRY_BYTES; i++) p[i] = 0;
    ps.presents = 0; ps.last_ns = 0; ps.writes = 0;
}

/* Create the ADPF session. tids is an int32 array; fps_limit <= 0 falls back to 60.
 * Returns 1 = created, 0 = already on, negative = failure (see docs/PERF-CMODULE.md). */
int adpf_start(PS *s, const int *tids, int n, int fps_limit) {
    ps_adpf_get_fn get;
    ps_adpf_create_fn create;
    ps_adpf_set_fn setthr;
    ps_adpf_update_fn update;
    ps_adpf_report_fn report;
    ps_adpf_close_fn close;
    void *mgr;
    void *sess;
    long long target;
    int rc;
    int set_rc;
    if (!s || !tids || n < 1) return -1;
    if (s->adpf_on) return 0;
    get = (ps_adpf_get_fn)s->adpf_get;
    create = (ps_adpf_create_fn)s->adpf_create;
    setthr = (ps_adpf_set_fn)s->adpf_set;
    update = (ps_adpf_update_fn)s->adpf_update;
    report = (ps_adpf_report_fn)s->adpf_report;
    close = (ps_adpf_close_fn)s->adpf_close;
    /* setThreads is API 34+; on Android 13 createSession already sets the threads. */
    if (!get || !create || !update || !report || !close) return -5;
    mgr = get();
    if (!mgr) return -2;
    if (fps_limit <= 0) fps_limit = 60;
    target = 1000000000LL / (long long)fps_limit;
    sess = create(mgr, tids, (size_t)n, target);
    if (!sess) return -3;
    set_rc = 0;
    if (setthr) {
        set_rc = setthr(sess, tids, (size_t)n);
        if (set_rc != 0) s->adpf_err = set_rc;
    }
    s->adpf_manager = (u64)mgr;
    s->adpf_session = (u64)sess;
    s->adpf_target = (u64)target;
    s->adpf_on = 1;
    s->adpf_tids = n;
    s->adpf_reports = 0;
    s->adpf_err = set_rc;
    s->adpf_last = 0;
    s->fps_limit = fps_limit;
    return 1;
}

/* Replace the session thread set. Returns 0 on success, negative on failure. */
int adpf_threads(PS *s, const int *tids, int n) {
    ps_adpf_set_fn setthr;
    int rc;
    if (!s || !s->adpf_on || !tids || n < 1) return -1;
    setthr = (ps_adpf_set_fn)s->adpf_set;
    if (!setthr) return -5;
    rc = setthr((void *)s->adpf_session, tids, (size_t)n);
    if (rc == 0) s->adpf_tids = n; else s->adpf_err = rc;
    return rc;
}

int adpf_stop(PS *s) {
    ps_adpf_close_fn close;
    if (!s) return -1;
    close = (ps_adpf_close_fn)s->adpf_close;
    if (s->adpf_on && s->adpf_session && close) close((void *)s->adpf_session);
    s->adpf_on = 0; s->adpf_session = 0; s->adpf_manager = 0;
    s->adpf_target = 0; s->adpf_tids = 0;
    return 0;
}

u64 ps_stat(PS *s, int k) {
    if (!s) return 0;
    switch (k) {
        case PS_ST_PRESENT:      return s->presents;
        case PS_ST_WRITES:       return s->writes;
        case PS_ST_FPS_LIMIT:    return (u64)(s64)s->fps_limit;
        case PS_ST_ADPF_ON:      return (u64)s->adpf_on;
        case PS_ST_ADPF_TARGET:  return s->adpf_target;
        case PS_ST_ADPF_REPORTS: return s->adpf_reports;
        case PS_ST_ADPF_ERR:     return (u64)(s64)s->adpf_err;
        case PS_ST_ADPF_LAST:    return s->adpf_last;
        case PS_ST_ADPF_TIDS:    return (u64)s->adpf_tids;
        default:                 return 0;
    }
}
