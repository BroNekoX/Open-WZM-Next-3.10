/* pool.c · 脚本字符串池的位图加速分配器 —— 上游 otherwzm build 202612132246「pool」的正式移植。
   由 src/js/pool_fast.js 内嵌进 CModule；这里就是唯一一份源码，改它就是改那一段。

   证据等级（AGENTS.md 第 5 节）：
     runtime    —— 上游在其 CModule 注释里写：64 bots 时服务器线程约一半时间花在 allocate()
                   从 cfg.next 起的线性首次适配 walk 上（Retroid Pocket 4 Pro，进程内采样），
                   服务器只有约 55 % 速度。我们的战区默认 48 bots（重生岛）/ 31（佛丹斯科）
                   命中同一个热点；libgame.so 与上游同一份二进制（lua_pcall +0x47ded18 等一致）。
     static     —— 数据结构、26 字节单元、INTERIOR / flag() / units() / rounded()、external text
                   的头布局、counter、失败回调与基线逐字相同（unpacked/harness/baseline.js
                   1737-1826）；三个入口 0x259afc4 / 0x259b634 / 0x259ba18 与 prologue
                   0xd10183ff / 0xd10143ff / 0xd101c3ff 由基线 1975-1976 行核对，装前再核。
     hypothesis —— 位图在 Adreno 660（本机）上到底省多少毫秒没测过：上游量的是 Mali-G77。
                   所以这里只换查找方式，不改布局、不改语义 —— 最坏情况和基线一样。

   位图：524288 位，1 = 空闲。按 64 位字扫，de Bruijn 取字内最低置位；命中候选后用 lengths[]
   复核（位图可能陈旧：切换瞬间别的线程还在基线实现里分配/释放），复核不上就修位图再重试。
   位图与统计都由 JS 用 Memory.alloc 传进来（extern pool_bits / pool_stat），不放 CModule
   数据段：CModule 的数据段在部分 Frida 版本上是只读的，而且 JS 侧要能确认它确实存在。
   不 include <glib.h>：只用 libc 的 malloc / free / memset / memcpy / pthread_mutex_lock/unlock。 */
typedef unsigned int U;
typedef unsigned long UP;
typedef unsigned char B;
/* 与基线 1737 行逐字段一致。字段顺序就是偏移契约：JS 侧 CO 表按这里算，
   tests/python/test_pool_fast.py 用两边的文本重算并比对。 */
typedef struct { B *base; B *meta; U *lengths; U *counter; void *mutex; U next; U used; U allocations; U failures; U bad_frees; void *string_caller; U compact_allocations; UP *origins; B **texts; U external_bytes; U external_count; U external_enable; U external_threshold; } Config;
extern Config *pool_cfg;   /* JS 写进来的 Config 指针单元（= labCompactPoolState.cfg） */
extern UP pool_bits[];     /* N/64 个 64 位字，JS 内存；全 0 = 还没建图 */
extern U pool_stat[];      /* 0 allocs, 1 frees, 2 resizes, 3 stale 修正, 4 建图次数, 5 pool_ready */
extern int lock(void *);
extern int unlock(void *);
extern void *memset(void *, int, UP);
extern void *memcpy(void *, const void *, UP);
extern void *malloc(UP);
extern void free(void *);
extern void failure(U, U, U);
#define N 524288U
#define W (N / 64U)
#define INTERIOR 0xffffffffU
#define cfg (*pool_cfg)

/* 位图是否已经和 lengths[] 对齐。JS 自检完调 pool_reset_ready() 清回 0，所以安装后第一次
   真实调用一定在锁内重建一次 —— 装完立刻裸扫 lengths[] 不行，那时引擎线程正在分配
   （static：基线 pool_alloc 全程持 cfg.mutex，mark/release 的 26 字节单元写不是原子的）。
   CModule 的数据段是只读的（src/native/README.md）：可写状态不能放 static 全局变量，
   否则赋值直接 access violation（真机 2026-12-14 实测，pool_rebuild 写 pool_ready 处崩）。
   这里用 JS 传进来的 pool_stat[5] 当标志位（0=未建图，1=已建图）。 */
#define pool_ready (pool_stat[5])

