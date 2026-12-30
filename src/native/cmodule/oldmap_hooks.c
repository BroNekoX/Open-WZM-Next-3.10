#include <gum/guminterceptor.h>
extern volatile guint64 OM[24];
extern guint8 ENT[1024];
extern void * volatile OO[2];
extern char TSN[32];
extern volatile guint64 NKL[2];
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
  int nk = NKL[0] && same(v->nm, "zone/mp_mgl_hardhat.ff");
  OM[6] = (k >= 0 || nk) ? 1 : 2;
  if (k >= 0 && !gum_invocation_context_get_return_value(ic)) { OM[0]++; gum_invocation_context_replace_return_value(ic, ENT + 0x80 * k); }
}
/* "zone/<ref>.ff" == ref ? */
static int isref(const char *n, const char *e) { e += 5; while (*n && *n == *e) { n++; e++; } return !*n && e[0] == '.' && e[1] == 'f' && e[2] == 'f' && !e[3]; }
void om_ts_enter(GumInvocationContext *ic) {
  if (gum_invocation_context_get_return_address(ic) != (gpointer)IMG(0xfc85d8)) return;
  const char *n = (const char *)gum_invocation_context_get_nth_argument(ic, 2);
  if (!n) return;
  for (int i = 0; i < ${refs.length}; i++) if (isref(n, (const char *)ENT + 0x80 * i)) {
    if (i == ${refs.indexOf('mp_mgl_favela_alt')}) return;   /* Bitvela ships its own techsets zone. */
    OM[5]++; gum_invocation_context_replace_nth_argument(ic, 2, TSN); return;
  }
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
/* static：sz 就是实际长度。0x3a65380 / 0x3a4a790 两处调用都传
   *(u32*)(0xe055908+8)<<5 字节（32B 记录数），0xfd7938 自己把 param_3 累加到分配游标；
   n=sz/32 写 dst+i*32+24 必在 dst 到 dst+sz 内，不需要另找容量字段。 */
void om_ls_leave(GumInvocationContext *ic) {
  LS *v = GUM_IC_GET_INVOCATION_DATA(ic, LS);
  if (!v->dst) return;
  guint64 n = v->sz / 32;
  for (guint64 i = 0; i < n; i++) { volatile guint32 *c = (volatile guint32 *)(v->dst + i * 32 + 24); guint32 x = *c;
    if (x != 0xff7fffffu && x != 0 && !(x & 0x80000000u)) { *c = 0; OM[8]++; } }
}
/* static：位图容量。0x186113c/0x1861330 对 x2[0] 做 memset(…, *(u32*)(G+0x183c)<<2)，
   G=*(u64*)IMG(0xd78bea0)；0x1982d88 把 *(G+0x19b0)（= G+0x1838+0x178）当 x2[0]
   传给 0x199a694。故可用位数 = 这个 u32 * 32。 */
static guint64 om_vis_bits(void) {
  guint64 g = *(volatile guint64 *)IMG(0xd78bea0);
  if (!g) return 0;
  return (guint64)*(volatile guint32 *)(g + 0x183c) << 5;
}
/* Work relative to the first word. Advancing a 32-bit bit index by 32 can wrap at UINT32_MAX. */
static void om_vis_fill(guint32 *first, guint32 lo, guint32 hi) {
  guint32 last = ((hi - 1u) >> 5) - (lo >> 5);
  guint32 left = 0xffffffffu << (lo & 31u);
  guint32 right = 0xffffffffu >> ((0u - hi) & 31u);
  if (!last) { *first |= left & right; return; }
  first[0] |= left;
  for (guint32 i = 1; i < last; ++i) first[i] = 0xffffffffu;
  first[last] |= right;
}
void om_vis_enter(GumInvocationContext *ic) {
  if (OM[6] != 1) return;
  guint64 *x2 = (guint64 *)gum_invocation_context_get_nth_argument(ic, 2);
  guint32 lo = (guint32)(guint64)gum_invocation_context_get_nth_argument(ic, 3), hi = (guint32)(guint64)gum_invocation_context_get_nth_argument(ic, 4);
  if (!x2 || hi <= lo || hi - lo > 0x100000) return;
  guint32 *w = (guint32 *)x2[0];
  if (!w) return;
  /* P5：记请求的 hi（夹紧前），保留 maxHi 的原语义。 */
  if (hi > OM[7]) OM[7] = hi;
  guint64 cap = om_vis_bits();
  if ((guint64)hi > cap) { OM[15]++; hi = (guint32)cap; }
  if (lo < hi) om_vis_fill(w + (lo >> 5), lo, hi);
  /* P5：maxHi 已在上面按请求的 hi 记录，供 st.stats().maxHi 读出。 */
  OM[9]++; OM[10] = (guint64)lo | ((guint64)hi << 32);
}
guint64 om_matidx(guint64 m) {
  const guint8 *d = IMG(0xbee2f00 + 0xc0 * 10);
  guint64 base = *(volatile guint64 *)d; guint32 sz = *(volatile guint32 *)(d + 0x14);
  /* P2（零行为变化）：badMaterialPtrs 一个数说不清病因，这里把它按「表未就绪 / 空指针 / 超 65536 上限」
     分成 OM[12]/OM[13]/OM[14] 三条，供 st.stats() 读出。OM[1]/OM[4] 的语义与计数完全不变
     （每条分支都仍然落到原来的 OM[1]++/OM[4]=m，只是前面多记一个分桶）。证据等级 static。 */
  if (!sz) { OM[12]++; return 0; }
  if (m >= base && (m - base) % sz == 0 && (m - base) / sz < 65536) return (m - base) / sz;
  if (!m) OM[13]++;
  else if (m >= base && (m - base) % sz == 0) OM[14]++;
  OM[1]++; OM[4] = m; return 0;
}
/* Nuketown's game objects carry converter sentinel -1 as u16 0xffff; the engine reads it as a physics id. */
void om_nk_phys(GumInvocationContext *ic) {
  if (!NKL[0]) return;
  guint64 a = *(guint64 *)(gsize)(ic->cpu_context->sp + 8);
  if (a < 0x100000 || (a & 3) || (a >> 48)) return;
  volatile guint32 *p = (volatile guint32 *)(gsize)(a + 8);
  if (*p == 0xffffu) { *p = 0xffffffffu; NKL[1]++; }
}
/* Nuketown world part 601 carries a stale first-triangle id; only the exact four-number signature is repaired. */
void om_parts_enter(GumInvocationContext *ic) {
  guint64 I = ${B}UL, w, sets, list, ids, parts; guint32 n, i, end, e;
  OM[20]++;
  if (!NKL[0] || *(volatile guint32 *)IMG(0xdd60404) != 1 || *(volatile guint32 *)IMG(0xdd60408) != (guint32)(guint64)gum_invocation_context_get_nth_argument(ic, 3)) return;
  w = *(volatile guint64 *)IMG(0xd78bea0); sets = *(volatile guint64 *)IMG(0xdd60118); list = *(volatile guint64 *)IMG(0xdd60100);
  n = *(volatile guint32 *)IMG(0xdd5f1a8); e = (guint32)(guint64)gum_invocation_context_get_nth_argument(ic, 4);
  if (!w || !sets || !list || n != 781) return;
  ids = *(volatile guint64 *)(w + 0xe0); parts = *(volatile guint64 *)(w + 0xf0); if (!ids || !parts) return;
  i = *(volatile guint32 *)(sets + 8 * (guint64)e); end = i + *(volatile guint32 *)(sets + 8 * (guint64)e + 4);
  for (; i < end; i++) {
    guint32 k = *(volatile guint32 *)(list + 8 * (guint64)i + 4), c, f, a, z, want; guint64 p;
    if (k >= n) continue;
    c = *(volatile guint32 *)(ids + 4 * (guint64)k); if (c != 601) continue;
    p = parts + 32 * (guint64)c; f = *(volatile guint32 *)(p + 8); a = *(volatile guint32 *)(p - 32 + 8);
    want = a + *(volatile guint16 *)(p - 32 + 0x16); z = *(volatile guint32 *)(p + 32 + 8);
    if (f != 16381 || want != 7013 || want + *(volatile guint16 *)(p + 0x16) != z) continue;
    *(volatile guint32 *)(p + 8) = want; OM[16]++; OM[17] = c; OM[18] = f; OM[19] = want;
  }
}
/* [ncs] a GUEST joining a converted map: 0x1450038 checks "ncs_level_<category>" exists, DEV ERROR 16 otherwise. */
void om_ncs_probe(GumInvocationContext *ic) {
  GumCpuContext *c = ic->cpu_context;
  if (c->x[0] || OM[6] != 1) return;
  c->x[0] = (guint64)(gsize)OM; OM[11]++;
}
