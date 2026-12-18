/* br_infil_dvar.c — 战区进场脚本字符串 dvar 的注册（老外 bundle_js.txt:807-871 的 C 版）
 *
 * 状态：**未接入构建、未编译验证**。
 *   tools/clean_base.py 不内联 src/native 下的任何 C；本机也没有 arm64 交叉工具链。
 *   当前真正在设备上跑的实现是 src/js/br_infil.js（JS，经 clean_base 拼进 harness），
 *   本文件是 C 层移植的落点 + ABI 记录（同样的偏移/同样的值）。接入方式：在 clean_base 里加一个
 *   GENERATED 块把本文件内联成字符串，运行时 new CModule(那个字符串, {...})，然后删掉 JS 双胞胎。
 *
 * 为什么需要它：br_infils_common.gsc 用脚本字符串 dvar #x32f5821f46995d1e2 挑进场场景。
 * 离线时这个 dvar 不在注册表里（本文件的 16 位哈希在 libgame.so 里一次都不出现，见
 * docs/reverse/BR-C-OFFSETS.md §1.4），Lua 的 Dvar.set 只能写已注册的名字，所以要把节点造出来。
 *
 * 节点布局（本次 capstone 在 ref/libs/libgame.so 上 static 确认，见文档 §1）：
 *   +0x00 u64 名字哈希   +0x08 next   +0x11 u8 标志(bit0)   +0x14 u8 层
 *   +0x15 u8 类型（0x0a = 字符串）    +0x28 / +0x38 / +0x48 u64 三个字符串指针（必须相等）
 * 注册表：img+0x626ccd8，0x36fc 个桶，每桶 8 字节头。节点总数在 img+0x62543a8（static）。
 *
 * 硬约束（见 src/native/README.md）：不设可写全局（CModule 数据段只读），状态全部由调用方
 * 传进来的 ctx 承担；不分配线程、不定时器；失败只返回负值，不抛、不写半成品。
 */
typedef unsigned long long u64;
typedef unsigned int u32;
typedef unsigned char u8;

extern void *malloc(unsigned long n);
extern void free(void *p);

struct brc_ctx {
    u64 base;        /* libgame.so 基址（JS: Process.findModuleByName('libgame.so').base） */
    u64 node_keep;   /* 建好的节点（调用方持有，防止内存被回收） */
    u64 str_keep;    /* 字符串（同上） */
    int built;       /* 1 = 本次运行已注册 */
};

#define BRC_TAB   0x626ccd8ULL   /* 桶表：0x36fc 个 8 字节桶头 */
#define BRC_NB    0x36fc
#define BRC_DVN   0x62543a8ULL   /* 引擎自己维护的 dvar 节点总数（u32） */
#define BRC_NODE  0x58           /* 节点大小 */
#define BRC_HINFIL 0x2f5821f46995d1e2ULL
#define BRC_BINFIL 642           /* BRC_HINFIL % BRC_NB */
#define BRC_TSTR  0x0a           /* +0x15 类型：字符串 */

static u64 rd64(u64 a) { return *(volatile u64 *)a; }
static u32 rd32(u64 a) { return *(volatile u32 *)a; }
static void wr64(u64 a, u64 v) { *(volatile u64 *)a = v; }
static void wr8(u64 a, u8 v) { *(volatile u8 *)a = v; }

/* 桶链上按哈希找节点 —— 找到了就是别人的，一律不动（老外第一条规则：left alone） */
static u64 brc_find(u64 base, u64 hash, int bucket) {
    u64 p = rd64(base + BRC_TAB + (u64)bucket * 8), g = 0;
    while (p && g++ < 256) {
        if (rd64(p) == hash) return p;
        p = rd64(p + 8);
    }
    return 0;
}

/* 返回 >0 = 已注册（本次或别人）；0 = 该值已是当前值；-1 = 基址为空；
 * -2 = 别人已注册；-3 = 注册表未就绪（节点数 0）；-4 = 分配失败 */
int brc_infil_apply(struct brc_ctx *c, const char *val) {
    u64 node, str, slot, head;
    u32 n;
    int i;
    if (!c || !c->base) return -1;
    if (c->built) return 1;
    if (brc_find(c->base, BRC_HINFIL, BRC_BINFIL)) return -2;
    n = rd32(c->base + BRC_DVN);
    if (n < 1) return -3;
    str = (u64)malloc(32);
    node = (u64)malloc(BRC_NODE);
    if (!str || !node) { if (str) free((void *)str); if (node) free((void *)node); return -4; }
    /* 先把节点整块构完整 —— 最后一步才挂进桶链，中途失败不会留下半成品 */
    for (i = 0; i < 32; i++) wr8(str + (u64)i, 0);
    for (i = 0; i < BRC_NODE; i++) wr8(node + (u64)i, 0);
    for (i = 0; i < 31 && val && val[i]; i++) wr8(str + (u64)i, (u8)val[i]);
    wr64(node, BRC_HINFIL);
    wr8(node + 0x11, 1);          /* 标志 bit0：已注册（static：0x143d274 的 tbz w8,#0） */
    wr8(node + 0x12, 8);          /* 只有老外实现给了这个值（hypothesis），设备验证时先试这一行 */
    wr8(node + 0x14, 2);          /* 层（static：0x143d26c 的 cmp w8,#2） */
    wr8(node + 0x15, BRC_TSTR);
    wr64(node + 0x28, str);
    wr64(node + 0x38, str);
    wr64(node + 0x48, str);
    slot = c->base + BRC_TAB + (u64)BRC_BINFIL * 8;
    head = rd64(slot);
    wr64(node + 8, head);
    wr64(slot, node);
    c->node_keep = node;
    c->str_keep = str;
    c->built = 1;
    return 1;
}
