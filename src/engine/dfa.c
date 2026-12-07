// The DFA of the NFA of a program (naraku/internal/engine.h), built as the
// searches read the strings: each state is made when a transition first
// reaches it, and each transition when a search first takes it.
//
// A state of the forward DFA is the threads of the NFA between two
// characters (the states that a character led to), in the order of the
// priority of their paths, with the context of the position that the
// assertions read from the character before it. Its transition by a class
// of the alphabet (the character after the position) goes through the
// states that read nothing, in the order of the priority, with the
// assertions read from the two characters around the position: to the
// threads that read a character (of the class or not) and to the matches.
// The threads before the first match read the class, and their states make
// the next state; the threads after the match are dropped, as the Pike VM
// drops them, and so is the search from the positions after (the lazy loop
// of the search, at the lowest priority). The transition records whether it
// went through a match: a match ends before the class. So the last match
// that a search goes through before the DFA has no thread is the end of the
// match from the first position that matches, the one of the highest
// priority.
//
// The reverse DFA reads the reverse NFA backward from the end of the match,
// with the context of the character after a position: its states are the
// sets of the threads (the matches are not by priority), and the last match
// that it goes through, down to where the search began, is the first
// position from which a match ends there, which is where the match was
// tried from.
//
// The states, the transitions and the threads take at most the limit of the
// cache: a transition that would exceed it drops them all (but the state it
// is from and the one it goes to), and a search that drops them too often,
// for the bytes it read, gives up.

#include <naraku/internal/allocator.h>
#include <naraku/internal/engine.h>
#include <naraku/internal/engine_nfa.h>
#include <naraku/internal/engine_prefilter.h>
#include <naraku/internal/engine_read.h>
#include <naraku/scheme.h>

#include <stdlib.h>
#include <string.h>

// A transition is the row of the next state (its index shifted by `shift`
// of the DFA, which leaves the two low bits 0), with the bits: whether it
// went through a match, and whether the next state stops the loop over the
// bytes (the state without threads, or the state of the search alone from
// which the search skips by the prefilter); or a transition not made yet.
#define T_MATCHED 1U
#define T_SPECIAL 2U
#define T_FLAGS 3U
#define UNKNOWN UINT32_MAX

// The state without threads (row 0).
#define DEAD 0

// The bits of the context of a position that the assertions read from the
// character before it and the one after it (or the classes): no character
// (the end of the string), the newline, the newline that ends the string,
// the first of the bits of the sets of the word boundaries, then of the
// tables of PEEK (whether a table lets the character through), and where the
// matching began (`\G`), before the first character that a forward search
// reads.
#define CTX_END (UINT32_C(1) << 0)
#define CTX_NEWLINE (UINT32_C(1) << 1)
#define CTX_FINAL (UINT32_C(1) << 2)
#define CTX_WORD (UINT32_C(1) << 3)
#define CTX_PEEK (CTX_WORD << INK_DFA_MAX_LOOKS)
#define CTX_BEGIN_MATCHING (UINT32_C(1) << 31)

// A search would drop the states too soon if it read fewer bytes than this
// for each state since it last dropped them, and gives up after so many.
#define BYTES_PER_STATE 10
#define MAX_EARLY_CLEARS 3

// The fewest states of a DFA.
#define MIN_STATES 16

// After so many skips of the prefilter, a DFA stops skipping if they skipped
// fewer bytes than so many each, on average: the loop over the bytes reads
// them faster than it stops to skip.
#define SKIPS_CHECKED 64
#define MIN_SKIPPED 16

// ============================================================================
//
// The cache
//
// ============================================================================

static void free_states(ink_dfa_t* d) {
  NARAKU_XFREE_SIZED(d->states, d->cap_states * sizeof(ink_dfa_state_t));
  NARAKU_XFREE_SIZED(d->trans, (d->cap_states << d->shift) * sizeof(uint32_t));
  NARAKU_XFREE_SIZED(d->table, d->table_cap * sizeof(uint32_t));
  NARAKU_XFREE_SIZED(d->pool, d->pool_cap * sizeof(uint32_t));
  d->states = NULL;
  d->trans = NULL;
  d->table = NULL;
  d->pool = NULL;
  d->cap_states = 0;
  d->table_cap = 0;
  d->pool_cap = 0;
  d->num_states = 0;
  d->pool_len = 0;
}

void ink_dfa_free(ink_dfa_t* d) {
  free_states(d);
  if (d->prog != NULL) {
    size_t n = d->num_nfa_states;
    NARAKU_XFREE_SIZED(d->class_bits, d->num_classes * sizeof(uint32_t));
    NARAKU_XFREE_SIZED(d->marks, n * sizeof(uint32_t));
    NARAKU_XFREE_SIZED(d->list, n * sizeof(uint32_t));
    NARAKU_XFREE_SIZED(d->next, n * sizeof(uint32_t));
    NARAKU_XFREE_SIZED(d->saved, n * sizeof(uint32_t));
    NARAKU_XFREE_SIZED(d->stack, (2 * n + 1) * sizeof(uint32_t));
  }
  memset(d, 0, sizeof(*d));
}

static const ink_nfa_t* nfa_of(const ink_dfa_t* d) {
  return d->reverse ? &d->prog->reverse_nfa : &d->prog->nfa;
}

