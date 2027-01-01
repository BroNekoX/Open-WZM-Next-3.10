typedef unsigned int u32;
typedef unsigned long long u64;
typedef unsigned char u8;
typedef void (*fn12)(void*,void*,void*,void*,void*,void*,void*,void*,void*,void*,void*,void*);
typedef void (*fnd)(void*,u64,u64,u32,u32);
typedef void (*ffill)(void*,u64,u64,u64,u32);
typedef int (*fi1)(void*);
typedef int (*fi2)(void*,void*);
typedef int (*fgp)(void*,u64,u32,const u8*,const void*,u64*);
typedef int (*fcsm)(void*,const void*,const void*,u64*);
/* libc malloc/free 由 JS CModule imports 传入，不依赖外部库；其余 C 状态都在 cell 里。 */
extern void *malloc(unsigned long);
extern void free(void *);
/* M[] 下标（沿用上游编号，与 JS 的 MO 表逐项一致）：
   0 合并开  1 丢 breadcrumb 开  2 multiDrawIndirect 已打开（VkPhysicalDeviceFeatures 第 36 字节，
   是否支持的判断在 JS 的 vkCreateDevice 回调里，这里只读结果）  3 被合并掉的 draw 次数
   4 间接 draw 总次数  5 丢掉的 breadcrumb 条数  6 breadcrumb 投票  7/8 投票命中的 buffer lo/hi
   9 读 gl_ 内建的 shader 个数  10 不可合并的管线个数  11 因为管线被拒的 draw 次数  12 槽位被占
   13 出现未登记的 vkCmd*（合并已关）  14 同图形管线重复绑定被跳过  15 同计算管线重复绑定被跳过
   20 帧数  22 半速 class 掩码  23 跳过的 dispatch 次数  24 跳过的 copy 次数 */
/* [oldmap] 40 bindless clamp 开  41 binding 294 descriptor count（0=尚未见） 42 成功 clamp 的 module 数
   43 clamp 后被拒、回退原 module 的次数  44 clamp 输出分配失败（malloc 返回 0）
   46/47/48 field 改写成功 modules / 折叠总数 / 修改链被拒数；
   49/50/51 为 FMA 同口径计数，52 控制 FMA。
   53/54/55 为恒等指令消去成功 modules / 删除指令数 / 改写链被拒数，56 控制该 pass。 */
extern volatile u32 M[64];
extern void * volatile R[${NR}];
/* pad 是显式补位：sizeof(P) = 40，16 条一页，落在 64*48 的 cell 里 */
typedef struct { void * volatile key; u32 kind, cnt, stride, pad; u64 buf, off; } P;
extern P S[64];
/* blocked: the pipeline was rejected when this graphics bind occurred. HB only grows, so
   this result stays valid for the bind; caching it avoids a hash probe on every indirect draw. */
typedef struct { void * volatile key; u64 pipe; u32 blocked, pad; } GP;
extern GP G[64];
extern volatile u64 HB[8192];
extern volatile u64 HM[8192];
/* 8192 槽线性探测哈希：hix / hput / hhas 与上游逐行一致（改哈希会让 HM/HB 的判重失效） */
static u32 hix(u64 v) { v ^= v >> 29; v *= 0xbf58476d1ce4e5b9ULL; v ^= v >> 32; return (u32)(v & 8191); }
static void hput(volatile u64 *h, u64 v) { if (!v) return; u32 i = hix(v); for (int k = 0; k < 8192; k++) { u32 j = (i + k) & 8191; if (h[j] == v) return; if (h[j] == 0) { h[j] = v; return; } } }
/* 探测上限 64 格：走满仍未命中就返回 0（判成「不在表里」）。这是一条**静默**路径 ——
   管线可能因此被判成可合并，而现场没有任何痕迹。M[45] 记这条路径发生过几次；
   返回值、命中/未命中的判定、循环形状都不变（证据等级 static）。*/
static int hhas(volatile u64 *h, u64 v) { u32 i = hix(v); for (int k = 0; k < 64; k++) { u64 x = h[(i + k) & 8191]; if (x == v) return 1; if (x == 0) return 0; } M[45]++; return 0; }
static u32 six(void *c) { u64 v = (u64)c; v ^= v >> 17; v *= 0x9e3779b97f4a7c15ULL; return (u32)(v >> 58); }
/* 半速计算：shader module -> class（1 = moment shadow map 更新，2 = light sensor / light grid 采样）、
   compute 管线 -> class、每条命令缓冲绑定的 class 和 vkBeginCommandBuffer 时锁存的帧奇偶。
   class 2 只在 M[22] 含 2 时才跳过 —— 默认掩码是 1，所以那三条 light 入口名永远不生效。
   pipe：本命令缓冲最近一次绑到 COMPUTE 的管线。绑同一条管线是 Vulkan 定义的 no-op，
   跳过它只省 driver/CPU 提交（runtime：docs/GPU-PASSES.md §8.3 实测 compute bind 连续完全相同
   1078/7863 = 13.7%，约 18 次/帧）；图形管线的同管线去重仍是 G[]，两条路径互不影响。 */
extern volatile u64 KM[8192]; extern volatile u32 VM[8192];
extern volatile u64 KP[8192]; extern volatile u32 VP[8192];
typedef struct { void * volatile key; u32 cls, par; u64 pipe; } CCE;
extern CCE CC[64];
static void mset(volatile u64 *K, volatile u32 *V, u64 k, u32 v) { if (!k) return; u32 i = hix(k); for (int n = 0; n < 8192; n++) { u32 j = (i + n) & 8191; if (K[j] == k) { V[j] = v; return; } if (K[j] == 0) { if (v) { V[j] = v; K[j] = k; } return; } } }
static u32 mget(volatile u64 *K, volatile u32 *V, u64 k) { u32 i = hix(k); for (int n = 0; n < 64; n++) { u32 j = (i + n) & 8191; if (K[j] == k) return V[j]; if (K[j] == 0) return 0; } return 0; }
/* 有界前缀匹配：p 的 NUL 必须在 max 字节内，绝不越过当前指令的 word 末尾。 */
static int pre(const char *s, const char *p, u32 max) { u32 i = 0; while (i < max) { char c = p[i]; if (!c) return 1; if (s[i] != c) return 0; i++; } return 0; }
static int skipc(void *c) { CCE *e = &CC[six(c)]; if (e->key != c || !e->cls || !(M[22] & e->cls)) return 0; return (int)(e->par & 1); }
/* 每帧函数 0x209f6f0 的入口：帧计数就是半速的 parity 来源 */
void gb_frame(void *ic) { M[20]++; }
static P *pfind(void *c) { P *p = &S[six(c)]; return p->key == c ? p : 0; }
static void pflush(P *p) {
  if (p->kind == 1) ((fnd)R[${iDI}])(p->key, p->buf, p->off, p->cnt, p->stride);
  else ((fnd)R[${iDN}])(p->key, p->buf, p->off, p->cnt, p->stride);
  p->cnt = 0; p->key = 0;
}
void gb_flush(void *c) { P *p = pfind(c); if (p) pflush(p); }
static void gb_drop(void *c) { P *p = pfind(c); if (p) { p->cnt = 0; p->key = 0; } GP *g = &G[six(c)]; if (g->key == c) { g->key = 0; g->pipe = 0; g->blocked = 0; } }
/* 能不能合：合并开、multiDrawIndirect 已打开、没有未登记的 vkCmd*、当前管线没有读 gl_DrawID */
static int mergeable(void *c) {
  if (!M[0] || !M[2] || M[13]) return 0;
  GP *g = &G[six(c)]; if (g->key != c || !g->pipe) return 0;
  if (g->blocked) { M[11]++; return 0; }
  return 1;
}
static void draw(u32 kind, void *c, u64 buf, u64 off, u32 cnt, u32 stride) {
  M[4]++;
  P *p = pfind(c);
  int ok = mergeable(c);
  if (p) {
    /* 同一条命令缓冲、同 buffer、同 stride、紧接上一条记录 -> 并进 drawCount（单次上限 1024） */
    if (ok && p->kind == kind && p->buf == buf && p->stride == stride && off >= p->off && off - p->off == (u64)p->cnt * stride && cnt <= 1024u - p->cnt) { p->cnt += cnt; M[3]++; return; }
    pflush(p);
  }
  if (!ok || cnt != 1 || stride < (kind == 1 ? 20u : 16u)) { ((fnd)R[kind == 1 ? ${iDI} : ${iDN}])(c, buf, off, cnt, stride); return; }
  p = &S[six(c)];
  if (p->key) { M[12]++; ((fnd)R[kind == 1 ? ${iDI} : ${iDN}])(c, buf, off, cnt, stride); return; }
  p->kind = kind; p->buf = buf; p->off = off; p->cnt = cnt; p->stride = stride; p->key = c;
}
void w_di(void *c, u64 buf, u64 off, u32 cnt, u32 stride) { draw(1, c, buf, off, cnt, stride); }
void w_dn(void *c, u64 buf, u64 off, u32 cnt, u32 stride) { draw(2, c, buf, off, cnt, stride); }
/* static：NDK 29 vulkan_core.h 的 PFN_vkCmd*，arm64 的非分派句柄占 64 位。
   runtime：docs/GPU-PASSES.md §8.3。热点命令按各自的参数宽度转发，避免读取无关栈槽。
   所有直接绘制、资源与动态状态变更都必须排在先前的间接绘制之后。 */
