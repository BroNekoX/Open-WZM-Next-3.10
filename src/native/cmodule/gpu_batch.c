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
   13 出现未登记的 vkCmd*（合并已关）  14 同图形管线重复绑定被跳过  20 帧数  22 半速 class 掩码
   23 跳过的 dispatch 次数  24 跳过的 copy 次数 */
/* [oldmap] 40 bindless clamp 开  41 binding 294 descriptor count（0=尚未见） 42 成功 clamp 的 module 数
   43 clamp 后被拒、回退原 module 的次数  44 clamp 输出分配失败（malloc 返回 0） */
extern volatile u32 M[64];
extern void * volatile R[${NR}];
/* pad 是显式补位：sizeof(P) = 40，16 条一页，落在 64*48 的 cell 里 */
typedef struct { void * volatile key; u32 kind, cnt, stride, pad; u64 buf, off; } P;
extern P S[64];
typedef struct { void * volatile key; u64 pipe; } GP;
extern GP G[64];
extern volatile u64 HB[8192];
extern volatile u64 HM[8192];
/* 8192 槽线性探测哈希：hix / hput / hhas 与上游逐行一致（改哈希会让 HM/HB 的判重失效） */
static u32 hix(u64 v) { v ^= v >> 29; v *= 0xbf58476d1ce4e5b9ULL; v ^= v >> 32; return (u32)(v & 8191); }
static void hput(volatile u64 *h, u64 v) { if (!v) return; u32 i = hix(v); for (int k = 0; k < 8192; k++) { u32 j = (i + k) & 8191; if (h[j] == v) return; if (h[j] == 0) { h[j] = v; return; } } }
static int hhas(volatile u64 *h, u64 v) { u32 i = hix(v); for (int k = 0; k < 64; k++) { u64 x = h[(i + k) & 8191]; if (x == v) return 1; if (x == 0) return 0; } return 0; }
static u32 six(void *c) { u64 v = (u64)c; v ^= v >> 17; v *= 0x9e3779b97f4a7c15ULL; return (u32)(v >> 58); }
/* 半速计算：shader module -> class（1 = moment shadow map 更新，2 = light sensor / light grid 采样）、
   compute 管线 -> class、每条命令缓冲绑定的 class 和 vkBeginCommandBuffer 时锁存的帧奇偶。
   class 2 只在 M[22] 含 2 时才跳过 —— 默认掩码是 1，所以那三条 light 入口名永远不生效。 */
extern volatile u64 KM[8192]; extern volatile u32 VM[8192];
extern volatile u64 KP[8192]; extern volatile u32 VP[8192];
typedef struct { void * volatile key; u32 cls, par; } CCE;
extern CCE CC[64];
static void mset(volatile u64 *K, volatile u32 *V, u64 k, u32 v) { if (!k) return; u32 i = hix(k); for (int n = 0; n < 8192; n++) { u32 j = (i + n) & 8191; if (K[j] == k) { V[j] = v; return; } if (K[j] == 0) { if (v) { V[j] = v; K[j] = k; } return; } } }
static u32 mget(volatile u64 *K, volatile u32 *V, u64 k) { u32 i = hix(k); for (int n = 0; n < 64; n++) { u32 j = (i + n) & 8191; if (K[j] == k) return V[j]; if (K[j] == 0) return 0; } return 0; }
static int pre(const char *s, const char *p) { while (*p) { if (*s++ != *p++) return 0; } return 1; }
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
static void gb_drop(void *c) { P *p = pfind(c); if (p) { p->cnt = 0; p->key = 0; } GP *g = &G[six(c)]; if (g->key == c) { g->key = 0; g->pipe = 0; } }
/* 能不能合：合并开、multiDrawIndirect 已打开、没有未登记的 vkCmd*、当前管线没有读 gl_DrawID */
static int mergeable(void *c) {
  if (!M[0] || !M[2] || M[13]) return 0;
  GP *g = &G[six(c)]; if (g->key != c || !g->pipe) return 0;
  if (hhas(HB, g->pipe)) { M[11]++; return 0; }
  return 1;
}
static void draw(u32 kind, void *c, u64 buf, u64 off, u32 cnt, u32 stride) {
  M[4]++;
  P *p = pfind(c);
  int ok = mergeable(c);
  if (p) {
    /* 同一条命令缓冲、同 buffer、同 stride、紧接上一条记录 -> 并进 drawCount（单次上限 1024） */
    if (ok && p->kind == kind && p->buf == buf && p->stride == stride && off == p->off + (u64)p->cnt * stride && p->cnt + cnt <= 1024) { p->cnt += cnt; M[3]++; return; }
    pflush(p);
  }
  if (!ok || cnt != 1 || stride < (kind == 1 ? 20u : 16u)) { ((fnd)R[kind == 1 ? ${iDI} : ${iDN}])(c, buf, off, cnt, stride); return; }
  p = &S[six(c)];
  if (p->key) { M[12]++; ((fnd)R[kind == 1 ? ${iDI} : ${iDN}])(c, buf, off, cnt, stride); return; }
  p->kind = kind; p->buf = buf; p->off = off; p->cnt = cnt; p->stride = stride; p->key = c;
}
void w_di(void *c, u64 buf, u64 off, u32 cnt, u32 stride) { draw(1, c, buf, off, cnt, stride); }
void w_dn(void *c, u64 buf, u64 off, u32 cnt, u32 stride) { draw(2, c, buf, off, cnt, stride); }
/* vkCmdBindPipeline：绑到当前已绑的同一图形管线是 no-op，直接跳过（不 flush，待合并 draw 继续攒）。
   其它情况先 flush（顺序不变）；图形管线记进 G[]，计算管线把 class 记到本命令缓冲。 */
