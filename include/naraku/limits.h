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
 * Structure representing the limits of parsing and compiling a pattern.
 *
 * A pattern may lower a limit by its switch, as written below, at the head
 * of the pattern.
 *
 * Exceeding a limit is an error of its own kind, apart from the errors of the
 * pattern, because the limits can be changed.
 */
typedef struct {
  // Parsing:
  /** The largest number in an interval. Switch: `(*max_interval_bound=...)`. */
  uint32_t max_interval_bound;
  /**
   * The deepest nesting of groups and character classes; an option without a
   * group, `(?i)`, nests the rest of its group. The stack of the parser is at
   * most about 600 bytes per nesting. Switch: `(*max_parse_depth=...)`.
   */
  uint32_t max_parse_depth;
  /**
   * The largest memory for the tree, in bytes. Setting of the implementation:
   * `(**max_parse_arena_size=...)`.
   */
  size_t max_parse_arena_size;
  /**
   * The most stack, in bytes, that parsing may use from the stack base of
   * the options, checked at each nesting. `SIZE_MAX` does not check it.
   * Setting of the implementation: `(**max_parse_stack_size=...)`.
   */
  size_t max_parse_stack_size;

  // Compiling:
  /**
   * The most memory of the NFA of the pattern, by which the matchings run
   * without backtracking, in bytes, with the counted repetitions expanded. A
   * pattern whose NFA would be larger has none, and its matchings backtrack;
   * with `(**no_backtrack)`, compiling it is an error. Setting of the
   * implementation: `(**max_nfa_size=...)`.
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
 * Structure representing the limits of a matching.
 *
 * Exceeding a limit is an error of its own kind, apart from the errors of the
 * pattern and of the input, because the limits can be changed; but a matching
 * that can go on within a limit does so instead.
 *
 * A pattern may lower a limit by its switch, as written below, at the head
 * of the pattern.
 */
typedef struct {
  /**
   * The most memory of the stacks of a matching, in bytes. `SIZE_MAX` does
   * not check it. Setting of the implementation:
   * `(**max_match_stack_size=...)`.
   */
  size_t max_match_stack_size;
  /**
   * The most memory of the memo table of a matching, in bytes, with the
   * tables of the absence operators that the matching keeps beside it. A
   * matching whose memo table would exceed it stops with an error or drops
   * its oldest records, by its `nk_memo_table_strategy_t`. `SIZE_MAX` does
   * not check it. Setting of the implementation:
   * `(**max_memo_table_size=...)`.
   */
  size_t max_memo_table_size;
  /**
   * The most memory of the states of each DFA that a matching builds, in
   * bytes. A matching whose states would exceed it drops them and builds them
   * again, which is not an error. Setting of the implementation:
   * `(**max_dfa_cache_size=...)`.
   */
  size_t max_dfa_cache_size;
  /**
   * The longest time of a matching, in nanoseconds of the clock that the host
   * gives. 0 for no timeout. Switch: `(*timeout=...)`, in seconds.
   */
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

/**
 * Type of a clock of the host, for the timeout of the matchings: returns the
 * time of a monotonic clock in nanoseconds. Naraku reads no clock of its own.
 */
typedef uint64_t (*nk_clock_t)(void* user_data);

/**
 * Type of an interrupt check of the host, which a matching calls where it
 * reads the clock: returns true to stop the matching, which then returns
 * `NK_ERR_MATCH_INTERRUPTED`.
 */
typedef bool (*nk_interrupt_check_t)(void* user_data);

#ifdef __cplusplus
}
#endif

#endif  // NARAKU_LIMITS_H
