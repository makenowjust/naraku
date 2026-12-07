#ifndef NARAKU_INTERNAL_ENGINE_STATE_H
#define NARAKU_INTERNAL_ENGINE_STATE_H

// The matching state, for the sources of the engine.

#include <naraku/encoding.h>
#include <naraku/error.h>
#include <naraku/internal/engine.h>
#include <naraku/internal/engine_check.h>
#include <naraku/internal/engine_nfa.h>

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/** A choice of the virtual machine, with the height of the trail when it was pushed. */
typedef struct {
  uint32_t pc;
  size_t pos;
  size_t trail;
} ink_choice_t;

typedef enum {
  /**
   * A group was entered: `index` the group, `a` and `b` its range before, `c`
   * where it was entered before.
   */
  INK_TRAIL_CAPTURE_ENTER,
  /**
   * A group was set: `index` the group, `a` and `b` its range before, `c` how
   * (`ink_trail_set_t`).
   */
  INK_TRAIL_CAPTURE,
  /**
   * An iteration of a repetition began: `index` the repetition, `a` and `b`
   * where the previous one began (the position, the height of the trail).
   */
  INK_TRAIL_LOOP,
  /** `index` the repetition, `a` the number of the iterations before. */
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
   * The run of a loop of a character whose characters the choices of
   * RUN_BACK give back changed: `a` where the one before began, `b` its loop.
   */
  INK_TRAIL_RUN,
} ink_trail_kind_t;

/** How the group of an `INK_TRAIL_CAPTURE` entry was set. */
typedef enum {
  /**
   * At its end reading forward, its start where it was entered at the depth
   * of the frame (also by a record of the memo table); or by `\K`.
   */
  INK_TRAIL_SET_FORWARD,
  /** At its end reading backward: its end where it was entered at the depth of the frame. */
  INK_TRAIL_SET_BACKWARD,
  /** To a range that a record of the memo table replayed: not entered at the depth of the frame. */
  INK_TRAIL_SET_REPLAYED,
} ink_trail_set_t;

/** A change of the registers. */
typedef struct {
  uint32_t kind;
  uint32_t index;
  size_t a;
  size_t b;
  size_t c;
} ink_trail_t;

/** A key of a memo location that the matching reached, whose matching is not known yet. */
typedef struct {
  /** The first key of the bits of its value. */
  size_t key;
  size_t pos;
  /**
   * The matching from the key failed when the matching backtracks below
   * this height of the stack of the choices.
   */
  size_t height;
  /** The height of the trail when it was reached. */
  size_t trail;
  /** The values of the groups of the key of a location with groups, in the values of the memo table. */
  size_t vals;
  uint32_t location;
  /** The outermost atomic group the matching from the key went to the end of, or `INK_NO_MEMO`. */
  uint32_t atomic;
} ink_memo_entry_t;

/**
 * A key (`SIZE_MAX` for none) at a position, with the values of its groups
 * (`nvals` from `vals` in the values of the memo table), its record (for a
 * key of a location with groups; 0 if not known yet), and the groups that the
 * matching from it set (`count` from `at`, `SIZE_MAX` if not recorded).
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

typedef struct {
  /**
   * The chunks of the bits by their indices; those that may be made are from
   * `lo` below `hi`. `bytes` counts the chunks, the entries and the tables of
   * the absence operators, against `limit`.
   */
  uint64_t** chunks;
  size_t chunks_cap;
  size_t lo;
  size_t hi;
  size_t chunk_words;
  size_t bytes;
  size_t limit;
  ink_memo_mode_t mode;
  /**
   * Of the current matching, by its strategy: whether it keeps all the
   * records (and stops with an error at the limit instead of dropping them),
   * and whether it does not use the memo table.
   */
  bool keeps;
  bool off;
  /** The keys whose matching is not known yet, in the order they were reached. */
  ink_memo_entry_t* stack;
  size_t stack_cap;
  size_t top;
  /**
   * The keys of the locations with groups, and the groups set by the matching
   * from the keys in positive lookarounds that went to the end: a hash table
   * of `slots_cap` slots (a power of 2, or 0) by the key, the position and the
   * values of the groups.
   *
   * `values` has the values of the groups of the keys, and the groups set as
   * three values each: 4 times the number, plus 1 if the group was set last
   * at its end at the depth of the key and entered there before the key (its
   * start is where it was entered then), plus 2 if it was set reading
   * backward (its end is); the start; the end.
   *
   * `scratch` has the stamps of the groups, of those entered at the depth of
   * the keys, and a list of them by how each was set last, laid out for
   * `scratch_groups` groups; then the groups of the key that `ink_memo_visit`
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
  size_t scratch_groups;
  size_t stamp;
  size_t replay;
  size_t replay_count;
  /**
   * Whether the memo table is ready for the matchings, and the program, the
   * string and where the matching began of the last search whose records it
   * has.
   */
  bool active;
  /**
   * The visits of the instructions that may be memo locations before the
   * matchings use the memo table, which a search again goes on counting.
   */
  size_t countdown;
  /**
   * The visits of the memo locations while the matchings use the memo table,
   * from the last search that did not go on with its records.
   */
  size_t visits;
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

