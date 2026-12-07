/**
 * @file naraku/internal/engine.h
 *
 * For any program that the verifier of `ink_program_new` accepts, the virtual
 * machine reads and writes only in its own memory and in the string. A string
 * invalid in the encoding gives an undefined result but is not read out of.
 */

#ifndef NARAKU_INTERNAL_ENGINE_H
#define NARAKU_INTERNAL_ENGINE_H

#include <naraku/common.h>
#include <naraku/encoding.h>
#include <naraku/error.h>
#include <naraku/internal/engine_bytes.h>
#include <naraku/limits.h>
#include <naraku/match_options.h>

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct {
  uint32_t words[2];
} ink_insn_t;

typedef enum {
  INK_SLOT_A,
  INK_SLOT_B,
  INK_SLOT_C,
} ink_insn_slot_t;

#define INK_SLOT_A_MAX ((UINT32_C(1) << 24) - 1)

static inline uint32_t ink_insn_op(const ink_insn_t* insn) {
  return insn->words[0] & 0xFF;
}

static inline uint32_t ink_insn_slot(const ink_insn_t* insn, ink_insn_slot_t slot) {
  switch (slot) {
    case INK_SLOT_A:
      return insn->words[0] >> 8;
    case INK_SLOT_B:
      return insn->words[1];
    case INK_SLOT_C:
      return insn[1].words[0];
  }
  return 0;
}

/** Wider than every bound, at most `UINT32_MAX`, so that a count is compared with it as it is. */
#define INK_REPEAT_INFINITE UINT64_MAX

/** An entry for each byte, and one for the end of the string. */
#define INK_PEEK_SIZE 257

typedef struct {
  uint64_t max;
  uint32_t min;
  uint32_t exit;
  bool checks_empty;
} ink_repeat_t;

typedef struct {
  const uint8_t* bytes;
  size_t len;
} ink_bytes_t;

typedef struct {
  uint32_t offset;
  uint32_t len;
} ink_str_t;

typedef struct {
  const uint32_t* codes;
  size_t len;
} ink_codes_t;

#define INK_FOLD_MULTI UINT32_MAX

typedef struct {
  nk_charset_mode_t mode;
  nk_case_fold_t case_fold;
  const uint32_t* ascii;
} ink_fold_t;

/** At least one group. */
typedef struct {
  const uint32_t* nums;
  size_t len;
} ink_groups_t;

/** Sorted ranges `[first, last]` that neither overlap nor touch. */
typedef struct {
  uint32_t ascii[4];
  size_t num_ranges;
  const uint32_t* ranges;
} ink_code_set_t;

typedef enum {
  /** The iterations of the repetition `index`, a larger number than `radix - 1` taken as `radix - 1`. */
  INK_MEMO_DEP_COUNT,
  /**
   * Whether the current iteration of the repetition `index` began at the
   * position; the key counts these, as the inner ones began there if an outer
   * one did.
   */
  INK_MEMO_DEP_EMPTY,
  /** The same, but the location is not memoized while the iteration began at the position. */
  INK_MEMO_DEP_EMPTY_SKIP,
  /** A dependency of the records only: the atomic group `index` around the location, from the outermost. */
  INK_MEMO_DEP_ATOMIC,
  /** The values of the group `index`, whose keys are in a table apart from the bits of the memo table. */
  INK_MEMO_DEP_GROUP,
  /**
   * The iterations left of the repetition `index`; the numbers from the lower
   * bound are one key recording the most left with which the matching failed,
   * as it fails with fewer too.
   */
  INK_MEMO_DEP_REMAINING,
  /**
   * Whether the group `index` is empty at the position, all that the check of
   * an empty iteration needs of a group set only where the matching moves
   * forward.
   */
  INK_MEMO_DEP_GROUP_EMPTY,
  INK_MEMO_DEP_GROUP_SET,
  /** Where the group `index` was entered at its depth of the calls, as a call in it may set it deeper. */
  INK_MEMO_DEP_GROUP_ENTERED,
  /** The nearest end that the shortest match `index` of an absence operator found in the current frame. */
  INK_MEMO_DEP_NEAREST_END,
} ink_memo_dep_kind_t;

