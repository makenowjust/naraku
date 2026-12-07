#ifndef NARAKU_INTERNAL_ENGINE_NFA_H
#define NARAKU_INTERNAL_ENGINE_NFA_H

// The matchings by the NFA of a program (`ink_nfa_t`), for the sources of the
// engine: the matching state keeps their buffers.

#include <naraku/error.h>
#include <naraku/internal/engine.h>
#include <naraku/internal/engine_check.h>

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/**
 * The slots of a thread of the Pike VM: an array of the slots in the pool of
 * the buffers, or, for a program without groups to record, the position the
 * thread was tried from.
 */
typedef size_t ink_pike_cap_t;

/** An entry of the stack of the Pike VM: a state to go to, or the slots of the path to set back. */
typedef struct {
  /** The state, or `UINT32_MAX` to set the slots of the path back to `cap`. */
  uint32_t state;
  /** Whether the path holds a reference to `cap`. */
  bool owned;
  ink_pike_cap_t cap;
} ink_pike_frame_t;

/** A thread of the Pike VM: its state and its slots. */
typedef struct {
  uint32_t state;
  ink_pike_cap_t cap;
} ink_pike_thread_t;

/**
 * The buffers of the Pike VM, kept by a matching state for its matchings: of
 * each of the two lists of the threads (those at the position, and those
 * after its character), by the states of the NFA, the stamp of the list when
 * the matching reached the state, and the threads in the order of their
 * priority; the stack; the pool of the arrays of the slots that the threads
 * share (`cap_slots` slots each), with the number of the references to each,
 * and the free ones; and the slots of the match. In one block of `bytes`
 * bytes (none with 0), for `cap_states` states and `cap_slots` slots.
 */
typedef struct {
  uint32_t* marks[2];
  ink_pike_thread_t* threads[2];
  ink_pike_frame_t* stack;
  size_t* pool;
  uint32_t* refs;
  uint32_t* free_list;
  size_t* best;
  size_t cap_states;
  size_t cap_slots;
  size_t bytes;
  uint32_t stamp;
  /**
   * The table of the classes of the alphabet of the program `classes_prog`
   * (none if NULL), whose fingerprint is `classes_fingerprint`, for its
   * `classes_states` states of the NFA and `classes_count` classes: for each
   * class, a row of `classes_words` words of the bits of the states that
   * read its characters, made when a search first reads one
   * (`classes_ready`). In one block of `classes_bytes` bytes.
   */
  const ink_program_t* classes_prog;
  uint64_t classes_fingerprint;
  size_t classes_states;
  uint32_t classes_count;
  uint64_t* classes;
  uint8_t* classes_ready;
  size_t classes_words;
  size_t classes_bytes;
} ink_pike_buffers_t;

void ink_pike_buffers_free(ink_pike_buffers_t* buf);

/**
 * The class of the code `code` (of a valid character) in the alphabet of
 * `prog` (which has one): in the range `*range` of the alphabet, where the
 * last code out of ASCII was, or found by a binary search (and kept in
 * `*range`).
 */
static inline uint32_t ink_class_of_code(const ink_program_t* prog, uint32_t code, size_t* range) {
  if (code < 0x80) {
    return prog->ascii_classes[code];
  }
  const uint32_t* ranges = prog->alphabet.ranges;
  size_t n = prog->alphabet.num_ranges;
  const uint32_t* r = &ranges[2 * *range];
  if (r[0] <= code && (*range + 1 == n || code < r[2])) {
    return r[1];
  }
  size_t lo = 0;
  size_t hi = n;
  while (hi - lo > 1) {
    size_t mid = lo + (hi - lo) / 2;
    if (code < ranges[2 * mid]) {
      hi = mid;
    } else {
      lo = mid;
    }
  }
  *range = lo;
  return ranges[2 * lo + 1];
}

/**
 * Searches the string by the NFA of `prog` as the Pike VM, from `start` (only
 * there if `anchored`), as `ink_search` does, with the check points `check`
 * (by the states of the NFA it reaches, the slots it copies, and the bytes
 * that the scans of its prefilter read), and buffers of `stack_limit` bytes.
 */
nk_error_t ink_pike_search(
  const ink_program_t* prog,
  ink_pike_buffers_t* buf,
  ink_check_t* check,
  size_t stack_limit,
  const uint8_t* str,
  size_t len,
  size_t start,
  size_t begin_of_matching,
  bool anchored,
  ink_match_t* match,
  bool* matched
);

/** The most sets of the word boundaries, and tables of PEEK, that a DFA tells apart. */
#define INK_DFA_MAX_LOOKS 8

