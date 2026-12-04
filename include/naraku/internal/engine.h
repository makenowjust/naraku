/**
 * @file naraku/internal/engine.h
 *
 * The matching: a program of the virtual machine, which a compiler makes from
 * a pattern for an encoding, and the search of a string by it.
 *
 * A program is made by `ink_program_new` from the arrays of the caller, which
 * it copies, and checks by its verifier: an instruction refers only to what
 * the program has, and the instructions do not run past the last one. The
 * virtual machine trusts a program that the verifier accepts: whatever
 * program it is, the virtual machine reads and writes only in its own memory
 * and in the string (the result of a program that is not one of a pattern
 * may be wrong, but nothing else).
 *
 * The string is assumed to be valid in the encoding of the program: the
 * result of a matching of an invalid string is undefined, but the virtual
 * machine does not read out of it.
 */

#ifndef NARAKU_INTERNAL_ENGINE_H
#define NARAKU_INTERNAL_ENGINE_H

#include <naraku/common.h>
#include <naraku/encoding.h>
#include <naraku/error.h>
#include <naraku/limits.h>

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/** An instruction: an opcode and its operands (tools/lib/engine_insns.rb). */
typedef struct {
  uint32_t op;
  uint32_t args[3];
} ink_insn_t;

/** The upper bound of a repetition without one. */
#define INK_REPEAT_INFINITE UINT32_MAX

/** A repetition: the bounds of the number of its iterations. */
typedef struct {
  uint32_t min;
  /** `INK_REPEAT_INFINITE` for no upper bound. */
  uint32_t max;
  /**
   * Whether the iterations are checked for emptiness (an iteration may end
   * where it began).
   */
  bool checks_empty;
} ink_repeat_t;

/** A string of the program. */
typedef struct {
  const uint8_t* bytes;
  size_t len;
} ink_bytes_t;

/** A string of codes of the program: those of a string after the case folding. */
typedef struct {
  const uint32_t* codes;
  size_t len;
} ink_codes_t;

/** The value of `ascii` of `ink_fold_t` for a code that folds to more than one code. */
#define INK_FOLD_MULTI UINT32_MAX

/**
 * A case folding of the program: the case folding, in the charset of `mode`,
 * and the folding of each code below 0x80 (made by `ink_program_new`).
 */
typedef struct {
  nk_charset_mode_t mode;
  nk_case_fold_t case_fold;
  /** The code each code below 0x80 folds to, or `INK_FOLD_MULTI`. */
  uint32_t ascii[0x80];
} ink_fold_t;

/** A list of groups of the program: their numbers, at least one. */
typedef struct {
  const uint32_t* nums;
  size_t len;
} ink_groups_t;

/**
 * A set of characters: sorted ranges of codes that neither overlap nor touch,
 * each `[first, last]`, and a bitmap of the codes below 0x80 (made by
 * `ink_program_new`).
 */
typedef struct {
  uint32_t ascii[4];
  size_t num_ranges;
  /** `2 * num_ranges` codes: the first and the last of each range. */
  const uint32_t* ranges;
} ink_code_set_t;

/**
 * The parts of a program, in the arrays of the caller. The sets are given by
 * their ranges, and the case foldings by their modes (their `ascii` is not
 * read).
 */
typedef struct {
  const ink_insn_t* insns;
  size_t num_insns;
  const ink_bytes_t* strs;
  size_t num_strs;
  const ink_codes_t* fold_strs;
  size_t num_fold_strs;
  const ink_fold_t* folds;
  size_t num_folds;
  const ink_code_set_t* sets;
  size_t num_sets;
  const ink_groups_t* group_lists;
  size_t num_group_lists;
  const ink_repeat_t* repeats;
  size_t num_repeats;
  size_t num_atomics;
  size_t num_looks;
  size_t num_absences;
  /** The number of the groups (the group 0, the whole match, not counted). */
  size_t num_captures;
} ink_program_desc_t;

