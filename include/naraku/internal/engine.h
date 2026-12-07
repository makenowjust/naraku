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
#include <naraku/internal/engine_bytes.h>
#include <naraku/limits.h>
#include <naraku/match_options.h>

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/**
 * A unit of the instructions (tools/lib/engine_insns.rb), of 8 bytes: an
 * instruction is one, or two for one of three operands. The first word has
 * the opcode in its low 8 bits and the slot `a` of the operands in its high
 * 24 bits, and the second word is the slot `b`; the second unit of an
 * instruction has the slot `c` in its first word (its second word is 0).
 */
typedef struct {
  uint32_t words[2];
} ink_insn_t;

/** The slots of the operands of an instruction (`ink_insn_t`). */
typedef enum {
  INK_SLOT_A,
  INK_SLOT_B,
  INK_SLOT_C,
} ink_insn_slot_t;

/** The largest value of the slot `a`. */
#define INK_SLOT_A_MAX ((UINT32_C(1) << 24) - 1)

/** The opcode of the instruction at `insn`. */
static inline uint32_t ink_insn_op(const ink_insn_t* insn) {
  return insn->words[0] & 0xFF;
}

/** The value of the slot `slot` of the instruction at `insn`. */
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
 * The upper bound of a repetition without one: above every bound of an
 * interval, which is at most `UINT32_MAX`.
 */
#define INK_REPEAT_INFINITE UINT64_MAX

/**
 * The length of a table of the bytes of SPLIT_PEEK (a string of the program):
 * an entry for each byte, and one for the end of the string.
 */
#define INK_PEEK_SIZE 257

/** A repetition: the bounds of the number of its iterations. */
typedef struct {
  /**
   * At most `UINT32_MAX`, or `INK_REPEAT_INFINITE` for no upper bound. It is
   * wider than the bounds so that every bound of an interval is one (the
   * number of the iterations is compared with it as it is).
   */
  uint64_t max;
  uint32_t min;
  /**
   * The label of the instruction after the repetition, where REPEAT_GREEDY,
   * REPEAT_LAZY and REPEAT_END end it.
   */
  uint32_t exit;
  /**
   * Whether the iterations are checked for emptiness (an iteration may end
   * where it began).
   */
  bool checks_empty;
} ink_repeat_t;

/** A string of the program, in the arrays of the caller (`ink_program_desc_t`). */
typedef struct {
  const uint8_t* bytes;
  size_t len;
} ink_bytes_t;

/**
 * A string of a program: its bytes from `offset` in the bytes of the strings
 * of the program (`str_bytes` of `ink_program_t`, see `ink_str_bytes`).
 */
typedef struct {
  uint32_t offset;
  uint32_t len;
} ink_str_t;

/** A string of codes of the program: those of a string after the case folding. */
typedef struct {
  const uint32_t* codes;
  size_t len;
} ink_codes_t;

/** The value of `ascii` of `ink_fold_t` for a code that folds to more than one code. */
#define INK_FOLD_MULTI UINT32_MAX

/**
 * A case folding of the program: the case folding, in the charset of `mode`,
 * and the folding of each code below 0x80 (set by `ink_program_new`).
 */
