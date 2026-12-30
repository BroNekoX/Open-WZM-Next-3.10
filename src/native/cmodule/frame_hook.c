/* frame_hook.c — P0-1：0x209f6f0 的唯一 Interceptor listener（static: 0x1449ce8 每帧 bl 0x209f6f0）。
 * fps_cap 的目标节奏写、gpu_batch 的 gb_frame（M[20]++）、lan_side_keep 的 on_enter 全由这里分发；
 * 三份原 listener 的语义逐条保留：fps 只在 returnAddress == base+0x1449cec 时写 T 和 x19，其它调用点不碰；
 * 两个 C callback 每次调用（它们自己带门）。状态都在 JS 持有的 cell 里，本文件只做分发。
 * 配置顺序由 JS 的 labFrameDispatch 保证：先填 ra/t 槽再写 fh_cell[0]（目标 fps）。
 * fh_cell[0]==0 表示 fps_cap 尚未武装（C 不读 T、不写 T/x19）——与原来尚未 attach 时一致。
 * 证据：static，见 reverse/engine/deep2/cpu-perf-deep.md §3.3 P0-1。 */
#include <gum/guminterceptor.h>

typedef unsigned int u32;
typedef unsigned long long u64;

/* fh_cell 下标（与 src/js/lan_fix.js 的 labFrameDispatch.stats() 一致，u32 单位）。 */
#define FH_WANT     0
#define FH_CALLS    1
#define FH_GATE     2
#define FH_WRITES   3
#define FH_MISMATCH 4
#define FH_LAST     5
#define FH_LOGS     6
/* Display request: only the arm64 s0 register is changed, at the one call site
 * whose return address is fh_rr_ra. The 0 request on another call site stays intact. */
#define FH_RR_CALLS 7
#define FH_RR_GATE  8
#define FH_RR_WRITES 9
#define FH_RR_REQ   10
#define FH_APPLIED  11

extern volatile u32 fh_cell[16];
/* 标量 extern 在 CModule 里绑定的是符号地址；JS 传 8 字节槽，槽里才是真正的指针。 */
extern void *fh_t;
extern void *fh_ra;
extern void * volatile fh_cb[4];
extern void *fh_log;
extern void *fh_rr_ra;
extern void *fh_sent;

typedef void (*frame_cb)(GumInvocationContext *);

/* runtime: LE2110, Frida 17.24.3. A bare C probe reports the callee via
 * gum_invocation_context_get_return_address. The entry LR holds the caller. */
void frame_dispatch(GumInvocationContext *ic) {
  for (int i = 0; i < 4; i++) {
    void *cb = fh_cb[i];
    if (cb) ((frame_cb)cb)(ic);
  }
  fh_cell[FH_CALLS]++;
  if (fh_cell[FH_WANT] == 0) return;
  if (ic->cpu_context->lr != (u64)fh_ra) return;
  fh_cell[FH_GATE]++;
  int want = (int)fh_cell[FH_WANT];
  /* The engine caches the last display-rate request and only calls the setter when
   * its game target changes. Reopen that one comparison after a settings change;
   * doing this on the frame thread closes the race with the engine's own write. */
  if ((u32)want != fh_cell[FH_APPLIED]) {
    fh_cell[FH_APPLIED] = (u32)want;
    if (fh_sent) *(volatile int *)fh_sent = -1;
    fh_cell[FH_RR_REQ]++;
  }
  int game = *(volatile int *)fh_t;
  if (game != want) {
    fh_cell[FH_MISMATCH]++;
    fh_cell[FH_LAST] = (u32)game;
    /* 原 JS onEnter: game!==want && logs++<20 时 log({game,set}); 之后即使继续不等也不再进 JS。 */
    if (fh_cell[FH_LOGS] < 20) {
      fh_cell[FH_LOGS]++;
      if (fh_log) ((void (*)(int, int))fh_log)(game, want);
    }
    *(volatile int *)fh_t = want;
    fh_cell[FH_WRITES]++;
  }
  ic->cpu_context->x[19] = (u64)(u32)want;
}

/* 0x29afb6c(float) receives the game's menu/match rate in s0. At RA 0x1449cd8
 * the engine has already selected a menu request of 30; replace only that argument
 * so the display can follow the user's frame-rate setting. Static: 0x1449cd0
 * scvtf s0,w19; 0x1449cd4 bl 0x29afb6c; 0x1449cd8 saves w19. */
void frame_refresh(GumInvocationContext *ic) {
  fh_cell[FH_RR_CALLS]++;
  u32 want = fh_cell[FH_WANT];
  if (want == 0) return;
  if (ic->cpu_context->lr != (u64)fh_rr_ra) return;
  fh_cell[FH_RR_GATE]++;
  /* Frida 17.24.3 CModule header: gumcmodule.c emits HAVE_ARM64, the arm64
   * GumCpuContext union v[32] has float s, so v[0].s is the s0 argument. */
  ic->cpu_context->v[0].s = (float)want;
  fh_cell[FH_RR_WRITES]++;
}
