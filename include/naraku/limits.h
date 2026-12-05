/**
 * @file naraku/limits.h
 */

#ifndef NARAKU_LIMITS_H
#define NARAKU_LIMITS_H

#include <naraku/common.h>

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
#define NK_DEFAULT_MAX_MATCH_STEPS SIZE_MAX
#define NK_DEFAULT_MAX_MATCH_STACK_SIZE ((size_t)64 << 20)
#define NK_DEFAULT_MAX_MEMO_TABLE_SIZE ((size_t)64 << 20)
#define NK_DEFAULT_MAX_DFA_CACHE_SIZE ((size_t)2 << 20)
#define NK_DEFAULT_MATCH_TIMEOUT_NS 0u

/**
 * Structure representing the limits of reading a pattern into a program:
 * parsing, and compiling when the compiler is in C. The limits of the
 * matchings are separate from these (`nk_match_limits_t`), but until the
 * engine reads them from there, this structure also holds them.
 *
 * A pattern may lower a limit by its switch, as written below, at the head
 * of the pattern (see `nk_execution_settings_t`).
 *
 * Exceeding a limit is an error of its own kind, apart from the errors of the
 * pattern, because the limits can be changed.
 */
typedef struct {
  // Parsing:
  /**
   * The largest number in an interval (e.g., `a{n,m}`). Switch:
   * `(*max_interval_bound=...)`.
   */
  uint32_t max_interval_bound;
  /**
   * The deepest nesting of groups and character classes (e.g., 3 for
   * `((a))[[b]]` with `[[b]]` as 2, `(a(?i)b)` as 2: an option without a
   * group, `(?i)`, nests the rest of its group). The stack of the parser is
   * at most about 600 bytes per nesting. Switch: `(*max_parse_depth=...)`.
   */
  uint32_t max_parse_depth;
  /**
   * The largest memory for the tree (the arena of the parser), in bytes.
   * Setting of the implementation: `(**max_parse_arena_size=...)`.
   */
  size_t max_parse_arena_size;
  /**
   * The most stack, in bytes, that parsing may use from the stack base of
   * the options (`nk_parser_options_t`), checked at each nesting (see
   * `max_parse_depth`). `SIZE_MAX` (the default) does not check it. Setting
   * of the implementation: `(**max_parse_stack_size=...)`.
   */
  size_t max_parse_stack_size;

  // Compiling:
  /**
   * The most memory of the NFA of the pattern, by which the matchings run
   * without backtracking (by the Pike VM, or by the DFA), in bytes: 16 for
   * each state that the compiler makes for it, with the counted repetitions
   * expanded (e.g., `a{1000}` takes 1000 states at least). The default is
   * 65536 states. A pattern whose NFA would be larger has none, and its
   * matchings backtrack; with `(**no_backtrack)`, compiling it is an error.
   * The NFA read backward, for the DFA that finds where a match begins, has
   * the same limit, without an error. Setting of the implementation:
   * `(**max_nfa_size=...)`.
   */
  size_t max_nfa_size;

  // Matching:
  /**
   * The most steps of a search (or a matching from one position): the
   * choices pushed to come back to (each backtrack comes back to one; the
   * moves of a search to the next position are not counted), and the moves
   * in the program to other places than the next instruction. Each loop of a
   * matching takes a step, so that a matching stops under this limit, also
   * one whose loop does not end. `SIZE_MAX` (the default) does not check
   * it.
   */
  size_t max_match_steps;
  /**
   * The most memory of the stacks of a matching (of the choices to come back
   * to, and of the changes to undo), in bytes. `SIZE_MAX` does not check it.
   */
  size_t max_match_stack_size;
  /**
   * The most memory of the memo table of a matching (the records of the
   * matchings from the points where it backtracks that failed), in bytes.
   * A matching that must keep it to take a linear time returns an error if
   * it would exceed this limit; another drops its oldest records. `SIZE_MAX`
   * does not check it.
   */
  size_t max_memo_table_size;
  /**
   * The most memory of the states of the DFA that a search builds as it
   * reads the string (for each direction), in bytes. A search whose states
   * would exceed it drops them and builds them again; one that drops them
   * too often runs without the DFA.
   */
  size_t max_dfa_cache_size;
} nk_pattern_limits_t;

