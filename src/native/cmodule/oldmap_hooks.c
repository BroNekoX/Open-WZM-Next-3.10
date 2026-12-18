#include <gum/guminterceptor.h>
extern volatile guint64 OM[16];
extern guint8 ENT[1024];
extern void * volatile OO[2];
extern char TSN[32];
#define IMG(x) ((guint8 *)(${B}UL + (x)))
static int same(const char *a, const char *c) { while (*a && *a == *c) { a++; c++; } return *a == *c; }
typedef struct { const char *nm; } EI;
void om_entry_enter(GumInvocationContext *ic) { EI *v = GUM_IC_GET_INVOCATION_DATA(ic, EI); v->nm = (const char *)gum_invocation_context_get_nth_argument(ic, 0); }
void om_entry_leave(GumInvocationContext *ic) {
  EI *v = GUM_IC_GET_INVOCATION_DATA(ic, EI);
  if (!v->nm) return;
  if (gum_invocation_context_get_return_address(ic) != (gpointer)IMG(0x1f5828c)) return;
  int k = -1;
  for (int i = 0; i < ${refs.length}; i++) if (same(v->nm, (const char *)ENT + 0x80 * i)) k = i;
  OM[6] = k >= 0 ? 1 : 2;
  if (k >= 0 && !gum_invocation_context_get_return_value(ic)) { OM[0]++; gum_invocation_context_replace_return_value(ic, ENT + 0x80 * k); }
}
/* "zone/<ref>.ff" == ref ? */
static int isref(const char *n, const char *e) { e += 5; while (*n && *n == *e) { n++; e++; } return !*n && e[0] == '.' && e[1] == 'f' && e[2] == 'f' && !e[3]; }
void om_ts_enter(GumInvocationContext *ic) {
  if (gum_invocation_context_get_return_address(ic) != (gpointer)IMG(0xfc85d8)) return;
  const char *n = (const char *)gum_invocation_context_get_nth_argument(ic, 2);
  if (!n) return;
  for (int i = 0; i < ${refs.length}; i++) if (isref(n, (const char *)ENT + 0x80 * i)) { OM[5]++; gum_invocation_context_replace_nth_argument(ic, 2, TSN); return; }
}
guint64 om_decal(guint8 *a) {
  if (a) { guint64 *f = (guint64 *)(a + 8), good = 0; int bad = 0;
    for (int i = 0; i < 6; i++) { if (f[i]) { if (!good) good = f[i]; } else bad |= 1 << i; }
    if (bad) { if (!good) { OM[3]++; return 0; } OM[2]++; for (int i = 0; i < 6; i++) if (bad & (1 << i)) f[i] = good; } }
  if (!OO[0]) return 0;
  return ((guint64 (*)(guint8 *))OO[0])(a);
}
typedef struct { guint8 *dst; guint64 sz; } LS;
void om_ls_enter(GumInvocationContext *ic) {
  LS *v = GUM_IC_GET_INVOCATION_DATA(ic, LS); v->dst = 0;
  if (OM[6] != 1) return;
  gpointer ra = gum_invocation_context_get_return_address(ic);
  if (ra != (gpointer)IMG(0x3a65380) && ra != (gpointer)IMG(0x3a4a790)) return;
  if ((guint32)(guint64)gum_invocation_context_get_nth_argument(ic, 0) == 1) return;
  guint64 sz = (guint64)gum_invocation_context_get_nth_argument(ic, 2);
  guint8 *d = (guint8 *)gum_invocation_context_get_nth_argument(ic, 1);
  if (sz < 32 || (guint64)d < 0x10000) return;
  v->dst = d; v->sz = sz;
}
void om_ls_leave(GumInvocationContext *ic) {
  LS *v = GUM_IC_GET_INVOCATION_DATA(ic, LS);
  if (!v->dst) return;
  guint64 n = v->sz / 32;
  for (guint64 i = 0; i < n; i++) { volatile guint32 *c = (volatile guint32 *)(v->dst + i * 32 + 24); guint32 x = *c;
    if (x != 0xff7fffffu && x != 0 && !(x & 0x80000000u)) { *c = 0; OM[8]++; } }
}
void om_vis_enter(GumInvocationContext *ic) {
  if (OM[6] != 1) return;
  guint64 *x2 = (guint64 *)gum_invocation_context_get_nth_argument(ic, 2);
  guint32 lo = (guint32)(guint64)gum_invocation_context_get_nth_argument(ic, 3), hi = (guint32)(guint64)gum_invocation_context_get_nth_argument(ic, 4);
  if (!x2 || hi <= lo || hi - lo > 0x100000) return;
  guint32 *w = (guint32 *)x2[0];
  if (!w) return;
  for (guint32 i = lo; i < hi; ) {
    guint32 base = i & ~31u, e = base + 32; if (e > hi) e = hi;
    guint32 b0 = i - base, b1 = e - base;
    guint32 m = (b1 == 32 ? 0xffffffffu : ((1u << b1) - 1u)) & ~((1u << b0) - 1u);
    w[i >> 5] |= m;
    i = base + 32;
  }
  OM[9]++; OM[10] = (guint64)lo | ((guint64)hi << 32);
}
guint64 om_matidx(guint64 m) {
  const guint8 *d = IMG(0xbee2f00 + 0xc0 * 10);
  guint64 base = *(volatile guint64 *)d; guint32 sz = *(volatile guint32 *)(d + 0x14);
  if (!sz) return 0;
  if (m >= base && (m - base) % sz == 0 && (m - base) / sz < 65536) return (m - base) / sz;
  OM[1]++; OM[4] = m; return 0;
}
/* [ncs] a GUEST joining a converted map: 0x1450038 checks "ncs_level_<category>" exists, DEV ERROR 16 otherwise. */
void om_ncs_probe(GumInvocationContext *ic) {
  GumCpuContext *c = ic->cpu_context;
  if (c->x[0] || OM[6] != 1) return;
  c->x[0] = (guint64)(gsize)OM; OM[11]++;
}