/** A state of a DFA: the threads of the NFA (`len` states from `at` in its pool), and the context. */
typedef struct {
  uint32_t at;
  uint32_t len;
  uint32_t ctx;
} ink_dfa_state_t;

/**
 * The DFA of a program in one direction, built as the searches read the
 * strings (see src/engine/dfa.c), kept by a matching state for its
 * searches: for the program `prog` (none if NULL) whose fingerprint is
 * `fingerprint` (the program at the address may be another one), and the
 * limit `limit` of its memory; whether the program has too many sets of the
 * word boundaries or tables of PEEK for it, the number of the classes, and
 * the most states of its NFAs. Its states and their transitions by the
 * classes of the alphabet (a row of `1 << shift` entries for each state),
 * the threads of the states, and the table of the states by their threads
 * and contexts (`table_cap` entries, each the state plus 1, or 0); the bits
 * of the context of each class, the sets of the word boundaries and the
 * tables of PEEK by the bits of the context, and the bits that the states
 * keep; whether a search skips by the prefilter from the state of the search
 * alone, and that state for the context `start_ctx` (`start_row`, or
 * `UINT32_MAX` for none); the buffers of a transition (of the NFA states).
 */
typedef struct {
  const ink_program_t* prog;
  uint64_t fingerprint;
  bool reverse;
  size_t limit;
  bool usable;
  uint32_t num_classes;
  uint32_t shift;
  size_t num_nfa_states;
  ink_dfa_state_t* states;
  size_t num_states;
  size_t cap_states;
  uint32_t* trans;
  uint32_t* pool;
  size_t pool_len;
  size_t pool_cap;
  uint32_t* table;
  size_t table_cap;
  uint32_t* class_bits;
  uint32_t word_sets[INK_DFA_MAX_LOOKS];
  uint32_t num_word_sets;
  uint32_t peek_tables[INK_DFA_MAX_LOOKS];
  uint32_t num_peek_tables;
  uint32_t key_mask;
  bool skips;
  /** The skips of the prefilter, and the bytes they skipped, since it was last checked whether they pay. */
  uint32_t skip_count;
  size_t skipped;
  uint32_t start_ctx;
  uint32_t start_row;
  uint32_t* marks;
  uint32_t* list;
  uint32_t* next;
  uint32_t* saved;
  uint32_t* stack;
  uint32_t stamp;
  /** The bytes of the arrays (but those of the states, the transitions, the threads and the table). */
  size_t fixed_bytes;
  /** Where the search was when it last dropped the states, and how many times it did so too soon. */
  size_t cleared_at;
  size_t early_clears;
} ink_dfa_t;

void ink_dfa_free(ink_dfa_t* dfa);

/** How a search by the DFA ended. */
typedef enum {
  INK_DFA_NO_MATCH,
  INK_DFA_MATCH,
  /** The search cannot run by the DFA, or dropped its states too often. */
  INK_DFA_GAVE_UP,
} ink_dfa_result_t;

/**
 * Searches the string by the DFAs of `prog` (`forward` and `reverse`, the
 * caches of a matching state), from `start` (only there if `anchored`), as
 * `ink_search` does: the end of the match by the DFA, then its beginning by
 * the reverse DFA (`*begin` and `*end`; the beginning of the first try that
 * matched, before `\K`), with the check points `check` (by the bytes it
 * reads, and the states of the NFA that the transitions it makes reach), and
 * DFAs of `cache_limit` bytes.
 */
nk_error_t ink_dfa_search(
  const ink_program_t* prog,
  ink_dfa_t* forward,
  ink_dfa_t* reverse,
  ink_check_t* check,
  size_t cache_limit,
  const uint8_t* str,
  size_t len,
  size_t start,
  size_t begin_of_matching,
  bool anchored,
  size_t* begin,
  size_t* end,
  ink_dfa_result_t* result
);

/**
 * The first end of a match by the NFA of `prog` from its state `root`, read
 * forward from `pos` (`reverse` false), or the first beginning of a match by
 * its reverse NFA from its state `root`, read backward from `pos` down to
 * `bound` (`reverse`; the beginning nearest to `pos`), in `*found`: the DFA
 * (`dfa`, a cache of a matching state, of `cache_limit` bytes) stops there.
 * With the check points `check`. It gives up in a scheme where the head of a
 * character is not found from the bytes near it.
 */
nk_error_t ink_dfa_first(
  const ink_program_t* prog,
  ink_dfa_t* dfa,
  ink_check_t* check,
  size_t cache_limit,
  const uint8_t* str,
  size_t len,
  bool reverse,
  uint32_t root,
  size_t pos,
  size_t bound,
  size_t* found,
  ink_dfa_result_t* result
);

#endif