void w_draw(void *c, u32 n, u32 instances, u32 first, u32 base) {
  gb_flush(c);
  ((void (*)(void*,u32,u32,u32,u32))R[${IDX.vkCmdDraw}])(c,n,instances,first,base);
}
void w_indexed(void *c, u32 n, u32 instances, u32 first, int vertex, u32 base) {
  gb_flush(c);
  ((void (*)(void*,u32,u32,u32,int,u32))R[${IDX.vkCmdDrawIndexed}])(c,n,instances,first,vertex,base);
}
void w_sets(void *c, u32 bp, u64 layout, u32 first, u32 n, const u64 *sets, u32 nd, const u32 *offsets) {
  gb_flush(c);
  ((void (*)(void*,u32,u64,u32,u32,const u64*,u32,const u32*))R[${IDX.vkCmdBindDescriptorSets}])
    (c,bp,layout,first,n,sets,nd,offsets);
}
void w_vertices(void *c, u32 first, u32 n, const u64 *buffers, const u64 *offsets) {
  gb_flush(c);
  ((void (*)(void*,u32,u32,const u64*,const u64*))R[${IDX.vkCmdBindVertexBuffers}])(c,first,n,buffers,offsets);
}
void w_indices(void *c, u64 buffer, u64 offset, u32 type) {
  gb_flush(c);
  ((void (*)(void*,u64,u64,u32))R[${IDX.vkCmdBindIndexBuffer}])(c,buffer,offset,type);
}
void w_viewport(void *c, u32 first, u32 n, const void *rects) {
  gb_flush(c);
  ((void (*)(void*,u32,u32,const void*))R[${IDX.vkCmdSetViewport}])(c,first,n,rects);
}
void w_scissor(void *c, u32 first, u32 n, const void *rects) {
  gb_flush(c);
  ((void (*)(void*,u32,u32,const void*))R[${IDX.vkCmdSetScissor}])(c,first,n,rects);
}
void w_barrier(void *c, u32 src, u32 dst, u32 flags, u32 nm, const void *mem,
               u32 nb, const void *buf, u32 ni, const void *img) {
  gb_flush(c);
  ((void (*)(void*,u32,u32,u32,u32,const void*,u32,const void*,u32,const void*))R[${IDX.vkCmdPipelineBarrier}])
    (c,src,dst,flags,nm,mem,nb,buf,ni,img);
}
void w_rp_begin(void *c, const void *info, u32 contents) {
  gb_flush(c);
  ((void (*)(void*,const void*,u32))R[${IDX.vkCmdBeginRenderPass}])(c,info,contents);
}
void w_rp_end(void *c) {
  gb_flush(c);
  ((void (*)(void*))R[${IDX.vkCmdEndRenderPass}])(c);
}
/* vkCmdBindPipeline：绑到当前已绑的同一管线是 no-op，直接跳过（不 flush，待合并 draw 继续攒）。
   图形绑定先 flush 以保持命令顺序；计算绑定点独立且不执行工作，可在待合并图形 draw 前透传，
   draw 仍按 dispatch/end/reset/图形绑定前的冲刷顺序排在后续计算工作之前。
   图形管线记进 G[]，计算管线把 class 与句柄记到本命令缓冲。计算管线去重依据：runtime
   （docs/GPU-PASSES.md §8.3）1 秒 7863 次 compute bind 里连续相同 1078 次（13.7%，约 18 次/帧）；
   去重与非重复时省冲刷都只减 CPU/driver 路径开销，不改 GPU 工作。 */
void w_bind(void *c, u32 bp, u64 pipe) {
  if (bp == 0) { GP *g = &G[six(c)]; if (g->key == c && g->pipe == pipe) { M[14]++; return; } }
  if (bp == 1) { CCE *e = &CC[six(c)]; if (e->key == c && e->pipe == pipe) { M[15]++; return; } }
  if (bp != 1) gb_flush(c);
  if (bp == 1) { CCE *e = &CC[six(c)]; if (e->key == c) { e->cls = mget(KP, VP, pipe); e->pipe = pipe; } }
  if (bp == 0) { GP *g = &G[six(c)]; g->key = c; g->pipe = pipe; g->blocked = M[10] && hhas(HB, pipe) ? 1u : 0u; }
  ((void (*)(void*,u32,u64))R[${IDX.vkCmdBindPipeline}])(c, bp, pipe);
}
/* breadcrumb 丢弃：size 4、offset 0、data 非 0，且反复打在同一个 buffer 上（投票 > 3000 才丢） */
void w_fill(void *c, u64 buf, u64 off, u64 size, u32 data) {
  if (size == 4 && off == 0 && data != 0) {
    u64 cand = ((u64)M[8] << 32) | M[7];
    if (buf == cand) { if (M[6] < 1000000) M[6]++; }
    else if (M[6] == 0) { M[7] = (u32)buf; M[8] = (u32)(buf >> 32); M[6] = 1; }
    else M[6]--;
    if (M[1] && M[6] > 3000 && buf == cand) { M[5]++; return; }
  }
  gb_flush(c);
  ((ffill)R[${IDX.vkCmdFillBuffer}])(c, buf, off, size, data);
}
int w_end(void *c) { gb_flush(c); { GP *g = &G[six(c)]; if (g->key == c) { g->key = 0; g->pipe = 0; g->blocked = 0; } } return ((fi1)R[${IDX.vkEndCommandBuffer}])(c); }
/* vkBeginCommandBuffer：清上一条命令缓冲的状态，占住 class 槽并把当前帧计数锁存成 parity */
int w_begin(void *c, void *info) { gb_drop(c); { CCE *e = &CC[six(c)]; e->key = c; e->cls = 0; e->par = M[20]; e->pipe = 0; } return ((fi2)R[${IDX.vkBeginCommandBuffer}])(c, info); }
int w_reset(void *c, void *flags) { gb_drop(c); return ((fi2)R[${IDX.vkResetCommandBuffer}])(c, flags); }
/* [oldmap] bindless image index clamp：转制 2.11.3 图的 material texture index 会越界 3.10 的
   bindless image array（binding 294）。SPIR-V 1.0 布局（static：spirv.core.grammar.json）：
   OpAccessChain(65)/OpInBoundsAccessChain(66) = [wc|op][Result Type pointer][Result Id][Base][Index...]；
   OpLoad(61) = [wc|op][Result Type][Result Id][Pointer][MemoryAccess?]（word4 不是 index）。
   因此只重写 65/66 的 word4（首个 index），Result Type/Result Id 原样保留，后续 index 不动。
   注入的 OpExtInst(UMin) 以 uint 为 Result Type，故只夹紧 index 的 Result Type 恰为 uint 的
   access chain（否则类型不符）；没有可夹紧的指令就返回 0，调用方保留原 module。
   UMin(index, M[41]-1) 已覆盖 0..mx，旧实现额外插的 (index & 0x3ffff) 是冗余的，
   去掉后每个 access chain 少一条 OpBitwiseAnd（6366 条链，static）。
   M[41]==0 时用上游默认上界 208895；malloc 失败也返回 0。 */
