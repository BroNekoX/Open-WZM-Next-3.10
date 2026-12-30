/* runtime: docs/PUMP-SAFE.md. Only the WZM_Main frame return owns this state.
 * A nested frame must leave the caller's Lua stack and deadline untouched. */
typedef unsigned long long u64;
extern volatile u64 frame_state[4];
extern void * volatile frame_ui;
extern int frame_clock(int id, void *ts);
extern unsigned int frame_pump(void *vm);
extern void frame_field(void *vm, int index, const char *key);
extern int frame_call(void *vm, int args, int results, int error_fn);

/* static: lua_getfield+0x170 advances L->top by one TValue and may move the stack.
 * Read top only after lookup. 0x47dce04 and reverse/engine/src/lua/lua_state.h
 * establish the GC64 function tag. -1 means no callable was installed in this VM. */
int frame_invoke(void *vm, const char *key) {
  const u64 *top;
  frame_field(vm, -10002, key);
  top = *(const u64 **)((char *)vm + 0x28);
  if ((top[-1] & 0xffff800000000000ULL) != 0xfffb000000000000ULL) return -1;
  return frame_call(vm, 0, 1, 0);
}

static u64 frame_now(void) {
  struct { long long sec, nsec; } ts;
  if (frame_clock(1, &ts) != 0) return 0;
  return (u64)ts.sec * 1000ULL + (u64)(ts.nsec / 1000000);
}

void frame_leave(void *context) {
  void *vm;
  u64 now;
  unsigned int delay;
  (void)context;
  if (frame_state[3] != 1) return;
  frame_state[1]++;
  now = frame_now();
  if (now < frame_state[0]) return;
  vm = frame_ui;
  if (!vm) return;
  frame_state[3] = 2;
  frame_state[2] = now;
  delay = frame_pump(vm);
  /* A long load must not consume the interval allotted to the next frame. */
  frame_state[0] = frame_now() + delay;
  frame_state[3] = 1;
}
