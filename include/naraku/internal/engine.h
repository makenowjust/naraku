/**
 * @file naraku/internal/engine.h
 *
 * The matching: a program of the virtual machine, which a compiler makes from
 * a pattern for an encoding, and the search of a string by it.
 *
 * `ink_program_new` copies a program and checks it by its verifier: an
 * instruction refers only to what the program has, and the instructions do
 * not run past the last one. For any program that the verifier accepts, the
 * virtual machine reads and writes only in its own memory and in the string;
 * the result of a program that is not one of a pattern may be wrong, but
 * nothing else.
 *
 * The result of a matching of a string invalid in the encoding is undefined,
 * but the virtual machine does not read out of it.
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

/**
 * A unit of the instructions: an instruction is one, or two for one of three
 * operands. The first word has the opcode in its low 8 bits and the slot `a`
 * in its high 24 bits, and the second word is the slot `b`; the second unit
 * has the slot `c` in its first word (its second word is 0).
 */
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

/**
 * Wider than every bound of an interval, which is at most `UINT32_MAX`, so
 * that the number of the iterations is compared with a bound as it is.
 */
#define INK_REPEAT_INFINITE UINT64_MAX

/** The table of SPLIT_PEEK: an entry for each byte, and one for the end of the string. */
#define INK_PEEK_SIZE 257

typedef struct {
  /** At most `UINT32_MAX`, or `INK_REPEAT_INFINITE` for no upper bound. */
  uint64_t max;
  uint32_t min;
  /** Where REPEAT_GREEDY, REPEAT_LAZY and REPEAT_END end the repetition. */
  uint32_t exit;
  bool checks_empty;
} ink_repeat_t;

typedef struct {
  const uint8_t* bytes;
  size_t len;
} ink_bytes_t;

/** The bytes from `offset` in `str_bytes` of the program. */
typedef struct {
  uint32_t offset;
  uint32_t len;
} ink_str_t;

/** The codes of a string after the case folding. */
typedef struct {
  const uint32_t* codes;
  size_t len;
} ink_codes_t;

/** `ascii` of `ink_fold_t` for a code that folds to more than one code. */
#define INK_FOLD_MULTI UINT32_MAX

typedef struct {
  nk_charset_mode_t mode;
  nk_case_fold_t case_fold;
  /**
   * The code each code below 0x80 folds to, or `INK_FOLD_MULTI`, set by
   * `ink_program_new`: a static array shared by the programs if one fits,
   * otherwise in the block of the program.
   */
  const uint32_t* ascii;
} ink_fold_t;

/** At least one group. */
typedef struct {
  const uint32_t* nums;
  size_t len;
} ink_groups_t;

/**
 * Sorted ranges `[first, last]` that neither overlap nor touch, and a bitmap
 * of the codes below 0x80 made by `ink_program_new`.
 */
typedef struct {
  uint32_t ascii[4];
  size_t num_ranges;
  const uint32_t* ranges;
} ink_code_set_t;

/**
 * What the keys of a memo location, or their records, depend on besides the
 * location and the position.
 */
typedef enum {
  /**
   * The number of the iterations of the repetition `index` of the current
   * frame; a larger number than `radix - 1` is taken as `radix - 1`.
   */
  INK_MEMO_DEP_COUNT,
  /**
   * Whether the current iteration of the repetition `index`, which checks
   * its iterations for emptiness, began at the position. These dependencies
   * of a location are one part of the key, the number of those whose
   * iteration began there: the repetitions are nested, so that the inner
   * ones began there if an outer one did.
   */
  INK_MEMO_DEP_EMPTY,
  /**
   * The same, for a repetition whose check of an empty iteration reads the
   * groups: the location is not memoized while the iteration began at the
   * position.
   */
  INK_MEMO_DEP_EMPTY_SKIP,
  /**
   * A dependency of the records, not of the keys: the atomic group `index`
   * is around the location (in its lookaround, if any). From the outermost.
   */
  INK_MEMO_DEP_ATOMIC,
  /**
   * The values of the group `index` (where it was entered, when it is not
   * set). The keys of a location with these are in a table by them, not in
   * the bits of the memo table.
   */
  INK_MEMO_DEP_GROUP,
  /**
   * The iterations left of the repetition `index`, whose upper bound is above
   * its lower bound; at most one per location, whose records are only
   * failures. Each number below `radix - 1` is a key with a bit. The numbers
   * from the lower bound are one key, whose record is the most iterations
   * left with which the matching from the location failed: with fewer left,
   * it fails too, as its ways are among those with more. A number under the
   * lower bound without a key is not memoized.
   */
  INK_MEMO_DEP_REMAINING,
  /**
   * Whether the group `index` is empty at the position: its value is the
   * empty range there, or it is not set and was entered there. The check of
   * an empty iteration compares the groups it set with their values when it
   * began; for a group set only where the matching moves forward, they are
   * the same only if the group is empty at the position.
   */
  INK_MEMO_DEP_GROUP_EMPTY,
  /** Whether the group `index` is set: all that a condition without a level reads of it. */
  INK_MEMO_DEP_GROUP_SET,
  /**
   * Where the group `index`, around the location, was entered at its depth of
   * the calls, with `INK_MEMO_DEP_GROUP` of the group: a call in the group
   * may have set it deeper, and then its value does not tell where it begins.
   */
  INK_MEMO_DEP_GROUP_ENTERED,
  /**
   * The nearest end that the shortest match `index` of an absence operator
   * found in the current frame, which the loop of its ranges reads.
   */
  INK_MEMO_DEP_NEAREST_END,
} ink_memo_dep_kind_t;

