/**
 * @file naraku/match_options.h
 */

#ifndef NARAKU_MATCH_OPTIONS_H
#define NARAKU_MATCH_OPTIONS_H

#include <naraku/common.h>

#ifdef __cplusplus
extern "C" {
#endif

/**
 * Enumeration of the strategies of the memo table of a matching (the records
 * of the matchings from the points where it backtracks that failed, which it
 * reads so as not to try them again).
 *
 * With every strategy that uses the memo table, a matching starts to use it
 * only after it has backtracked enough times, so that a short matching does
 * not pay for it.
 */
typedef enum {
  /**
   * The default: as `NK_MEMO_TABLE_STRATEGY_KEEP_ALL` when the memo table
   * makes the matchings by the pattern take a time linear in the length of
   * the string, and as `NK_MEMO_TABLE_STRATEGY_EVICT` otherwise.
   */
  NK_MEMO_TABLE_STRATEGY_AUTO = 0,
  /**
   * Never drops a record: a matching whose memo table would exceed its limit
   * (`max_memo_table_size` of `nk_match_limits_t`) stops with an error.
   */
  NK_MEMO_TABLE_STRATEGY_KEEP_ALL,
  /**
   * When the memo table would exceed its limit (`max_memo_table_size` of
   * `nk_match_limits_t`), drops the records of the oldest positions, and the
   * matching goes on.
   */
  NK_MEMO_TABLE_STRATEGY_EVICT,
  /** Never uses the memo table. */
  NK_MEMO_TABLE_STRATEGY_NONE,
} nk_memo_table_strategy_t;

/** The default strategy of the memo table. */
#define NK_DEFAULT_MEMO_TABLE_STRATEGY NK_MEMO_TABLE_STRATEGY_AUTO

/**
 * Structure representing the options of the matchings by a compiled pattern
 * that are not limits (the limits are `nk_match_limits_t`). They are given
 * when the pattern is compiled, and kept with it; a matching may be given
 * options of its own, which it then uses instead.
 */
typedef struct {
  /**
   * The strategy of the memo table of a matching. Setting of the
   * implementation: `(**memo_table_strategy=...)`, with `auto`, `keep_all`,
   * `evict` or `none`.
   */
  nk_memo_table_strategy_t memo_table_strategy;
} nk_match_options_t;

/**
 * Returns the default options of the matchings.
 */
static inline nk_match_options_t nk_match_options_default(void) {
  return (nk_match_options_t){
    .memo_table_strategy = NK_DEFAULT_MEMO_TABLE_STRATEGY,
  };
}

#ifdef __cplusplus
}
#endif

#endif  // NARAKU_MATCH_OPTIONS_H