/* 带 IdResultType 的 SPIR-V 1.0 core opcode（static：spirv.core.grammar.json 的 241 项）。 */
static int spv_rtop(u32 op) {
  return op == 1 || op == 12 || (op >= 41 && op <= 46) || (op >= 48 && op <= 52) || (op >= 54 && op <= 55) ||
         op == 57 || (op >= 59 && op <= 61) || (op >= 65 && op <= 70) || (op >= 77 && op <= 84) ||
         (op >= 86 && op <= 98) || (op >= 100 && op <= 107) || (op >= 109 && op <= 124) ||
         (op >= 126 && op <= 152) || (op >= 154 && op <= 191) || (op >= 194 && op <= 205) ||
         (op >= 207 && op <= 215) || op == 227 || (op >= 229 && op <= 242) || op == 245 || op == 259 ||
         (op >= 261 && op <= 271) || (op >= 274 && op <= 279) || (op >= 282 && op <= 286) ||
         (op >= 291 && op <= 296) || (op >= 299 && op <= 300) || (op >= 303 && op <= 316) ||
         op == 318 || op == 320 || (op >= 4421 && op <= 4422) || (op >= 4428 && op <= 4430) ||
         op == 4432 || (op >= 5000 && op <= 5007) || (op >= 5011 && op <= 5012) ||
         (op >= 5571 && op <= 5575) || op == 5577;
}
static int spv_isvar(const u32 *vars, int nvar, u32 id) {
  for (int j = 0; j < nvar; j++) if (vars[j] == id) return 1;
  return 0;
}
/* binding-294 变量都是 OpTypeArray；返回其长度，未识别返回 0。static：2026-12-23
   全量 724/724 个 b294 变量均为 200704，所以上界可收到 200703（且不高于运行期 M[41]-1）。 */
static u32 spv_array_len(const u32 *code, u64 words, u32 var) {
  u32 ptrty = 0, arrty = 0, lenid = 0;
  for (u64 i = 5; i < words;) { u32 n = code[i] >> 16, op = code[i] & 0xffff;
    if (op == 59 && n >= 4 && code[i + 2] == var) ptrty = code[i + 1];
    i += n; }
  if (!ptrty) return 0;
  for (u64 i = 5; i < words;) { u32 n = code[i] >> 16, op = code[i] & 0xffff;
    if (op == 32 && n == 4 && code[i + 1] == ptrty) arrty = code[i + 3];
    i += n; }
  if (!arrty) return 0;
  for (u64 i = 5; i < words;) { u32 n = code[i] >> 16, op = code[i] & 0xffff;
    if (op == 28 && n == 4 && code[i + 1] == arrty) lenid = code[i + 3];
    i += n; }
  if (!lenid) return 0;
  for (u64 i = 5; i < words;) { u32 n = code[i] >> 16, op = code[i] & 0xffff;
    if (op == 43 && n == 4 && code[i + 2] == lenid) return code[i + 3];
    i += n; }
  return 0;
}
static u32 *spv_clamp(const u32 *code, u64 words, u64 *outw) {
  if (words < 5 || code[0] != 0x07230203u || !code[3] || code[3] > 0x3fffffu) return 0;
  u32 vars[8], nvar = 0, tuint = 0, glsl = 0, bound = code[3]; u64 first_fn = 0, after_deco = 0; int nac = 0;
  for (u64 i = 5; i < words;) { u32 n = code[i] >> 16, op = code[i] & 0xffff; if (!n || i + n > words) return 0;
    if (op == 71 && n >= 4 && code[i + 2] == 33 && code[i + 3] == 294 && !spv_isvar(vars, nvar, code[i + 1])) {
      if (nvar == 8) return 0; vars[nvar++] = code[i + 1]; }
    if (op == 71 || op == 72) after_deco = i + n;
    if (op == 21 && n == 4 && code[i + 2] == 32 && code[i + 3] == 0 && !tuint) tuint = code[i + 1];
    if (op == 11 && n >= 3 && pre((const char *)&code[i + 2], "GLSL.std.450", (n - 2) * 4)) glsl = code[i + 1];
    if (op == 54 && !first_fn) first_fn = i;
    i += n; }
  if (!nvar || !tuint || !glsl || !first_fn || !after_deco || after_deco >= words) return 0;
  for (u64 i = 5; i < words;) { u32 n = code[i] >> 16, op = code[i] & 0xffff; if ((op == 65 || op == 66) && n >= 5 && spv_isvar(vars, nvar, code[i + 3])) nac++; i += n; }
  if (!nac) return 0;
  u32 mx = M[41] ? M[41] - 1 : 208895;
  u32 arrlen = 0xffffffffu;
  for (int j = 0; j < nvar; j++) { u32 ln = spv_array_len(code, words, vars[j]);
    if (!ln) { arrlen = 0; break; } if (ln < arrlen) arrlen = ln; }
  if (arrlen && arrlen - 1 < mx) mx = arrlen - 1;
  /* One four-word constant and at most one decoration (3) plus UMin (7) per access. */
  if ((u64)bound + 1 + nac > 0x3fffffu) return 0;
  u64 cap = words + 4 + (u64)nac * 10 + bound, o = 0;
  u32 *out = (u32 *)malloc(cap * 4); if (!out) { M[44]++; return 0; }
  u32 tyN = bound, *ty = out + (cap - tyN); for (u32 j = 0; j < tyN; j++) ty[j] = 0;
  for (u64 i = 5; i < words;) { u32 n = code[i] >> 16, op = code[i] & 0xffff;
    if (spv_rtop(op) && n >= 3 && code[i + 2] < tyN) ty[code[i + 2]] = code[i + 1];
    i += n; }
  nac = 0;
  for (u64 i = 5; i < words;) { u32 n = code[i] >> 16, op = code[i] & 0xffff;
    if ((op == 65 || op == 66) && n >= 5 && spv_isvar(vars, nvar, code[i + 3]) && code[i + 4] < tyN && ty[code[i + 4]] == tuint) nac++;
    i += n; }
  if (!nac) { free(out); return 0; }
  u32 c_max = bound++, id0 = bound; bound += nac;
  int k = 0;
  for (int j = 0; j < 5; j++) out[o++] = code[j];
  for (u64 i = 5; i < words;) { u32 n = code[i] >> 16, op = code[i] & 0xffff;
    if (i == after_deco) for (int j = 0; j < nac; j++) { out[o++] = (3u << 16) | 71; out[o++] = id0 + j; out[o++] = 5300; }
    if (i == first_fn) { out[o++] = (4u << 16) | 43; out[o++] = tuint; out[o++] = c_max; out[o++] = mx; }
    if ((op == 65 || op == 66) && n >= 5 && spv_isvar(vars, nvar, code[i + 3]) && code[i + 4] < tyN && ty[code[i + 4]] == tuint) {
      u32 t = id0 + k; k++;
      out[o++] = (7u << 16) | 12; out[o++] = tuint; out[o++] = t; out[o++] = glsl; out[o++] = 38; out[o++] = code[i + 4]; out[o++] = c_max;   /* UMin(index, mx) */
      for (u32 j = 0; j < n; j++) out[o + j] = code[i + j]; out[o + 4] = t; o += n; i += n; continue; }
    for (u32 j = 0; j < n; j++) out[o++] = code[i + j];
    i += n; }
  out[3] = bound; *outw = o; return out;
}
static u32 spv_word_index(const u32 *p, u32 ty, u32 bound, const u32 *constant, const u8 *uses) {
  if (p[0] != 0x00050084u || p[5] != 0x000500c2u || p[1] != ty || p[6] != ty ||
      p[2] >= bound || p[2] != p[8] || uses[p[2]] != 2 || p[3] >= bound ||
      p[4] >= bound || p[7] >= bound || uses[p[7]] == 4 ||
      p[9] >= bound || constant[p[9]] != 2) return 0;
  return constant[p[3]] == 4 ? p[4] : (constant[p[4]] == 4 ? p[3] : 0);
}
/* static：shaders.csv 的 vertex / fragment 中大量相邻的 (uint >> s) & ((1 << width) - 1)。
   只折叠单用途、未装饰的中间 ID。连字面量一起计数只会漏掉机会，不会误删其它用途。
   索引换算可能需要一个共享掩码常量。不动浮点、纹理访问、导数、控制流或描述符。 */
