/**
 * @file naraku/limits.h
 */

#ifndef NARAKU_LIMITS_H
#define NARAKU_LIMITS_H

#include <naraku/common.h>

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define NK_DEFAULT_MAX_INTERVAL_BOUND 100000u
#define NK_DEFAULT_MAX_PARSE_DEPTH 1000u
#define NK_DEFAULT_MAX_PARSE_ARENA_SIZE ((size_t)1 << 30)
#define NK_DEFAULT_MAX_PARSE_STACK_SIZE SIZE_MAX
#define NK_DEFAULT_MAX_NFA_SIZE ((size_t)1 << 20)
#define NK_DEFAULT_MAX_MATCH_STACK_SIZE ((size_t)64 << 20)
#define NK_DEFAULT_MAX_MEMO_TABLE_SIZE ((size_t)64 << 20)
#define NK_DEFAULT_MAX_DFA_CACHE_SIZE ((size_t)2 << 20)
#define NK_DEFAULT_MATCH_TIMEOUT_NS 0u

/**
 * The limits of parsing and compiling a pattern. A pattern may lower a limit by
 * its switch at its head.
 */
typedef struct {
  /** Switch: `(*max_interval_bound=...)`. */
  uint32_t max_interval_bound;
  /**
   * The deepest nesting of groups and character classes; `(?i)` nests the rest
   * of its group. Switch: `(*max_parse_depth=...)`.
   */
  uint32_t max_parse_depth;
  /** In bytes. Setting: `(**max_parse_arena_size=...)`. */
  size_t max_parse_arena_size;
  /**
   * The most stack that parsing may use from the stack base of the options, in
   * bytes. `SIZE_MAX` does not check it. Setting: `(**max_parse_stack_size=...)`.
   */
  size_t max_parse_stack_size;
  /**
   * In bytes. A pattern whose NFA would be larger backtracks; with
   * `(**no_backtrack)`, compiling it is an error. Setting: `(**max_nfa_size=...)`.
   */
  size_t max_nfa_size;
} nk_pattern_limits_t;

/** Returns the default limits of reading a pattern. */
static inline nk_pattern_limits_t nk_pattern_limits_default(void) {
  return (nk_pattern_limits_t){
    .max_interval_bound = NK_DEFAULT_MAX_INTERVAL_BOUND,
    .max_parse_depth = NK_DEFAULT_MAX_PARSE_DEPTH,
    .max_parse_arena_size = NK_DEFAULT_MAX_PARSE_ARENA_SIZE,
    .max_parse_stack_size = NK_DEFAULT_MAX_PARSE_STACK_SIZE,
    .max_nfa_size = NK_DEFAULT_MAX_NFA_SIZE,
  };
}

/**
 * The limits of a matching. A matching that can go on within a limit does so
 * instead of an error. A pattern may lower a limit by its switch at its head.
 */
typedef struct {
  /** In bytes. `SIZE_MAX` does not check it. Setting: `(**max_match_stack_size=...)`. */
  size_t max_match_stack_size;
  /**
   * In bytes, with the tables of the absence operators. Exceeding it is an error
   * or drops the oldest records, by `nk_memo_table_strategy_t`. `SIZE_MAX` does
   * not check it. Setting: `(**max_memo_table_size=...)`.
   */
  size_t max_memo_table_size;
  /**
   * In bytes, for each DFA. Exceeding it drops the states, which is not an error.
   * Setting: `(**max_dfa_cache_size=...)`.
   */
  size_t max_dfa_cache_size;
  /** 0 for no timeout. Switch: `(*timeout=...)`, in seconds. */
  uint64_t match_timeout_ns;
} nk_match_limits_t;

/** Returns the default limits of a matching. */
static inline nk_match_limits_t nk_match_limits_default(void) {
  return (nk_match_limits_t){
    .max_match_stack_size = NK_DEFAULT_MAX_MATCH_STACK_SIZE,
    .max_memo_table_size = NK_DEFAULT_MAX_MEMO_TABLE_SIZE,
    .max_dfa_cache_size = NK_DEFAULT_MAX_DFA_CACHE_SIZE,
    .match_timeout_ns = NK_DEFAULT_MATCH_TIMEOUT_NS,
  };
}

/** A monotonic clock of the host in nanoseconds, for the timeout. Naraku reads no clock of its own. */
typedef uint64_t (*nk_clock_t)(void* user_data);

/**
 * An interrupt check of the host, called where the matching reads the clock:
 * true stops it with `NK_ERR_MATCH_INTERRUPTED`.
 */
typedef bool (*nk_interrupt_check_t)(void* user_data);

#ifdef __cplusplus
}
#endif

#endif  // NARAKU_LIMITS_H