static U units(U bytes) { if (bytes < 16) bytes = 16; return (bytes + 25) / 26; }
static U rounded(U n) { U v = 1; while (v < n && v < N) v <<= 1; return v; }
static B flag(U n) { U c = 0, v = 1; while (v < n) { v <<= 1; c++; } return (B)((c << 2) | 3); }
static void counter(void) { *cfg.counter = cfg.used > 0 ? cfg.used - 1 : 0; }
static void free_text(U i) { if (cfg.texts[i]) { UP *h = (UP *)cfg.texts[i] - 1; cfg.external_bytes -= (U)*h; cfg.external_count--; free(h); cfg.texts[i] = 0; } }
/* 基线 1753 行的两道保护（上游删掉了）：生产路径只从 pool_alloc 的 external 分支进来
   （bytes > 24），但自检会直接调它 —— 少一次无符号下溢就少一条 0 长度 malloc 的成功路径。 */
static int make_text(U i, U bytes) { UP n; UP *h; if (i >= N) return 0; if (bytes < 20) bytes = 20; n = (UP)bytes - 20 + 40; h = malloc(n); if (!h) return 0; *h = n; cfg.texts[i] = (B *)(h + 1); memset(h + 1, 0, n - 8); cfg.external_bytes += (U)n; cfg.external_count++; return 1; }

/* 把 i..i+n-1 标成空闲（fr=1）或占用（fr=0）。只在持锁时调用。 */
static void bits_set(U i, U n, int fr) {
    while (n) {
        U w = i >> 6, o = i & 63, k = 64 - o; if (k > n) k = n;
        UP m = (k == 64) ? ~0UL : (((1UL << k) - 1) << o);
        if (fr) pool_bits[w] |= m; else pool_bits[w] &= ~m;
        i += k; n -= k;
    }
}
/* 用 lengths[] 整体重建位图。调用方必须持 cfg.mutex（见 pool_ready 的注释）。 */
void pool_rebuild(void) {
    U w, b;
    for (w = 0; w < W; w++) {
        UP v = 0; U *l = cfg.lengths + w * 64;
        for (b = 0; b < 64; b++) if (!l[b]) v |= 1UL << b;
        pool_bits[w] = v;
    }
    pool_stat[4]++;
    pool_ready = 1;
}
/* 什么时候必须重建（全部持锁）：
   1) pool_ready == 0：JS 自检后清过标志，这是安装后的第一次真实调用；
   2) cfg.used == 0：池被重置过。我们自己的 reset() 会重建位图，但基线实现（替换瞬间已经
      进了它体内的在飞调用）消费同一个 meta[0] == 0x4d 标记时只清零 lengths/used、不碰位图
      （static：baseline.js:1754）。used==0 意味着全池空闲，位图若还说「没有空位」就是已知失步。
   成本是一次 64 KB 顺序写，且只在这两种时刻发生。 */
static void ensure(void) { if (!pool_ready || cfg.used == 0) pool_rebuild(); }
void pool_reset_ready(void) { pool_ready = 0; }

static void reset(void) { U i; for (i = 0; i < N; i++) free_text(i); memset(cfg.lengths, 0, N * 4); memset(cfg.origins, 0, (UP)N * 8); memset(cfg.meta, 0, N); cfg.next = 0; cfg.used = 0; cfg.allocations = 0; cfg.failures = 0; cfg.bad_frees = 0; cfg.compact_allocations = 0; counter(); pool_rebuild(); }
static void mark(U i, U n) { U j; cfg.lengths[i] = n; cfg.meta[i] = (cfg.meta[i] & 128) | flag(n); for (j = 1; j < n; j++) { cfg.lengths[i + j] = INTERIOR; cfg.meta[i + j] &= 128; } memset(cfg.base + (UP)i * 26, 0, (UP)n * 26); cfg.used += n; cfg.next = i + n; cfg.allocations++; counter(); bits_set(i, n, 0); }
static void release(U i) { U j, n = cfg.lengths[i]; free_text(i); for (j = 0; j < n; j++) { cfg.lengths[i + j] = 0; cfg.origins[i + j] = 0; cfg.meta[i + j] &= 128; } cfg.used -= n; if (i < cfg.next) cfg.next = i; counter(); bits_set(i, n, 1); }