// The index of the set of a word boundary (or of the table of PEEK) among
// those of the DFA, added if it is not yet; false if there are too many.
static bool look_index(uint32_t* items, uint32_t* count, uint32_t item) {
  for (uint32_t i = 0; i < *count; i++) {
    if (items[i] == item) {
      return true;
    }
  }
  if (*count == INK_DFA_MAX_LOOKS) {
    return false;
  }
  items[(*count)++] = item;
  return true;
}

static uint32_t find_look(const uint32_t* items, uint32_t count, uint32_t item) {
  uint32_t i = 0;
  while (i < count && items[i] != item) {
    i++;
  }
  return i;
}

// The bits of the context of a class (a code of it read as a character).
static uint32_t bits_of_class(const ink_dfa_t* d, uint32_t c) {
  const ink_program_t* prog = d->prog;
  const ink_alphabet_t* a = &prog->alphabet;
  uint32_t bits = 0;
  bool is_char = c != a->end;
  uint32_t code = prog->class_codes[c];
  if (!is_char) {
    bits |= CTX_END;
  } else if (c != a->invalid && code == INK_NEWLINE) {
    bits |= CTX_NEWLINE;
    if (c == a->final_newline && a->final_newline != prog->ascii_classes[INK_NEWLINE]) {
      bits |= CTX_FINAL;
    }
  }
  for (uint32_t k = 0; k < d->num_word_sets; k++) {
    if (is_char && ink_set_has(&prog->sets[d->word_sets[k]], code)) {
      bits |= CTX_WORD << k;
    }
  }
  for (uint32_t k = 0; k < d->num_peek_tables; k++) {
    // A code below 0x80 is its byte; another character (or an invalid one)
    // begins with a byte from 0x80, whose entry is that of the end.
    const uint8_t* table = ink_str_bytes(prog, d->peek_tables[k]);
    bool ascii = is_char && c != a->invalid && code < 0x80;
    if ((table[ascii ? code : INK_PEEK_SIZE - 1] & 1) != 0) {
      bits |= CTX_PEEK << k;
    }
  }
  return bits;
}