typedef struct {
  nk_charset_mode_t mode;
  nk_case_fold_t case_fold;
  /**
   * The code each code below 0x80 folds to, or `INK_FOLD_MULTI`: a static
   * array shared by the programs if one has these codes (`A`-`Z` to `a`-`z`,
   * and the same with `I` to U+0131), otherwise in the block of the
   * program.
   */
  const uint32_t* ascii;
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
 * The kinds of the dependencies of a memo location (`ink_memo_dep_t`): the
 * information that the keys of the location, besides the location and the
 * position, or their records, depend on.
 */
typedef enum {
  /**
   * The number of the iterations of the repetition `index` (of the current
   * frame), up to `radix - 1`: a larger number is taken as `radix - 1`.
   */
  INK_MEMO_DEP_COUNT,
  /**
   * Whether the current iteration of the repetition `index`, which checks
   * its iterations for emptiness, began at the position. The dependencies
   * of this kind of a location are one part of the key, the number of those
   * whose iteration began there: the repetitions are nested, so that the
   * iterations of the inner ones began there if one of an outer one did.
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
   * is around the location (in its lookaround, if any). These of a location
   * are from the outermost.
   */
  INK_MEMO_DEP_ATOMIC,
  /**
   * The values of the group `index` (where it was entered, when it is not
   * set: the value it gets at its end): the keys of a location with these
   * are in a table by them, not in the bits of the memo table.
   */
  INK_MEMO_DEP_GROUP,
  /**
   * The number of the iterations of the repetition `index`, which has an
   * upper bound above its lower bound, as the number of the iterations left
   * (at most one dependency of a location, whose records are only failures:
   * out of the atomic groups and the lookarounds, without groups). Each
   * number below `radix - 1` (the lower bound, or 0) is a key, whose record
   * is a bit. The numbers from the lower bound are one key, after them,
   * whose record is the most iterations left with which the matching from
   * the location failed, in the bits of the upper bound minus the lower
   * bound: with fewer left, the matching fails too, as the ways it may go
   * are among those with more. A number under the lower bound without a key
   * (not in the programs of the compiler, where only the heads of the
   * repetitions have none, and are never reached under it) is not
   * memoized.
   */
  INK_MEMO_DEP_REMAINING,
  /**
   * Whether the group `index` is empty at the position (a bit, `radix` 2):
   * its value is the empty range at the position, or it is not set and was
   * entered at the position. The check of an iteration that ends where it
   * began compares the groups that it set, empty there, with their values
   * when the iterations began: for a group set only where the matching moves
   * forward, a value of the key is the same only if the group is empty at
   * the position, and the iteration is there.
   */
  INK_MEMO_DEP_GROUP_EMPTY,
  /**
   * Whether the group `index` is set (a bit, `radix` 2): all that a
   * condition without a level reads of it.
   */
  INK_MEMO_DEP_GROUP_SET,
  /**
   * Where the group `index` was entered at the depth of the calls of the
   * location, which is in it (a value of the key, as those of a group, with
   * `INK_MEMO_DEP_GROUP` of the group): a call in the group may have set it
   * at a deeper depth, and then its value does not tell where it begins at
   * its end.
   */
  INK_MEMO_DEP_GROUP_ENTERED,
  /**
   * The nearest end that the shortest match `index` of an absence operator
   * found (of the current frame; a value of the key, as those of a group):
   * the loop of the ranges of the absence operator reads it.
   */
  INK_MEMO_DEP_NEAREST_END,
} ink_memo_dep_kind_t;

/**
 * The most groups that the keys of a memo location depend on by their values
 * (`INK_MEMO_DEP_GROUP`, `INK_MEMO_DEP_GROUP_ENTERED` and
 * `INK_MEMO_DEP_NEAREST_END`, each a pair of values of the key).
 */
#define INK_MEMO_MAX_GROUPS 16

/** A dependency of a memo location. */
typedef struct {
  /** `ink_memo_dep_kind_t`. */
  uint32_t kind;
  /** The repetition, the atomic group or the group. */
  uint32_t index;
  /**
   * The number of the values of the dependency (`INK_MEMO_DEP_COUNT`, at
   * least 1; 2 for a bit), or of its keys of a number each
   * (`INK_MEMO_DEP_REMAINING`, plus 1).
   */
  uint32_t radix;
} ink_memo_dep_t;

/**
 * A memo location: an instruction where the ways of the matching meet (MEMO,
 * or the head of a loop that visits the memo table itself: LOOP_SET,
 * LOOP_BEFORE_SHORTEST_MATCH, LOOP_PEEK, REPEAT_GREEDY or REPEAT_LAZY), which
 * has the location as its operand `memo`, from which the matching goes as it
 * did the first time from the same key (the location, the position, and the
 * values of the dependencies `num_deps` from `dep_begin` in the dependencies
 * of the program): the matching from the location depends on nothing else.
 *
 * The memo table records how the matching from a key went, when it is
 * known: it failed there, it failed below the beginning of the `i`-th
 * atomic group around the location (one that it went to the end of), or it
 * went to the end of the lookaround around the location (the innermost).
 * The matching that reaches the key again does the same. Out of the atomic
 * groups and the lookarounds, the matching from a key is known to fail when
 * it reaches the key: it would have ended otherwise.
 */
typedef struct {
  uint32_t dep_begin;
  uint32_t num_deps;
  /**
   * The end of the lookaround around the location (its LOOK_END or
   * NEG_LOOK_END), or `INK_NO_MEMO`.
   */
  uint32_t look_end;
  /**
   * Whether the matching from the location to the end of its lookaround (a
   * positive one) may set groups, by its captures or by its calls: the
   * record of a key that went to the end also has the values of the groups
   * that the matching from it set, which a matching that reaches it again
   * sets.
   */
  uint32_t look_captures;
} ink_memo_location_t;

/** The kinds of the prefilters (`ink_prefilter_t`). */
typedef enum {
  /** Nothing at a distance: a search tries each boundary of the characters. */
  INK_PREFILTER_NONE,
  /** The matching may succeed only from the beginning of the string (`\A`). */
  INK_PREFILTER_BEGIN_STRING,
  /** Only from where the matching began (`\G`). */
  INK_PREFILTER_BEGIN_MATCHING,
  /**
   * Only from a position from which the string `str` of the program begins
   * at a distance (of `min_distance` to `max_distance` bytes).
   */
  INK_PREFILTER_LITERAL,
  /**
   * Only from a position from which, at a distance, the bytes in a row are
   * in the sets of the string `str` of the program, in turn: each set is 32
   * bytes, the bit `b % 8` of its byte `b / 8` for the byte `b` (at most
   * `INK_PREFILTER_MAX_SETS` sets).
   */
  INK_PREFILTER_SETS,
  /**
   * Only from a position from which, at a distance, one of the literals of
   * the string `str` of the program begins: each a byte of its length (at
   * least 1) and its bytes, from `INK_TEDDY_MIN_LITERALS` to
   * `INK_TEDDY_MAX_LITERALS` of them (a search finds them by Teddy,
   * `ink_teddy_t`).
   */
  INK_PREFILTER_LITERALS,
} ink_prefilter_kind_t;

/** The most sets of a prefilter of `INK_PREFILTER_SETS`. */
#define INK_PREFILTER_MAX_SETS 255

/** No bound, for `max_distance` and `max_to_end` of `ink_prefilter_t`. */
#define INK_PREFILTER_NO_BOUND UINT32_MAX

/** The flags of a prefilter (`ink_prefilter_t`). */
typedef enum {
  /**
   * The matching may succeed only from a position whose byte (or the end of
   * the string) has a nonzero entry in the table `head` of the program (the
   * string of `INK_PEEK_SIZE` bytes, the last one for the end).
   */
  INK_PREFILTER_HEAD = 1U << 0,
  /** Only from the beginning of a line (as `^`). */
  INK_PREFILTER_LINE_HEAD = 1U << 1,
  /**
   * If the matching fails from a position, it fails from each one after it
   * up to the next newline: a search tries next after it (the pattern
   * begins with `.*`).
   */
  INK_PREFILTER_NEXT_LINE = 1U << 2,
  /**
   * If the matching fails from a position, it fails from each one after it:
   * a search tries once (the pattern begins with `.*` that reads newlines).
   */
  INK_PREFILTER_ONCE = 1U << 3,
  /**
   * If the matching succeeds from a position, the needle is at a position at
   * its least distance from it or more such that the table `head` lets
   * through each byte between them (the pattern begins with a loop of
   * characters of one byte, followed by the needle). So the matching fails
   * from each position before the run of those bytes that ends at the first
   * needle after it: a search moves on to the beginning of the run (with
   * `INK_PREFILTER_HEAD` and a needle).
   */
  INK_PREFILTER_LOOP_BEFORE_NEEDLE = 1U << 4,
} ink_prefilter_flag_t;

/** How a search goes on after a try that fails (`search_next` of `ink_program_t`). */
typedef enum {
  /** To the next boundary if the table lets it through. */
  INK_SEARCH_NEXT_TABLE,
  /** The same, if the needle (at no bounded distance) is still after it. */
  INK_SEARCH_NEXT_NEEDLE,
  /** By the prefilter. */
  INK_SEARCH_NEXT_PREFILTER,
  /** After the next newline (`INK_PREFILTER_NEXT_LINE`), or nowhere (`INK_PREFILTER_ONCE`). */
  INK_SEARCH_NEXT_SKIP,
} ink_search_next_t;

/**
 * The prefilter of a program: conditions at the positions from which the
 * matching by the program may succeed, which a search checks before it tries
 * a position, to skip those that do not meet them. The compiler makes them
 * from the pattern; a prefilter that the matchings do not meet makes a search
 * miss their matches, and nothing else.
 */
typedef struct {
  ink_prefilter_kind_t kind;
  /**
   * The string of the program, for `INK_PREFILTER_LITERAL`,
   * `INK_PREFILTER_SETS` and `INK_PREFILTER_LITERALS` (otherwise 0).
   */
  uint32_t str;
  /**
   * For `INK_PREFILTER_LITERAL`, the offsets in the string of the two bytes
   * that a search looks for first, together: the rarest in the strings, and
   * the next rarest at another offset (the same offset for a literal of one
   * byte); otherwise 0.
   */
  uint32_t offset;
  uint32_t offset2;
  /**
   * For `INK_PREFILTER_LITERAL`, `INK_PREFILTER_SETS` and
   * `INK_PREFILTER_LITERALS`, the least and the most bytes from the position
   * to where the string (or the bytes of the sets, or a literal) begins,
   * `INK_PREFILTER_NO_BOUND` for no most (otherwise 0).
   */
  uint32_t min_distance;
  uint32_t max_distance;
  /** `ink_prefilter_flag_t`. */
  uint32_t flags;
  /** The string of the program, for `INK_PREFILTER_HEAD` (otherwise 0). */
  uint32_t head;
  /** The least bytes that the matching reads from the position to a match. */
  uint32_t min_len;
  /**
   * If every match ends at the end of the string, or before a newline at it,
   * the most bytes from the position to the end of the string (with those of
   * the newline); otherwise `INK_PREFILTER_NO_BOUND`.
   */
  uint32_t max_to_end;
} ink_prefilter_t;

/**
 * The kinds of the states of an NFA (`ink_nfa_state_t`). A state reads a
 * character and goes on to `next` after it, checks the position and goes on
 * to `next`, or goes on to `next` and then (at a lower priority) to the state
 * `arg`.
 */
typedef enum {
  /** Reads a valid character of the code `arg`. */
  INK_NFA_CODE,
  /** Reads a character of the set `arg` (an invalid one as the code 0). */
  INK_NFA_SET,
  /** Goes on to `next`, then to the state `arg`. */
  INK_NFA_SPLIT,
  /** The assertions of the instructions of the same names. */
  INK_NFA_BEGIN_LINE,
  INK_NFA_END_LINE,
  INK_NFA_BEGIN_STRING,
  INK_NFA_END_STRING,
  INK_NFA_END_STRING_LOOSE,
  INK_NFA_BEGIN_MATCHING,
  /** The same, with the set `arg` of the word characters. */
  INK_NFA_WORD_BOUNDARY,
  INK_NFA_NOT_WORD_BOUNDARY,
  /** The same, with the table of the string `arg` (`INK_PEEK_SIZE` bytes). */
  INK_NFA_PEEK,
  /**
   * Records the position in the slot `arg` of the groups: the beginning of
   * the group `arg / 2`, or its end if `arg` is odd (`\K` records it in the
   * slot 0).
   */
  INK_NFA_SAVE,
  /** A match. */
  INK_NFA_MATCH,
  /** Goes nowhere. */
  INK_NFA_FAIL,
  INK_NFA_OP_COUNT,
} ink_nfa_op_t;

/** A state of an NFA. */
typedef struct {
  /** `ink_nfa_op_t`. */
  uint32_t op;
  /** The argument of the kind: of SPLIT, the state after `next`. */
  uint32_t arg;
  uint32_t next;
} ink_nfa_state_t;

/** The bytes of a state of an NFA: `sizeof(ink_nfa_state_t)`, as a constant. */
#define INK_NFA_STATE_SIZE 12
typedef char ink_nfa_state_size_check_t[sizeof(ink_nfa_state_t) == INK_NFA_STATE_SIZE ? 1 : -1];

/**
 * An NFA of a pattern, for the matchings that do not backtrack: the states,
 * where a matching begins (`start`), and where a search begins
 * (`search_start`, a lazy loop over the characters before `start`). The
 * matching by the NFA is that of the program: it takes the paths in the order
 * of the priority, the same as the virtual machine takes them. It has no state
 * for a construction that would need more than the position and the
 * characters around it (a lookaround, an atomic group, a back reference, ...),
 * and a repetition that checks whether its iterations are empty is expanded,
 * so that an empty iteration ends it: the compiler makes no NFA for a pattern
 * of such a construction.
 *
 * The reverse NFA of a program reads its matches backward, from their ends
 * to their beginnings (`start`; `search_start` is not used): the paths of
 * the NFA reversed, without their records of the groups.
 */
typedef struct {
  const ink_nfa_state_t* states;
  /** The number of the states (0 for none). */
  size_t num_states;
  uint32_t start;
  uint32_t search_start;
} ink_nfa_t;

/** The flags of an absence operator (`ink_absence_t`). */
typedef enum {
  /** Its contents X are read backward (it is in a lookbehind). */
  INK_ABSENCE_BACKWARD = 1U << 0,
  /** X has automata, by which the DFAs find the nearest ends. */
  INK_ABSENCE_DFA = 1U << 1,
  /**
   * The nearest end from a position depends on nothing else: X reads no
   * groups (by a back reference or a condition), nor where the matching
   * began (`\G`), and makes no call.
   */
  INK_ABSENCE_REUSABLE = 1U << 2,
} ink_absence_flag_t;

/**
 * How the matching finds the nearest end of the shortest match of an absence
 * operator `(?~X)` from a position (`.*?X`, see SHORTEST_MATCH_BEGIN) while it
 * uses the memo table: the keys of the loop of its ranges depend on it
 * (`INK_MEMO_DEP_NEAREST_END`), and it is kept for the positions in a table of
 * the matching state, separate from the memo table but within its limit.
 *
 * With the automata of X (`INK_ABSENCE_DFA`), in those of the program of the
 * absence operators (`absences_program` of `ink_program_t`), the DFAs find the
 * nearest end N from a position p: the search from p (the lazy loop over the
 * characters before X, from `search`) stops at the first end of a match of X,
 * and the search back from N (from `start`, in the other direction) stops at
 * the first beginning A of a match of X that ends at N, the last one. The
 * positions from p to A have the nearest end N, and those after A a farther
 * one: the table is filled from where the search began in turn, the next
 * position after A each time (one with no match of X after it has none). So
 * the DFAs read each position a number of times bounded by the states of the
 * NFA of X: once from p to A over it, and the matches of X that they found
 * over it begin at different positions, and are in different states there
 * (or one would end where another does, and begin after it). X read backward
 * (in a lookbehind) is read by the reverse NFA from `search`, and A by the
 * NFA from `start`; and as the matching tries the positions forward while it
 * reads backward, the table is filled at once, from the end of the string,
 * the first time a nearest end is needed.
 *
 * Without them, or where the DFAs give up, the shortest match finds the
 * nearest end, which is kept for the position if it depends on nothing else
 * (`INK_ABSENCE_REUSABLE`).
 */
typedef struct {
  /** `ink_absence_flag_t`. */
  uint32_t flags;
  /**
   * The state of the search for the nearest end (in the NFA if X is read
   * forward, in the reverse NFA if it is read backward), and the state from
   * which the search back reads X from the end (in the other one).
   */
  uint32_t search;
  uint32_t start;
} ink_absence_t;

/** The most classes of an alphabet (`ink_alphabet_t`). */
#define INK_MAX_CLASSES 1024

/**
 * The alphabet of the DFA of a program: the classes of the characters that
 * the states of its NFA do not tell apart, by which the DFA moves. A class
 * has either codes (those of its ranges), or an invalid character, or the
 * end of the string (each a class of its own), or the newline that ends the
 * string (for `\Z`; the class of the newline if the NFA does not tell them
 * apart).
 */
typedef struct {
  /** The number of the classes (0 for none: the program has no DFA). */
  uint32_t num_classes;
  uint32_t invalid;
  uint32_t end;
  uint32_t final_newline;
  /**
   * The ranges of the codes of the classes, from 0 to `UINT32_MAX` in turn:
   * the first code and the class of each, in a row (a range ends before the
   * first code of the next one, and the last one at `UINT32_MAX`).
   */
  const uint32_t* ranges;
  size_t num_ranges;
} ink_alphabet_t;

/**
 * The parts of a program, in the arrays of the caller. The sets are given by
 * their ranges, and the case foldings by their modes (their `ascii` is not
 * read).
 */
typedef struct {
  /** The units of the instructions (`num_insns` of them). */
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
  /** The number of the groups (the group 0, the whole match, not counted). */
  size_t num_captures;
  const ink_memo_location_t* memo_locations;
  size_t num_memo_locations;
  const ink_memo_dep_t* memo_deps;
  size_t num_memo_deps;
  /**
   * Whether the compiler has memoized the program so that
   * `Regexp.linear_time?` is true: the memo table is used at every memo
   * location of the program, with the keys of all the locations for each
   * position within a limit of compiling, no key depends on the value of a
   * group (as on that of a group set in a lookaround, which the check of an
   * empty iteration compares, e.g., `(?=(a))*`), and the program has no
   * construction that the memoization does not cover (a back reference, a
   * call, an absence operator, a condition with a level). Then
   * `NK_MEMO_TABLE_STRATEGY_AUTO` keeps all the records of the memo table
   * (see `nk_memo_table_strategy_t`).
   */
  bool memo_linear;
  /**
   * Whether a memo location is in a lookbehind, where the matching may reach
   * it before the position where it began: otherwise, the records before the
   * position of a try are not read again.
   */
  bool memo_backward;
  /**
   * Whether the matchings never backtrack: they run by the DFA and the NFA
   * (the Pike VM), not by the virtual machine (see `ink_engine_t`). A
   * program that does not backtrack has an NFA.
   */
  bool no_backtrack;
  ink_prefilter_t prefilter;
  /** The NFA and the reverse NFA (none with no states), and the alphabet of their DFAs. */
  ink_nfa_t nfa;
  ink_nfa_t reverse_nfa;
  ink_alphabet_t alphabet;
  /**
   * The absence operators (`num_shortest_matches` of them, or NULL for none
   * with flags), and the automata of their contents: the NFA of those read
   * forward, the reverse NFA of those read backward (their `start` and
   * `search_start` are not read), and their alphabet (none with no classes).
   */
  const ink_absence_t* absences;
  ink_nfa_t absences_nfa;
  ink_nfa_t absences_reverse_nfa;
  ink_alphabet_t absences_alphabet;
  /**
   * The limits of the matchings by the program (copied), which a matching
   * state may replace with its own: NULL for `nk_match_limits_default()`.
   */
  const nk_match_limits_t* match_limits;
  /**
   * The options of the matchings by the program (copied), which a matching
   * state may replace with its own: NULL for `nk_match_options_default()`.
   */
  const nk_match_options_t* match_options;
} ink_program_desc_t;

/**
 * The operand `memo` of an instruction that is not a memo location: the
 * largest value of the slot `a`, so that a program has up to
 * `INK_NO_MEMO` memo locations.
 */
#define INK_NO_MEMO INK_SLOT_A_MAX

/** The most keys of the memo locations of a program, for each position. */
#define INK_MEMO_MAX_KEYS UINT32_MAX

/** A program (the sources of the engine read it; the others take the functions below). */
typedef struct ink_program {
  const nk_encoding_t* enc;
  /**
   * The units of the instructions: those of the program (`num_insns`), then
   * the bottom choices of the tries, SEARCH_NEXT and NO_MATCH, and the choice
   * of a run of a loop of a character, RUN_BACK.
   */
  ink_insn_t* insns;
  size_t num_insns;
  /** The strings, whose bytes are in `str_bytes` (at most `UINT32_MAX` in all). */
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
  /** See `ink_program_desc_t`. */
  bool memo_linear;
  bool no_backtrack;
  /** The first key of each memo location. */
  size_t* memo_bases;
  /**
   * The keys of each value of each memo location: the bits of its records
   * (the keys of the location are those of its dependencies times these).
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
   * groups and the lookarounds (its value is a bit), or `SIZE_MAX`: the
   * matching looks it up first.
   */
  size_t* memo_plain_keys;
  /** What each dependency adds to the key for a value of 1. */
  size_t* memo_strides;
  /**
   * The number of the keys of the memo locations in the bits of the memo
   * table, for each position (the keys of the locations with groups are
   * after them).
   */
  size_t memo_keys;
  /**
   * The number of the keys of all the memo locations, for each position and
   * each value of their groups.
   */
  size_t memo_all_keys;
  /**
   * The number of the keys that the countdown of `INK_MEMO_AUTO` counts for
   * each position (up to `SIZE_MAX`): those of `memo_all_keys`, with a
   * dependency on the iterations left as a key for each number of the
   * iterations below the upper bound, as a dependency on the number of the
   * iterations (`INK_MEMO_DEP_COUNT`) is. The matching without the memo
   * table may reach a key with each of them, and the table takes fewer bits
   * for them.
   */
  size_t memo_countdown_keys;
  /** Whether an instruction reads the groups set at a depth of the calls. */
  bool has_levels;
  /** Whether an instruction reads where the matching began (`\G`). */
  bool reads_begin;
  /** Whether the NFA records positions in the slots of the groups (it has groups, or `\K`). */
  bool nfa_saves;
  /**
   * Whether the searches from a position on (`auto_dfa_search`) and the
   * matchings at a position (`auto_dfa_match`) run by the DFA with
   * `INK_ENGINE_AUTO`.
   */
  bool auto_dfa_search;
  bool auto_dfa_match;
  /** See `ink_program_desc_t`. */
  bool memo_backward;
  ink_prefilter_t prefilter;
  /**
   * The entry of each byte (and of the end of the string, the last one) by
   * the table `head` (none 0 without `INK_PREFILTER_HEAD`): 0 if it rules the
   * position out; otherwise 1 if the byte begins a character wherever it is
   * (and for the end), 2 if it may be one after the first of a character.
   * Without `INK_PREFILTER_HEAD`, a static array of the scheme, if it has
   * one (see `heads`).
   */
  const uint8_t* prefilter_table;
  /**
   * The number of the bytes that `prefilter_table` lets through (the end of
   * the string not counted), and the first 3 of them: a search finds the
   * next of at most 3 bytes by `memchr`, `ink_find_byte2` or `ink_find_byte3`
   * instead of the table.
   */
  uint16_t prefilter_num_bytes;
  uint8_t prefilter_bytes[3];
  /**
   * For `INK_PREFILTER_SETS` (otherwise NULL), how far the search moves on
   * from a position that it ruled out, by each byte after its sets (the
   * quick search of Sunday): one more than the number of the sets, or the
   * distance from the last set that has the byte to the end of the sets.
   */
  uint16_t* prefilter_shift;
  /**
   * For `INK_PREFILTER_LITERALS` (otherwise NULL), the masks of the nibbles
   * and the literals by their buckets, by which Teddy searches for them.
   */
  ink_teddy_t* prefilter_teddy;
  /**
   * Whether each byte begins a character wherever it is: a static array of
   * the scheme, if it has one, otherwise in the block of the program.
   */
  const bool* heads;
  /** Whether the newline is its byte, which is no other byte of a character. */
  bool newline_byte;
  /**
   * How a search goes on after a try that fails (`ink_search_next_t`): to the
   * next boundary if `prefilter_table` lets it through, and the needle that
   * it found last is still after it with `INK_SEARCH_NEXT_NEEDLE`; otherwise
   * by the prefilter.
   */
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
  /** The limits and the options of the matchings by the program (see `ink_program_desc_t`). */
  nk_match_limits_t match_limits;
  nk_match_options_t match_options;
  /** The absence operators (`num_shortest_matches` of them). */
  ink_absence_t* absences;
  /**
   * The program of the automata of the absence operators (see
   * `ink_absence_t`), of the sets and the strings of this one, with no
   * instruction but FAIL; or NULL if none has automata. It is freed with this
   * one.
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
 * Makes a program for `enc` from `desc` (copied), and checks it. Returns
 * `NK_ERR_INVALID_PROGRAM` if the verifier rejects it (also a program that
 * does not backtrack without an NFA, and a strategy of the memo table that
 * is not one of `nk_memo_table_strategy_t`).
 */
nk_error_t ink_program_new(const nk_encoding_t* enc, const ink_program_desc_t* desc, ink_program_t** out);

void ink_program_free(ink_program_t* prog);

/** The number of the groups of the program (the group 0 not counted). */
size_t ink_program_num_captures(const ink_program_t* prog);

/**
 * `Regexp.linear_time?` of the program: whether the compiler has memoized
 * the whole program (`memo_linear`, see `ink_program_desc_t`), or it does
 * not backtrack (`no_backtrack`). It does not promise a time linear in the
 * length of the string: the time of a counted repetition at a position may
 * grow with its bounds (e.g., `\A(?:a|aa){2,10000}c` on a string near the
 * upper bound).
 */
bool ink_program_linear_time(const ink_program_t* prog);

/** The limits of the matchings by the program, those it was made with. */
const nk_match_limits_t* ink_program_match_limits(const ink_program_t* prog);

/** The options of the matchings by the program, those it was made with. */
const nk_match_options_t* ink_program_match_options(const ink_program_t* prog);

/** The number of the opcodes. */
size_t ink_insn_count(void);

/** The name of the opcode `op` (`"match"`, ...), or NULL. */
const char* ink_insn_name(size_t op);

/** The number of the operands of the opcode `op`. */
size_t ink_insn_num_operands(size_t op);

/** The kind of the operand `i` of the opcode `op` (`"label"`, ...), or NULL. */
const char* ink_insn_operand_kind(size_t op, size_t i);

/** The number of the units of the instructions of the opcode `op` (1 or 2), or 0 for none. */
size_t ink_insn_units(size_t op);

/**
 * Writes the instruction of the opcode `op` with the operands `operands` (as
 * many as it has, in their order) to its units at `out`. Returns false if
 * `op` is not the opcode of an instruction that a program has, or an operand
 * in the slot `a` is above `INK_SLOT_A_MAX`.
 */
bool ink_insn_encode(size_t op, const uint32_t* operands, ink_insn_t* out);

/** The operand `i` of the instruction whose units are at `insn`. */
uint32_t ink_insn_operand(const ink_insn_t* insn, size_t i);

/**
 * The state of the matchings by a program: the stacks and the registers. It
 * may be used for one matching at a time, and again for the next ones (by
 * any program), keeping its memory.
 */
typedef struct ink_matching_state ink_matching_state_t;

nk_error_t ink_matching_state_new(ink_matching_state_t** out);

void ink_matching_state_free(ink_matching_state_t* state);

/**
 * Sets the limits of the matchings by the state: `limits` (copied), or, if
 * NULL (by default), those of the program of each matching. A matching that
 * exceeds `max_match_stack_size` returns `NK_ERR_MATCH_STACK_LIMIT_EXCEEDED`.
 * A memo table that would exceed its limit drops its records of the first
 * positions, or, if the strategy of the memo table of the matching keeps
 * them (see `ink_matching_state_set_match_options`), makes the matching
 * return `NK_ERR_MATCH_MEMO_LIMIT_EXCEEDED`. A matching that runs longer than
 * `match_timeout_ns` by the clock of the state returns
 * `NK_ERR_MATCH_TIMEOUT`: every loop of a program, and every scan of the
 * string, reaches the check points where it reads the clock (see
 * `ink_matching_state_set_clock`).
 */
void ink_matching_state_set_match_limits(ink_matching_state_t* state, const nk_match_limits_t* limits);

/**
 * Sets the options of the matchings by the state: `options` (copied), or, if
 * NULL (by default), those of the program of each matching. The strategy of
 * the memo table (`nk_memo_table_strategy_t`) is for the matchings by the
 * virtual machine of a program with memo locations; `NK_MEMO_TABLE_STRATEGY_AUTO`
 * keeps the records if the compiler has memoized the program so that
 * `Regexp.linear_time?` is true (`memo_linear`), and drops them otherwise.
 * A strategy that is not one of the enumeration is taken as
 * `NK_MEMO_TABLE_STRATEGY_AUTO`.
 */
void ink_matching_state_set_match_options(ink_matching_state_t* state, const nk_match_options_t* options);

/**
 * Sets the clock of the host for the timeouts of the matchings by the state
 * (none if NULL, by default: no timeout). A matching reads it at its check
 * points, which come at intervals of its work in each engine (every loop of
 * a program, and every scan of the string, reaches them): the first sets the
 * deadline of the matching to the time plus the timeout, and one after the
 * deadline stops the matching with `NK_ERR_MATCH_TIMEOUT`. A matching that
 * ends before its first check point does not read the clock.
 */
void ink_matching_state_set_clock(ink_matching_state_t* state, nk_clock_t clock, void* user_data);

/**
 * Sets the interrupt check of the host for the matchings by the state (none
 * if NULL, by default). A matching calls it at its check points (see
 * `ink_matching_state_set_clock`), and stops with `NK_ERR_MATCH_INTERRUPTED`
 * when it returns true. After a matching that stopped so (or at its
 * timeout), the state can be used for the next matchings.
 */
void ink_matching_state_set_interrupt_check(ink_matching_state_t* state, nk_interrupt_check_t check, void* user_data);

/** When the matchings by a state record and read the memo table. */
typedef enum {
  /**
   * After a search (or a matching from one position, with the searches again
   * after it) reached the instructions that may be memo locations (where its
   * ways meet) more times than the keys of the memo locations for the
   * positions of the string (`memo_countdown_keys` of the program): the
   * memo table is for the matchings that the backtracks make slower than
   * linear, and takes time.
   */
  INK_MEMO_AUTO,
  /** From the beginning of each search (for the tests). */
  INK_MEMO_ALWAYS,
  /** Never. */
  INK_MEMO_NEVER,
} ink_memo_mode_t;

/**
 * Sets when the matchings by the state use the memo table (`INK_MEMO_AUTO` by
 * default). A matching whose strategy of the memo table is
 * `NK_MEMO_TABLE_STRATEGY_NONE` never uses it.
 */
void ink_matching_state_set_memo_mode(ink_matching_state_t* state, ink_memo_mode_t mode);

/**
 * The visits of the memo locations by the last search of the state while it
 * used the memo table, with those of the searches again after it (for the
 * tests: a matching that takes a linear time visits them as many times as
 * the length of the string, up to a factor).
 */
size_t ink_matching_state_memo_visits(const ink_matching_state_t* state);

/**
 * The bytes that the DFAs of the absence operators read to find the nearest
 * ends of their shortest matches (see `ink_absence_t`), since the last search
 * of the state that did not keep them (for the tests: they read each position
 * a number of times bounded by the states of the NFA of the contents).
 */
size_t ink_matching_state_absence_reads(const ink_matching_state_t* state);

/**
 * How the matchings by a state run. Where the virtual machine would run a
 * matching of a program that does not backtrack (`no_backtrack`) with
 * `INK_ENGINE_AUTO` or `INK_ENGINE_DFA`, the Pike VM runs it instead.
 */
typedef enum {
  /**
   * As the program is best run: by the DFA where it has one (see
   * `auto_dfa_search` and `auto_dfa_match` of `ink_program_t`), and
   * otherwise by the virtual machine.
   */
  INK_ENGINE_AUTO,
  /** By the virtual machine (for the tests, even a program that does not backtrack). */
  INK_ENGINE_BACKTRACK,
  /**
   * By the NFA of the program, as the Pike VM (for the tests): with the
   * threads of all the paths at each position, in the order of their
   * priority. A program without an NFA is run by the virtual machine.
   */
  INK_ENGINE_PIKE,
  /**
   * By the DFA of the program (for the tests): the end of the match by the
   * DFA, its beginning by the reverse DFA, then the groups by the virtual
   * machine from it. A program without a DFA, or a search that the DFA gives
   * up, is run by the virtual machine.
   */
  INK_ENGINE_DFA,
} ink_engine_t;

/** Sets how the matchings by the state run (`INK_ENGINE_AUTO` by default). */
void ink_matching_state_set_engine(ink_matching_state_t* state, ink_engine_t engine);

/**
 * The engines that ran the last matching by the state (for the tests): the
 * bit `1 << engine` for each of `INK_ENGINE_BACKTRACK` (the virtual
 * machine), `INK_ENGINE_PIKE` and `INK_ENGINE_DFA` (the DFA and the reverse
 * DFA) that ran a part of it.
 */
uint32_t ink_matching_state_engines_used(const ink_matching_state_t* state);

/** Whether the program has an NFA. */
bool ink_program_has_nfa(const ink_program_t* prog);

/** Whether the program has a DFA (an alphabet for its NFA). */
bool ink_program_has_dfa(const ink_program_t* prog);

/** The name of the kind `op` of the states of an NFA (`"code"`, ...), or NULL. */
const char* ink_nfa_op_name(size_t op);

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
 * end of the string (but those that the prefilter of the program rules out),
 * and fills `match` with the first match. `\G` matches at
 * `begin_of_matching`. Sets `*matched`: on an error (as at a timeout or an
 * interrupt), false, with `match` not set, even if the search found a match
 * before it stopped.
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
 * The same as `ink_search`, on the same string (unchanged) as the last
 * search by `state` with `prog`: if it starts at the end of its match or
 * after (anywhere if it did not match), the records of the memo table of
 * the last search are kept (see src/engine/memo.c), as they are those of
 * the matchings on the string that failed, unless the program reads where
 * the matching began and it is not the same.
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