#define INK_MEMO_MAX_GROUPS 16

typedef struct {
  uint32_t kind;
  uint32_t index;
  /** The number of the values, or, for `INK_MEMO_DEP_REMAINING`, of its keys plus 1. */
  uint32_t radix;
} ink_memo_dep_t;

/**
 * The memo table records how the matching from a key went: it failed, failed
 * below the `i`-th atomic group around the location, or went to the end of the
 * innermost lookaround around it. Out of them, the matching that reaches a key
 * again fails, as it would have ended otherwise.
 */
typedef struct {
  uint32_t dep_begin;
  uint32_t num_deps;
  /** `INK_NO_MEMO` out of a lookaround. */
  uint32_t look_end;
  /** Whether the record of a key that went to the end of its positive lookaround has the groups set. */
  uint32_t look_captures;
} ink_memo_location_t;

typedef enum {
  INK_PREFILTER_NONE,
  INK_PREFILTER_BEGIN_STRING,
  INK_PREFILTER_BEGIN_MATCHING,
  INK_PREFILTER_LITERAL,
  /** The bytes in a row are in the sets of `str` in turn, each a bitmap of 32 bytes. */
  INK_PREFILTER_SETS,
  /** One of the literals of `str`, each a byte of its length (at least 1) and its bytes. */
  INK_PREFILTER_LITERALS,
} ink_prefilter_kind_t;

#define INK_PREFILTER_MAX_SETS 255

#define INK_PREFILTER_NO_BOUND UINT32_MAX

typedef enum {
  INK_PREFILTER_HEAD = 1U << 0,
  INK_PREFILTER_LINE_HEAD = 1U << 1,
  /** If the matching fails from a position, it fails from each one after it up to the next newline. */
  INK_PREFILTER_NEXT_LINE = 1U << 2,
  /** If the matching fails from a position, it fails from each one after it. */
  INK_PREFILTER_ONCE = 1U << 3,
  /**
   * The bytes before the needle in a match are let through by `head`, so a
   * search moves on to the beginning of their run before the next needle.
   */
  INK_PREFILTER_LOOP_BEFORE_NEEDLE = 1U << 4,
} ink_prefilter_flag_t;

typedef enum {
  INK_SEARCH_NEXT_TABLE,
  INK_SEARCH_NEXT_NEEDLE,
  INK_SEARCH_NEXT_PREFILTER,
  INK_SEARCH_NEXT_SKIP,
} ink_search_next_t;

/** Conditions at the positions where a match may begin; one that a match does not meet makes a search miss it. */
typedef struct {
  ink_prefilter_kind_t kind;
  uint32_t str;
  /** For `INK_PREFILTER_LITERAL`, the offsets of the two rarest bytes (the same for a literal of one byte). */
  uint32_t offset;
  uint32_t offset2;
  uint32_t min_distance;
  uint32_t max_distance;
  uint32_t flags;
  uint32_t head;
  uint32_t min_len;
  /**
   * If every match ends at the end of the string, or before a newline at it,
   * the most bytes from the position to the end; otherwise
   * `INK_PREFILTER_NO_BOUND`.
   */
  uint32_t max_to_end;
} ink_prefilter_t;

/** SPLIT goes on to `next` and then, at a lower priority, to the state `arg`. */
typedef enum {
  INK_NFA_CODE,
  /** An invalid character is read as the code 0. */
  INK_NFA_SET,
  INK_NFA_SPLIT,
  INK_NFA_BEGIN_LINE,
  INK_NFA_END_LINE,
  INK_NFA_BEGIN_STRING,
  INK_NFA_END_STRING,
  INK_NFA_END_STRING_LOOSE,
  INK_NFA_BEGIN_MATCHING,
  /** `arg` is the set of the word characters. */
  INK_NFA_WORD_BOUNDARY,
  INK_NFA_NOT_WORD_BOUNDARY,
  /** `arg` is the string of the table. */
  INK_NFA_PEEK,
  /** The slot `arg`: the beginning of the group `arg / 2`, or its end if `arg` is odd. */
  INK_NFA_SAVE,
  INK_NFA_MATCH,
  INK_NFA_FAIL,
  INK_NFA_OP_COUNT,
} ink_nfa_op_t;

