/* frame_gen.c — 交换链/呈现层的只读探针（真帧生成的骨架；**生成路径未实现**）。
 *
 * 依据与阻塞：work/subagents/round7/r7-framegen/REPORT.md §3–§4、REPORT-FG-PORT.md。
 * 本文件只做三件事：记录 vkCreateSwapchainKHR 的实参、计数 present/acquire、
 * 把调用原样转交给原函数。它**不创建任何 Vulkan 对象、不改交换链参数、不额外 acquire、
 * 不 submit、不多 present 一次** —— 所以它不改变呈现行为，也不可能单独产出插帧：
 * FG[6]（合成帧次数）在这个版本恒为 0，stats() 也据此报 impl='probe'。
 *
 * CModule 硬约束（src/native/README.md）：数据段只读，全部可变状态在 JS 分配的 cell 里；
 * 无 include、无 glib、无堆分配、无锁、无格式化输出。 */
typedef unsigned int u32;
typedef unsigned long long u64;
typedef unsigned char u8;

/* FG[] 下标（与 src/js/frame_gen.js 的 FGX 表逐项一致）：
   0  状态（0 关 / 1 探针就绪 / 2 生成就绪 —— 本版达不到 / 3 停止）
   1  当前 swapchain 句柄
   3  设置开（JS 每 500 ms 同步进来）
   4  present 次数（引擎真实 present）
   5  acquire 次数
   6  合成帧次数（本版恒 0）
   7  最近一次 present 是否打到我们的 swapchain（0/1）
   8  swapchain 格式
   9  最近一次 present 的返回码
   10 最近一次 acquire 的返回码
   16 swapchain 创建次数
   17 引擎请求的 imageUsage
   18 引擎请求的 minImageCount
   19 swapchain 被替换（重建）次数
   20 present 直通次数（等于 present 次数，说明一张都没补）
   21 acquire 直通次数
   22 经 vkGetDeviceProcAddr 命中我们包装的次数
   23 经 vkGetInstanceProcAddr 命中我们包装的次数
   26 swapchain 宽  27 swapchain 高
   28 最近一次 acquire 的 image 索引（0xffffffffffffffff = 未知） */
extern volatile u64 FG[64];
/* FR[]：被我们替换掉的原函数
   0 vkCreateSwapchainKHR 1 vkDestroySwapchainKHR 2 vkAcquireNextImageKHR 3 vkQueuePresentKHR */
extern void * volatile FR[4];

/* VkPresentInfoKHR（static：外方 2026-12-24 build 的读法，本机仍需 V2 复核）：
   +0 sType +4 pad +8 pNext +16 waitSemaphoreCount +20 pad +24 pWaitSemaphores
   +32 swapchainCount +36 pad +40 pSwapchains +48 pImageIndices +56 pResults */
typedef struct { u32 sType, p0; const void *pNext; u32 nWait, p1; const void *pWait;
                 u32 nSwc, p2; const void *pSwc; const void *pIdx; const void *pRes; } PI;

int fg_csw(void *d, const u8 *ci, const void *al, u64 *out) {
  if (ci) {
    FG[8] = *(const u32 *)(ci + 36);
    FG[17] = *(const u32 *)(ci + 56);
    FG[18] = *(const u32 *)(ci + 32);
    FG[26] = *(const u32 *)(ci + 44);
    FG[27] = *(const u32 *)(ci + 48);
  }
  FG[16]++;
  int r = ((int (*)(void *, const void *, const void *, u64 *))FR[0])(d, ci, al, out);
  if (r == 0 && out) {
    if (FG[1] && FG[1] != *out) FG[19]++;
    FG[1] = *out;
  }
  return r;
}

void fg_dsw(void *d, u64 sc, const void *al) {
  if (sc && sc == FG[1]) { FG[1] = 0; FG[7] = 0; }
  ((void (*)(void *, u64, const void *))FR[1])(d, sc, al);
}

int fg_acq(void *d, u64 sc, u64 to, u64 sem, u64 fence, u32 *idx) {
  int r = ((int (*)(void *, u64, u64, u64, u64, u32 *))FR[2])(d, sc, to, sem, fence, idx);
  FG[5]++;
  FG[21]++;
  FG[10] = (u64)(long long)r;
  FG[28] = 0xffffffffffffffffULL;
  if (idx && (r == 0 || r == 1000001003) && sc && sc == FG[1]) FG[28] = *idx;
  return r;
}

int fg_present(void *q, const void *piv) {
  FG[4]++;
  FG[20]++;
  FG[7] = 0;
  const PI *pi = (const PI *)piv;
  if (pi && pi->nSwc == 1 && pi->pSwc && FG[1] && *(const u64 *)pi->pSwc == FG[1]) FG[7] = 1;
  int r = ((int (*)(void *, const void *))FR[3])(q, piv);
  FG[9] = (u64)(long long)r;
  return r;
}
