/* kbm.c - keyboard + mouse in a match on Android (compiled on the phone as a CModule by wzm_android.js [kbm]).
 * WZM 3.10 addresses, the same as the PC port (runtime/rt.c, shims_window.c; project doc progress-2026-12-13-*).
 *  - kbm_pad_leave   (0x2afc904 onLeave, in the game's controller poll 0x25f41c0, main thread): the game copied
 *                    Paddleboat controller 0 into its own struct at img+0xd7ec740;
 *                    the keyboard + mouse controller is merged into it: buttons OR'ed into the current mask (+0x3c, XInput
 *                    bits), left stick (+0x54/+0x58, y up = +1) and triggers (+0x44 L, +0x48 R) where ours are larger. The previous
 *                    mask (+0x40) is the last current one, so presses / releases come out as edges by themselves.
 *  - kbm_stat_enter / kbm_stat_leave (0x4893c38 Paddleboat_getControllerStatus, only when called from the game's poll
 *                    0x25f41c0 or from IsControllerConnected 0x25f31fc): controller 0 counts as connected while keyboard +
 *                    mouse play. The poll stops early without one, and the command builders (0xf4f27c, 0x20e025c,
 *                    0x43dfcbc, 0x20de284 ...) add the gamepad's move / buttons only if 0x25f31fc says connected: on a
 *                    phone WITHOUT a controller (Galaxy A15, 2026-12-13) keys and mouse buttons did nothing while the
 *                    mouse look (written directly) worked. The Retroid always has its built-in pad, so it never showed.
 *  - kbm_type_enter / kbm_type_leave (0x139eb70 the game's input type of a controller: 1 touch, 2 controller, 4
 *                    hybrid; from the per-controller gamepad setting): controller 0 answers 2 while keyboard + mouse
 *                    play. The command builders take the gamepad path only for 2 (0x20e0020 -> 0x20e0254); a phone
 *                    that never had a controller keeps it at 1 (touch), so on 1930 the Galaxy A15 still ignored keys;
 *                    after the 1930 'connected' answer the game marks the controller as pending (4, "return to the
 *                    main menu to connect the controller"), which 2030 left alone: now every answer but 2 becomes 2.
 *  - kbm_look_enter / kbm_look_leave (0x20e2924 gamepad view-angle update): after the game's update, the mouse counts
 *                    are added to the client's encrypted view angles (1:1, no stick).
 *  - prompt refresh  (in kbm_pad_leave): when keyboard + mouse <-> controller changes, the game resolves all button
 *                    prompts again (0x1cb9630, phase flag 0x5f81018), as its own input-type change does.
 *  - kbm_key_enter / kbm_key_leave (0x1f6e05c key -> prompt text): a controller button answers "[Q]" while keyboard +
 *                    mouse are in use. */
#include <gum/guminterceptor.h>
#include <glib.h>
typedef unsigned long long u64; typedef unsigned int u32;
/* all mutable state lives in the block wzm_android.js allocates (CModule data is read-only); keep in step with KMO there */
typedef struct {
    volatile int on;            /*   0 keyboard + mouse play now (in a match, mouse not freed) */
    volatile int buttons;       /*   4 XInput bits */
    volatile float lx, ly;      /*   8 left stick (Android: right / down positive) */
    volatile float lt, rt;      /*  16 triggers 0..1 */
    volatile double msx, msy;   /*  24 mouse counts since the start (only the script writes them) */
    volatile float kdeg, ads, ky; /* 40 degrees per count, aiming factor, vertical factor */
    volatile int inv;           /*  52 invert vertical */
    volatile int aiming;        /*  56 aim key held */
    volatile int prompt;        /*  60 1 = prompts show keys */
    volatile int look;          /*  64 1 = direct mouse look */
    volatile int kbm_seen;      /*  68 keyboard + mouse used since the start (status hook only then) */
    volatile u64 img;           /*  72 image base */
    volatile int n_look;        /*  80 counters for the log */
    volatile int n_refresh;     /*  84 */
    volatile int n_add;         /*  88 */
    volatile int n_prompt;      /*  92 */
    volatile int n_stat;        /*  96 */
    volatile int n_merge;       /* 100 */
    double cx, cy;              /* 104 counts already given to the view (C only) */
    int last_prompt;            /* 120 */
    volatile int sim_nopad;     /* 124 test only: a phone without a controller (status 'not connected', the game's input type touch); 1 = with all fixes, 2 = as before 1930 (no IsControllerConnected / input type answer), 3 = as 1930 (no input type answer), 4 = input type 4 (pending) with all fixes, 5 = input type 4 as 2030 (no answer for 4) */
    char txt[20][24];           /* 128 prompt text per controller keynum (1..19), written by the script */
    volatile int n_type;        /* 608 times the game's input type answered 'controller' for keyboard + mouse */
    volatile int last_type;     /* 612 the game's own answer for controller 0 (1 touch, 2 controller, 4 hybrid) */
} KM;
extern KM km;
typedef void (*inval_fn)(int);