/* lengths[] 说 i..i+n-1 空闲；若不是，就把位图那一位修掉（位图陈旧只允许往这个方向修）。 */
static int really_free(U i, U n) { U j; for (j = 0; j < n; j++) if (cfg.lengths[i + j]) { bits_set(i + j, 1, 0); pool_stat[3]++; return 0; } return 1; }
/* x != 0 时取最低置位的下标（de Bruijn）。 */
static const B debruijn[64] = { 0, 1, 2, 53, 3, 7, 54, 27, 4, 38, 41, 8, 34, 55, 48, 28, 62, 5, 39, 46, 44, 42, 22, 9, 24, 35, 59, 56, 49, 18, 29, 11,
    63, 52, 6, 26, 37, 40, 33, 47, 61, 45, 43, 21, 23, 58, 17, 10, 51, 25, 36, 32, 60, 20, 57, 16, 50, 31, 19, 15, 30, 14, 13, 12 };
static U lowbit(UP x) { return debruijn[((x & (0UL - x)) * 0x022fdd63cc95386dUL) >> 58]; }
static UP word(U w) { return w < W ? pool_bits[w] : 0; }
/* 一个 64 位字里所有「长度 n 的空闲段从这里开始」的位（1 <= n <= 64，x 是空闲位）。 */
static UP starts(UP x, U n) { U k = 1; while (k < n && x) { U s = n - k < k ? n - k : k; x &= x >> s; k += s; } return x; }
/* [lo, hi) 里第一个长度 n 的空闲段；al > 1 时要求起点对齐到 al（此时 al == n，2 的幂）。
   找不到返回 N。命中后先用 lengths[] 复核，复核失败说明位图陈旧：修一位、回退重试同一处。 */
static U find(U lo, U hi, U n, U al) {
    if (al > 1) lo = (lo + al - 1) & ~(al - 1);
    if (lo + n > hi) return N;
    if (n > 64) {
        if (al > 1) {   /* 对齐的大块：起点必须是 n/64 个连续全空字 */
            U need = n / 64, w;
            for (w = lo >> 6; (w + need) * 64 <= hi && w < W; w += need) {
                U k = 0; while (k < need && pool_bits[w + k] == ~0UL) k++;
                if (k == need) { U i = w * 64; if (really_free(i, n)) return i; w -= need; continue; }
            }
            return N;
        }
        /* 不对齐的大块：跨字跟踪连续空闲段 */
        U w = lo >> 6, run = 0, start = lo;
        for (; w < W && w * 64 < hi; w++) {
            UP x = pool_bits[w];
            if (w == (lo >> 6) && (lo & 63)) x &= ~0UL << (lo & 63);   /* lo 之前的位不算 */
            if (x == ~0UL) { if (!run) start = w * 64; run += 64; }
            else {
                U low = 0; UP t = x; while (t & 1) { low++; t >>= 1; }
                if (run && run + low >= n) { if (start + n <= hi && really_free(start, n)) return start; run = 0; w--; continue; }
                U top = 0; t = x; while (t >> 63) { top++; t <<= 1; }
                run = top; start = w * 64 + 64 - top;
            }
            if (run >= n) { if (start + n <= hi && really_free(start, n)) return start; run = 0; w--; continue; }
        }
        return N;
    }
    U w = lo >> 6;
    UP mask = ~0UL << (lo & 63);   /* 第一个字里 lo 之前的位不算 */
    for (; w < W && w * 64 < hi; w++, mask = ~0UL) {
        UP x = pool_bits[w];
        if (x) {
            UP st = starts(x, n) & mask;
            if (al > 1) { UP am = 0; U b; for (b = 0; b < 64; b += al) am |= 1UL << b; st &= am; }
            if (st) {
                U i = w * 64 + lowbit(st);
                if (i + n > hi) return N;
                if (really_free(i, n)) return i;
                w--; mask = ~0UL; continue;   /* 修了一位，同一个字重来 */
            }
            if (al == 1 && (x >> 63)) {   /* 段越过字尾：看后面的字 */
                U top = 0; UP t = x; while (t >> 63) { top++; t <<= 1; }
                U i = w * 64 + 64 - top;
                if (i >= lo && top < n) {
                    U need = n - top, k = w + 1, ok = 1;
                    while (need >= 64) { if (word(k) != ~0UL) { ok = 0; break; } need -= 64; k++; }
                    if (ok && need && (word(k) & ((1UL << need) - 1)) != ((1UL << need) - 1)) ok = 0;
                    if (ok && i + n <= hi) { if (really_free(i, n)) return i; w--; mask = ~0UL; continue; }
                }
            }
        }
    }
    return N;
}
/* 两趟找：先 [cfg.next, N)，再 [0, cfg.next + n)。顺序与基线的两趟扫描一致（先接着上次的
   位置，再回头补前面的洞），只是把 walk 换成位图。 */