/**
 * The most groups that the keys of a memo location depend on by their values,
 * each a pair of values of the key.
 */
#define INK_MEMO_MAX_GROUPS 16

typedef struct {
  /** `ink_memo_dep_kind_t`. */
  uint32_t kind;
  /** The repetition, the atomic group or the group. */
  uint32_t index;
  /**
   * The number of the values (at least 1; 2 for a bit), or, for
   * `INK_MEMO_DEP_REMAINING`, of its keys of a number each plus 1.
   */
  uint32_t radix;
} ink_memo_dep_t;

/**
 * An instruction where the ways of the matching meet (MEMO, or the head of a
 * loop that visits the memo table itself), from which the matching goes as it
 * did the first time from the same key: the location, the position, and the
 * values of its dependencies.
 *
 * The memo table records how the matching from a key went, when it is known:
 * it failed, it failed below the beginning of the `i`-th atomic group around
 * the location, or it went to the end of the innermost lookaround around it.
 * Out of the atomic groups and the lookarounds, the matching from a key is
 * known to fail when it reaches the key again: it would have ended otherwise.
 */
typedef struct {
  uint32_t dep_begin;
  uint32_t num_deps;
  /** The LOOK_END or NEG_LOOK_END of the lookaround around the location, or `INK_NO_MEMO`. */
  uint32_t look_end;
  /**
   * Whether the matching from the location to the end of its positive
   * lookaround may set groups: then the record of a key that went to the end
   * also has the values of the groups that it set.
   */
  uint32_t look_captures;
} ink_memo_location_t;

typedef enum {
  /** A search tries each boundary of the characters. */
  INK_PREFILTER_NONE,
  /** The matching may succeed only from the beginning of the string (`\A`). */
  INK_PREFILTER_BEGIN_STRING,
  /** Only from where the matching began (`\G`). */
  INK_PREFILTER_BEGIN_MATCHING,
  /** Only from a position from which the string `str` begins at a distance. */
  INK_PREFILTER_LITERAL,
  /**
   * Only from a position from which, at a distance, the bytes in a row are in
   * the sets of the string `str` in turn, each set a bitmap of 32 bytes.
   */
  INK_PREFILTER_SETS,
  /**
   * Only from a position from which, at a distance, one of the literals of
   * the string `str` begins, each a byte of its length (at least 1) and its
   * bytes. A search finds them by Teddy.
   */
  INK_PREFILTER_LITERALS,
} ink_prefilter_kind_t;

#define INK_PREFILTER_MAX_SETS 255

/** No bound, for `max_distance` and `max_to_end` of `ink_prefilter_t`. */
#define INK_PREFILTER_NO_BOUND UINT32_MAX

