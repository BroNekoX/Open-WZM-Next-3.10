/* scene_gate.c — P0-3: scene_gate@0x134febc 的唯一 CModule listener (static).
 * 证据 static: unpacked/harness/baseline.js:2201-2204 的 JS onEnter 只在
 * returnAddress == libgame.base+0x1f64688 && a[0].toInt32()==0 && a[1].toUInt32()==0x2000
 * 时置 localScene; onLeave 只在该 flag 时把返回值替换为整数 1.
 * 调用点 0x1f64410←0x144a248; cpu-perf-deep.md §3.2 P0-3.
 * 硬约束: x0/x1 只比较低 32 位; returnAddress 必须全指针精等; leave 只读 enter 保存的 flag,
 * 不重新判断条件; 不命中时不得改返回值. */
#include <gum/guminterceptor.h>

typedef struct { guint8 local_scene; } SceneGateData;

/* JS 的 8 字节槽, 内容为 libgame.base+0x1f64688 (CModule 的 extern 符号绑到槽地址). */
extern guint64 sg_ra;

void scene_gate_enter(GumInvocationContext *ic) {
  SceneGateData *d = GUM_IC_GET_INVOCATION_DATA(ic, SceneGateData);
  guint32 x0 = (guint32)(guint64)gum_invocation_context_get_nth_argument(ic, 0);
  guint32 x1 = (guint32)(guint64)gum_invocation_context_get_nth_argument(ic, 1);
  d->local_scene = (gum_invocation_context_get_return_address(ic) == (gpointer)sg_ra
      && x0 == 0 && x1 == 0x2000) ? 1 : 0;
}

void scene_gate_leave(GumInvocationContext *ic) {
  SceneGateData *d = GUM_IC_GET_INVOCATION_DATA(ic, SceneGateData);
  if (d->local_scene) gum_invocation_context_replace_return_value(ic, (gpointer)1);
}
