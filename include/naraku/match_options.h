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
 * The strategies of the memo table of a matching. A matching uses it only after
 * it has backtracked enough times.
 */
typedef enum {
  /** `KEEP_ALL` when `Regexp.linear_time?` is true for the pattern, and `EVICT` otherwise. */
  NK_MEMO_TABLE_STRATEGY_AUTO = 0,
  /** Exceeding `max_memo_table_size` is an error. */
  NK_MEMO_TABLE_STRATEGY_KEEP_ALL,
  /** Exceeding `max_memo_table_size` drops the records of the oldest positions. */
  NK_MEMO_TABLE_STRATEGY_EVICT,
  NK_MEMO_TABLE_STRATEGY_NONE,
} nk_memo_table_strategy_t;

/** The default strategy of the memo table. */
#define NK_DEFAULT_MEMO_TABLE_STRATEGY NK_MEMO_TABLE_STRATEGY_AUTO

/**
 * The options of the matchings that are not limits, given when the pattern is
 * compiled; a matching may be given options of its own instead.
 */
typedef struct {
  /** Setting: `(**memo_table=...)`. */
  nk_memo_table_strategy_t memo_table;
} nk_match_options_t;

/** Returns the default options of the matchings. */
static inline nk_match_options_t nk_match_options_default(void) {
  return (nk_match_options_t){
    .memo_table = NK_DEFAULT_MEMO_TABLE_STRATEGY,
  };
}

#ifdef __cplusplus
}
#endif

#endif  // NARAKU_MATCH_OPTIONS_H