#define INK_ABSENCE_UNKNOWN (SIZE_MAX - 1)

/**
 * The nearest ends of the shortest match of an absence operator from the
 * positions of the string: each a position, `INK_UNSET` for none, or
 * `INK_ABSENCE_UNKNOWN` (also at a position in a character). Those from
 * `set_lo` to `set_hi` are set, and the DFAs filled those from `lo` to `hi`,
 * all of the string for an absence operator read backward.
 */
typedef struct {
  /** `len + 1` of them, or NULL until they are needed. */
  size_t* ends;
  size_t set_lo;
  size_t set_hi;
  size_t lo;
  size_t hi;
  /** Whether the DFAs gave up: the table keeps only the ends found by the shortest match. */
  bool gave_up;
} ink_absence_table_t;

/** The tables of the absence operators of a program for a string. */
typedef struct {
  /** One for each absence operator of the program, or NULL. */
  ink_absence_table_t* tables;
  size_t cap;
  const ink_program_t* prog;
  const uint8_t* str;
  size_t len;
  /** Where the search began: the DFAs fill a table from there first. */
  size_t start;
  /** Counted in `bytes` of the memo table too, whose limit they share. */
  size_t bytes;
  /** Forward and reverse. */
  ink_dfa_t dfas[2];
  /** The bytes that the DFAs read since the tables were made again. */
  size_t reads;
} ink_absences_t;

struct ink_matching_state {
  /** The stacks and the registers of the virtual machine. */
  ink_choice_t* choices;
  size_t choices_cap;
  ink_trail_t* trail;
  size_t trail_cap;
  size_t* regs;
  size_t regs_cap;
  /** If `has_limits`; otherwise those of the program of each matching. */
  nk_match_limits_t limits;
  bool has_limits;
  /** If `has_options`; otherwise those of the program of each matching. */
  nk_match_options_t options;
  bool has_options;
  /** Of the current matching: the limit of the bytes of the stacks (`SIZE_MAX` for none). */
  size_t stack_limit;
  ink_check_t check;
  /**
   * The boundaries of the grapheme clusters of the string of a matching, by
   * the charset of each mode: their caches, and the storage of each.
   */
  nk_grapheme_cache_t graphemes[2];
  uint64_t* grapheme_bits[2];
  size_t grapheme_bits_cap[2];
  /**
   * The cache of the heads of the characters of a run of a loop that the
   * virtual machine gives back, in a scheme where finding the head of a
   * character may go back to the start (`NK_SCHEME_FLAG_BACK_LINEAR`).
   */
  uint64_t* head_bits;
  size_t head_bits_cap;
  ink_memo_table_t memo;
  ink_absences_t absences;
  ink_engine_t engine;
  ink_pike_buffers_t pike;
  /** Forward and reverse, with the limit of each. */
  ink_dfa_t dfas[2];
  size_t dfa_limit;
  /** The engines that ran the current matching. */
  uint32_t engines_used;
};

/**
 * Grows one of the stacks of `state` to hold at least one more item, within
 * the limit of the stacks.
 */
nk_error_t ink_matching_state_grow(const ink_matching_state_t* state, void** items, size_t* cap, size_t size);

/** `ink_match_at` by the virtual machine. */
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

/** `ink_search` by the virtual machine, or `ink_search_again` if `again`. */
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