static u32 *spv_fields(const u32 *w, u64 words, u64 *written, u32 *folds) {
  if (!w || words < 5 || w[0] != 0x07230203u || !w[3] || w[3] > 0x3fffffu) return 0;
  u32 bound = w[3], uintid = 0, graphics = 0, candidate = 0, small[33], indexMask = 0;
  for (u64 i = 5; i < words;) {
    u32 n = w[i] >> 16, op = w[i] & 65535;
    if (!n || n > words - i) return 0;
    if (op == 15 && n >= 4) {
      if (w[i+1] != 0 && w[i+1] != 4) return 0;
      graphics = 1;
    }
    if (op == 21 && n == 4 && w[i+2] == 32 && !w[i+3]) uintid = w[i+1];
    if (op == 73 || op == 74 || op == 75) return 0;
    if (op == 54 && (!graphics || !uintid)) return 0;
    if (op == 194 && n == 5 && words-i >= 10 && w[i+5] == 0x000500c7u) candidate = 1;
    if (op == 132 && n == 5 && words-i >= 10 && w[i+5] == 0x000500c2u) candidate = 1;
    i += n;
  }
  if (!graphics || !uintid || !candidate) return 0;
  u32 *out = (u32 *)malloc((words+4)*4 + (u64)bound*5);
  if (!out) return 0;
  u32 *constant = out + words + 4;
  u8 *uses = (u8 *)(constant + bound);
  for (u32 j = 0; j < 33; j++) small[j] = 0;
  for (u32 j = 0; j < bound; j++) { constant[j] = 0xffffffffu; uses[j] = 0; }
  for (u64 i = 5; i < words;) {
    u32 n = w[i] >> 16;
    /* Counts saturate at three. Four reserves decorated results so a rewrite
       cannot transfer their precision or non-uniformity to a different operation. */
    u32 op = w[i] & 65535;
    if ((op == 71 || op == 332 || op == 5632) && n >= 3 && w[i+1] < bound) uses[w[i+1]] = 4;
    if (w[i] == 0x0004002bu && w[i+1] == uintid && w[i+2] < bound) {
      constant[w[i+2]] = w[i+3];
      if (w[i+3] <= 32) small[w[i+3]] = w[i+2];
      if (w[i+3] == 0x3fffffffu) indexMask = w[i+2];
    }
    for (u32 j = 1; j < n; j++) {
      u32 id = w[i+j];
      if (id < bound && uses[id] < 3) uses[id]++;
    }
    i += n;
  }
  u64 o = 5, firstFn = 0;
  u32 count = 0;
  for (u32 j = 0; j < 5; j++) out[j] = w[j];
  for (u64 i = 5; i < words;) {
    const u32 *p = w+i;
    u32 n = p[0] >> 16;
    if ((p[0] & 65535) == 54 && !firstFn) firstFn = o;
    /* The leading operation can prove the top two bits are already zero.
       Preserve its exact operands and give it the final result ID. */
    if (firstFn && n == 5 && words-i >= 15 && p[5] == 0x00050084u &&
        p[1] == uintid && p[2] && p[2] < bound && uses[p[2]] == 2 && p[4] < bound &&
        spv_word_index(p+5, uintid, bound, constant, uses) == p[2]) {
      u32 k = constant[p[4]];
      if ((p[0] == 0x000500c2u && k >= 2 && k < 32) ||
          (p[0] == 0x000500c7u && k <= 0x3fffffffu) ||
          (p[0] == 0x00050086u && k >= 4 && k != 0xffffffffu)) {
        out[o++] = p[0]; out[o++] = uintid; out[o++] = p[12];
        out[o++] = p[3]; out[o++] = p[4];
        count += 2; i += 15; continue;
      }
    }
    /* static: lit/effect/decal_volume_model. In uint32, ((x*4)>>2) discards
       the top two bits even on overflow. A direct substitution of x is incorrect. */
    u32 index = firstFn && words-i >= 10 && p[0] == 0x00050084u ?
                spv_word_index(p, uintid, bound, constant, uses) : 0;
    if (index && (indexMask || bound < 0x3fffffu)) {
      if (!indexMask) indexMask = bound;
      out[o++] = 0x000500c7u; out[o++] = uintid; out[o++] = p[7];
      out[o++] = index; out[o++] = indexMask;
      count++; i += 10; continue;
    }
    if (p[0] == 0x000500c2u && words-i >= 10 && p[5] == 0x000500c7u &&
        p[1] == uintid && p[6] == uintid && p[2] < bound && uses[p[2]] == 2 && p[4] < bound &&
        p[7] < bound && uses[p[7]] != 4) {
      u32 maskid = p[8] == p[2] ? p[9] : (p[9] == p[2] ? p[8] : 0);
      u32 mask = maskid && maskid < bound ? constant[maskid] : 0;
      u32 shift = constant[p[4]];
      if (shift < 32 && mask && mask != 0xffffffffu && !(mask & (mask+1))) {
        u32 width = 0;
        for (u32 m = mask; m; m >>= 1) width++;
        if (!shift || shift+width >= 32 || small[width]) {
          /* 零位移直接保留 AND；移位已经清零的高位不必再掩码。 */
          int field = shift && shift+width < 32;
          out[o++] = field ? 0x000600cbu : (shift ? p[0] : p[5]);
          out[o++] = uintid; out[o++] = p[7]; out[o++] = p[3]; out[o++] = shift ? p[4] : maskid;
          if (field) out[o++] = small[width];
          count++; i += 10; continue;
        }
      }
    }
    for (u32 j = 0; j < n; j++) out[o++] = p[j];
    i += n;
  }
  if (!count) { free(out); return 0; }
  if (indexMask == bound) {
    /* Constants must precede all functions. Only allocate an ID on a proven match. */
    for (u64 j = o; j > firstFn; j--) out[j+3] = out[j-1];
    out[firstFn] = 0x0004002bu; out[firstFn+1] = uintid;
    out[firstFn+2] = bound; out[firstFn+3] = 0x3fffffffu;
    out[3] = bound + 1; o += 4;
  }
  *written = o; *folds = count; return out;
}
/* static: remove one-use numeric identities (x*1, x/1, x*splat(1), x<<0, x>>0, CopyObject).
   Only numeric scalar/vector results are accepted. Pointers, sampled images, opaque values,
   and constants of non-numeric types are never renamed. A confirmed source definition is
   renamed to the identity result ID; no ID or constant is added.
   Result positions are explicit: IdResult at word 2 for every opcode in these whitelists.
   Only the exact instruction positions selected below are dropped or renamed. */
