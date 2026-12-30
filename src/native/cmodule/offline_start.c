/* offline_start.c - startup without internet, ported from otherwzm 202612150935. */
/* [netretry]/[bdlan] from its JS bundle lines 2270-2344; [cdnioff] DNS probe lines 3973-3985. */
#include <glib.h>
#include <gum/guminterceptor.h>

/* 0x374ccb0 (bdNet pump): when the online-service discovery ends at -2, the next start skips the
   two internet discovery flags at object+0x5574 so Demonware takes its own LAN path. */
extern volatile int BL[16];
/* DNS probe for a network interface that is up but has no internet.  DNS[0]: 0 running, 1 ok, 2 failed;
   DNS[1]: getaddrinfo result.  Runs on a glib thread, never on the game/JS thread. */
extern volatile int DNS[4];
extern void *gai_fn, *fai_fn;

typedef struct { char *o; } Inv;

/* 0x17f5270 is called on every failed connection attempt.  Keeping the replacement in
   C is essential: a JS NativeCallback still crosses the Frida bridge once per call even
   after it decides not to run the original function.  State lives in JS-owned cells
   because a CModule data section is not writable.  Layout must match NR.cells in JS. */
#define NR_N 0
#define NR_GAVE 1
#define NR_ALLOW 2
#define NR_LOGS 3
#define NR_IN_MATCH 4
#define NR_CALLS 5
#define NR_FALLBACK 6
#define NR_WAIT 7
#define NR_LAST_LO 8
#define NR_LAST_HI 9
extern volatile int NR[16];
extern void *nr_target;
extern void *nr_logfn;
extern void *clk_fn;
extern GMutex nr_lock;
/* Static: 0x17f52f4/0x17f5304 load/store w at state (0x77c2fc0), 0x17f5318 stores w
   at mode (0x77c2fc4).  Both live in process-global .bss for the life of libgame. */
extern volatile unsigned nr_state;
extern volatile unsigned nr_mode;
typedef void (*RetryFn)(int);
typedef void (*RetryLog)(int, int);
typedef int (*ClockGetTime)(int, void *);
typedef struct { gint64 sec, nsec; } RetryTimespec;

static void retry_log(int kind, int value) {
  void *fn = *(void * volatile *)&nr_logfn;
  if (fn) ((RetryLog)fn)(kind, value);
}
static gint64 retry_now(void) {
  void *fn = *(void * volatile *)&clk_fn;
  RetryTimespec ts = { 0, 0 };
  if (!fn || ((ClockGetTime)fn)(1, &ts) != 0) return -1;
  if (ts.nsec < 0 || ts.nsec >= 1000000000LL) return -1;
  return ts.sec * 1000000LL + ts.nsec / 1000;
}
static gint64 retry_last(void) {
  return ((gint64)(guint)NR[NR_LAST_HI] << 32) | (guint32)NR[NR_LAST_LO];
}
static void retry_set_last(gint64 t) {
  NR[NR_LAST_LO] = (int)(guint32)(guint64)t;
  NR[NR_LAST_HI] = (int)(guint32)((guint64)t >> 32);
}
static RetryFn retry_target(void) {
  return (RetryFn)*(void * volatile *)&nr_target;
}
/* Original permits two immediate retries, suppresses further retries, and only restores
   the retry mode after an exponential 120..600 s backoff outside a match.  The JS timer
   calls this 5 s tick, so the hot path never returns to the JS VM just to check time. */
void offline_net_retry(int ctl) {
  RetryFn target = retry_target();
  if (!target) return;
  int do_orig = 0, log_kind = -1, log_value = 0;
  g_mutex_lock(&nr_lock);
  int n = NR[NR_N];
  if (n < 2 || NR[NR_ALLOW]) {
    NR[NR_N] = n + 1;
    NR[NR_ALLOW] = 0;
    gint64 now = retry_now();
    if (now >= 0) retry_set_last(now);
    if (NR[NR_LOGS] < 12) {
      NR[NR_LOGS]++;
      log_kind = 0;
      log_value = n + 1;
    }
    do_orig = 1;
  } else {
    NR[NR_CALLS]++;
    int first = !NR[NR_FALLBACK];
    NR[NR_FALLBACK] = 1;
    if (first) {
      int gave = ++NR[NR_GAVE];
      if (gave == 1 && NR[NR_LOGS] < 12) {
        NR[NR_LOGS]++;
        log_kind = 1;
        log_value = gave;
      }
    }
    /* Re-assert the halted state if the engine changed it, without writing it every frame. */
    if (nr_state != 5 || nr_mode != 3) {
      nr_state = 5;
      nr_mode = 3;
    }
  }
  g_mutex_unlock(&nr_lock);
  /* Never enter JS while holding the lock: its timer thread may be in offline_net_tick. */
  if (log_kind >= 0) retry_log(log_kind, log_value);
  /* Interceptor.replace allows the replacement to call the original target address. */
  if (do_orig) target(ctl);
}
void offline_net_tick(int in_match) {
  g_mutex_lock(&nr_lock);
  NR[NR_IN_MATCH] = in_match ? 1 : 0;
  if (!NR[NR_FALLBACK] || nr_mode != 3 || nr_state != 5) {
    g_mutex_unlock(&nr_lock);
    return;
  }
  gint64 now = retry_now();
  if (now < 0 || now - retry_last() < (gint64)NR[NR_WAIT] * 1000 || in_match) {
    g_mutex_unlock(&nr_lock);
    return;
  }
  int w = NR[NR_WAIT] * 2;
  NR[NR_WAIT] = w < 600000 ? w : 600000;
  NR[NR_ALLOW] = 1;
  nr_mode = 1;
  g_mutex_unlock(&nr_lock);
}

static void net_seen(int st) {
  if (st != BL[3]) { BL[3] = st; if (st == -2) { BL[1]++; BL[0] = 1; } }
}

void offline_bdlan_enter(GumInvocationContext *ic) {
  Inv *v = GUM_IC_GET_INVOCATION_DATA(ic, Inv);
  char *o = (char *)gum_invocation_context_get_nth_argument(ic, 0);
  v->o = o; if (!o) return;
  int st = *(volatile int *)(o + 0x5ba0); net_seen(st);
  if (!BL[0] || st != 1) return;
  volatile unsigned char *pf = (volatile unsigned char *)(o + 0x5574);
  if (pf[0] || pf[1]) { pf[0] = 0; pf[1] = 0; BL[2]++; }
}

void offline_bdlan_leave(GumInvocationContext *ic) {
  Inv *v = GUM_IC_GET_INVOCATION_DATA(ic, Inv);
  if (v->o) net_seen(*(volatile int *)(v->o + 0x5ba0));
}

typedef int (*GAI)(const char *, const char *, const void *, void **);
static gpointer dns_probe(gpointer d) {
  void *res = 0; int r = ((GAI)gai_fn)("prod.cdni.callofduty.com", 0, 0, &res);
  if (r == 0 && res) { ((void (*)(void *))fai_fn)(res); DNS[0] = 1; }
  else { DNS[1] = r; DNS[0] = 2; }
  return NULL;
}

void offline_dns_start(void) {
  GThread *t = g_thread_new("wzm-dns", dns_probe, NULL);
  g_thread_unref(t);
}