typedef enum {
  /**
   * The matching may succeed only from a position whose byte, or the end of
   * the string, has a nonzero entry in the table `head`.
   */
  INK_PREFILTER_HEAD = 1U << 0,
  /** Only from the beginning of a line. */
  INK_PREFILTER_LINE_HEAD = 1U << 1,
  /**
   * If the matching fails from a position, it fails from each one after it
   * up to the next newline (the pattern begins with `.*`).
   */
  INK_PREFILTER_NEXT_LINE = 1U << 2,
  /**
   * If the matching fails from a position, it fails from each one after it
   * (the pattern begins with `.*` that reads newlines).
   */
  INK_PREFILTER_ONCE = 1U << 3,
  /**
   * If the matching succeeds from a position, the needle is at its least
   * distance from it or more, with each byte between them let through by
   * `head` (the pattern begins with a loop of characters of one byte,
   * followed by the needle). So a search moves on to the beginning of the run
   * of those bytes that ends at the next needle.
   */
  INK_PREFILTER_LOOP_BEFORE_NEEDLE = 1U << 4,
} ink_prefilter_flag_t;

/** How a search goes on after a try that fails. */
typedef enum {
  /** To the next boundary if the table lets it through. */
  INK_SEARCH_NEXT_TABLE,
  /** The same, if the needle (at no bounded distance) is still after it. */
  INK_SEARCH_NEXT_NEEDLE,
  INK_SEARCH_NEXT_PREFILTER,
  /** After the next newline (`INK_PREFILTER_NEXT_LINE`), or nowhere (`INK_PREFILTER_ONCE`). */
  INK_SEARCH_NEXT_SKIP,
} ink_search_next_t;

/**
 * Conditions at the positions from which the matching may succeed, which a
 * search checks to skip the other positions. A prefilter that a match does
 * not meet makes a search miss it, and nothing else.
 */
typedef struct {
  ink_prefilter_kind_t kind;
  /** For `INK_PREFILTER_LITERAL`, `INK_PREFILTER_SETS` and `INK_PREFILTER_LITERALS` (otherwise 0). */
  uint32_t str;
  /**
   * For `INK_PREFILTER_LITERAL`, the offsets of the two bytes that a search
   * looks for first: the rarest, and the next rarest at another offset (the
   * same offset for a literal of one byte).
   */
  uint32_t offset;
  uint32_t offset2;
  /**
   * For `INK_PREFILTER_LITERAL`, `INK_PREFILTER_SETS` and
   * `INK_PREFILTER_LITERALS`, the least and the most bytes from the position
   * to where the string begins.
   */
  uint32_t min_distance;
  uint32_t max_distance;
  /** `ink_prefilter_flag_t`. */
  uint32_t flags;
  /** The string for `INK_PREFILTER_HEAD` (otherwise 0). */
  uint32_t head;
  /** The least bytes that the matching reads from the position to a match. */
  uint32_t min_len;
  /**
   * If every match ends at the end of the string, or before a newline at it,
   * the most bytes from the position to the end of the string; otherwise
   * `INK_PREFILTER_NO_BOUND`.
   */
  uint32_t max_to_end;
} ink_prefilter_t;

/**
 * A state reads a character and goes on to `next`, checks the position and
 * goes on to `next`, or goes on to `next` and then, at a lower priority, to
 * the state `arg`.
 */
typedef enum {
  /** Reads a valid character of the code `arg`. */
  INK_NFA_CODE,
  /** Reads a character of the set `arg` (an invalid one as the code 0). */
  INK_NFA_SET,
  INK_NFA_SPLIT,
  /** The assertions of the instructions of the same names. */
  INK_NFA_BEGIN_LINE,
  INK_NFA_END_LINE,
  INK_NFA_BEGIN_STRING,
  INK_NFA_END_STRING,
  INK_NFA_END_STRING_LOOSE,
  INK_NFA_BEGIN_MATCHING,
  /** With the set `arg` of the word characters. */
  INK_NFA_WORD_BOUNDARY,
  INK_NFA_NOT_WORD_BOUNDARY,
  /** With the table of the string `arg`. */
  INK_NFA_PEEK,
  /**
   * Records the position in the slot `arg`: the beginning of the group
   * `arg / 2`, or its end if `arg` is odd (`\K` records it in the slot 0).
   */
  INK_NFA_SAVE,
  INK_NFA_MATCH,
  INK_NFA_FAIL,
  INK_NFA_OP_COUNT,
} ink_nfa_op_t;

typedef struct {
  /** `ink_nfa_op_t`. */
  uint32_t op;
  /** Of SPLIT, the state after `next`. */
  uint32_t arg;
  uint32_t next;
} ink_nfa_state_t;