static U search(U n, U al) {
    U start = cfg.next < N ? cfg.next : 0, i;
    i = find(start, N, n, al);
    if (i == N) i = find(0, start + n <= N ? start + n : N, n, al);
    return i;
}
static void *allocate(U bytes, U compact) {
    U n = units(bytes), i;
    if (n > N || bytes > 0xd00000U) return 0;
    if (!compact) n = rounded(n);
    i = search(n, compact ? 1 : n);
    if (i == N) return 0;
    mark(i, n); if (compact) cfg.compact_allocations++;
    return cfg.base + (UP)i * 26;
}
static U index_of(void *p) { UP delta = (B *)p - cfg.base; if (delta >= 0xd00000UL || delta % 26) return N; return (U)(delta / 26); }

/* external text 的读路径：池内指针 +20 之后的内容实际在 malloc 块里。生产路径上调用它的是
   基线的 48 个字符串访问 stub（它们跳进基线 CModule 的 translate，那份 cfg 副本指向同一组
   数组，static：baseline.js:1949）。这里留一份是为了自检能直接验证「池内 24 字节单元 +
   外部块」的形状 —— 没有它就没法证明 external text 还是对的。 */
void *translate(void *p) {
    UP delta = (B *)p - cfg.base; U i;
    if (delta >= 0xd00000UL || delta % 26 != 20) return p;
    i = (U)(delta / 26); if (i >= N) return p;
    return cfg.texts[i] ? cfg.texts[i] : p;
}

void *pool_alloc(U bytes, U tag, void *caller) {
    void *p; U used, compact, external;
    lock(cfg.mutex);
    ensure();
    /* 两个原始池初始化器在保留 0 号单元之前都会写这个标记，换模式后的重置也用它识别
       （static：基线 1781 行）；我们自己的 reset() 会重建位图。 */
    if (cfg.meta[0] == 0x4d) reset();
    compact = caller == cfg.string_caller && caller != 0;
    external = compact && cfg.external_enable && cfg.used >= cfg.external_threshold && bytes > 24;
    p = allocate(external ? 24 : bytes, compact);
    if (p) { U i = (U)(((B *)p - cfg.base) / 26); cfg.origins[i] = (UP)caller; if (external && !make_text(i, bytes)) { release(i); p = 0; } }
    used = cfg.used; if (!p) cfg.failures++;
    pool_stat[0]++;
    unlock(cfg.mutex);
    if (!p) failure(bytes, used, 1);
    return p;
}
void pool_free(void *p) {
    U i, used, bad = 0; if (!p) return;
    lock(cfg.mutex); ensure(); i = index_of(p);
    if (i == N || !cfg.lengths[i] || cfg.lengths[i] == INTERIOR) { cfg.bad_frees++; bad = 1; } else release(i);
    used = cfg.used; pool_stat[1]++; unlock(cfg.mutex); if (bad) failure(i, used, 2);
}
void *pool_resize(void *p, U bytes) {
    U i, old, n, j, used, bad = 0; void *out = p;
    if (!p) return 0;
    if (bytes > 0xd00000U) { failure(bytes, cfg.used, 1); return 0; }
    lock(cfg.mutex); ensure(); i = index_of(p); n = rounded(units(bytes));
    if (i == N || !cfg.lengths[i] || cfg.lengths[i] == INTERIOR) { cfg.bad_frees++; bad = 2; out = 0; }
    else {
        old = cfg.lengths[i];
        if (n <= old) {
            for (j = n; j < old; j++) { cfg.lengths[i + j] = 0; cfg.meta[i + j] &= 128; }
            if (old > n) bits_set(i + n, old - n, 1);
            cfg.lengths[i] = n; cfg.meta[i] = (cfg.meta[i] & 128) | flag(n); cfg.used -= old - n; counter();
        } else {
            j = old; if ((i & (n - 1)) == 0) for (; i + j < N && j < n && cfg.lengths[i + j] == 0; j++);
            if (j == n) { for (j = old; j < n; j++) { cfg.lengths[i + j] = INTERIOR; cfg.meta[i + j] &= 128; } bits_set(i + old, n - old, 0); cfg.lengths[i] = n; cfg.meta[i] = (cfg.meta[i] & 128) | flag(n); cfg.used += n - old; counter(); }
            else { out = allocate(bytes, 0); if (out) { memcpy(out, p, (UP)old * 26); cfg.origins[((B *)out - cfg.base) / 26] = cfg.origins[i]; release(i); } else { cfg.failures++; bad = 1; } }
        }
    }
    used = cfg.used; pool_stat[2]++; unlock(cfg.mutex); if (bad) failure(bytes, used, bad); return out;
}

