#ifndef BR_SIM_GUM_INTERCEPTOR_H
#define BR_SIM_GUM_INTERCEPTOR_H
typedef struct { int unused; } GMutex;
typedef struct { void *arg; } GumInvocationContext;
void g_mutex_lock(GMutex *m);
void g_mutex_unlock(GMutex *m);
void *gum_invocation_context_get_nth_argument(GumInvocationContext *ctx, unsigned n);
void gum_invocation_context_replace_nth_argument(GumInvocationContext *ctx, unsigned n, void *value);
void **gum_invocation_context_get_listener_invocation_data(GumInvocationContext *ctx, unsigned size);
#endif
