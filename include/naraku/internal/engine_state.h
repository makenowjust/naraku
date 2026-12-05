#ifndef NARAKU_INTERNAL_ENGINE_STATE_H
#define NARAKU_INTERNAL_ENGINE_STATE_H

// The matching state (`ink_matching_state_t`), for the sources of the
// engine: the stacks and the registers of the virtual machine (vm.c), its
// memo table (memo.c), the buffers of the Pike VM (pike.c) and the DFAs
// (dfa.c). The matchings choose how they run in matching.c.

#include <naraku/encoding.h>
#include <naraku/error.h>
#include <naraku/internal/engine.h>
#include <naraku/internal/engine_nfa.h>

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/**
 * A choice of the virtual machine to come back to: an instruction and a
 * position, with the height of the trail when it was pushed.
 */
typedef struct {
  uint32_t pc;
  size_t pos;
  size_t trail;
} ink_choice_t;

/** The kinds of the entries of the trail. */
typedef enum {
  /**
   * A group was entered: `index` the group, `a` and `b` its range before, `c`
   * where it was entered before.
   */
  INK_TRAIL_CAPTURE_ENTER,
  /**
   * A group was set: `index` the group, `a` and `b` its range before, `c` 1
   * if it was set reading backward (its end where it was entered), else 0.
   */
  INK_TRAIL_CAPTURE,
  /**
   * An iteration of a repetition began: `index` the repetition, `a` and `b`
   * where the previous one began (the position, the height of the trail).
   */
  INK_TRAIL_LOOP,
  /**
   * The number of the iterations of a repetition changed: `index` the
   * repetition, `a` the number before.
   */
  INK_TRAIL_COUNT,
  /**
   * A group was set at the depth of the frame: `index` the group, `a` and `b`
   * its range at the depth before.
   */
  INK_TRAIL_LEVEL,
  /**
   * A call: `a` the instruction to return to of the frame of the call
   * before, `b` the frame of the caller.
   */
  INK_TRAIL_CALL,
  /** A return: `a` the frame returned from. */
  INK_TRAIL_RETURN,
  /**
   * An absence operator was entered: `index` the absence, `a` the position
   * where it was entered before.
   */
  INK_TRAIL_ABSENCE,
} ink_trail_kind_t;

/** An entry of the trail: a change of the registers (`ink_trail_kind_t`). */
typedef struct {
  uint32_t kind;
  uint32_t index;
  size_t a;
  size_t b;
  size_t c;
} ink_trail_t;

/**
 * A key of a memo point that the matching reached, whose matching is not
 * known yet (see memo.c).
 */
typedef struct {
  /** The first key of the bits of its value, and the position. */
  size_t key;
  size_t pos;
  /**
   * The matching from the key failed when the matching backtracks below
   * this height of the stack of the choices.
   */
  size_t height;
  /** The height of the trail when it was reached. */
  size_t trail;
  /**
   * The values of the groups of the key of a point with groups, in the
   * values of the memo table.
   */
  size_t vals;
  uint32_t point;
  /**
   * The outermost atomic group the matching from the key went to the end
   * of, or `INK_NO_MEMO`.
   */
  uint32_t atomic;
} ink_memo_entry_t;

/**
 * A slot of the memo table: a key (`SIZE_MAX` for none) at a position, with
 * the values of its groups (`nvals` of them from `vals` in the values of the
 * memo table), its record (for a key of a point with groups; 0 if it is not
 * known yet), and the groups that the matching from it set (`count` of them
 * from `at`, `SIZE_MAX` if they are not recorded).
 */
typedef struct {
  size_t key;
  size_t pos;
  size_t vals;
  size_t at;
  size_t count;
  uint32_t nvals;
  uint32_t value;
} ink_memo_slot_t;

/** The earliest end of the matches of X of an absence operator from a position (see absence.c). */
typedef struct {
  size_t pos;
  /** `INK_UNSET` if X does not match from the position. */
  size_t end;
} ink_absence_entry_t;

/**
 * The earliest ends of the matches of X of an absence operator from the
 * positions of a range, kept for the searches on a string with the memo
 * table (see absence.c).
 */
typedef struct {
  /** Whether it is for the current string, and whether it is not used for it any more. */
  bool active;
  bool off;
  /**
   * The range: the positions from `from`, before `to`, the next position
   * to read X from (past the length of the string after its end).
   */
  size_t from;
  size_t to;
  /**
   * The positions of the range whose earliest ends are less than those of
   * all the positions after them, from `head` in `entries` (`count` of
   * them): their positions and their ends grow.
   */
  ink_absence_entry_t* entries;
  size_t entries_cap;
  size_t head;
  size_t count;
  /** The positions of the range, as the bits of the words (of `bits_cap`). */
  uint64_t* bits;
  size_t bits_cap;
  /**
   * The positions before the range read so far (`left_count`, in their
   * order) and the next one, while the range grows to an earlier position.
   */
  ink_absence_entry_t* left;
  size_t left_cap;
  size_t left_count;
  size_t left_next;
  bool growing_left;
} ink_absence_cache_t;