#define INK_NFA_STATE_SIZE 12
typedef char ink_nfa_state_size_check_t[sizeof(ink_nfa_state_t) == INK_NFA_STATE_SIZE ? 1 : -1];

/**
 * An NFA for the matchings that do not backtrack. `search_start` is a lazy
 * loop over the characters before `start`. It takes the paths in the order of
 * the priority, as the virtual machine does. It has no state for a
 * construction that needs more than the position and the characters around
 * it, and a repetition that checks for empty iterations is expanded so that
 * an empty iteration ends it: the compiler makes no NFA for a pattern of such
 * a construction.
 *
 * The reverse NFA reads the matches backward from their ends (from `start`),
 * without the records of the groups.
 */
typedef struct {
  const ink_nfa_state_t* states;
  /** 0 for none. */
  size_t num_states;
  uint32_t start;
  uint32_t search_start;
} ink_nfa_t;

typedef enum {
  /** Its contents X are read backward (it is in a lookbehind). */
  INK_ABSENCE_BACKWARD = 1U << 0,
  /** X has automata, by which the DFAs find the nearest ends. */
  INK_ABSENCE_DFA = 1U << 1,
  /**
   * The nearest end from a position depends on nothing else: X reads no
   * groups nor where the matching began, and makes no call.
   */
  INK_ABSENCE_REUSABLE = 1U << 2,
} ink_absence_flag_t;

/**
 * How the matching finds the nearest end of the shortest match of an absence
 * operator `(?~X)` from a position while it uses the memo table: the keys of
 * the loop of its ranges depend on it, and it is kept per position in a table
 * apart from the memo table but within its limit.
 *
 * With the automata of X, the DFAs find the nearest end N from a position p:
 * the search from p stops at the first end of a match of X, and the search
 * back from N stops at the last beginning A of a match of X that ends at N.
 * The positions from p to A have the nearest end N, and the table is filled
 * from p, then from the next position after A, and so on. So the DFAs read
 * each position a number of times bounded by the states of the NFA of X: the
 * matches of X found over it begin at different positions and are in
 * different states there. X in a lookbehind is read by the reverse NFA, and
 * then the table is filled at once from the end of the string.
 *
 * Without them, or where the DFAs give up, the shortest match finds the
 * nearest end, which is kept if `INK_ABSENCE_REUSABLE`.
 */
typedef struct {
  /** `ink_absence_flag_t`. */
  uint32_t flags;
  /**
   * The state of the search for the nearest end (in the NFA if X is read
   * forward, in the reverse NFA if backward), and the state from which the
   * search back reads X from the end (in the other one).
   */
  uint32_t search;
  uint32_t start;
} ink_absence_t;

#define INK_MAX_CLASSES 1024

/**
 * The classes of the characters that the states of the NFA do not tell
 * apart, by which the DFA moves. A class has either codes, or an invalid
 * character, or the end of the string, or the newline that ends the string
 * (for `\Z`; the class of the newline if the NFA does not tell them apart).
 */
typedef struct {
  /** 0 for none: the program has no DFA. */
  uint32_t num_classes;
  uint32_t invalid;
  uint32_t end;
  uint32_t final_newline;
  /** The first code and the class of each range, in a row, from 0 to `UINT32_MAX` in turn. */
  const uint32_t* ranges;
  size_t num_ranges;
} ink_alphabet_t;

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
  size_t num_shortest_matches;
  /** The group 0, the whole match, not counted. */
  size_t num_captures;
  const ink_memo_location_t* memo_locations;
  size_t num_memo_locations;
  const ink_memo_dep_t* memo_deps;
  size_t num_memo_deps;
  /**
   * Whether the compiler has memoized the program so that
   * `Regexp.linear_time?` is true: the memo table is used at every memo
   * location with the keys of all of them within a limit of compiling, no key
   * depends on the value of a group, and the program has no construction that
   * the memoization does not cover. Then `NK_MEMO_TABLE_STRATEGY_AUTO` keeps
   * all the records of the memo table.
   */
  bool memo_linear;
  /**
   * Whether a memo location is in a lookbehind, where the matching may reach
   * it before the position where it began: otherwise, the records before the
   * position of a try are not read again.
   */
  bool memo_backward;
  /** Whether the matchings run only by the DFA and the Pike VM. Such a program has an NFA. */
  bool no_backtrack;
  ink_prefilter_t prefilter;
  /** None with no states. */
  ink_nfa_t nfa;
  ink_nfa_t reverse_nfa;
  ink_alphabet_t alphabet;
  /**
   * The absence operators (NULL for none with flags), and the automata of
   * their contents: the NFA of those read forward, the reverse NFA of those
   * read backward (their `start` and `search_start` are not read).
   */
  const ink_absence_t* absences;
  ink_nfa_t absences_nfa;
  ink_nfa_t absences_reverse_nfa;
  ink_alphabet_t absences_alphabet;
  /** Copied; NULL for `nk_match_limits_default()`. A matching state may replace them. */
  const nk_match_limits_t* match_limits;
  /** Copied; NULL for `nk_match_options_default()`. A matching state may replace them. */
  const nk_match_options_t* match_options;
} ink_program_desc_t;