static int spv_ident_src_op(u32 op) {
  switch (op) {
    case 12: case 43: case 44: case 46: case 55: case 61:
    case 77: case 78: case 79: case 80: case 81: case 82: case 83:
    case 109: case 110: case 111: case 112: case 113: case 114: case 115: case 116: case 124:
    case 126: case 127: case 128: case 129: case 130: case 131: case 132: case 133:
    case 134: case 135: case 136: case 137: case 138: case 139: case 140: case 141:
    case 142: case 148: case 169:
    case 194: case 195: case 196: case 197: case 198: case 199: case 200:
    case 245: return 1;
    default: return 0;
  }
}
/* Floating-point execution modes that constrain denormals, signed zero/Inf/NaN or rounding. */
static int spv_ident_fp_mode(u32 mode) {
  return mode == 31 || mode == 6028 || (mode >= 4459 && mode <= 4463) || (mode >= 5620 && mode <= 5623);
}
enum { SPV_JOIN = 4, SPV_INSERT = 8, SPV_SWIZZLE = 16, SPV_CONSTRUCT = 32 };
/* static: lit.hlsl and decal_volume_model.hlsl write complete vectors one lane at
   a time. Only a permutation covering every lane makes the initial value irrelevant. */
static u32 spv_full_vector(const u32 *w, u32 pos, const u32 *def, const u8 *width,
                           const u8 *uses, const u8 *bad, u8 *at) {
  u32 ty = w[pos+1], bound = w[3], chain[4], seen = 0;
  if (ty >= bound || width[ty] < 2 || width[ty] > 4) return 0;
  u32 lanes = width[ty], cur = pos;
  for (u32 j = 0; j < lanes; j++) {
    const u32 *p = w + cur;
    if (p[0] != 0x00060052u || p[1] != ty || p[2] >= bound || def[p[2]] != cur ||
        at[cur] || bad[p[2]] || (j && uses[p[2]] != 2) ||
        p[5] >= lanes || (seen & (1u << p[5]))) return 0;
    seen |= 1u << p[5]; chain[j] = cur;
    if (j+1 == lanes) break;
    if (p[4] >= bound || !def[p[4]] || def[p[4]] >= cur) return 0;
    cur = def[p[4]];
  }
  at[pos] = SPV_CONSTRUCT;
  for (u32 j = 1; j < lanes; j++) at[chain[j]] = 1;
  return lanes-1;
}
/* static: SPIR-V 1.0 OpCompositeConstruct accepts a vector prefix. Reuse the original
   lanes without changing arithmetic, interpolation, derivatives or texture accesses.
   Only single-index extracts with no other users can disappear. */