/* 私有 Config 上的自检（JS 用一块 mmap 出来的数组）。返回 0 = 与基线的结果一致。
   1..9 沿用上游；10..14 是外置长字符串（d164 重新打开的那条路径，必须一起测到）。 */
U pool_selftest(void) {
    void *p[256]; U sizes[256], i, j, marker = 0x2595250U; B *q;
    reset();
    for (i = 0; i < 256; i++) { sizes[i] = 16 + (i * 37) % 731; p[i] = allocate(sizes[i], i & 1); if (!p[i]) return 1; for (j = 0; j < 8; j++) if (((B *)p[i])[j]) return 8; for (j = 0; j < sizes[i]; j++) ((B *)p[i])[j] = (B)i; }
    for (i = 0; i < 256; i += 2) { pool_free(p[i]); p[i] = 0; }
    for (i = 1; i < 256; i += 2) { q = pool_resize(p[i], sizes[i] + 400); if (!q) return 2; for (j = 0; j < sizes[i]; j++) if (q[j] != (B)i) return 3; p[i] = q; }
    for (i = 1; i < 256; i += 2) { q = pool_resize(p[i], 24); if (!q) return 4; for (j = 0; j < 24 && j < sizes[i]; j++) if (q[j] != (B)i) return 5; pool_free(q); }
    if (cfg.used || cfg.bad_frees || cfg.failures) return 6;
    for (i = 0; i < N; i++) if (cfg.lengths[i] || (cfg.meta[i] & 3)) return 7;
    for (i = 0; i < W; i++) if (pool_bits[i] != ~0UL) return 9;
    /* external text：池里只占 1 个 26 字节单元，正文在 malloc 块里；threshold 设 0 让
       pool_alloc 的 external 分支在第一次 compact 分配就走到（与 300000 阈值同一段代码）。 */
    cfg.string_caller = (void *)0x2595250UL; cfg.external_enable = 1; cfg.external_threshold = 0;
    p[0] = pool_alloc(57, 0, cfg.string_caller);
    if (!p[0]) return 10;
    i = index_of(p[0]);
    if (i >= N || !cfg.texts[i] || cfg.lengths[i] != 1 || cfg.origins[i] != (UP)marker) return 10;
    q = translate((B *)p[0] + 20);
    if (q == (B *)p[0] + 20) return 11;
    for (j = 0; j < 37; j++) q[j] = (B)j;
    for (j = 0; j < 37; j++) if (((B *)translate((B *)p[0] + 20))[j] != (B)j) return 12;
    pool_free(p[0]);
    if (cfg.external_bytes || cfg.external_count || cfg.texts[i]) return 13;
    if (translate((B *)p[0] + 20) != (B *)p[0] + 20) return 14;
    if (cfg.used || cfg.bad_frees || cfg.failures) return 6;
    for (i = 0; i < N; i++) if (cfg.lengths[i] || (cfg.meta[i] & 3)) return 7;
    for (i = 0; i < W; i++) if (pool_bits[i] != ~0UL) return 9;
    reset();
    return 0;
}