/**
 * The operand `memo` of an instruction that is not a memo location, so that a
 * program has up to `INK_NO_MEMO` memo locations.
 */
#define INK_NO_MEMO INK_SLOT_A_MAX

/** The most keys of the memo locations of a program, for each position. */
#define INK_MEMO_MAX_KEYS UINT32_MAX

/** The sources of the engine read it; the others take the functions below. */
typedef struct ink_program {
  const nk_encoding_t* enc;
  /**
   * Those of the program, then the bottom choices of the tries, SEARCH_NEXT
   * and NO_MATCH, and the choice of a run of a loop of a character, RUN_BACK.
   */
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
  /** The first key of each memo location. */
  size_t* memo_bases;
  /**
   * The keys of each value of each memo location: the bits of its records.
   * With a dependency on the iterations left, the bits of the record of the
   * numbers from the lower bound, after the keys of the numbers under it.
   */
  uint32_t* memo_value_bits;
  /**
   * The number of the groups that each memo location depends on by their
   * values (`INK_MEMO_DEP_GROUP` and `INK_MEMO_DEP_GROUP_ENTERED`).
   */
  uint32_t* memo_location_groups;
  /**
   * The key of each memo location without dependencies, out of the atomic
   * groups and the lookarounds, or `SIZE_MAX`: the matching looks it up
   * first.
   */
  size_t* memo_plain_keys;
  /** What each dependency adds to the key for a value of 1. */
  size_t* memo_strides;
  /**
   * The number of the keys in the bits of the memo table, for each position
   * (the keys of the locations with groups are after them).
   */
  size_t memo_keys;
  /** For each position and each value of the groups. */
  size_t memo_all_keys;
  /**
   * The keys that the countdown of `INK_MEMO_AUTO` counts for each position
   * (up to `SIZE_MAX`): `memo_all_keys`, with a dependency on the iterations
   * left counted as one on the number of the iterations, as the matching
   * without the memo table may reach a key with each of them.
   */
  size_t memo_countdown_keys;
  /** Whether an instruction reads the groups set at a depth of the calls. */
  bool has_levels;
  /** Whether an instruction reads where the matching began (`\G`). */
  bool reads_begin;
  /** Whether the NFA records positions in the slots of the groups (it has groups, or `\K`). */
  bool nfa_saves;
  /** Whether the searches and the matchings at a position run by the DFA with `INK_ENGINE_AUTO`. */
  bool auto_dfa_search;
  bool auto_dfa_match;
  bool memo_backward;
  ink_prefilter_t prefilter;
  /**
   * The entry of each byte, and of the end of the string last, by the table
   * `head`: 0 if it rules the position out; otherwise 1 if the byte begins a
   * character wherever it is (and for the end), 2 if it may be one after the
   * first of a character. Without `INK_PREFILTER_HEAD`, a static array of the
   * scheme, if it has one.
   */
  const uint8_t* prefilter_table;
  /**
   * The number of the bytes that `prefilter_table` lets through, and the
   * first 3 of them: a search finds the next of at most 3 bytes by `memchr`,
   * `ink_find_byte2` or `ink_find_byte3` instead of the table.
   */
  uint16_t prefilter_num_bytes;
  uint8_t prefilter_bytes[3];
  /**
   * For `INK_PREFILTER_SETS` (otherwise NULL), the shift of Sunday's quick
   * search by each byte after the sets: one more than the number of the sets,
   * or the distance from the last set that has the byte to the end of the
   * sets.
   */
  uint16_t* prefilter_shift;
  /** For `INK_PREFILTER_LITERALS` (otherwise NULL). */
  ink_teddy_t* prefilter_teddy;
  /**
   * Whether each byte begins a character wherever it is: a static array of
   * the scheme, if it has one, otherwise in the block of the program.
   */
  const bool* heads;
  /** Whether the newline is its byte, which is no other byte of a character. */
  bool newline_byte;
  /** `ink_search_next_t`. */
  uint8_t search_next;
  ink_nfa_t nfa;
  ink_nfa_t reverse_nfa;
  ink_alphabet_t alphabet;
  /**
   * The class of each code below 0x80, and a code of each class (that of the
   * newline for the newline that ends the string, and 0 for an invalid
   * character and for the end of the string).
   */
  uint16_t ascii_classes[0x80];
  uint32_t* class_codes;
  nk_match_limits_t match_limits;
  nk_match_options_t match_options;
  /** `num_shortest_matches` of them. */
  ink_absence_t* absences;
  /**
   * The program of the automata of the absence operators, of the sets and the
   * strings of this one, with no instruction but FAIL; or NULL if none has
   * automata. Freed with this one.
   */
  struct ink_program* absences_program;
  /**
   * A hash of the parts of the program that its automata read, which tells
   * it from another program made at its address after it was freed.
   */
  uint64_t fingerprint;
  /** The size of the block of the program (with its arrays). */
  size_t size;
} ink_program_t;

