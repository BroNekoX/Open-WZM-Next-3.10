/* lan_side_keep.c — 0x209f6f0 每帧检查：前厅里把主持 party 的 team 拉回已选阵营。
 * 来自 otherwzm 202612170057 js:4853-4874 的 sideKeep CModule；所有偏移 static。
 * sk_cell[0]=要保留的 team（0=关，1=战术核心，2=特别小组），sk_cell[1]=本 hook 写了几次。
 * 只在 party 活动、slot 0 的 team 还是 0/1/2 时调用 0x1246bf0；其它值不碰。 */
#include <gum/guminterceptor.h>
extern volatile int sk_cell[4];
extern void *sk_party;
extern void *sk_set;
typedef int (*setfn)(void *, int, int);
void on_enter(GumInvocationContext *ic) {
  int w = sk_cell[0];
  if (w != 1 && w != 2) return;
  char *p = (char *)sk_party;
  if (!*(volatile char *)(p + 0x51ec9) || !*(volatile char *)(p + 0x51ec8)) return;
  int t = *(volatile int *)(p + 0x22e0);
  if (t == w || (t != 0 && t != 1 && t != 2)) return;
  ((setfn)sk_set)(p, 0, w);
  sk_cell[1]++;
}