static u32 spv_repack(const u32 *w, u32 pos, const u32 *def, const u32 *type,
                      const u8 *width, const u8 *uses, const u8 *bad, u8 *at) {
  const u32 *p = w + pos;
  u32 bound = w[3], lanes = (p[0] >> 16) - 3;
  if (lanes < 2 || lanes > 4 || p[1] >= bound || width[p[1]] != lanes ||
      p[2] >= bound || bad[p[2]] || def[p[2]] != pos) return 0;
  u32 vec = 0, prefix = 0, count = 0, kind = 0;
  for (u32 j = 0; j < lanes; j++) {
    u32 id = p[3+j];
    if (id >= bound || uses[id] != 2 || bad[id] || !def[id] || def[id] >= pos) break;
    const u32 *e = w + def[id];
    if (e[0] != 0x00050051u || e[2] != id || e[3] >= bound) break;
    if (!j) vec = e[3];
    if (!vec || vec != e[3] || bad[vec] || !type[vec] || width[type[vec]] < 2 ||
        e[4] >= width[type[vec]]) break;
    if (prefix == j && e[4] == j) prefix++;
    count++;
  }
  if (count == lanes) kind = SPV_SWIZZLE;
  else if (lanes >= 3 && prefix == lanes-1) {
    if (width[type[vec]] == prefix) kind = SPV_JOIN;
    else if (type[vec] == p[1]) kind = SPV_INSERT;
  }
  if (!kind) return 0;
  at[pos] |= (u8)kind;
  for (u32 j = 0; j < count; j++) at[def[p[3+j]]] |= 1;
  return count;
}
static u32 *spv_ident(const u32 *w, u64 words, u64 *outw, u32 *folds) {
  if (!w || words < 5 || words > 0xffffffffu || w[0] != 0x07230203u || !w[3] || w[3] > 0x3fffffu) return 0;
  u32 bound = w[3], glsl = 0;
  u64 b4 = bound, off = (b4 * 18 + 3) & ~3ULL;
  u8 *pool = (u8 *)malloc(off + words);
  if (!pool) return 0;
  u8 *uses = pool, *bad = uses + b4, *one = bad + b4, *zero = one + b4;
  u8 *ft = zero + b4, *st = ft + b4;
  u32 *vtype = (u32 *)(pool + off - b4 * 12), *dst = vtype + b4, *defAt = dst + b4;
  u8 *at = pool + off;
  for (u64 j = 0; j < words; j++) at[j] = 0;
  for (u32 j = 0; j < bound; j++) {
    uses[j] = bad[j] = one[j] = zero[j] = ft[j] = st[j] = 0;
    vtype[j] = dst[j] = 0; defAt[j] = 0;
  }
  int graphics = 0, body = 0;
  u32 *out = 0;
  for (u64 i = 5; i < words;) {
    u32 x = w[i], n = x >> 16, op = x & 65535;
    if (!n || i + n > words) goto done;
    if (op == 15) { if (n < 4 || (w[i+1] != 0 && w[i+1] != 4) || (w[i+1] == 4 && (n < 5 || w[i+3] < 32 || w[i+4] < 32))) goto done; graphics = 1; }
    if (op == 73 || op == 74 || op == 75) goto done;
    if ((op == 16 || op == 331) && n >= 3 && spv_ident_fp_mode(w[i+2])) goto done;
    if (op == 11) {
      if (n < 3) goto done;
      if (pre((const char *)&w[i+2], "NonSemantic.", (n - 2) * 4)) goto done;
      if (pre((const char *)&w[i+2], "GLSL.std.450", (n - 2) * 4)) glsl = w[i+1];
    }
    if (op == 12 && (!glsl || n < 5 || w[i+3] != glsl)) goto done;
    if ((op == 5 || op == 6 || op == 71 || op == 72 || op == 332 || op == 5632 || op == 5633) &&
        n >= 2 && w[i+1] < bound) bad[w[i+1]] = 1;
    if (op == 21 && n == 4 && w[i+1] < bound && w[i+2] >= 8 && w[i+2] <= 64) st[w[i+1]] = 1;
    if (op == 22 && n == 3 && w[i+1] < bound && (w[i+2] == 16 || w[i+2] == 32 || w[i+2] == 64)) {
      st[w[i+1]] = 1;
      if (w[i+2] == 32) ft[w[i+1]] = 1;
    }
    if (op == 23 && n == 4 && w[i+1] < bound && w[i+2] < bound && st[w[i+2]] &&
        w[i+3] >= 2 && w[i+3] <= 4) {
      st[w[i+1]] = (u8)w[i+3];
      if (ft[w[i+2]] == 1) ft[w[i+1]] = (u8)w[i+3];
    }
    if (op == 43 && n == 4 && w[i+2] < bound) {
      u32 id = w[i+2], ty = w[i+1];
      if (w[i+3] == 0) zero[id] = 1;
      if (ty < bound && ft[ty] == 1 && w[i+3] == 0x3f800000u) one[id] = 1;
      if (ty < bound && st[ty]) { vtype[id] = ty; defAt[id] = i; }
    }
    if (op == 44 && n >= 4 && w[i+1] < bound && w[i+2] < bound) {
      u32 ty = w[i+1], id = w[i+2];
      int allz = (st[ty] >= 2 && n - 3 == st[ty]), allo = (ft[ty] >= 2 && n - 3 == ft[ty]);
      for (u32 j = 3; j < n; j++) {
        if (w[i+j] >= bound) { allz = allo = 0; break; }
        if (!zero[w[i+j]]) allz = 0;
        if (!one[w[i+j]]) allo = 0;
      }
      if (allz) zero[id] = 1;
      if (allo) one[id] = 1;
      if (st[ty]) { vtype[id] = ty; defAt[id] = i; }
    }
    if (op == 46 && n == 3 && w[i+2] < bound) {
      u32 id = w[i+2], ty = w[i+1];
      zero[id] = 1;
      if (ty < bound && st[ty]) { vtype[id] = ty; defAt[id] = i; }
    }
    if (op == 54) body = 1;
    else if (op == 56) body = 0;
    else if (body && spv_ident_src_op(op) && n >= 3 && w[i+1] < bound && w[i+2] < bound && st[w[i+1]]) {
      if (op != 12 || w[i+3] == glsl) { vtype[w[i+2]] = w[i+1]; defAt[w[i+2]] = i; }
    }
    for (u32 j = 1; j < n; j++) { u32 id = w[i+j]; if (id < bound && uses[id] < 3) uses[id]++; }
    i += n;
  }
  if (!graphics) goto done;
  u32 total = 0;
  for (u64 i = 5; i < words;) {
    u32 x = w[i], n = x >> 16, op = x & 65535, id = n >= 3 ? w[i+2] : 0, src = 0;
    if (!n || i + n > words) goto done;
    if (op == 82 && n == 6)
      total += spv_full_vector(w, (u32)i, defAt, st, uses, bad, at);
    else if (op == 80 && n >= 5 && n <= 7)
      total += spv_repack(w, (u32)i, defAt, vtype, st, uses, bad, at);
    else if (op == 83 && n == 4) src = w[i+3];
    else if (op == 136 && n == 5 && w[i+4] < bound && one[w[i+4]]) src = w[i+3];
    else if (op == 133 && n == 5) {
      if (w[i+3] < bound && one[w[i+3]]) src = w[i+4];
      else if (w[i+4] < bound && one[w[i+4]]) src = w[i+3];
    } else if (op == 142 && n == 5 && w[i+4] < bound && one[w[i+4]]) src = w[i+3];
    else if ((op == 194 || op == 196) && n == 5 && w[i+4] < bound && zero[w[i+4]]) src = w[i+3];
    if (src && id < bound && src < bound && src != id && vtype[id] && vtype[src] == vtype[id] &&
        st[vtype[id]] && !bad[id] && !bad[src] && uses[src] == 2 && defAt[src] < words) {
      u32 sp=defAt[src], sop=w[sp] & 65535;
      if (spv_ident_src_op(sop) && !(sop == 12 && w[sp+3] != glsl)) {
        at[i] |= 1; dst[src] = id; total++;
      }
    }
    i += n;
  }
  if (!total) goto done;
  for (u32 j = 0; j < bound; j++) {
    if (!dst[j]) continue;
    u32 t = dst[j], guard = 0;
    while (t < bound && dst[t] && guard++ < bound) t = dst[t];
    dst[j] = t;
    u32 pos = defAt[j];
    if (pos && pos < words && !(at[pos] & 1)) at[pos] |= 2;
  }
  out = (u32 *)malloc(words * 4);
  if (!out) goto done;
  for (u32 j = 0; j < 5; j++) out[j] = w[j];
  u64 o = 5, saved = 0;
  for (u64 i = 5; i < words;) {
    u32 x = w[i], n = x >> 16, id = n >= 3 ? w[i+2] : 0;
    if (!n || i + n > words) { free(out); out = 0; goto done; }
    if (at[i] & 1) { saved += n; i += n; continue; }
    if (at[i] & SPV_CONSTRUCT) {
      u32 ty = w[i+1], lanes = st[ty], cur = (u32)i;
      out[o++] = ((3+lanes) << 16) | 80; out[o++] = ty;
      out[o++] = (at[i] & 2) ? dst[id] : id;
      for (u32 j = 0; j < lanes; j++) {
        out[o+w[cur+5]] = w[cur+3];
        if (j+1 < lanes) cur = defAt[w[cur+4]];
      }
      o += lanes; saved = saved + n - (3+lanes);
      i += n; continue;
    }
    if (at[i] & (SPV_JOIN | SPV_INSERT | SPV_SWIZZLE)) {
      const u32 *p = w + i;
      u32 vec = w[defAt[p[3]]+3], start = (u32)o;
      /* The extract definitions have already been omitted. A shuffle uses two
         more words than the construct but recovers at least ten from the extracts. */
      out[o++] = (at[i] & SPV_JOIN) ? 0x00050050u :
                 (at[i] & SPV_INSERT) ? 0x00060052u : ((n+2) << 16) | 79;
      out[o++] = p[1]; out[o++] = (at[i] & 2) ? dst[id] : id;
      if (at[i] & SPV_JOIN) {
        out[o++] = vec; out[o++] = p[n-1];
      } else if (at[i] & SPV_INSERT) {
        out[o++] = p[n-1]; out[o++] = vec; out[o++] = n-4;
      } else {
        out[o++] = vec; out[o++] = vec;
        for (u32 j = 3; j < n; j++) out[o++] = w[defAt[p[j]]+4];
      }
      saved = saved + n - (o-start);
      i += n; continue;
    }
    for (u32 j = 0; j < n; j++) out[o+j] = w[i+j];
    if (at[i] & 2) out[o+2] = dst[id];
    o += n; i += n;
  }
  if (o != words - saved) { free(out); out = 0; goto done; }
  *outw = o; *folds = total;
done:
  free(pool);
  return out;
}
/* static: NDK spirv.h + GLSL.std.450. A contraction can change rounding, especially
   in half precision. Only consider undecorated FP32 results within one basic block.
   defs[] points into the immutable module, including for vector constants. */
