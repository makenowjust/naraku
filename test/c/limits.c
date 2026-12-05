/**
 * The limits (`include/naraku/limits.h`): `nk_match_limits_default` gives the
 * default of each limit of a matching.
 */

#include "test_support.h"

#include <naraku/limits.h>

static void test_match_limits_default(const void* arg) {
  (void)arg;
  nk_match_limits_t limits = nk_match_limits_default();
  CHECK_EQ(limits.max_match_stack_size, 64u * 1024 * 1024, "max_match_stack_size");
  CHECK_EQ(limits.max_memo_table_size, 64u * 1024 * 1024, "max_memo_table_size");
  CHECK_EQ(limits.max_dfa_cache_size, 2u * 1024 * 1024, "max_dfa_cache_size");
  CHECK_EQ(limits.match_timeout_ns, 0u, "match_timeout_ns");
}

void limits_register(test_add_fn_t add) {
  add("limits/match_limits_default", test_match_limits_default, NULL);
}
