#ifndef NARAKU_INTERNAL_ENGINE_STATE_H
#define NARAKU_INTERNAL_ENGINE_STATE_H

#include <naraku/encoding.h>
#include <naraku/error.h>
#include <naraku/internal/engine.h>
#include <naraku/internal/engine_check.h>
#include <naraku/internal/engine_nfa.h>

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct {
  uint32_t pc;
  size_t pos;
  size_t trail;
} ink_choice_t;

typedef enum {
  /** `a` and `b` the range before, `c` where it was entered before. */
  INK_TRAIL_CAPTURE_ENTER,
  /** `a` and `b` the range before, `c` an `ink_trail_set_t`. */
  INK_TRAIL_CAPTURE,
  /** `a` and `b` the position and the height of the trail where the previous iteration began. */
  INK_TRAIL_LOOP,
  /** `a` the number of the iterations before. */
  INK_TRAIL_COUNT,
  /** `a` and `b` the range at the depth of the frame before. */
  INK_TRAIL_LEVEL,
  /** `a` the instruction to return to of the frame of the call before, `b` the frame of the caller. */
  INK_TRAIL_CALL,
  /** `a` the frame returned from. */
  INK_TRAIL_RETURN,
  /** `a` where the run before began, `b` its loop. */
  INK_TRAIL_RUN,
} ink_trail_kind_t;

typedef enum {
  /** Its start where it was entered at the depth of the frame; or by `\K`. */
  INK_TRAIL_SET_FORWARD,
  /** Its end where it was entered at the depth of the frame. */
  INK_TRAIL_SET_BACKWARD,
  /** Not entered at the depth of the frame. */
  INK_TRAIL_SET_REPLAYED,
} ink_trail_set_t;

typedef struct {
  uint32_t kind;
  uint32_t index;
  size_t a;
  size_t b;
  size_t c;
} ink_trail_t;

/** A key whose matching is not known yet. */
typedef struct {
  size_t key;
  size_t pos;
  /** The matching from the key failed when the matching backtracks below this height. */
  size_t height;
  size_t trail;
  size_t vals;
  uint32_t location;
  /** The outermost atomic group the matching from the key went to the end of, or `INK_NO_MEMO`. */
  uint32_t atomic;
} ink_memo_entry_t;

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
  /** `bytes` counts the chunks, the entries and the tables of the absence operators. */
  uint64_t** chunks;
  size_t chunks_cap;
  size_t lo;
  size_t hi;
  size_t chunk_words;
  size_t bytes;
  size_t limit;
  ink_memo_mode_t mode;
  /** Whether it stops with an error at the limit instead of dropping the records. */
  bool keeps;
  bool off;
  ink_memo_entry_t* stack;
  size_t stack_cap;
  size_t top;
  /**
   * `slots_cap` is a power of 2, or 0. In `values`, a group set is three values:
   * 4 times the number, plus 1 if its start is where it was entered at the depth
   * of the key, plus 2 if its end is (set reading backward); the start; the end.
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
  bool active;
  size_t countdown;
  size_t visits;
  const ink_program_body_t* prog;
  const uint8_t* str;
  size_t len;
  size_t begin;
  /** Where keys of the matching that was not over may be recorded (`SIZE_MAX` for no match). */
  size_t open_pos;
} ink_memo_table_t;

#define INK_ABSENCE_UNKNOWN (SIZE_MAX - 1)

typedef struct {
  /** Each a position, `NK_UNSET` for none, or `INK_ABSENCE_UNKNOWN` (also at a position in a character). */
  size_t* ends;
  size_t set_lo;
  size_t set_hi;
  size_t lo;
  size_t hi;
  /** The table then keeps only the ends found by the shortest match. */
  bool gave_up;
} ink_absence_table_t;

typedef struct {
  ink_absence_table_t* tables;
  size_t cap;
  const ink_program_body_t* prog;
  const uint8_t* str;
  size_t len;
  size_t start;
  /** Counted in `bytes` of the memo table too, whose limit they share. */
  size_t bytes;
  size_t reads;
} ink_absences_t;

