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
