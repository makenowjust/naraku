/**
 * @file naraku_limits.h
 */

#ifndef NARAKU_LIMITS_H
#define NARAKU_LIMITS_H

#include <naraku_common.h>

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define NK_DEFAULT_RANGE_QUANTIFIER_MAX_REPETITION 1000000u
#define NK_DEFAULT_BARE_BACK_REF_MAX_NUM 10000u
#define NK_DEFAULT_MAX_CAPTURE_NUM 10000000u
#define NK_DEFAULT_BACK_REF_MAX_NUM 10000000u
#define NK_DEFAULT_MAX_CAPTURE_DEPTH 1000u
#define NK_DEFAULT_MAX_PARSE_DEPTH 1000u
#define NK_DEFAULT_MAX_PARSE_ARENA_SIZE ((size_t)1 << 30)
#define NK_DEFAULT_MAX_STACK_SIZE SIZE_MAX

/**
 * Structure representing the limits of the resources, shared by parsing,
 * compiling and matching. Each stage looks only at the limits of its own, so
 * that the host decides all the limits in one place.
 *
 * Exceeding a limit is an error of its own kind, apart from the errors of the
 * pattern, because the limits can be changed.
 */
typedef struct {
  // Parsing:
  /** The largest number in a range quantifier (e.g., `a{n,m}`). */
  uint32_t range_quantifier_max_repetition;
  /** The largest number of a bare back reference (e.g., `\1`); a larger one is an octal escape or a literal. */
  uint32_t bare_back_ref_max_num;
  /** The largest number of capture groups. */
  uint32_t max_capture_num;
  /** The largest number in a reference (e.g., `\k<n>`, `\g<n>`). */
  uint32_t back_ref_max_num;
  /** The largest depth (level) of a back reference (e.g., `\k<n+3>`). */
  uint32_t max_capture_depth;
  /**
   * The deepest nesting of groups and character classes (e.g., 3 for
   * `((a))[[b]]` with `[[b]]` as 2, `(a(?i)b)` as 2: an option without a
   * group, `(?i)`, nests the rest of its group). The stack of the parser is
   * at most about 600 bytes per nesting.
   */
  uint32_t max_parse_depth;
  /** The largest memory for the tree (the arena of the parser), in bytes. */
  size_t max_parse_arena_size;
  /**
   * The most stack, in bytes, that parsing may use from the stack base of
   * the options (`nk_parser_options_t`), checked at each nesting (see
   * `max_parse_depth`). `SIZE_MAX` (the default) does not check it.
   */
  size_t max_stack_size;

  // Compiling and matching: to be added with the engine.
} nk_resource_limits_t;

/**
 * Returns the default limits.
 */
static inline nk_resource_limits_t nk_resource_limits_default(void) {
  return (nk_resource_limits_t){
    .range_quantifier_max_repetition = NK_DEFAULT_RANGE_QUANTIFIER_MAX_REPETITION,
    .bare_back_ref_max_num = NK_DEFAULT_BARE_BACK_REF_MAX_NUM,
    .max_capture_num = NK_DEFAULT_MAX_CAPTURE_NUM,
    .back_ref_max_num = NK_DEFAULT_BACK_REF_MAX_NUM,
    .max_capture_depth = NK_DEFAULT_MAX_CAPTURE_DEPTH,
    .max_parse_depth = NK_DEFAULT_MAX_PARSE_DEPTH,
    .max_parse_arena_size = NK_DEFAULT_MAX_PARSE_ARENA_SIZE,
    .max_stack_size = NK_DEFAULT_MAX_STACK_SIZE,
  };
}

#ifdef __cplusplus
}
#endif

#endif  // NARAKU_LIMITS_H