// Sets the DFA up for the program and the direction: its sets and tables,
// the bits of its classes, the bits its states keep (of the character before
// a position for the forward DFA, after it for the reverse one, that the
// assertions read), and its buffers. Not usable if the program has too many
// sets and tables.
static nk_error_t prepare(ink_dfa_t* d, const ink_program_t* prog, bool reverse, size_t limit) {
  if (d->prog == prog && d->fingerprint == prog->fingerprint && d->reverse == reverse && d->limit == limit) {
    return NK_SUCCESS;
  }
  ink_dfa_free(d);
  size_t n = prog->nfa.num_states > prog->reverse_nfa.num_states ? prog->nfa.num_states : prog->reverse_nfa.num_states;
  uint32_t num_classes = prog->alphabet.num_classes;
  d->prog = prog;
  d->fingerprint = prog->fingerprint;
  d->reverse = reverse;
  d->limit = limit;
  d->usable = true;
  d->num_classes = num_classes;
  // A row of a power of 2 of the entries, at least 4.
  d->shift = 2;
  while ((UINT32_C(1) << d->shift) < num_classes) {
    d->shift++;
  }
  d->num_nfa_states = n;
  // The prefilter skips from the state of the search alone if it rules out
  // positions by more than the boundaries of the characters (not after a
  // try that fails, as for `.*`).
  const ink_prefilter_t* pf = &prog->prefilter;
  d->skips = !reverse && prog->search_next != INK_SEARCH_NEXT_SKIP &&
             (pf->kind != INK_PREFILTER_NONE || (pf->flags & (INK_PREFILTER_HEAD | INK_PREFILTER_LINE_HEAD)) != 0);
  d->class_bits = NARAKU_XMALLOC(num_classes * sizeof(uint32_t));
  d->marks = NARAKU_XMALLOC(n * sizeof(uint32_t));
  d->list = NARAKU_XMALLOC(n * sizeof(uint32_t));
  d->next = NARAKU_XMALLOC(n * sizeof(uint32_t));
  d->saved = NARAKU_XMALLOC(n * sizeof(uint32_t));
  d->stack = NARAKU_XMALLOC((2 * n + 1) * sizeof(uint32_t));
  if (
    d->class_bits == NULL || d->marks == NULL || d->list == NULL || d->next == NULL || d->saved == NULL ||
    d->stack == NULL
  ) {
    ink_dfa_free(d);
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  d->fixed_bytes = num_classes * sizeof(uint32_t) + (6 * n + 1) * sizeof(uint32_t);
  memset(d->marks, 0, n * sizeof(uint32_t));
  d->stamp = 0;
  const ink_nfa_t* nfa = nfa_of(d);
  uint32_t uses = 0;
  for (size_t i = 0; i < nfa->num_states; i++) {
    const ink_nfa_state_t* st = &nfa->states[i];
    switch (st->op) {
      case INK_NFA_BEGIN_LINE:
        // Whether a newline begins a line, and the end of the string after it.
        uses |= reverse ? CTX_END : CTX_END | CTX_NEWLINE;
        break;
      case INK_NFA_END_LINE:
        uses |= reverse ? CTX_END | CTX_NEWLINE : 0;
        break;
      case INK_NFA_BEGIN_STRING:
        uses |= reverse ? 0 : CTX_END;
        break;
      case INK_NFA_END_STRING:
        uses |= reverse ? CTX_END : 0;
        break;
      case INK_NFA_END_STRING_LOOSE:
        uses |= reverse ? CTX_END | CTX_FINAL : 0;
        break;
      case INK_NFA_BEGIN_MATCHING:
        uses |= reverse ? 0 : CTX_BEGIN_MATCHING;
        break;
      case INK_NFA_WORD_BOUNDARY:
      case INK_NFA_NOT_WORD_BOUNDARY:
        if (!look_index(d->word_sets, &d->num_word_sets, st->arg)) {
          d->usable = false;
        }
        break;
      case INK_NFA_PEEK:
        if (!look_index(d->peek_tables, &d->num_peek_tables, st->arg)) {
          d->usable = false;
        }
        break;
      default:
        break;
    }
  }
  // The forward DFA reads PEEK from the classes only.
  uint32_t looks = ((CTX_WORD << d->num_word_sets) - CTX_WORD);
  if (reverse) {
    looks |= (CTX_PEEK << d->num_peek_tables) - CTX_PEEK;
  }
  d->key_mask = uses | looks;
  for (uint32_t c = 0; c < num_classes; c++) {
    d->class_bits[c] = bits_of_class(d, c);
  }
  return NK_SUCCESS;
}

static size_t hash_of(uint32_t ctx, const uint32_t* list, size_t n) {
  size_t h = ctx;
  for (size_t j = 0; j < n; j++) {
    h = (h ^ list[j]) * 0x9E3779B1u;
  }
  return h ^ (h >> 16);
}

// The bytes of the states, the transitions (rows of `row` entries) and the
// table for `cap` states, and of the threads for `pool` of them, or
// `SIZE_MAX` on an overflow.
static size_t states_bytes(size_t cap, size_t row, size_t pool) {
  size_t per_state = sizeof(ink_dfa_state_t) + row * sizeof(uint32_t) + 2 * sizeof(uint32_t);
  if (
    cap > SIZE_MAX / per_state || pool > SIZE_MAX / sizeof(uint32_t) ||
    cap * per_state > SIZE_MAX - pool * sizeof(uint32_t)
  ) {
    return SIZE_MAX;
  }
  return cap * per_state + pool * sizeof(uint32_t);
}

// Grows the states (with their transitions and the table) to `cap` states,
// and the threads to `pool_cap`: false if they would exceed the limit.
static nk_error_t grow(ink_dfa_t* d, size_t cap, size_t pool_cap, bool* fits) {
  size_t row = (size_t)1 << d->shift;
  size_t bytes = states_bytes(cap, row, pool_cap);
  *fits = bytes != SIZE_MAX && d->fixed_bytes <= d->limit && bytes <= d->limit - d->fixed_bytes;
  if (!*fits) {
    return NK_SUCCESS;
  }
  if (cap != d->cap_states) {
    ink_dfa_state_t* states =
      NARAKU_XREALLOC_SIZED(d->states, cap * sizeof(ink_dfa_state_t), d->cap_states * sizeof(ink_dfa_state_t));
    if (states == NULL) {
      return NK_ERR_MEMORY_ALLOCATION_FAILED;
    }
    d->states = states;
    uint32_t* trans =
      NARAKU_XREALLOC_SIZED(d->trans, cap * row * sizeof(uint32_t), d->cap_states * row * sizeof(uint32_t));
    if (trans == NULL) {
      return NK_ERR_MEMORY_ALLOCATION_FAILED;
    }
    d->trans = trans;
    d->cap_states = cap;
    // The table, at most half full, made again.
    size_t table_cap = 2 * cap;
    uint32_t* table = NARAKU_XMALLOC(table_cap * sizeof(uint32_t));
    if (table == NULL) {
      return NK_ERR_MEMORY_ALLOCATION_FAILED;
    }
    NARAKU_XFREE_SIZED(d->table, d->table_cap * sizeof(uint32_t));
    d->table = table;
    d->table_cap = table_cap;
    memset(table, 0, table_cap * sizeof(uint32_t));
    for (size_t i = 1; i < d->num_states; i++) {
      const ink_dfa_state_t* st = &d->states[i];
      size_t mask = table_cap - 1;
      size_t at = hash_of(st->ctx, d->pool + st->at, st->len) & mask;
      while (table[at] != 0) {
        at = (at + 1) & mask;
      }
      table[at] = (uint32_t)(i + 1);
    }
  }
  if (pool_cap != d->pool_cap) {
    uint32_t* pool = NARAKU_XREALLOC_SIZED(d->pool, pool_cap * sizeof(uint32_t), d->pool_cap * sizeof(uint32_t));
    if (pool == NULL) {
      return NK_ERR_MEMORY_ALLOCATION_FAILED;
    }
    d->pool = pool;
    d->pool_cap = pool_cap;
  }
  return NK_SUCCESS;
}

// Drops the states but the dead one.
static void clear(ink_dfa_t* d) {
  d->num_states = 1;
  d->pool_len = 0;
  d->states[DEAD] = (ink_dfa_state_t){.at = 0, .len = 0, .ctx = 0};
  for (size_t c = 0; c < d->num_classes; c++) {
    d->trans[c] = DEAD | T_SPECIAL;
  }
  memset(d->table, 0, d->table_cap * sizeof(uint32_t));
  d->start_row = UNKNOWN;
}

// The state of the threads `list` (`n`, not 0) and the context `ctx`, added
// if it is not yet; false in `*fits` if it would exceed the limit.
static nk_error_t find_or_add(ink_dfa_t* d, uint32_t ctx, const uint32_t* list, size_t n, uint32_t* out, bool* fits) {
  *fits = true;
  size_t h = hash_of(ctx, list, n);
  size_t mask = d->table_cap - 1;
  size_t at = h & mask;
  for (; d->table[at] != 0; at = (at + 1) & mask) {
    const ink_dfa_state_t* st = &d->states[d->table[at] - 1];
    if (st->ctx == ctx && st->len == n && memcmp(d->pool + st->at, list, n * sizeof(uint32_t)) == 0) {
      *out = d->table[at] - 1;
      return NK_SUCCESS;
    }
  }
  if (d->num_states == d->cap_states || n > d->pool_cap - d->pool_len) {
    size_t cap = d->num_states == d->cap_states ? 2 * d->cap_states : d->cap_states;
    size_t pool_cap = d->pool_cap;
    while (n > pool_cap - d->pool_len) {
      pool_cap = pool_cap * 2 + n;
    }
    nk_error_t err = grow(d, cap, pool_cap, fits);
    if (err != NK_SUCCESS || !*fits) {
      return err;
    }
    // The table was made again.
    mask = d->table_cap - 1;
    at = h & mask;
    while (d->table[at] != 0) {
      at = (at + 1) & mask;
    }
  }
  uint32_t index = (uint32_t)d->num_states++;
  d->states[index] = (ink_dfa_state_t){.at = (uint32_t)d->pool_len, .len = (uint32_t)n, .ctx = ctx};
  memcpy(d->pool + d->pool_len, list, n * sizeof(uint32_t));
  d->pool_len += n;
  uint32_t* row = d->trans + ((size_t)index << d->shift);
  for (size_t c = 0; c < d->num_classes; c++) {
    row[c] = UNKNOWN;
  }
  d->table[at] = index + 1;
  *out = index;
  return NK_SUCCESS;
}

// Makes the DFA ready for a search: its states for the program and the
// direction (none if `*usable` is false).
static nk_error_t begin_search(ink_dfa_t* d, const ink_program_t* prog, bool reverse, size_t limit, bool* usable) {
  nk_error_t err = prepare(d, prog, reverse, limit);
  *usable = d->usable;
  if (err != NK_SUCCESS || !*usable) {
    return err;
  }
  if (d->cap_states == 0) {
    bool fits;
    if ((err = grow(d, MIN_STATES, MIN_STATES, &fits)) != NK_SUCCESS) {
      return err;
    }
    if (!fits) {
      *usable = false;
      return NK_SUCCESS;
    }
    clear(d);
  }
  d->cleared_at = 0;
  d->early_clears = 0;
  return NK_SUCCESS;
}

// Drops the states (at `pos`, after reading `read` bytes since the search
// began) to add the states `a` (of `a_len` threads and the context `a_ctx`)
// and, if `b` is not NULL, `b`; false in `*fits` if the search gives up.
static nk_error_t drop_and_add(
  ink_dfa_t* d,
  size_t read,
  uint32_t a_ctx,
  const uint32_t* a,
  size_t a_len,
  uint32_t* a_index,
  uint32_t b_ctx,
  const uint32_t* b,
  size_t b_len,
  uint32_t* b_index,
  bool* fits
) {
  if (read - d->cleared_at < BYTES_PER_STATE * d->num_states && ++d->early_clears > MAX_EARLY_CLEARS) {
    *fits = false;
    return NK_SUCCESS;
  }
  d->cleared_at = read;
  clear(d);
  nk_error_t err = NK_SUCCESS;
  *a_index = DEAD;
  *fits = true;
  if (a_len > 0) {
    err = find_or_add(d, a_ctx, a, a_len, a_index, fits);
  }
  if (err == NK_SUCCESS && *fits && b != NULL && b_len > 0) {
    err = find_or_add(d, b_ctx, b, b_len, b_index, fits);
  } else if (b != NULL && b_len == 0) {
    *b_index = DEAD;
  }
  return err;
}

// ============================================================================
//
// The transitions
//
// ============================================================================

static uint32_t new_stamp(ink_dfa_t* d) {
  if (++d->stamp == 0) {
    const ink_nfa_t* nfa = nfa_of(d);
    memset(d->marks, 0, nfa->num_states * sizeof(uint32_t));
    d->stamp = 1;
  }
  return d->stamp;
}

// Whether the assertion of `st` holds at a position with the contexts of the
// characters before it and after it.
static bool holds(const ink_dfa_t* d, const ink_nfa_state_t* st, uint32_t before, uint32_t after) {
  switch (st->op) {
    case INK_NFA_BEGIN_LINE:
      // A newline that ends the string begins no line.
      return (before & CTX_END) != 0 || ((before & CTX_NEWLINE) != 0 && (after & CTX_END) == 0);
    case INK_NFA_END_LINE:
      return (after & (CTX_END | CTX_NEWLINE)) != 0;
    case INK_NFA_BEGIN_STRING:
      return (before & CTX_END) != 0;
    case INK_NFA_END_STRING:
      return (after & CTX_END) != 0;
    case INK_NFA_END_STRING_LOOSE:
      return (after & (CTX_END | CTX_FINAL)) != 0;
    case INK_NFA_BEGIN_MATCHING:
      return (before & CTX_BEGIN_MATCHING) != 0;
    case INK_NFA_WORD_BOUNDARY:
    case INK_NFA_NOT_WORD_BOUNDARY:
    {
      uint32_t bit = CTX_WORD << find_look(d->word_sets, d->num_word_sets, st->arg);
      bool boundary = ((before ^ after) & bit) != 0;
      return st->op == INK_NFA_WORD_BOUNDARY ? boundary : !boundary;
    }
    case INK_NFA_PEEK:
      return (after & (CTX_PEEK << find_look(d->peek_tables, d->num_peek_tables, st->arg))) != 0;
    default:
      return false;
  }
}

static int compare_states(const void* a, const void* b) {
  uint32_t x = *(const uint32_t*)a;
  uint32_t y = *(const uint32_t*)b;
  return x < y ? -1 : x > y;
}

// A search: its string, its check points with the states of the NFA that the
// transitions may reach before the next one, and where it is in the
// prefilter.
typedef struct {
  const uint8_t* str;
  size_t len;
  nk_scheme_t s;
  bool ascii;
  // Whether the head of a character is found from the bytes near it.
  bool sync;
  ink_check_t* check;
  size_t states_left;
  size_t begin_of_matching;
  ink_prefilter_cursor_t cursor;
  // The range of the alphabet where the last code out of ASCII was.
  size_t range;
} search_t;

// Makes the transition of the state of the row `*cur` by the class `c`:
// returns it in `*out`. The search has read `read` bytes. If the DFA drops
// its states, `*cur` is the row of the state again. False in `*fits` if the
// search gives up.
static nk_error_t
transition(ink_dfa_t* d, search_t* x, size_t read, uint32_t* cur, uint32_t c, uint32_t* out, bool* fits) {
  const ink_program_t* prog = d->prog;
  const ink_nfa_t* nfa = nfa_of(d);
  const ink_nfa_state_t* states = nfa->states;
  ink_dfa_state_t st = d->states[*cur >> d->shift];
  uint32_t bits = d->class_bits[c];
  uint32_t before = d->reverse ? bits : st.ctx;
  uint32_t after = d->reverse ? st.ctx : bits;
  uint32_t stamp = new_stamp(d);
  size_t top = 0;
  size_t n = 0;
  bool matched = false;
  for (size_t i = st.len; i > 0; i--) {
    d->stack[top++] = d->pool[st.at + i - 1];
  }
  // The threads from those of the state, in the order of the priority (the
  // forward DFA stops at the first match).
  while (top > 0 && (d->reverse || !matched)) {
    uint32_t s = d->stack[--top];
    bool goes_on = true;
    while (goes_on && d->marks[s] != stamp) {
      d->marks[s] = stamp;
      if (--x->states_left == 0) {
        x->states_left = INK_CHECK_DFA_BYTES;
        nk_error_t err = ink_check(x->check);
        if (err != NK_SUCCESS) {
          return err;
        }
      }
      const ink_nfa_state_t* ns = &states[s];
      switch (ns->op) {
        case INK_NFA_CODE:
        case INK_NFA_SET:
          d->list[n++] = s;
          goes_on = false;
          break;
        case INK_NFA_MATCH:
          matched = true;
          goes_on = false;
          break;
        case INK_NFA_FAIL:
          goes_on = false;
          break;
        case INK_NFA_SPLIT:
          d->stack[top++] = ns->arg;
          s = ns->next;
          break;
        case INK_NFA_SAVE:
          s = ns->next;
          break;
        default:
          goes_on = holds(d, ns, before, after);
          s = ns->next;
          break;
      }
    }
  }
  // The threads that read the class.
  stamp = new_stamp(d);
  size_t m = 0;
  if (c != prog->alphabet.end) {
    bool valid = c != prog->alphabet.invalid;
    uint32_t code = prog->class_codes[c];
    for (size_t i = 0; i < n; i++) {
      const ink_nfa_state_t* ns = &states[d->list[i]];
      bool reads = ns->op == INK_NFA_CODE ? valid && code == ns->arg : ink_set_has(&prog->sets[ns->arg], code);
      if (reads && d->marks[ns->next] != stamp) {
        d->marks[ns->next] = stamp;
        d->next[m++] = ns->next;
      }
    }
  }
  if (d->reverse && m > 1) {
    qsort(d->next, m, sizeof(uint32_t), compare_states);
  }
  uint32_t ctx = bits & d->key_mask;
  uint32_t index = DEAD;
  nk_error_t err = NK_SUCCESS;
  *fits = true;
  if (m > 0) {
    err = find_or_add(d, ctx, d->next, m, &index, fits);
    if (err == NK_SUCCESS && !*fits) {
      memcpy(d->saved, d->pool + st.at, st.len * sizeof(uint32_t));
      uint32_t again = DEAD;
      err = drop_and_add(d, read, st.ctx, d->saved, st.len, &again, ctx, d->next, m, &index, fits);
      *cur = again << d->shift;
    }
  }
  if (err != NK_SUCCESS || !*fits) {
    return err;
  }
  bool special = index == DEAD || (d->skips && m == 1 && d->next[0] == nfa->search_start);
  *out = index << d->shift | (special ? T_SPECIAL : 0) | (matched ? T_MATCHED : 0);
  d->trans[*cur + c] = *out;
  return NK_SUCCESS;
}

// The row of the state of the thread `root` and the context `ctx` (false in
// `*fits` if the search gives up).
static nk_error_t initial(ink_dfa_t* d, size_t read, uint32_t ctx, uint32_t root, uint32_t* out, bool* fits) {
  uint32_t index = DEAD;
  nk_error_t err = find_or_add(d, ctx, &root, 1, &index, fits);
  if (err == NK_SUCCESS && !*fits) {
    uint32_t unused;
    err = drop_and_add(d, read, ctx, &root, 1, &index, 0, NULL, 0, &unused, fits);
  }
  *out = index << d->shift;
  return err;
}

// ============================================================================
//
// The searches
//
// ============================================================================

// The class of the code `code`: in the range of the last one out of ASCII,
// or found by a binary search.
static inline uint32_t class_of_code(const ink_program_t* prog, search_t* x, uint32_t code) {
  return ink_class_of_code(prog, code, &x->range);
}

// The class of the character at `pos` (before the end), and its length in
// `*clen`.
static inline uint32_t class_at(const ink_program_t* prog, search_t* x, size_t pos, size_t* clen) {
  uint32_t c;
  if (x->ascii && x->str[pos] < 0x80) {
    *clen = 1;
    c = prog->ascii_classes[x->str[pos]];
  } else {
    nk_char_t ch = x->s == NK_SCHEME_UTF_8 ? nk_scheme_utf_8_next_inline(x->str + pos, x->len - pos)
                                           : nk_scheme_next(x->s, x->str + pos, x->len - pos);
    *clen = ch.len;
    c = ch.status == NK_CHAR_VALID ? class_of_code(prog, x, ch.code) : prog->alphabet.invalid;
  }
  if (pos + *clen == x->len && c == prog->ascii_classes[INK_NEWLINE] && c != prog->alphabet.invalid) {
    c = prog->alphabet.final_newline;
  }
  return c;
}

// The bits of the context of the character before `pos` (after 0), as the
// assertions read it: from the head of its last byte.
static uint32_t bits_before(const ink_dfa_t* d, search_t* x, size_t pos) {
  size_t head = nk_scheme_char_head_inline(x->s, x->str, x->len, pos - 1);
  size_t clen;
  return d->class_bits[class_at(d->prog, x, head, &clen)];
}

// Whether the assertions read the character of the class `c` at `pos` (of
// `clen` bytes) as the one before the next position, as the forward DFA
// does: they read the character from the head of its last byte, which is
// another one in the middle of a character or in an invalid sequence, so
// that the bits `bits` of the two must agree. An ASCII character and a valid
// one in UTF-8 are their own heads.
static bool reads_as_before(const ink_dfa_t* d, search_t* x, size_t pos, size_t clen, uint32_t c, uint32_t bits) {
  if ((x->ascii && x->str[pos] < 0x80) || (x->s == NK_SCHEME_UTF_8 && c != d->prog->alphabet.invalid)) {
    return true;
  }
  size_t head = nk_scheme_char_head_inline(x->s, x->str, x->len, pos + clen - 1);
  return head == pos || ((bits_before(d, x, pos + clen) ^ d->class_bits[c]) & bits) == 0;
}

// Stops skipping by the prefilter: the transitions to the state of the
// search alone no longer stop the loop over the bytes.
static void stop_skipping(ink_dfa_t* d) {
  d->skips = false;
  for (size_t i = 0; i < d->num_states; i++) {
    uint32_t* row = d->trans + (i << d->shift);
    for (size_t c = 0; c < d->num_classes; c++) {
      if (row[c] != UNKNOWN && (row[c] & ~T_FLAGS) != DEAD) {
        row[c] &= ~T_SPECIAL;
      }
    }
  }
}

// The position at or after `pos` (from which the search alone goes on, with
// no thread) where the prefilter lets the next try begin, or `SIZE_MAX` for
// none.
static size_t skip(const ink_program_t* prog, search_t* x, size_t pos) {
  return ink_prefilter_next_try(prog, x->s, x->ascii, x->str, x->len, pos, x->begin_of_matching, &x->cursor);
}

// The position of the next check point of a search that reads forward from
// `pos`: after `INK_CHECK_DFA_BYTES`, or `SIZE_MAX` past the end.
static inline size_t next_check(const search_t* x, size_t pos) {
  return x->len - pos > INK_CHECK_DFA_BYTES ? pos + INK_CHECK_DFA_BYTES : SIZE_MAX;
}

// The end of the first match from `start` by the forward DFA from the state
// `root` of the NFA, in `*end` (`SIZE_MAX` for none); or, if `first`, the
// first end of a match that it reads.
static nk_error_t forward(ink_dfa_t* d, search_t* x, size_t start, uint32_t root, bool first, size_t* end, bool* fits) {
  const ink_program_t* prog = d->prog;
  const uint8_t* str = x->str;
  size_t len = x->len;
  *end = SIZE_MAX;
  // The bits that the states keep of the character before a position: the
  // heads of the characters must be found near them.
  uint32_t before_bits = d->key_mask & ~(CTX_END | CTX_BEGIN_MATCHING);
  if (before_bits != 0 && !x->sync) {
    *fits = false;
    return NK_SUCCESS;
  }
  uint32_t ctx = (start == 0 ? d->class_bits[prog->alphabet.end] : bits_before(d, x, start)) & d->key_mask;
  if (start == x->begin_of_matching) {
    ctx |= CTX_BEGIN_MATCHING & d->key_mask;
  }
  uint32_t cur;
  nk_error_t err = initial(d, 0, ctx, root, &cur, fits);
  if (err != NK_SUCCESS || !*fits) {
    return err;
  }
  const uint32_t* trans = d->trans;
  const uint16_t* ascii_classes = prog->ascii_classes;
  uint32_t end_class = prog->alphabet.end;
  // The bytes before the last one are read by the loop over the ASCII bytes
  // (the last one may be the newline that ends the string).
  size_t fast_end = x->ascii && len > 0 ? len - 1 : 0;
  size_t pos = start;
  size_t check_at = next_check(x, pos);
  for (;;) {
    if (pos >= check_at) {
      if ((err = ink_check(x->check)) != NK_SUCCESS) {
        return err;
      }
      check_at = next_check(x, pos);
    }
    // A transition not made yet has the bits of the special ones. The loop
    // stops at the check point too.
    size_t stop = fast_end < check_at ? fast_end : check_at;
    while (pos < stop && str[pos] < 0x80) {
      uint32_t t = trans[cur + ascii_classes[str[pos]]];
      if ((t & T_SPECIAL) != 0) {
        break;
      }
      if ((t & T_MATCHED) != 0) {
        *end = pos;
        if (first) {
          return NK_SUCCESS;
        }
      }
      cur = t & ~T_MATCHED;
      pos++;
    }
    size_t clen = 0;
    uint32_t c = pos == len ? end_class : class_at(prog, x, pos, &clen);
    if (before_bits != 0 && pos < len && !reads_as_before(d, x, pos, clen, c, before_bits)) {
      *fits = false;
      return NK_SUCCESS;
    }
    uint32_t t = trans[cur + c];
    if (t == UNKNOWN) {
      if ((err = transition(d, x, pos - start, &cur, c, &t, fits)) != NK_SUCCESS || !*fits) {
        return err;
      }
      trans = d->trans;
    }
    if ((t & T_MATCHED) != 0) {
      *end = pos;
    }
    cur = t & ~T_FLAGS;
    if (pos == len || (first && *end != SIZE_MAX)) {
      return NK_SUCCESS;
    }
    pos += clen;
    if ((t & T_SPECIAL) != 0) {
      if (cur == DEAD) {
        return NK_SUCCESS;
      }
      // The search alone: from the next position that the prefilter lets
      // through, with the context of the character before it.
      size_t next = skip(prog, x, pos);
      if (next == SIZE_MAX) {
        return x->cursor.err;
      }
      d->skipped += next - pos;
      if (++d->skip_count == SKIPS_CHECKED) {
        if (d->skipped < (size_t)SKIPS_CHECKED * MIN_SKIPPED) {
          stop_skipping(d);
        }
        d->skip_count = 0;
        d->skipped = 0;
      }
      if (next != pos) {
        pos = next;
        ctx = before_bits == 0 ? 0 : bits_before(d, x, pos) & d->key_mask;
        if (d->start_row == UNKNOWN || d->start_ctx != ctx) {
          if ((err = initial(d, pos - start, ctx, root, &cur, fits)) != NK_SUCCESS || !*fits) {
            return err;
          }
          trans = d->trans;
          d->start_ctx = ctx;
          d->start_row = cur;
        }
        cur = d->start_row;
      }
    }
  }
}

// The first position from `start` from which a match ends at `end`, by the
// reverse DFA from the state `root` of the reverse NFA, in `*begin`
// (`SIZE_MAX` for none); or, if `first`, the first beginning of a match that
// it reads (the last position).
static nk_error_t
backward(ink_dfa_t* d, search_t* x, size_t start, size_t end, uint32_t root, bool first, size_t* begin, bool* fits) {
  const ink_program_t* prog = d->prog;
  const uint8_t* str = x->str;
  size_t len = x->len;
  size_t clen;
  uint32_t ctx = d->class_bits[end == len ? prog->alphabet.end : class_at(prog, x, end, &clen)] & d->key_mask;
  uint32_t cur;
  nk_error_t err = initial(d, 0, ctx, root, &cur, fits);
  if (err != NK_SUCCESS || !*fits) {
    return err;
  }
  const uint32_t* trans = d->trans;
  const uint16_t* ascii_classes = prog->ascii_classes;
  size_t pos = end;
  *begin = SIZE_MAX;
  // The position below which the search reads after its next check point (0
  // for none, as `INK_CHECK_DFA_BYTES` from `pos` would be below `start`).
  size_t check_at = pos - start > INK_CHECK_DFA_BYTES ? pos - INK_CHECK_DFA_BYTES : 0;
  for (;;) {
    if (pos < check_at) {
      if ((err = ink_check(x->check)) != NK_SUCCESS) {
        return err;
      }
      check_at = pos - start > INK_CHECK_DFA_BYTES ? pos - INK_CHECK_DFA_BYTES : 0;
    }
    // An ASCII byte is a character of its own (the scheme is
    // self-synchronizing), but the last one may be the newline that ends the
    // string. The loop stops at the check point too.
    if (x->ascii) {
      size_t stop = start > check_at ? start : check_at;
      while (pos > stop && pos < len && str[pos - 1] < 0x80) {
        uint32_t t = trans[cur + ascii_classes[str[pos - 1]]];
        if ((t & T_SPECIAL) != 0) {
          break;
        }
        if ((t & T_MATCHED) != 0) {
          *begin = pos;
          if (first) {
            return NK_SUCCESS;
          }
        }
        cur = t & ~T_MATCHED;
        pos--;
      }
    }
    uint32_t c = prog->alphabet.end;
    size_t head = 0;
    if (pos > 0) {
      head = nk_scheme_char_head_inline(x->s, str, len, pos - 1);
      c = class_at(prog, x, head, &clen);
      // The characters read backward are not those read forward from the
      // start (in an invalid sequence, or across the start). The one before
      // the start is read only for the assertions there.
      if (pos > start && (head + clen != pos || head < start)) {
        *fits = false;
        return NK_SUCCESS;
      }
    }
    uint32_t t = trans[cur + c];
    if (t == UNKNOWN) {
      if ((err = transition(d, x, end - pos, &cur, c, &t, fits)) != NK_SUCCESS || !*fits) {
        return err;
      }
      trans = d->trans;
    }
    if ((t & T_MATCHED) != 0) {
      *begin = pos;
    }
    cur = t & ~T_FLAGS;
    if (cur == DEAD || pos == start || (first && *begin != SIZE_MAX)) {
      return NK_SUCCESS;
    }
    pos = head;
  }
}

nk_error_t ink_dfa_search(
  const ink_program_t* prog,
  ink_dfa_t* fwd,
  ink_dfa_t* rev,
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
) {
  *result = INK_DFA_GAVE_UP;
  nk_scheme_t s = prog->enc->scheme;
  uint32_t flags = nk_scheme_info(s)->flags;
  // `\G` after where the search begins; reading backward in a scheme where
  // the head of a character is not found from the bytes near it.
  if (
    prog->alphabet.num_classes == 0 || (prog->reads_begin && begin_of_matching > start) ||
    (!anchored && (prog->reverse_nfa.num_states == 0 || (flags & NK_SCHEME_FLAG_SELF_SYNC) == 0))
  ) {
    return NK_SUCCESS;
  }
  // The rows of the transitions are counted in 32 bits.
  if (cache_limit > UINT32_MAX) {
    cache_limit = UINT32_MAX;
  }
  search_t x = {
    .str = str,
    .len = len,
    .s = s,
    .ascii = (flags & NK_SCHEME_FLAG_ASCII_COMPATIBLE) != 0,
    .sync = (flags & NK_SCHEME_FLAG_SELF_SYNC) != 0,
    .check = check,
    .states_left = INK_CHECK_DFA_BYTES,
    .begin_of_matching = begin_of_matching,
    .cursor = {.check = check, .scan_left = INK_CHECK_SCAN_BYTES, .err = NK_SUCCESS},
    .range = 0,
  };
  // The first position that the prefilter lets through (a match begins at
  // or after it).
  if (!anchored) {
    size_t first = SIZE_MAX;
    if (ink_prefilter_begin(prog, len, check, &x.cursor)) {
      first = ink_prefilter_next(prog, s, x.ascii, str, len, start, begin_of_matching, &x.cursor);
    }
    if (first == SIZE_MAX) {
      *result = INK_DFA_NO_MATCH;
      return x.cursor.err;
    }
    start = first;
  }
  bool usable;
  nk_error_t err = begin_search(fwd, prog, false, cache_limit, &usable);
  if (err != NK_SUCCESS || !usable) {
    return err;
  }
  bool fits;
  uint32_t root = anchored ? prog->nfa.start : prog->nfa.search_start;
  if ((err = forward(fwd, &x, start, root, false, end, &fits)) != NK_SUCCESS || !fits) {
    return err;
  }
  if (*end == SIZE_MAX) {
    *result = INK_DFA_NO_MATCH;
    return NK_SUCCESS;
  }
  if (anchored) {
    *begin = start;
    *result = INK_DFA_MATCH;
    return NK_SUCCESS;
  }
  if ((err = begin_search(rev, prog, true, cache_limit, &usable)) != NK_SUCCESS || !usable) {
    return err;
  }
  if (
    (err = backward(rev, &x, start, *end, prog->reverse_nfa.start, false, begin, &fits)) != NK_SUCCESS || !fits ||
    *begin == SIZE_MAX
  ) {
    return err;
  }
  *result = INK_DFA_MATCH;
  return NK_SUCCESS;
}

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
) {
  *result = INK_DFA_GAVE_UP;
  nk_scheme_t s = prog->enc->scheme;
  uint32_t flags = nk_scheme_info(s)->flags;
  if (prog->alphabet.num_classes == 0 || (flags & NK_SCHEME_FLAG_SELF_SYNC) == 0) {
    return NK_SUCCESS;
  }
  if (cache_limit > UINT32_MAX) {
    cache_limit = UINT32_MAX;
  }
  search_t x = {
    .str = str,
    .len = len,
    .s = s,
    .ascii = (flags & NK_SCHEME_FLAG_ASCII_COMPATIBLE) != 0,
    .sync = true,
    .check = check,
    .states_left = INK_CHECK_DFA_BYTES,
    .begin_of_matching = SIZE_MAX,
    .cursor = {.check = check, .scan_left = INK_CHECK_SCAN_BYTES, .err = NK_SUCCESS},
    .range = 0,
  };
  bool usable;
  nk_error_t err = begin_search(dfa, prog, reverse, cache_limit, &usable);
  if (err != NK_SUCCESS || !usable) {
    return err;
  }
  bool fits;
  if (reverse) {
    err = backward(dfa, &x, bound, pos, root, true, found, &fits);
  } else {
    err = forward(dfa, &x, pos, root, true, found, &fits);
  }
  if (err != NK_SUCCESS || !fits) {
    return err;
  }
  *result = *found == SIZE_MAX ? INK_DFA_NO_MATCH : INK_DFA_MATCH;
  return NK_SUCCESS;
}