static u32 spv_negconst(const u32 *w, const u32 *defs, const u32 *prev,
                        u32 last, u32 cid, u32 ty, u32 lanes) {
  if (!defs[cid]) return 0;
  const u32 *p = w + defs[cid];
  if (p[1] != ty || (p[0] & 65535) != (lanes == 1 ? 43 : 44)) return 0;
  for (u32 id = last; id; id = prev[id]) {
    const u32 *q = w + defs[id];
    if (q[1] != ty) continue;
    u32 k = 0;
    for (; k < lanes; k++) {
      u32 a = lanes == 1 ? p[3] : w[defs[p[3+k]] + 3];
      u32 b = lanes == 1 ? q[3] : w[defs[q[3+k]] + 3];
      if ((a ^ b) != 0x80000000u) break;
    }
    if (k == lanes) return id;
  }
  return 0;
}
static u32 *spv_fma(const u32 *w, u64 words, u64 *outw, u32 *folds) {
  if (!w || words < 5 || words > 0xffffffffu || w[0] != 0x07230203u || !w[3] || w[3] > 0x3fffffu) return 0;
  u32 bound = w[3], glsl = 0, last = 0, total = 0;
  u32 *pool = (u32 *)malloc((u64)bound * 16);
  if (!pool) return 0;
  u32 *defs = pool, *prev = defs + bound, *neg = prev + bound;
  u8 *ft = (u8 *)(neg + bound), *uses = ft + bound, *bad = uses + bound, *action = bad + bound;
  u32 *out = 0;
  int graphics = 0, hasmul = 0, hasadd = 0;
  for (u32 j = 0; j < bound; j++) {
    defs[j] = 0;
    ft[j] = uses[j] = bad[j] = action[j] = 0;
  }
  for (u64 i = 5; i < words;) {
    const u32 *p = w + i;
    u32 n = p[0] >> 16, op = p[0] & 65535;
    if (!n || n > words-i) goto done;
    if (op == 15) {
      if (n < 4 || (p[1] != 0 && p[1] != 4)) goto done;
      graphics = 1;
    }
    if ((op == 16 || op == 331) && n >= 3 && spv_ident_fp_mode(p[2])) goto done;
    if (op == 11 && n == 6 && pre((const char *)&p[2], "GLSL.std.450", 16) && !p[5]) glsl = p[1];
    if (op == 73 || op == 74 || op == 75) goto done;
    if (op == 71 && n >= 3 && p[2] == 18) goto done;
    if (op == 72 && n >= 4 && p[3] == 18) goto done;
    if ((op == 71 || op == 332 || op == 5632) && n >= 3 && p[1] < bound) bad[p[1]] = 1;
    if (op == 22 && n == 3 && p[2] == 32 && p[1] < bound) ft[p[1]] = 1;
    if (op == 23 && n == 4 && p[2] < bound && ft[p[2]] == 1 &&
        p[3] >= 2 && p[3] <= 4 && p[1] < bound) ft[p[1]] = (u8)p[3];
    if (n >= 4 && (op == 43 || op == 44) && p[1] < bound && p[2] && p[2] < bound) {
      u32 lanes = ft[p[1]], id = p[2];
      int ok = lanes && n == 3 + lanes && (lanes == 1 ? op == 43 : op == 44);
      if (ok && lanes > 1) for (u32 k = 3; k < n; k++) {
        if (p[k] >= bound || !defs[p[k]] || w[defs[p[k]]] != 0x0004002bu) { ok = 0; break; }
      }
      if (ok) {
        if (defs[id]) goto done;
        defs[id] = (u32)i; prev[id] = last; last = id;
      }
    }
    if (op == 133 && n == 5 && p[1] < bound && ft[p[1]] && p[2] < bound) {
      if (defs[p[2]]) goto done;
      defs[p[2]] = (u32)i; hasmul = 1;
    }
    if ((op == 129 || op == 131) && n == 5) hasadd = 1;
    for (u32 j = 1; j < n; j++) if (p[j] < bound && uses[p[j]] < 3) uses[p[j]]++;
    i += n;
  }
  if (!glsl || !graphics || !hasmul || !hasadd) goto done;
  u32 label = 0;
  for (u64 i = 5; i < words;) {
    const u32 *p = w + i;
    u32 n = p[0] >> 16, op = p[0] & 65535;
    if (op == 248) label = (u32)i;
    if (op == 54 || op == 56) label = 0;
    if (label && (op == 129 || op == 131) && n == 5 && p[1] < bound && ft[p[1]] &&
        p[2] < bound && !defs[p[2]] && !bad[p[2]] && p[3] < bound && p[4] < bound) {
      for (u32 side = 3; side <= (op == 129 ? 4u : 3u); side++) {
        u32 mid = p[side], pos = defs[mid];
        if (pos <= label || pos >= i || uses[mid] != 2 || bad[mid] || action[mid] ||
            w[pos] != 0x00050085u || w[pos+1] != p[1]) continue;
        if (op == 131) {
          neg[p[2]] = spv_negconst(w, defs, prev, last, p[4], p[1], ft[p[1]]);
          if (!neg[p[2]]) continue;
        }
        defs[p[2]] = (u32)i; action[mid] = 1; action[p[2]] = (u8)side; total++;
        break;
      }
    }
    i += n;
  }
  if (!total) goto done;
  out = (u32 *)malloc((words - 2ULL * total) * 4);
  if (!out) goto done;
  for (u32 j = 0; j < 5; j++) out[j] = w[j];
  u64 o = 5;
  for (u64 i = 5; i < words;) {
    const u32 *p = w + i;
    u32 n = p[0] >> 16, op = p[0] & 65535;
    u32 side = n == 5 && p[2] < bound && defs[p[2]] == i ? action[p[2]] : 0;
    if (op == 133 && side == 1) { i += n; continue; }
    if ((op == 129 || op == 131) && side >= 3) {
      const u32 *mul = w + defs[p[side]];
      out[o++] = 0x0008000cu; out[o++] = p[1]; out[o++] = p[2]; out[o++] = glsl;
      out[o++] = 50; out[o++] = mul[3]; out[o++] = mul[4];
      out[o++] = op == 131 ? neg[p[2]] : p[7-side];
    } else for (u32 j = 0; j < n; j++) out[o++] = p[j];
    i += n;
  }
  *outw = o; *folds = total;
done:
  free(pool);
  return out;
}
/* All four rewrites consume the original opcodes below. UMin, Fma and bit-field
   extraction introduce none of the candidate opcodes for the following stages. */
enum { SPV_CLAMP=1, SPV_FMA=2, SPV_FIELDS=4, SPV_IDENT=8 };
static u32 spv_candidates(const u32 *w, u64 words, int *bad, u32 *cls) {
  if (!w || words < 5 || w[0] != 0x07230203u) return 0;
  u32 mask = 0;
  int graphics = 0, mul = 0, add = 0, extract = 0, insert = 0;
  for (u64 i = 5; i < words;) {
    u32 n = w[i] >> 16, op = w[i] & 65535;
    if (!n || n > words - i) return 0;
    u32 wc = n;
    /* 只拦 gl_DrawID（SPIR-V BuiltIn DrawIndex = 4426）：合并成一次 multi-draw 后 gl_DrawID 会变成子 draw
       序号，语义会变。gl_BaseVertex(4424)/gl_BaseInstance(4425) 来自每条 indirect 记录本身，合并不改变它们；
       Capability ShaderDrawParameters(4427) 只是声明、不决定语义。真机首测（2026-12-14）按 4424..4426 + capability
       全拦会把 262,568/262,570 次 draw 拒掉（merged 恒 0），这版只拦真正会算错的那一个。 */
    if (op == 71 && wc >= 4 && w[i + 2] == 11 && w[i + 3] == 4426) *bad = 1;                     /* BuiltIn DrawIndex (gl_DrawID) */
    if (op == 15 && wc >= 4) { const char *nm = (const char *)&w[i + 3];                         /* OpEntryPoint 名字 */
      u32 nb = (wc - 3) * 4;
      if (pre(nm, "cs_update_msm_prepass", nb)) *cls = 1;
      else if (pre(nm, "cs_light_sensor", nb) || pre(nm, "cs_sample_neural_lightgrid", nb) || pre(nm, "cs_del_sh_sample_lightgrid", nb)) *cls = 2; }
    if (op == 15 && n >= 4 && (w[i+1] == 0 || w[i+1] == 4)) graphics = 1;
    if (op == 71 && n >= 4 && w[i+2] == 33 && w[i+3] == 294) mask |= SPV_CLAMP;
    if (op == 54 && !graphics) return mask;
    if (op == 133) mul = 1;
    if (op == 129 || op == 131) add = 1;
    if (op == 194) mask |= SPV_FIELDS;
    if (op == 81 && n == 5) extract = 1;
    if (op == 80 && extract && n >= 5 && n <= 7) mask |= SPV_IDENT;
    if (op == 82 && n == 6 && ++insert == 2) mask |= SPV_IDENT;
    if (op == 83 || op == 133 || op == 136 || op == 142 || op == 194 || op == 196) mask |= SPV_IDENT;
    if (mul && add) mask |= SPV_FMA;
    if ((mask & (SPV_FIELDS|SPV_FMA|SPV_IDENT)) == (SPV_FIELDS|SPV_FMA|SPV_IDENT) && graphics) break;
    i += n;
  }
  return mask;
}
/* static: reverse/engine/data/ff/shaders.csv, tonemap_pbg_grading.hlsl (10 rows,
   four distinct modules). Their final OpDot and RGB extracts share the same vec3;
   grade it once, before the luma/colour fork. Leave alpha and all other passes alone.
   M[58..61] contain FP32 bits: contrast, saturation, brightness and inverse gamma. */