typedef struct {
  uint32_t op;
  uint32_t arg;
  uint32_t next;
} ink_nfa_state_t;

#define INK_NFA_STATE_SIZE 12
typedef char ink_nfa_state_size_check_t[sizeof(ink_nfa_state_t) == INK_NFA_STATE_SIZE ? 1 : -1];

/**
 * It takes the paths in the order of the priority, as the virtual machine
 * does. The reverse NFA reads the matches backward from their ends, without
 * the groups.
 */
typedef struct {
  const ink_nfa_state_t* states;
  /** 0 for none. */
  size_t num_states;
  uint32_t start;
  uint32_t search_start;
} ink_nfa_t;

typedef enum {
  INK_ABSENCE_BACKWARD = 1U << 0,
  INK_ABSENCE_DFA = 1U << 1,
  /** The nearest end from a position depends on nothing else. */
  INK_ABSENCE_REUSABLE = 1U << 2,
} ink_absence_flag_t;

/**
 * How the nearest end of the shortest match of `(?~X)` from a position is
 * found while the memo table is used. The DFAs give each position from p to
 * the last beginning of a match of X ending at the nearest end from p the same
 * nearest end, so they read each position a number of times bounded by the
 * states of the NFA of X.
 */
typedef struct {
  uint32_t flags;
  /** In the NFA of the direction of X; `start`, from which the search back reads X, is in the other one. */
  uint32_t search;
  uint32_t start;
} ink_absence_t;

#define INK_MAX_CLASSES 1024

typedef struct {
  /** 0 when the program has no DFA. */
  uint32_t num_classes;
  uint32_t invalid;
  uint32_t end;
  uint32_t final_newline;
  /** The first code and the class of each range, from 0 to `UINT32_MAX` in turn. */
  const uint32_t* ranges;
  size_t num_ranges;
} ink_alphabet_t;

/** The parts of a program, in the arrays of the caller; `ascii` of the case foldings is not read. */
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
  size_t num_shortest_matches;
  /** The group 0 not counted. */
  size_t num_captures;
  const ink_memo_location_t* memo_locations;
  size_t num_memo_locations;
  const ink_memo_dep_t* memo_deps;
  size_t num_memo_deps;
  /**
   * Whether the memoization makes `Regexp.linear_time?` true; then
   * `NK_MEMO_TABLE_STRATEGY_AUTO` keeps all the records of the memo table.
   */
  bool memo_linear;
  /** Whether a memo location is in a lookbehind; otherwise the records before a try are not read again. */
  bool memo_backward;
  /** Such a program has an NFA. */
  bool no_backtrack;
  ink_prefilter_t prefilter;
  ink_nfa_t nfa;
  ink_nfa_t reverse_nfa;
  ink_alphabet_t alphabet;
  /** The NFA has the absence operators read forward, and the reverse NFA those read backward. */
  const ink_absence_t* absences;
  ink_nfa_t absences_nfa;
  ink_nfa_t absences_reverse_nfa;
  ink_alphabet_t absences_alphabet;
  /** Copied; NULL for the default. */
  const nk_match_limits_t* match_limits;
  /** Copied; NULL for the default. */
  const nk_match_options_t* match_options;
} ink_program_desc_t;

#define INK_NO_MEMO INK_SLOT_A_MAX

#define INK_MEMO_MAX_KEYS UINT32_MAX

