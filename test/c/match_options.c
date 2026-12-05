/**
 * The options of the matchings (`include/naraku/match_options.h`):
 * `nk_match_options_default` gives the default of each option.
 */

#include "test_support.h"

#include <naraku/match_options.h>

static void test_match_options_default(const void* arg) {
  (void)arg;
  nk_match_options_t options = nk_match_options_default();
  CHECK_EQ(options.memo_table_strategy, NK_MEMO_TABLE_STRATEGY_AUTO, "memo_table_strategy");
  CHECK_EQ(NK_MEMO_TABLE_STRATEGY_AUTO, 0, "NK_MEMO_TABLE_STRATEGY_AUTO");
}

void match_options_register(test_add_fn_t add) {
  add("match_options/match_options_default", test_match_options_default, NULL);
}