/** A program (the sources of the engine read it; the others take the functions below). */
typedef struct ink_program {
  const nk_encoding_t* enc;
  /**
   * The instructions: those of the program (`num_insns`), then the bottom
   * choices of the tries, SEARCH_NEXT and NO_MATCH.
   */
  ink_insn_t* insns;
  size_t num_insns;
  ink_bytes_t* strs;
  size_t num_strs;
  ink_codes_t* fold_strs;
  size_t num_fold_strs;
  ink_fold_t* folds;
  size_t num_folds;
  ink_code_set_t* sets;
  size_t num_sets;
  ink_groups_t* group_lists;
  size_t num_group_lists;
  ink_repeat_t* repeats;
  size_t num_repeats;
  size_t num_atomics;
  size_t num_looks;
  size_t num_absences;
  size_t num_captures;
  /** Whether an instruction reads the groups set at a depth of the calls. */
  bool has_levels;
  /** The size of the block of the program (with its arrays). */
  size_t size;
} ink_program_t;

/**
 * Makes a program for `enc` from `desc` (copied), and checks it. Returns
 * `NK_ERR_INVALID_PROGRAM` if the verifier rejects it.
 */
nk_error_t ink_program_new(const nk_encoding_t* enc, const ink_program_desc_t* desc, ink_program_t** out);

void ink_program_free(ink_program_t* prog);

/** The number of the groups of the program (the group 0 not counted). */
size_t ink_program_num_captures(const ink_program_t* prog);

/** The number of the opcodes. */
size_t ink_insn_count(void);

/** The name of the opcode `op` (`"match"`, ...), or NULL. */
const char* ink_insn_name(size_t op);

/** The number of the operands of the opcode `op`. */
size_t ink_insn_num_operands(size_t op);

/** The kind of the operand `i` of the opcode `op` (`"label"`, ...), or NULL. */
const char* ink_insn_operand_kind(size_t op, size_t i);

/**
 * The state of the matchings by a program: the stacks and the registers. It
 * may be used for one matching at a time, and again for the next ones (by
 * any program), keeping its memory.
 */
typedef struct ink_matching_state ink_matching_state_t;

nk_error_t ink_matching_state_new(ink_matching_state_t** out);

void ink_matching_state_free(ink_matching_state_t* state);

/**
 * Sets the limits of the matchings by the state: `max_match_steps` and
 * `max_match_stack_size` of `limits` (by default, those of
 * `nk_pattern_limits_default`). A matching that exceeds one returns
 * `NK_ERR_MATCH_STEP_LIMIT_EXCEEDED` or `NK_ERR_MATCH_STACK_LIMIT_EXCEEDED`.
 * Every loop of a program goes through a move to a label or a backtrack,
 * which are steps, and the other instructions take a time bounded by the
 * program and the string (or count the steps they take), so that a search by
 * any program ends under a limit of the steps.
 */
void ink_matching_state_set_limits(ink_matching_state_t* state, const nk_pattern_limits_t* limits);

/** The value of an end of a group that is not set. */
#define INK_UNSET SIZE_MAX

/** A match. */
typedef struct {
  /**
   * The ranges of the groups, `2 * (num_captures + 1)` positions (given by
   * the caller): the beginning and the end of the whole match, then of each
   * group, `INK_UNSET` for a group that is not set.
   */
  size_t* captures;
  /** The position the matching was tried from. */
  size_t tried_at;
} ink_match_t;

/**
 * Searches the string `str` of `len` bytes (in the encoding of the program)
 * from `start`: tries the boundaries of the characters from `start` to the
 * end of the string, and fills `match` with the first match. `\G` matches at
 * `begin_of_matching`. Sets `*matched`.
 */
nk_error_t ink_search(
  const ink_program_t* prog,
  ink_matching_state_t* state,
  const uint8_t* str,
  size_t len,
  size_t start,
  size_t begin_of_matching,
  ink_match_t* match,
  bool* matched
);

/** The same as `ink_search`, but only from `pos` (a boundary of the characters). */
nk_error_t ink_match_at(
  const ink_program_t* prog,
  ink_matching_state_t* state,
  const uint8_t* str,
  size_t len,
  size_t pos,
  size_t begin_of_matching,
  ink_match_t* match,
  bool* matched
);

#endif  // NARAKU_INTERNAL_ENGINE_H