/** The sources of the engine read it; the others take the functions below. */
typedef struct ink_program {
  const nk_encoding_t* enc;
  /** Those of the program, then SEARCH_NEXT and NO_MATCH, the bottom choices of the tries, and RUN_BACK. */
  ink_insn_t* insns;
  size_t num_insns;
  /** At most `UINT32_MAX` bytes in all. */
  ink_str_t* strs;
  size_t num_strs;
  const uint8_t* str_bytes;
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
  size_t num_shortest_matches;
  size_t num_captures;
  ink_memo_location_t* memo_locations;
  size_t num_memo_locations;
  ink_memo_dep_t* memo_deps;
  size_t num_memo_deps;
  bool memo_linear;
  bool no_backtrack;
  size_t* memo_bases;
  uint32_t* memo_value_bits;
  /** The number of the groups whose values each memo location depends on. */
  uint32_t* memo_location_groups;
  /** `SIZE_MAX` for a memo location with dependencies, or in an atomic group or a lookaround. */
  size_t* memo_plain_keys;
  size_t* memo_strides;
  /** The keys in the bits of the memo table for each position; those of the locations with groups are after them. */
  size_t memo_keys;
  size_t memo_all_keys;
  /**
   * `memo_all_keys`, with a dependency on the iterations left counted as one
   * on the number of the iterations, as the matching without the memo table
   * may reach a key with each of them.
   */
  size_t memo_countdown_keys;
  /** Whether an instruction reads the groups set at a depth of the calls. */
  bool has_levels;
  bool reads_begin;
  bool nfa_saves;
  bool auto_dfa_search;
  bool auto_dfa_match;
  bool memo_backward;
  ink_prefilter_t prefilter;
  /**
   * An entry for each byte and for the end of the string: 0 rules the position
   * out, 1 if the byte begins a character wherever it is, 2 if it may be one
   * after the first of a character.
   */
  const uint8_t* prefilter_table;
  /** A search finds the next of at most 3 bytes without the table. */
  uint16_t prefilter_num_bytes;
  uint8_t prefilter_bytes[3];
  /** For `INK_PREFILTER_SETS`, the shift of Sunday's quick search by each byte after the sets. */
  uint16_t* prefilter_shift;
  ink_teddy_t* prefilter_teddy;
  /** Whether each byte begins a character wherever it is. */
  const bool* heads;
  /** Whether the newline is its byte, which is no other byte of a character. */
  bool newline_byte;
  uint8_t search_next;
  ink_nfa_t nfa;
  ink_nfa_t reverse_nfa;
  ink_alphabet_t alphabet;
  uint16_t ascii_classes[0x80];
  uint32_t* class_codes;
  nk_match_limits_t match_limits;
  nk_match_options_t match_options;
  /** `num_shortest_matches` of them. */
  ink_absence_t* absences;
  /** NULL if no absence operator has automata; freed with this one. */
  struct ink_program* absences_program;
  /** Tells the program from another one made at its address after it was freed. */
  uint64_t fingerprint;
  size_t size;
} ink_program_t;

static inline const uint8_t* ink_str_bytes(const ink_program_t* prog, size_t i) {
  return prog->str_bytes + prog->strs[i].offset;
}

/** Copies `desc`, and returns `NK_ERR_INVALID_PROGRAM` if the verifier rejects it. */
nk_error_t ink_program_new(const nk_encoding_t* enc, const ink_program_desc_t* desc, ink_program_t** out);

void ink_program_free(ink_program_t* prog);

size_t ink_program_num_captures(const ink_program_t* prog);

/** Not a time linear in the length of the string: a counted repetition at a position may take time with its bounds. */
bool ink_program_linear_time(const ink_program_t* prog);

const nk_match_limits_t* ink_program_match_limits(const ink_program_t* prog);

const nk_match_options_t* ink_program_match_options(const ink_program_t* prog);

size_t ink_insn_count(void);

const char* ink_insn_name(size_t op);

size_t ink_insn_num_operands(size_t op);

const char* ink_insn_operand_kind(size_t op, size_t i);

size_t ink_insn_units(size_t op);