/** The registers of the virtual machine for a program. */
typedef struct {
  size_t caps;
  size_t marks;
  size_t virt;
  size_t run;
  size_t frames;
  // In a frame:
  size_t ret;
  size_t starts;
  size_t counts;
  size_t loop_pos;
  size_t loop_trail;
  size_t atomics;
  size_t looks;
  size_t shortest_matches;
  // The ranges of the groups set at the depth, kept after its calls return.
  size_t levels;
  size_t frame_size;
  size_t total;
} ink_reg_layout_t;

#define INK_STATE_CHOICES 16
#define INK_STATE_TRAIL 16
#define INK_STATE_REGS 64

typedef enum {
  INK_STATE_READY_PIKE = 1 << 0,
  INK_STATE_READY_DFAS = 1 << 1,
  INK_STATE_READY_ABSENCE_DFAS = 1 << 2,
} ink_state_ready_t;

struct nk_matching_state {
  /** The stacks are the arrays at the end of the state until they grow. */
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
  size_t stack_limit;
  ink_check_t check;
  uint64_t* grapheme_bits[2];
  size_t grapheme_bits_cap[2];
  /** For a scheme where finding the head of a character may go back to the start. */
  uint64_t* head_bits;
  size_t head_bits_cap;
  /** The boundaries of the characters that a backward search has read. */
  size_t* back_marks;
  size_t back_marks_cap;
  uint64_t* back_bits;
  size_t back_bits_cap;
  ink_memo_table_t memo;
  ink_absences_t absences;
  ink_engine_t engine;
  /** The program of the matching, whose body it runs. */
  const nk_program_t* program;
  /** Whether the matching has upgraded and starts again, before the deadline of the fast compile. */
  bool keeps_deadline;
  /** Whether the matching has upgraded and starts again after the fast compile reached its places too often. */
  bool memo_from_start;
  bool upgraded;
  size_t dfa_limit;
  uint32_t engines_used;
  /** `vm_fingerprint` tells `vm_prog` from another body at its address. */
  const ink_program_body_t* vm_prog;
  uint64_t vm_fingerprint;
  /** The `ink_state_ready_t` of the blocks below that have been initialized. */
  uint32_t ready;
  // Not initialized when the state is made.
  ink_reg_layout_t vm_layout;
  nk_grapheme_cache_t graphemes[2];
  ink_pike_buffers_t pike;
  ink_dfa_t dfas[2];
  ink_dfa_t absence_dfas[2];
  ink_choice_t state_choices[INK_STATE_CHOICES];
  ink_trail_t state_trail[INK_STATE_TRAIL];
  size_t state_regs[INK_STATE_REGS];
};

nk_error_t
ink_matching_state_reserve(const nk_matching_state_t* state, void** items, size_t* cap, size_t new_cap, size_t size);
nk_error_t ink_matching_state_grow(const nk_matching_state_t* state, void** items, size_t* cap, size_t size);

/** Begins the cache of the grapheme clusters with the charset of `m` for a string of `len` bytes. */
nk_error_t
ink_matching_state_graphemes(nk_matching_state_t* state, nk_charset_mode_t m, size_t len, nk_grapheme_cache_t** out);

nk_error_t ink_vm_match_at(
  const ink_program_body_t* prog,
  nk_matching_state_t* state,
  const uint8_t* str,
  size_t len,
  size_t pos,
  size_t begin_of_matching,
  bool again,
  nk_match_t* match,
  bool* matched
);

/** A NULL `match` only tells in `*matched` whether a match exists. */
nk_error_t ink_vm_search(
  const ink_program_body_t* prog,
  nk_matching_state_t* state,
  const uint8_t* str,
  size_t len,
  size_t start,
  size_t begin_of_matching,
  bool again,
  nk_match_t* match,
  bool* matched
);

#endif
