#include <gum/guminterceptor.h>

/* static: 0x143e7e4..0x143e7f4 passes the integer value in x1 and node in x0.
 * Only the one selected integer dvar may have its value replaced. */
extern void * volatile texture_node[2];
void texture_enter(GumInvocationContext *ic) {
  void *node = texture_node[0];
  if (node && gum_invocation_context_get_nth_argument(ic, 0) == node)
    gum_invocation_context_replace_nth_argument(ic, 1, texture_node[1]);
}