static inline const uint8_t* ink_str_bytes(const ink_program_t* prog, size_t i) {
  return prog->str_bytes + prog->strs[i].offset;
}

/**
 * Copies `desc` and checks it. Returns `NK_ERR_INVALID_PROGRAM` if the
 * verifier rejects it (also a program that does not backtrack without an NFA,
 * and a strategy of the memo table out of `nk_memo_table_strategy_t`).
 */
nk_error_t ink_program_new(const nk_encoding_t* enc, const ink_program_desc_t* desc, ink_program_t** out);

void ink_program_free(ink_program_t* prog);

/** The group 0 not counted. */
size_t ink_program_num_captures(const ink_program_t* prog);

/**
 * `Regexp.linear_time?`: `memo_linear` or `no_backtrack`. It does not promise
 * a time linear in the length of the string: the time of a counted repetition
 * at a position may grow with its bounds.
 */
bool ink_program_linear_time(const ink_program_t* prog);

/** Those the program was made with. */
const nk_match_limits_t* ink_program_match_limits(const ink_program_t* prog);

/** Those the program was made with. */
const nk_match_options_t* ink_program_match_options(const ink_program_t* prog);

size_t ink_insn_count(void);

/** NULL for none. */
const char* ink_insn_name(size_t op);

size_t ink_insn_num_operands(size_t op);

/** `"label"`, ..., or NULL. */
const char* ink_insn_operand_kind(size_t op, size_t i);

/** 1 or 2, or 0 for none. */
size_t ink_insn_units(size_t op);

/**
 * Returns false if `op` is not the opcode of an instruction that a program
 * has, or an operand in the slot `a` is above `INK_SLOT_A_MAX`.
 */
bool ink_insn_encode(size_t op, const uint32_t* operands, ink_insn_t* out);

uint32_t ink_insn_operand(const ink_insn_t* insn, size_t i);

/**
 * The stacks and the registers of the matchings. For one matching at a time;
 * it keeps its memory for the next ones, by any program.
 */
typedef struct ink_matching_state ink_matching_state_t;

nk_error_t ink_matching_state_new(ink_matching_state_t** out);

void ink_matching_state_free(ink_matching_state_t* state);

/**
 * `limits` is copied; NULL (the default) for those of the program of each
 * matching. A memo table that would exceed its limit drops its records of the
 * first positions, or, if its strategy keeps them, makes the matching return
 * `NK_ERR_MATCH_MEMO_LIMIT_EXCEEDED`.
 */
void ink_matching_state_set_match_limits(ink_matching_state_t* state, const nk_match_limits_t* limits);

/**
 * `options` is copied; NULL (the default) for those of the program of each
 * matching. The strategy of the memo table is for the virtual machine;
 * `NK_MEMO_TABLE_STRATEGY_AUTO` keeps the records if `memo_linear`, and
 * drops them otherwise. A strategy out of the enumeration is taken as
 * `NK_MEMO_TABLE_STRATEGY_AUTO`.
 */