/** The memo table of a matching state (see memo.c). */
typedef struct {
  /**
   * Its chunks by their indices, the number of the entries, the range of the
   * indices of the chunks that may be made (from `lo`, below `hi`), the
   * words of each chunk (the keys of the program it is for), the bytes of
   * the chunks and the entries, the limit of those, and when the matchings
   * use the table.
   */
  uint64_t** chunks;
  size_t chunks_cap;
  size_t lo;
  size_t hi;
  size_t chunk_words;
  size_t bytes;
  size_t limit;
  ink_memo_mode_t mode;
  /** The keys whose matching is not known yet, in the order they were reached. */
  ink_memo_entry_t* stack;
  size_t stack_cap;
  size_t top;
  /**
   * The slots (`ink_memo_slot_t`): the keys of the points with groups, and
   * the groups set by the matching from the keys of the points in positive
   * lookarounds that went to the end. A table of `slots_cap` slots (a power
   * of 2, or 0) by the key, the position and the values of its groups,
   * `slots_used` of them used; and their values (`values_len` in all): the
   * values of the groups of the keys, and the groups set, three values of
   * each (4 times the number, plus 1 if the group was not entered after the
   * key, when its start is where it was entered before, plus 2 if it was set
   * reading backward, when its end is; the start; the end). Then the stamps
   * of the groups, of those entered, of those set backward and a list of
   * them, to collect them; and the groups of the key that `ink_memo_visit`
   * found.
   */
  ink_memo_slot_t* slots;
  size_t slots_cap;
  size_t slots_used;
  size_t* values;
  size_t values_cap;
  size_t values_len;
  size_t* scratch;
  size_t scratch_cap;
  size_t stamp;
  size_t replay;
  size_t replay_count;
  /** The earliest ends of the matches of X of the absence operators (`absences_cap` of them). */
  ink_absence_cache_t* absences;
  size_t absences_cap;
  /**
   * Whether the memo table is ready for the matchings (`ink_memo_start`),
   * and the program, the string and where the matching began of the last
   * search whose records it has.
   */
  bool active;
  /**
   * The visits of the instructions that may be memo points before the
   * matchings use the memo table (`INK_MEMO_AUTO`), which a search again
   * goes on counting.
   */
  size_t countdown;
  const ink_program_t* prog;
  const uint8_t* str;
  size_t len;
  size_t begin;
  /**
   * The end of the match of the last search, where keys of the matching
   * that was not over may be recorded (`SIZE_MAX` for no match).
   */
  size_t open_pos;
} ink_memo_table_t;

struct ink_matching_state {
  /** The stacks and the registers of the virtual machine (see vm.c). */
  ink_choice_t* choices;
  size_t choices_cap;
  ink_trail_t* trail;
  size_t trail_cap;
  size_t* regs;
  size_t regs_cap;
  /** The limit of the steps of a search, and of the bytes of the stacks (`SIZE_MAX` for none). */
  size_t step_limit;
  size_t stack_limit;
  /**
   * The boundaries of the grapheme clusters of the string of a matching, by
   * the charset of each mode: their caches, and the storage of each.
   */
  nk_grapheme_cache_t graphemes[2];
  uint64_t* grapheme_bits[2];
  size_t grapheme_bits_cap[2];
  ink_memo_table_t memo;
  /**
   * How the matchings run, the buffers of the Pike VM, and the DFAs (forward
   * and reverse) with the limit of each.
   */
  ink_engine_t engine;
  ink_pike_buffers_t pike;
  ink_dfa_t dfas[2];
  size_t dfa_limit;
};

/**
 * Grows the array `*items` of `*cap` items of `size` bytes, one of the stacks
 * of `state` (those of the virtual machine and of its memo table), to hold
 * at least one more, within the limit of the stacks.
 */
nk_error_t ink_matching_state_grow(const ink_matching_state_t* state, void** items, size_t* cap, size_t size);

/** Runs the program by the virtual machine from `pos` only (see `ink_match_at`). */
nk_error_t ink_vm_match_at(
  const ink_program_t* prog,
  ink_matching_state_t* state,
  const uint8_t* str,
  size_t len,
  size_t pos,
  size_t begin_of_matching,
  ink_match_t* match,
  bool* matched
);

/**
 * Searches `str` from `start` by the virtual machine (see `ink_search`),
 * keeping the records of the memo table if `again` (see
 * `ink_search_again`).
 */
nk_error_t ink_vm_search(
  const ink_program_t* prog,
  ink_matching_state_t* state,
  const uint8_t* str,
  size_t len,
  size_t start,
  size_t begin_of_matching,
  bool again,
  ink_match_t* match,
  bool* matched
);

#endif