/** Returns false if `op` is not an opcode of a program or an operand in the slot `a` is above `INK_SLOT_A_MAX`. */
bool ink_insn_encode(size_t op, const uint32_t* operands, ink_insn_t* out);

uint32_t ink_insn_operand(const ink_insn_t* insn, size_t i);

/** For one matching at a time; it keeps its memory for the next ones, by any program. */
typedef struct ink_matching_state ink_matching_state_t;

nk_error_t ink_matching_state_new(ink_matching_state_t** out);

void ink_matching_state_free(ink_matching_state_t* state);

/**
 * Copied; NULL for those of the program. A memo table over its limit drops its
 * records of the first positions, or, if its strategy keeps them, fails with
 * `NK_ERR_MATCH_MEMO_LIMIT_EXCEEDED`.
 */
void ink_matching_state_set_match_limits(ink_matching_state_t* state, const nk_match_limits_t* limits);

/** Copied; NULL for those of the program. A strategy out of the enumeration is taken as the automatic one. */
void ink_matching_state_set_match_options(ink_matching_state_t* state, const nk_match_options_t* options);

/**
 * The first check point of a matching sets the deadline, and one after it
 * stops the matching with `NK_ERR_MATCH_TIMEOUT`.
 */
void ink_matching_state_set_clock(ink_matching_state_t* state, nk_clock_t clock, void* user_data);

/** Called at the check points; true stops the matching with `NK_ERR_MATCH_INTERRUPTED`. */
void ink_matching_state_set_interrupt_check(ink_matching_state_t* state, nk_interrupt_check_t check, void* user_data);

typedef enum {
  /** After the searches reached the memo locations more than `memo_countdown_keys` times for each position. */
  INK_MEMO_AUTO,
  INK_MEMO_ALWAYS,
  INK_MEMO_NEVER,
} ink_memo_mode_t;

/** Never used with `NK_MEMO_TABLE_STRATEGY_NONE`. */
void ink_matching_state_set_memo_mode(ink_matching_state_t* state, ink_memo_mode_t mode);

/** By the last search and the searches again after it, while it used the memo table. */
size_t ink_matching_state_memo_visits(const ink_matching_state_t* state);

/** Since the last search that did not keep the nearest ends. */
size_t ink_matching_state_absence_reads(const ink_matching_state_t* state);

/** The Pike VM runs a `no_backtrack` program where the virtual machine would with `INK_ENGINE_AUTO` or the DFA. */
typedef enum {
  INK_ENGINE_AUTO,
  INK_ENGINE_BACKTRACK,
  /** A program without an NFA is run by the virtual machine. */
  INK_ENGINE_PIKE,
  /** A program without a DFA, or a search that the DFA gives up, is run by the virtual machine. */
  INK_ENGINE_DFA,
} ink_engine_t;

void ink_matching_state_set_engine(ink_matching_state_t* state, ink_engine_t engine);

/** The bit `1 << engine` for each engine that ran a part of the last matching. */
uint32_t ink_matching_state_engines_used(const ink_matching_state_t* state);

bool ink_program_has_nfa(const ink_program_t* prog);

bool ink_program_has_dfa(const ink_program_t* prog);

const char* ink_nfa_op_name(size_t op);

#define INK_UNSET SIZE_MAX

typedef struct {
  /** `2 * (num_captures + 1)` positions, given by the caller. */
  size_t* captures;
  size_t tried_at;
} ink_match_t;

/** On an error, such as a timeout, `*matched` is false even if a match was found before it stopped. */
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

/** `ink_search` on the unchanged string of the last search by `state` with `prog`, which may keep the memo table. */
nk_error_t ink_search_again(
  const ink_program_t* prog,
  ink_matching_state_t* state,
  const uint8_t* str,
  size_t len,
  size_t start,
  size_t begin_of_matching,
  ink_match_t* match,
  bool* matched
);

/** `ink_search` only from `pos`, a boundary of the characters. */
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
