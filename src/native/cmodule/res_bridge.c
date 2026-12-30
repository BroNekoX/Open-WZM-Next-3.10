
#include <glib.h>
#include <string.h>
typedef const char *(*GetUTF)(void *, void *, void *);
typedef void (*RelUTF)(void *, void *, const char *);
typedef void *(*NewUTF)(void *, const char *);
typedef void *(*GetCls)(void *, void *);
typedef void *(*GetMid)(void *, void *, const char *, const char *);
typedef void (*CallVA)(void *, void *, void *, const void *);
typedef unsigned char (*ExCheck)(void *);
typedef void (*ExClear)(void *);
typedef void (*DelRef)(void *, void *);
typedef void (*Q)(void *, void *, void *, void *, void *);
typedef void (*P)(void *, void *, void *, void *);
extern void *orig_query, *orig_post;
#define SLOTS 32
#define SLOT 8192
/* CModule globals are not writable: all state lives in cells allocated by the JS side (zeroed) */
extern char qbuf[];   /* SLOTS * SLOT */
extern int st[];      /* see the defines; st[16 + i] = length of slot i */
extern void *ptrs[];  /* page answer, state answer, callJavascriptFunction method id */
extern GMutex lock;
#define q_head st[0]
#define q_tail st[1]
#define q_drop st[2]
#define n_query st[3]
#define n_post st[4]
#define n_fail st[5]
#define page_served st[6]
#define closed st[7]
#define q_len(i) st[16 + (i)]
#define page_s ptrs[0]
#define state_s ptrs[1]
#define mid ptrs[2]
static void **tab(void *env) { return *(void ***)env; }
static const char *utf(void *env, void *s) {
  if (!s) return 0;
  const char *c = ((GetUTF)tab(env)[169])(env, s, 0);
  if (!c && ((ExCheck)tab(env)[228])(env)) ((ExClear)tab(env)[17])(env);
  return c;
}
static int is(void *env, void *s, const char *want) {
  const char *c = utf(env, s);
  if (!c) return 0;
  int eq = strcmp(c, want) == 0;
  ((RelUTF)tab(env)[170])(env, s, c);
  return eq;
}
static void fail(void) { g_mutex_lock(&lock); n_fail++; g_mutex_unlock(&lock); }
static void push(const char *d) {
  int n = (int)strlen(d);
  g_mutex_lock(&lock);
  if (n >= SLOT || q_head - q_tail >= SLOTS) { q_drop++; g_mutex_unlock(&lock); return; }
  int i = q_head % SLOTS;
  memcpy(qbuf + i * SLOT, d, n + 1); q_len(i) = n; q_head++;
  g_mutex_unlock(&lock);
}
/* replace 已装、orig_* 还没发布的微秒窗口里，宁可让这一拍稍等，也不能跳 0。 */
static void *wait_orig(void * volatile *slot) {
  for (int i = 0; i < 200000 && !*slot; i++) { }
  return *slot;
}
/* answer = JsBridge.callJavascriptFunction(callback, value); the callback string is the page's own jstring */
static void answer(void *env, void *thiz, void *jc, int which) {
  void **t = tab(env);
  if (!jc || !thiz) return;
  if (!mid) {
    void *cls = ((GetCls)t[31])(env, thiz);
    if (!cls) { ((ExClear)t[17])(env); fail(); return; }
    void *m = ((GetMid)t[33])(env, cls, "callJavascriptFunction", "(Ljava/lang/String;Ljava/lang/String;)V");
    ((DelRef)t[23])(env, cls);
    if (((ExCheck)t[228])(env) || !m) { ((ExClear)t[17])(env); fail(); return; }
    mid = m;
  }
  /* 锁内只拷贝字符串，锁外做 JNI：页面 JS 在 CallVA 里同步执行时不能冻结泵线程。 */
  char *tmp = 0;
  g_mutex_lock(&lock);
  const char *s = (const char *)(which == 1 ? page_s : which == 2 ? state_s : 0);
  if (s) {
    int n = (int)strlen(s);
    tmp = (char *)g_malloc(n + 1);
    memcpy(tmp, s, n + 1);
    if (which == 1) page_served = 1;
  }
  g_mutex_unlock(&lock);
  void *v = ((NewUTF)t[167])(env, tmp ? tmp : "null");
  if (tmp) g_free(tmp);
  if (!v) { g_mutex_lock(&lock); n_fail++; g_mutex_unlock(&lock); ((ExClear)t[17])(env); return; }
  const void *args[2] = { jc, v };
  ((CallVA)t[63])(env, thiz, mid, args);
  if (((ExCheck)t[228])(env)) { ((ExClear)t[17])(env); fail(); }
  ((DelRef)t[23])(env, v);
}
void query(void *env, void *thiz, void *jt, void *jf, void *jc) {
  if (!is(env, jt, "wzm")) {
    void *o = wait_orig((void * volatile *)&orig_query);
    if (!o) { fail(); return; }
    ((Q)o)(env, thiz, jt, jf, jc);
    return;
  }
  g_mutex_lock(&lock); n_query++; closed = 0; g_mutex_unlock(&lock);
  int which = is(env, jf, "page") ? 1 : is(env, jf, "state") ? 2 : 0;
  answer(env, thiz, jc, which);
}
void post(void *env, void *thiz, void *jm, void *jd) {
  if (is(env, jm, "wzm")) {
    g_mutex_lock(&lock); n_post++; g_mutex_unlock(&lock);
    const char *d = utf(env, jd);
    if (d) { push(d); ((RelUTF)tab(env)[170])(env, jd, d); }
    return;
  }
  if (is(env, jm, "closeWebView")) { g_mutex_lock(&lock); closed = 1; g_mutex_unlock(&lock); }
  void *o = wait_orig((void * volatile *)&orig_post);
  if (!o) { fail(); return; }
  ((P)o)(env, thiz, jm, jd);
}
/* JS side (Frida's own thread): set the page / state answers, take the posted messages */
void wzm_set(int which, const char *s) {
  int n = (int)strlen(s);
  char *c = g_malloc(n + 1);
  memcpy(c, s, n + 1);
  g_mutex_lock(&lock);
  char *old = (char *)(which == 1 ? page_s : state_s);
  if (which == 1) page_s = c; else state_s = c;
  g_mutex_unlock(&lock);
  g_free(old);
}
int wzm_pop(char *out, int cap) {
  g_mutex_lock(&lock);
  if (q_tail == q_head) { g_mutex_unlock(&lock); return -1; }
  int i = q_tail % SLOTS, n = q_len(i);
  if (n >= cap) n = cap - 1;
  memcpy(out, qbuf + i * SLOT, n); out[n] = 0; q_tail++;
  g_mutex_unlock(&lock);
  return n;
}
int wzm_stat(int k) {
  g_mutex_lock(&lock);
  int r = k == 0 ? n_query : k == 1 ? n_post : k == 2 ? q_drop : k == 3 ? closed : k == 4 ? page_served : k == 5 ? n_fail :
          k == 6 ? ((closed || !n_query) && q_tail == q_head) : 0;
  g_mutex_unlock(&lock);
  return r;
}