void w_bind(void *c, u32 bp, u64 pipe) {
  if (bp == 0) { GP *g = &G[six(c)]; if (g->key == c && g->pipe == pipe) { M[14]++; return; } }
  gb_flush(c);
  if (bp == 1) { CCE *e = &CC[six(c)]; if (e->key == c) e->cls = mget(KP, VP, pipe); }
  if (bp == 0) { GP *g = &G[six(c)]; g->key = c; g->pipe = pipe; }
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
int w_end(void *c) { gb_flush(c); { GP *g = &G[six(c)]; if (g->key == c) { g->key = 0; g->pipe = 0; } } return ((fi1)R[${IDX.vkEndCommandBuffer}])(c); }
/* vkBeginCommandBuffer：清上一条命令缓冲的状态，占住 class 槽并把当前帧计数锁存成 parity */
int w_begin(void *c, void *info) { gb_drop(c); { CCE *e = &CC[six(c)]; e->key = c; e->cls = 0; e->par = M[20]; } return ((fi2)R[${IDX.vkBeginCommandBuffer}])(c, info); }
int w_reset(void *c, void *flags) { gb_drop(c); return ((fi2)R[${IDX.vkResetCommandBuffer}])(c, flags); }
/* [oldmap] bindless image index clamp：转制 2.11.3 图的 material texture index 会越界 3.10 的
   bindless image array（binding 294）。对每个用 var 的 OpLoad/OpAccessChain 把 index 改成
   UMin(index & 0x3ffff, M[41]-1)；M[41]==0 时用上游默认上界 208895。只处理合法的 SPIR-V；
   不认识的形状或 malloc 失败返回 0（调用方保留原 module）。结构与上游 202612170057 逐行一致。 */
static u32 *spv_clamp(const u32 *code, u64 words, u64 *outw) {
  if (words < 5 || code[0] != 0x07230203u) return 0;
  u32 var = 0, tuint = 0, glsl = 0, bound = code[3]; u64 first_fn = 0, after_deco = 0; int nac = 0;
  for (u64 i = 5; i < words;) { u32 n = code[i] >> 16, op = code[i] & 0xffff; if (!n || i + n > words) return 0;
    if (op == 71 && n >= 4 && code[i + 2] == 33 && code[i + 3] == 294) var = code[i + 1];
    if (op == 71 || op == 72) after_deco = i + n;
    if (op == 21 && n == 4 && code[i + 2] == 32 && code[i + 3] == 0 && !tuint) tuint = code[i + 1];
    if (op == 11 && n >= 3 && pre((const char *)&code[i + 2], "GLSL.std.450")) glsl = code[i + 1];
    if (op == 54 && !first_fn) first_fn = i;
    i += n; }
  if (!var || !tuint || !glsl || !first_fn || !after_deco || after_deco >= words) return 0;
  for (u64 i = 5; i < words;) { u32 n = code[i] >> 16, op = code[i] & 0xffff; if ((op == 65 || op == 66) && n >= 5 && code[i + 3] == var) nac++; i += n; }
  if (!nac) return 0;
  u32 mx = M[41] ? M[41] - 1 : 208895;
  u64 cap = words + 16 + (u64)nac * 20, o = 0;
  u32 *out = (u32 *)malloc(cap * 4); if (!out) { M[44]++; return 0; }
  u32 c_mask = bound++, c_max = bound++, id0 = bound; bound += 2 * nac;
  int k = 0;
  for (int j = 0; j < 5; j++) out[o++] = code[j];
  for (u64 i = 5; i < words;) { u32 n = code[i] >> 16, op = code[i] & 0xffff;
    if (i == after_deco) for (int j = 0; j < nac; j++) { out[o++] = (3u << 16) | 71; out[o++] = id0 + 2 * j; out[o++] = 5300; out[o++] = (3u << 16) | 71; out[o++] = id0 + 2 * j + 1; out[o++] = 5300; }
    if (i == first_fn) { out[o++] = (4u << 16) | 43; out[o++] = tuint; out[o++] = c_mask; out[o++] = 0x3ffff; out[o++] = (4u << 16) | 43; out[o++] = tuint; out[o++] = c_max; out[o++] = mx; }
    if ((op == 65 || op == 66) && n >= 5 && code[i + 3] == var) {
      u32 t1 = id0 + 2 * k, t2 = id0 + 2 * k + 1; k++;
      out[o++] = (5u << 16) | 199; out[o++] = tuint; out[o++] = t1; out[o++] = code[i + 4]; out[o++] = c_mask;   /* OpBitwiseAnd */
      out[o++] = (7u << 16) | 12; out[o++] = tuint; out[o++] = t2; out[o++] = glsl; out[o++] = 38; out[o++] = t1; out[o++] = c_max;   /* UMin */
      for (u32 j = 0; j < n; j++) out[o + j] = code[i + j]; out[o + 4] = t2; o += n; i += n; continue; }
    for (u32 j = 0; j < n; j++) out[o++] = code[i + j];
    i += n; }
  out[3] = bound; *outw = o; return out;
}
/* vkCreateShaderModule：先按 M[40] 尝试 clamp；随后沿用 3.10 的 DrawID/入口名扫描（只认 4426）。 */
int w_sm(void *d, const u8 *ci, const void *al, u64 *out) {
  u32 *cl = 0; u8 ci2[40]; const u8 *use = ci;
  if (M[40] && ci) {
    u64 ow = 0; const u32 *w0 = *(const u32 * const *)(ci + 32);
    if (w0) cl = spv_clamp(w0, *(const u64 *)(ci + 24) / 4, &ow);
    if (cl) { for (int j = 0; j < 40; j++) ci2[j] = ci[j]; *(u64 *)(ci2 + 24) = ow * 4; *(u32 **)(ci2 + 32) = cl; use = ci2; }
  }
  int r = ((fcsm)R[${IDX.vkCreateShaderModule}])(d, use, al, out);
  if (cl) { if (r == 0) M[42]++; else { M[43]++; r = ((fcsm)R[${IDX.vkCreateShaderModule}])(d, ci, al, out); } free(cl); }
  if (r != 0 || !out) return r;
  u64 n = *(const u64 *)(ci + 24) / 4; const u32 *w = *(const u32 * const *)(ci + 32);
  int bad = 0; u32 cls = 0;
  if (w && n > 5) for (u64 i = 5; i < n; ) {
    u32 x = w[i], wc = x >> 16, op = x & 0xffff;
    if (wc == 0) break;
    /* 只拦 gl_DrawID（SPIR-V BuiltIn DrawIndex = 4426）：合并成一次 multi-draw 后 gl_DrawID 会变成子 draw
       序号，语义会变。gl_BaseVertex(4424)/gl_BaseInstance(4425) 来自每条 indirect 记录本身，合并不改变它们；
       Capability ShaderDrawParameters(4427) 只是声明、不决定语义。真机首测（2026-12-14）按 4424..4426 + capability
       全拦会把 262,568/262,570 次 draw 拒掉（merged 恒 0），这版只拦真正会算错的那一个。 */
    if (op == 71 && wc >= 4 && w[i + 2] == 11 && w[i + 3] == 4426) bad = 1;                     /* BuiltIn DrawIndex (gl_DrawID) */
    if (op == 15 && wc >= 4) { const char *nm = (const char *)&w[i + 3];                         /* OpEntryPoint 名字 */
      if (pre(nm, "cs_update_msm_prepass")) cls = 1;
      else if (pre(nm, "cs_light_sensor") || pre(nm, "cs_sample_neural_lightgrid") || pre(nm, "cs_del_sh_sample_lightgrid")) cls = 2; }
    if (op == 54) break;                                                                        /* 首个 OpFunction：入口名已看完 */
    i += wc;
  }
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
    for (u32 j = 0; !bad && j < sc; j++) { u64 m = *(const u64 *)(st + 48 * j + 24); if (!m || hhas(HM, m)) bad = 1; }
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