void kbm_pad_leave(GumInvocationContext *ic) {
    (void)ic;
    /* prompts: resolve them again after a switch, here in the game's controller poll (0x25f41c0 -> 0x2afc904, main
     * thread) where the game's own input-type change 0x1cb91fc does the same (directive invalidation 0x1cb9630 with the
     * phase flag 0x5f81018) */
    const int prompt = km.prompt;
    if (prompt != km.last_prompt) {
        km.last_prompt = prompt;
        volatile u32 *ph = (volatile u32 *)(km.img + 0x5f81018); u32 ph0 = *ph;
        if (ph0 != 0 && ph0 != 1) *ph = 1;
        ((inval_fn)(km.img + 0x1cb9630))(0);
        if (ph0 != 0 && ph0 != 1) *ph = 2;
        km.n_refresh++;
    }
    if (!km.on) return;
    unsigned char *c = (unsigned char *)(km.img + 0xd7ec740);
    *(volatile u32 *)(c + 0x3c) |= (u32)km.buttons;
    float *ls = (float *)(c + 0x54), *tr = (float *)(c + 0x44);
    /* JS can update the volatile fields between comparison and assignment. */
    const float lx = km.lx, ly = km.ly, lt = km.lt, rt = km.rt;
    if (lx * lx > ls[0] * ls[0]) ls[0] = lx;
    if (ly * ly > ls[1] * ls[1]) ls[1] = -ly;  /* Android and the game use opposite Y axes. */
    if (lt > tr[0]) tr[0] = lt;
    if (rt > tr[1]) tr[1] = rt;
    km.n_merge++;
}
void kbm_stat_enter(GumInvocationContext *ic) {
    int *d = (int *)gum_invocation_context_get_listener_invocation_data(ic, 2 * sizeof(int));
    /* the game's controller poll (call at 0x25f4240 in 0x25f41c0) and IsControllerConnected (call at 0x25f3218 in
     * 0x25f31fc, through the jump stub 0x4891c68): other checks (menus, the connection callback) see the truth */
    u64 ra = (u64)gum_invocation_context_get_return_address(ic);
    int c = (int)(gsize)gum_invocation_context_get_nth_argument(ic, 0);
    d[0] = (ra == km.img + 0x25f4244 || (ra == km.img + 0x25f321c && km.sim_nopad != 2)) ? c : -1;   /* test value 2 = before 1930 */
    d[1] = c;
}
void kbm_stat_leave(GumInvocationContext *ic) {
    int *d = (int *)gum_invocation_context_get_listener_invocation_data(ic, 2 * sizeof(int));
    int r = (int)(gsize)gum_invocation_context_get_return_value(ic);
    if (km.sim_nopad && d[1] == 0) { r = 0; gum_invocation_context_replace_return_value(ic, (gpointer)(gsize)0); }   /* test: no controller */
    if (km.on && d[0] == 0 && r != 1) { gum_invocation_context_replace_return_value(ic, (gpointer)(gsize)1); km.n_stat++; }
}
static u64 kbm_cl(int client) {
    if (client < 0 || client > 3) return 0;
    u64 arr = *(volatile u64 *)(km.img + 0x5657a00); if (!arr) return 0;
    return *(volatile u64 *)(arr + (u64)client * 8);
}
void kbm_type_enter(GumInvocationContext *ic) {
    int *d = (int *)gum_invocation_context_get_listener_invocation_data(ic, sizeof(int));
    d[0] = (int)(gsize)gum_invocation_context_get_nth_argument(ic, 0);
}
void kbm_type_leave(GumInvocationContext *ic) {
    int *d = (int *)gum_invocation_context_get_listener_invocation_data(ic, sizeof(int));
    if (d[0] != 0) return;
    int r = (int)(gsize)gum_invocation_context_get_return_value(ic);
    if (km.sim_nopad) { int w = km.sim_nopad >= 4 ? 4 : 1; if (r != w) { r = w; gum_invocation_context_replace_return_value(ic, (gpointer)(gsize)w); } }   /* test: touch / pending */
    km.last_type = r;
    /* 1 = touch (the setting never on), 4 = a controller seen but not switched on yet ("return to the main menu to connect
     * the controller"; SB's Galaxy A15 on 2030): both keep the gamepad path closed (0x205d518(lc, 2) -> 0x20e2d58) */
    if (km.on && r != 2 && km.sim_nopad != 2 && km.sim_nopad != 3 && !(km.sim_nopad == 5 && r == 4)) { gum_invocation_context_replace_return_value(ic, (gpointer)(gsize)2); km.n_type++; }
}
void kbm_look_enter(GumInvocationContext *ic) {
    u64 *d = (u64 *)gum_invocation_context_get_listener_invocation_data(ic, 2 * sizeof(u64));
    int client = (int)(gsize)gum_invocation_context_get_nth_argument(ic, 0);
    u64 cl = kbm_cl(client);
    d[0] = (u64)(u32)client | ((u64)(cl ? 1 : 0) << 32);
    d[1] = cl ? *(volatile u32 *)(cl + 0x132ec) : 0;
}
void kbm_look_leave(GumInvocationContext *ic) {
    u64 *d = (u64 *)gum_invocation_context_get_listener_invocation_data(ic, 2 * sizeof(u64));
    int client = (int)(u32)d[0];
    km.n_look++;
    double mx = km.msx, my = km.msy, dx = mx - km.cx, dy = my - km.cy;
    km.cx = mx; km.cy = my;                                   /* always taken: no jump when the look starts again */
    if (!km.on || !km.look || client != 0 || !(d[0] >> 32)) return;
    if (dx == 0 && dy == 0) return;
    u64 cl = kbm_cl(client); if (!cl) return;
    u32 key = *(volatile u32 *)(cl + 0x132ec);
    if (key == (u32)d[1] && *(volatile u32 *)(cl + 0x50) != 0) return;   /* the game skipped the update (view frozen) */
    float k = km.kdeg * (km.aiming ? km.ads : 1.0f);
    float add[2];
    add[1] = (float)(-dx * k);                                /* yaw: right = smaller */
    add[0] = (float)(dy * k * km.ky * (km.inv ? -1 : 1));     /* pitch: down = larger */
    { float pr = *(volatile float *)(km.img + 0xb82081c);     /* rendered pitch: not past the game's +-85 */
      if (pr == pr && pr > -100 && pr < 100) {
          if (add[0] > 0 && pr + add[0] > 85.0f) add[0] = pr < 85.0f ? 85.0f - pr : 0;
          if (add[0] < 0 && pr + add[0] < -85.0f) add[0] = pr > -85.0f ? -85.0f - pr : 0; } }
    for (int i = 0; i < 2; i++) {
        if (add[i] == 0) continue;
        u64 fa = cl + 0x42c + 4 * (u64)i; u32 t = key ^ (u32)fa, m = t * (t + 2u);
        union { u32 u; float f; } v; v.u = *(volatile u32 *)fa ^ m;
        if (v.f != v.f) continue;
        v.f += add[i]; *(volatile u32 *)fa = v.u ^ m;
    }
    km.n_add++;
}
void kbm_key_enter(GumInvocationContext *ic) {
    int *d = (int *)gum_invocation_context_get_listener_invocation_data(ic, sizeof(int));
    d[0] = (int)((gsize)gum_invocation_context_get_nth_argument(ic, 1) & 0xff);
}
void kbm_key_leave(GumInvocationContext *ic) {
    int *d = (int *)gum_invocation_context_get_listener_invocation_data(ic, sizeof(int));
    int k = d[0];
    if (!km.prompt || k < 1 || k > 19 || !km.txt[k][0]) return;
    gum_invocation_context_replace_return_value(ic, (gpointer)km.txt[k]);
    km.n_prompt++;
}