/**
 * Returns the default limits of reading a pattern.
 */
static inline nk_pattern_limits_t nk_pattern_limits_default(void) {
  return (nk_pattern_limits_t){
    .max_interval_bound = NK_DEFAULT_MAX_INTERVAL_BOUND,
    .max_parse_depth = NK_DEFAULT_MAX_PARSE_DEPTH,
    .max_parse_arena_size = NK_DEFAULT_MAX_PARSE_ARENA_SIZE,
    .max_parse_stack_size = NK_DEFAULT_MAX_PARSE_STACK_SIZE,
    .max_nfa_size = NK_DEFAULT_MAX_NFA_SIZE,
    .max_match_steps = NK_DEFAULT_MAX_MATCH_STEPS,
    .max_match_stack_size = NK_DEFAULT_MAX_MATCH_STACK_SIZE,
    .max_memo_table_size = NK_DEFAULT_MAX_MEMO_TABLE_SIZE,
    .max_dfa_cache_size = NK_DEFAULT_MAX_DFA_CACHE_SIZE,
  };
}

/**
 * Structure representing the limits of a matching (a search, or a matching
 * from one position).
 *
 * Exceeding a limit is an error of its own kind (`NK_ERROR_CATEGORY_LIMIT`),
 * apart from the errors of the pattern and of the input, because the limits
 * can be changed; but a matching that can go on within a limit (see
 * `max_memo_table_size` and `max_dfa_cache_size`) does so instead.
 *
 * A pattern may lower a limit by its switch, as written below, at the head
 * of the pattern (see `nk_execution_settings_t`).
 */
typedef struct {
  /**
   * The most memory of the stacks of a matching (of the choices to come back
   * to, of the changes to undo, and of the registers), in bytes. A matching
   * that would exceed it stops with an error. `SIZE_MAX` does not check it.
   * Setting of the implementation: `(**max_match_stack_size=...)`.
   */
  size_t max_match_stack_size;
  /**
   * The most memory of the memo table of a matching (the records of the
   * matchings from the points where it backtracks that failed), in bytes.
   * A matching whose memo table would exceed it stops with an error or drops
   * its oldest records, by the strategy of its memo table
   * (`nk_memo_table_strategy_t`). `SIZE_MAX` does not check it. Setting of
   * the implementation: `(**max_memo_table_size=...)`.
   */
  size_t max_memo_table_size;
  /**
   * The most memory of the states of each DFA that a matching builds as it
   * reads the string, in bytes. A matching whose states would exceed it
   * drops them and builds them again, which is not an error. Setting of the
   * implementation: `(**max_dfa_cache_size=...)`.
   */
  size_t max_dfa_cache_size;
  /**
   * The longest time of a matching, in nanoseconds of a monotonic clock that
   * the host gives (Naraku reads no clock of its own): a matching that runs
   * longer stops with an error. 0 (the default) for no timeout. Switch:
   * `(*timeout=...)`, in seconds (e.g., `(*timeout=0.5)`).
   */
  uint64_t match_timeout_ns;
} nk_match_limits_t;

/**
 * Returns the default limits of a matching.
 */
static inline nk_match_limits_t nk_match_limits_default(void) {
  return (nk_match_limits_t){
    .max_match_stack_size = NK_DEFAULT_MAX_MATCH_STACK_SIZE,
    .max_memo_table_size = NK_DEFAULT_MAX_MEMO_TABLE_SIZE,
    .max_dfa_cache_size = NK_DEFAULT_MAX_DFA_CACHE_SIZE,
    .match_timeout_ns = NK_DEFAULT_MATCH_TIMEOUT_NS,
  };
}

#ifdef __cplusplus
}
#endif

#endif  // NARAKU_LIMITS_H
