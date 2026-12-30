/* mp_bots.c — C listener for the existing multiplayer bot freeze policy.
 *
 * offset 0x4070b64 and the usercmd field offsets are retained from the previous
 * fixed_bots.js implementation (static entry 0xfc190fe8). The C listener
 * replaces that per-bot JavaScript callback. Policy bits live in the JS-owned
 * cell; no allocation, timer or log is performed per bot. The appearance
 * callback stops once the current map tables have been resolved.
 * Writing only happens when a multiplayer match and freezeBots are both active.
 */
#include <gum/guminterceptor.h>
#include <stddef.h>

typedef unsigned int u32;
typedef unsigned char u8;
typedef unsigned long long u64;

typedef int (*MpBotsSkinCallback)(void);
typedef struct {
    volatile u32 freeze;         /* 0 */
    volatile u32 multiplayer;    /* 4 */
    volatile u32 frozen;         /* 8 */
    void *skin_cb;               /* 16: JS NativeCallback, kept alive by fixed_bots.js */
    volatile u32 skin_pending;   /* 24: armed for the map currently loading */
    volatile u32 skin_wait;      /* 28: bot-think ticks until a transient table retry */
} MpBotsCell;

typedef char mp_bots_skin_cb_check[(offsetof(MpBotsCell, skin_cb) == 16) ? 1 : -1];
typedef char mp_bots_skin_pending_check[(offsetof(MpBotsCell, skin_pending) == 24) ? 1 : -1];
typedef char mp_bots_skin_wait_check[(offsetof(MpBotsCell, skin_wait) == 28) ? 1 : -1];

extern MpBotsCell mp_bots;

/* static: ABI br_think 0x4070928 (d10203ff), already hooked by baseline;
 * otherwzm [botrarity] applies its skin pool from this bot-think hook.
 * Map tables are not guaranteed to exist when lab310MatchMap is assigned,
 * so apply after the map's first bot activity. A missing asset retries after
 * 255 bot-think calls; the settled path performs no allocation or JS call. */
void mp_bots_skin_enter(GumInvocationContext *ic) {
    MpBotsSkinCallback cb;
    (void)ic;
    if (!mp_bots.skin_pending) return;
    if (mp_bots.skin_wait) { mp_bots.skin_wait--; return; }
    cb = (MpBotsSkinCallback)mp_bots.skin_cb;
    if (!cb) { mp_bots.skin_pending = 0; return; }
    mp_bots.skin_pending = 0;
    if (!cb()) { mp_bots.skin_pending = 1; mp_bots.skin_wait = 255; }
}

void mp_bots_enter(GumInvocationContext *ic) {
    void *entity, *cmd;
    int id;
    if (!mp_bots.freeze || !mp_bots.multiplayer) return;
    entity = gum_invocation_context_get_nth_argument(ic, 0);
    cmd = gum_invocation_context_get_nth_argument(ic, 1);
    if (!entity || !cmd) return;
    id = *(volatile signed short *)entity;
    if (id < 1 || id > 63) return;
    *(volatile u64 *)cmd = 0;
    *((volatile signed char *)cmd + 0xf4) = 0;
    *((volatile signed char *)cmd + 0xf5) = 0;
    mp_bots.frozen = 1;
}