void ink_matching_state_set_match_options(ink_matching_state_t* state, const nk_match_options_t* options);

/**
 * NULL (the default): no timeout. A matching reads the clock at its check
 * points, which every loop of a program and every scan of the string reach:
 * the first sets the deadline, and one after the deadline stops the matching
 * with `NK_ERR_MATCH_TIMEOUT`. A matching that ends before its first check
 * point does not read the clock.
 */
void ink_matching_state_set_clock(ink_matching_state_t* state, nk_clock_t clock, void* user_data);

/**
 * NULL by default. A matching calls it at its check points, and stops with
 * `NK_ERR_MATCH_INTERRUPTED` when it returns true. The state can be used
 * again after it.
 */
void ink_matching_state_set_interrupt_check(ink_matching_state_t* state, nk_interrupt_check_t check, void* user_data);

/** When the matchings by a state record and read the memo table. */
typedef enum {
  /**
   * After a search, with the searches again after it, reached the memo
   * locations more times than `memo_countdown_keys` for each position: the
   * memo table is for the matchings that the backtracks make slower than
   * linear, and takes time.
   */
  INK_MEMO_AUTO,
  /** From the beginning of each search (for the tests). */
  INK_MEMO_ALWAYS,
  INK_MEMO_NEVER,
} ink_memo_mode_t;

/** `INK_MEMO_AUTO` by default. Never used with `NK_MEMO_TABLE_STRATEGY_NONE`. */
void ink_matching_state_set_memo_mode(ink_matching_state_t* state, ink_memo_mode_t mode);

/**
 * For the tests: the visits of the memo locations by the last search, with
 * the searches again after it, while it used the memo table.
 */
size_t ink_matching_state_memo_visits(const ink_matching_state_t* state);

/**
 * For the tests: the bytes that the DFAs of the absence operators read to
 * find the nearest ends, since the last search that did not keep them.
 */
size_t ink_matching_state_absence_reads(const ink_matching_state_t* state);

/**
 * How the matchings by a state run. The Pike VM runs a matching of a
 * `no_backtrack` program where the virtual machine would with
 * `INK_ENGINE_AUTO` or `INK_ENGINE_DFA`.
 */
typedef enum {
  /** By the DFA where the program has one, and otherwise by the virtual machine. */
  INK_ENGINE_AUTO,
  /** By the virtual machine (for the tests, even a program that does not backtrack). */
  INK_ENGINE_BACKTRACK,
  /** By the Pike VM (for the tests). A program without an NFA is run by the virtual machine. */
  INK_ENGINE_PIKE,
  /**
   * By the DFA (for the tests): the end of the match by the DFA, its
   * beginning by the reverse DFA, then the groups by the virtual machine. A
   * program without a DFA, or a search that the DFA gives up, is run by the
   * virtual machine.
   */
  INK_ENGINE_DFA,
} ink_engine_t;

/** `INK_ENGINE_AUTO` by default. */
void ink_matching_state_set_engine(ink_matching_state_t* state, ink_engine_t engine);

/** For the tests: the bit `1 << engine` for each engine that ran a part of the last matching. */
uint32_t ink_matching_state_engines_used(const ink_matching_state_t* state);

bool ink_program_has_nfa(const ink_program_t* prog);

bool ink_program_has_dfa(const ink_program_t* prog);

/** NULL for none. */
const char* ink_nfa_op_name(size_t op);

/** The value of an end of a group that is not set. */
#define INK_UNSET SIZE_MAX

typedef struct {
  /**
   * `2 * (num_captures + 1)` positions, given by the caller: the beginning
   * and the end of the whole match, then of each group, `INK_UNSET` for a
   * group that is not set.
   */
  size_t* captures;
  size_t tried_at;
} ink_match_t;

/**
 * Tries the boundaries of the characters from `start` that the prefilter does
 * not rule out, and fills `match` with the first match. `\G` matches at
 * `begin_of_matching`. On an error, such as a timeout, `*matched` is false
 * even if a match was found before it stopped.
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

/**
 * `ink_search` on the same unchanged string as the last search by `state`
 * with `prog`: if it starts at the end of its match or after (anywhere if it
 * did not match), the records of the memo table are kept, as they are of the
 * matchings that failed, unless the program reads where the matching began
 * and it is not the same.
 */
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