static u32 *spv_grade(const u32 *w, u64 *size) {
  u32 n = (u32)*size;
  if (!w || (*size != 2243 && *size != 2281)) return 0;
  u32 hash = 2166136261u;
  for (u32 i=0; i<n; ++i) hash = (hash ^ w[i]) * 16777619u;
  if (n == 2243) {
    if (hash != 0x77cd8750u && hash != 0x0ccead33u && hash != 0xeb97ae82u) return 0;
  } else if (hash != 0xca0ddf31u) return 0;
  u32 fn = n == 2243 ? 897 : 935, dot=n-35;
  u32 f=w[dot+1], vec=f+5, half=f+1, zero=f+4, rgb=w[dot+3], weights=w[dot+4];
  u32 id=w[3], pos=0;
  u32 *out=(u32 *)malloc((n+96)*4);
  if (!out) return 0;
  for (u32 i=0;i<fn;++i) out[pos++]=w[i];
  /* All scalar and composite constants precede the first OpFunction. */
  for (u32 i=0;i<4;++i) {
    out[pos++]=(4u<<16)|43; out[pos++]=f; out[pos++]=id+i; out[pos++]=M[58+i];
  }
  for (u32 i=0;i<3;++i) {
    u32 v=i==0 ? half : i==1 ? zero : id+3;
    out[pos++]=(6u<<16)|44; out[pos++]=vec; out[pos++]=id+4+i;
    out[pos++]=v; out[pos++]=v; out[pos++]=v;
  }
  for (u32 i=fn;i<dot;++i) out[pos++]=w[i];
  /* Shift about 0.5 after mixing toward the engine's own grayscale. Never feed
     negative channels to Pow; keep positive values above 1 for the next pass. */
  #define GRADE_OP(op,ty,d,a,b) out[pos++]=(5u<<16)|(op); out[pos++]=(ty); out[pos++]=id+(d); out[pos++]=(a); out[pos++]=(b)
  #define GRADE_EXT(op,d,a,b) out[pos++]=(7u<<16)|12; out[pos++]=vec; out[pos++]=id+(d); out[pos++]=1; out[pos++]=(op); out[pos++]=(a); out[pos++]=(b)
  GRADE_OP(148,f,7,rgb,weights);
  out[pos++]=(6u<<16)|80; out[pos++]=vec; out[pos++]=id+8;
  out[pos++]=id+7; out[pos++]=id+7; out[pos++]=id+7;
  GRADE_OP(131,vec,9,rgb,id+8);
  GRADE_OP(142,vec,10,id+9,id+1);
  GRADE_OP(129,vec,11,id+8,id+10);
  GRADE_OP(131,vec,12,id+11,id+4);
  GRADE_OP(142,vec,13,id+12,id);
  GRADE_OP(129,vec,14,id+13,id+4);
  GRADE_OP(142,vec,15,id+14,id+2);
  GRADE_EXT(40,16,id+15,id+5);
  GRADE_EXT(26,17,id+16,id+6);
  #undef GRADE_OP
  #undef GRADE_EXT
  for (u32 i=dot;i<n;++i) out[pos++]=w[i]==rgb ? id+17 : w[i];
  out[3]=id+18;
  *size=pos;
  return out;
}
/* Static: VkShaderModuleCreateInfo has a 24-byte prefix, codeSize and pCode
   on arm64. Only private output buffers are owned here. Driver calls are synchronous. */
typedef struct { u64 prefix[3], bytes; const u32 *code; } ModuleInfo;
int w_sm(void *d, const u8 *ci, const void *al, u64 *out) {
  const u32 *code = ci ? *(const u32 * const *)(ci+32) : 0;
  u64 words = ci ? *(const u64 *)(ci+24)/4 : 0;
  int bad = 0;
  u32 cls = 0, folds = 0, nf = 0, nid = 0;
  u32 mask = spv_candidates(code, words, &bad, &cls);
  u32 *owned = M[57] ? spv_grade(code, &words) : 0, *next;
  int graded = owned != 0, clamped = 0;
  if (graded) code = owned;
  if (M[40] && (mask & SPV_CLAMP)) {
    next = spv_clamp(code, words, &words);
    if (next) { if (owned) free(owned); code = owned = next; clamped = 1; }
  }
  if (M[52] && (mask & SPV_FMA)) {
    next = spv_fma(code, words, &words, &nf);
    if (next) { if (owned) free(owned); code = owned = next; }
  }
  if (mask & SPV_FIELDS) {
    next = spv_fields(code, words, &words, &folds);
    if (next) { if (owned) free(owned); code = owned = next; }
  }
  if (M[56] && (mask & SPV_IDENT)) {
    next = spv_ident(code, words, &words, &nid);
    if (next) { if (owned) free(owned); code = owned = next; }
  }
  const u8 *use = ci;
  ModuleInfo info;
  if (owned) {
    for (int j = 0; j < 24; j++) ((u8 *)&info)[j] = ci[j];
    info.bytes = words*4; info.code = code;
    use = (const u8 *)&info;
  }
  int r = ((fcsm)R[${IDX.vkCreateShaderModule}])(d, use, al, out);
  if (owned) {
    free(owned);
    if (folds) { if (!r) { M[46]++; M[47] += folds; } else M[48]++; }
    if (nf) { if (!r) { M[49]++; M[50] += nf; } else M[51]++; }
    if (nid) { if (!r) { M[53]++; M[54] += nid; } else M[55]++; }
    if (graded && !r) M[62]++;
    if (clamped) { if (!r) M[42]++; else M[43]++; }
    if (r != 0) r = ((fcsm)R[${IDX.vkCreateShaderModule}])(d, ci, al, out);
  }
  if (r != 0 || !out || !ci) return r;
  if (bad) { hput(HM, *out); M[9]++; }
  mset(KM, VM, *out, cls);
  return r;
}
/* vkCreateGraphicsPipelines：任一 stage 的 module 命中 HM，就把这条管线记进 HB（不合并它） */
int w_gp(void *d, u64 cache, u32 n, const u8 *ci, const void *al, u64 *out) {
  int r = ((fgp)R[${IDX.vkCreateGraphicsPipelines}])(d, cache, n, ci, al, out);
  if (!out) return r;
  for (u32 i = 0; i < n; i++) {
    if (!out[i]) continue;
    const u8 *c = ci + 144 * i; u32 sc = *(const u32 *)(c + 20); const u8 *st = *(const u8 * const *)(c + 24);
    int bad = (sc == 0 || !st);
    for (u32 j = 0; !bad && j < sc; j++) { u64 m = *(const u64 *)(st + 48 * j + 24); if (!m || (M[9] && hhas(HM, m))) bad = 1; }
    if (bad) { hput(HB, out[i]); M[10]++; }
  }
  return r;
}
int w_cp(void *d, u64 cache, u32 n, const u8 *ci, const void *al, u64 *out) {
  int r = ((fgp)R[${IDX.vkCreateComputePipelines}])(d, cache, n, ci, al, out);
  if (!out) return r;
  for (u32 i = 0; i < n; i++) { if (!out[i]) continue; u64 m = *(const u64 *)(ci + 96 * i + 48); mset(KP, VP, out[i], m ? mget(KM, VM, m) : 0); }
  return r;
}
void w_disp(void *c, u32 x, u32 y, u32 z) { if (skipc(c)) { M[23]++; return; } gb_flush(c); ((void (*)(void*,u32,u32,u32))R[${IDX.vkCmdDispatch}])(c, x, y, z); }
void w_dispi(void *c, u64 b, u64 o) { if (skipc(c)) { M[23]++; return; } gb_flush(c); ((void (*)(void*,u64,u64))R[${IDX.vkCmdDispatchIndirect}])(c, b, o); }
/* vkCmdCopyImage：class 1 的 moment map 状态拷贝跟着两条 msm dispatch 一起半速，其它照原样 */
void w_cimg(void *c, u64 s, u32 sl, u64 d, u32 dl, u32 n, void *rg) {
  CCE *e = &CC[six(c)];
  if (e->key == c && e->cls == 1 && skipc(c)) { M[24]++; return; }
  gb_flush(c);
  ((void (*)(void*,u64,u32,u64,u32,u32,void*))R[${IDX.vkCmdCopyImage}])(c, s, sl, d, dl, n, rg);
}
