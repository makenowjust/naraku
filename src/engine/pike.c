// The Pike VM: the matching by the NFA of a program (naraku/internal/engine.h)
// that keeps a thread for each path at each position, in the order of the
// priority of the paths, and reads each character once for all of them.
//
// A list of threads has at most one thread at each state of the NFA, the
// first that reached it: the paths of the others from it are those of the
// first, at lower priorities. The threads are at the states that read a
// character, and at the matches; the paths go through the other states as
// they are reached (`add`). From each thread of the list at a position, in
// turn, the paths after its character make the list at the next position. A
// thread at a match ends the search unless a thread before it goes on: the
// threads after it are dropped, and so are the paths from the positions
// after it, which a search tries after those of the earlier positions.
//
// A search tries the positions that the virtual machine tries: those that
// the prefilter of the program lets through (`ink_prefilter_next_try`), and
// after a try from a pattern that begins with `.*`, the next line or none
// (`INK_SEARCH_NEXT_SKIP`). Where the list has no thread, it goes on to the
// next of them at once, without reading the characters before it.
//
// The threads share their slots (an array of the pool of the buffers, with
// the number of the threads and the paths that refer to it): a path touches
// the slots only where it records a position, so that the threads that
// only read characters copy nothing. It records the position in the slots
// themselves if nothing else refers to them and no other path is left to
// take (a thread gives its reference to the paths after its character),
// and otherwise in a copy. Without groups to record, a thread keeps only
// the position it was tried from, and no slots.
//
// A thread reads a character by the table of the classes of the alphabet of
// the program, if it has one: the bits of the states that read the
// characters of each class, made when a search first reads one. The class
// of an ASCII byte is in a table of the program, and that of another code
// is found in the ranges of the alphabet (from the range of the last one).

#include <naraku/internal/allocator.h>
#include <naraku/internal/engine.h>
#include <naraku/internal/engine_nfa.h>
#include <naraku/internal/engine_prefilter.h>
#include <naraku/internal/engine_read.h>
#include <naraku/scheme.h>

#include <string.h>

static void free_block(ink_pike_buffers_t* buf) {
  if (buf->bytes != 0) {
    NARAKU_XFREE_SIZED(buf->marks[0], buf->bytes);
  }
}

static void free_classes(ink_pike_buffers_t* buf) {
  if (buf->classes_bytes != 0) {
    NARAKU_XFREE_SIZED(buf->classes, buf->classes_bytes);
  }
  buf->classes_prog = NULL;
  buf->classes = NULL;
  buf->classes_ready = NULL;
  buf->classes_bytes = 0;
}

void ink_pike_buffers_free(ink_pike_buffers_t* buf) {
  free_block(buf);
  free_classes(buf);
  memset(buf, 0, sizeof(*buf));
}

// Takes `count` items of `size` bytes after `*offset` (aligned to `align`):
// returns where they begin in `*at`, or false on an overflow.
static bool take(size_t* offset, size_t count, size_t size, size_t align, size_t* at) {
  size_t begin = (*offset + align - 1) / align * align;
  if (begin < *offset || (size != 0 && count > (SIZE_MAX - begin) / size)) {
    return false;
  }
  *at = begin;
  *offset = begin + count * size;
  return true;
}

// The number of the arrays of the slots of the pool for `states` states,
// more than a search refers to at once: two for each state (a thread of
// each of the two lists at a state that reads a character or matches, or a
// copy of the path at a state that records a position), and the slots of a
// try.
static size_t pool_arrays(size_t states) {
  return 2 * states + 2;
}

// Makes the buffers large enough for `states` states and arrays of `slots`
// slots (in at most `limit` bytes).
static nk_error_t reserve(ink_pike_buffers_t* buf, size_t states, size_t slots, size_t limit) {
  if (states <= buf->cap_states && slots <= buf->cap_slots) {
    return NK_SUCCESS;
  }
  states = states > buf->cap_states ? states : buf->cap_states;
  slots = slots > buf->cap_slots ? slots : buf->cap_slots;
  size_t size = 0;
  size_t marks_at[2], threads_at[2], stack_at, pool_at, refs_at, free_at, best_at;
  bool fits = states < (SIZE_MAX - 2) / 2 && states < UINT32_MAX;
  size_t arrays = fits ? pool_arrays(states) : 0;
  fits = fits && (slots == 0 || arrays <= SIZE_MAX / slots);
  for (int l = 0; l < 2 && fits; l++) {
    fits = take(&size, states, sizeof(uint32_t), 8, &marks_at[l]) &&
           take(&size, states, sizeof(ink_pike_thread_t), 8, &threads_at[l]);
  }
  fits = fits && take(&size, states + 1, sizeof(ink_pike_frame_t), 8, &stack_at) &&
         take(&size, arrays * slots, sizeof(size_t), 8, &pool_at) &&
         take(&size, arrays, sizeof(uint32_t), 8, &refs_at) && take(&size, arrays, sizeof(uint32_t), 8, &free_at) &&
         take(&size, slots, sizeof(size_t), 8, &best_at);
  if (!fits || size > limit) {
    return NK_ERR_MATCH_STACK_LIMIT_EXCEEDED;
  }
  uint8_t* block = NARAKU_XMALLOC(size);
  if (block == NULL) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  free_block(buf);
  for (int l = 0; l < 2; l++) {
    buf->marks[l] = (uint32_t*)(void*)(block + marks_at[l]);
    buf->threads[l] = (ink_pike_thread_t*)(void*)(block + threads_at[l]);
    memset(buf->marks[l], 0, states * sizeof(uint32_t));
  }
  buf->stack = (ink_pike_frame_t*)(void*)(block + stack_at);
  buf->pool = (size_t*)(void*)(block + pool_at);
  buf->refs = (uint32_t*)(void*)(block + refs_at);
  buf->free_list = (uint32_t*)(void*)(block + free_at);
  buf->best = (size_t*)(void*)(block + best_at);
  buf->cap_states = states;
  buf->cap_slots = slots;
  buf->bytes = size;
  buf->stamp = 0;
  return NK_SUCCESS;
}

// Makes the table of the classes for the program (see `ink_pike_buffers_t`),
// if it has an alphabet and the table fits with the buffers in `limit`
// bytes: whether a search reads the characters by it.
static nk_error_t prepare_classes(ink_pike_buffers_t* buf, const ink_program_t* prog, size_t limit, bool* usable) {
  size_t states = prog->nfa.num_states;
  uint32_t count = prog->alphabet.num_classes;
  *usable = false;
  if (count == 0) {
    return NK_SUCCESS;
  }
  if (
    buf->classes_prog == prog && buf->classes_fingerprint == prog->fingerprint && buf->classes_states == states &&
    buf->classes_count == count
  ) {
    *usable = true;
    return NK_SUCCESS;
  }
  free_classes(buf);
  size_t words = states / 64 + 1;
  if (words > (SIZE_MAX - count) / sizeof(uint64_t) / count) {
    return NK_SUCCESS;
  }
  size_t rows = count * words * sizeof(uint64_t);
  size_t bytes = rows + count;
  if (buf->bytes > limit || bytes > limit - buf->bytes) {
    return NK_SUCCESS;
  }
  uint8_t* block = NARAKU_XMALLOC(bytes);
  if (block == NULL) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  buf->classes_prog = prog;
  buf->classes_fingerprint = prog->fingerprint;
  buf->classes_states = states;
  buf->classes_count = count;
  buf->classes = (uint64_t*)(void*)block;
  buf->classes_ready = block + rows;
  buf->classes_words = words;
  buf->classes_bytes = bytes;
  memset(buf->classes_ready, 0, count);
  *usable = true;
  return NK_SUCCESS;
}

// A matching: its program, string and buffers, whether the threads share
// slots (`cow`) and the number of the slots of an array of the pool (those
// of the groups, then where it was tried from), the arrays of the pool not
// used yet (from `fresh`) and the free ones (`num_free`), the steps it took
// and their limit, of each list of the threads, its stamp and the number of
// its threads, where the search is in the prefilter, and whether it reads
// the characters by the table of the classes (`by_classes`), with the range
// of the alphabet where the last code out of ASCII was.
typedef struct {
  const ink_program_t* prog;
  const ink_nfa_state_t* states;
  ink_pike_buffers_t* buf;
  const uint8_t* str;
  size_t len;
  size_t begin_of_matching;
  nk_scheme_t s;
  bool ascii;
  bool cow;
  size_t num_slots;
  size_t fresh;
  size_t num_arrays;
  size_t num_free;
  size_t steps;
  size_t step_limit;
  uint32_t stamp[2];
  size_t count[2];
  ink_prefilter_cursor_t cursor;
  bool by_classes;
  size_t range;
} pike_t;

// Makes the row of the class `c` in the table of the classes: the states of
// the NFA that read the code of the class (an invalid character as the code
// 0, by a set only).
static void make_row(pike_t* p, uint32_t c, uint64_t* row) {
  ink_pike_buffers_t* b = p->buf;
  const ink_program_t* prog = p->prog;
  bool valid = c != prog->alphabet.invalid;
  uint32_t code = prog->class_codes[c];
  memset(row, 0, b->classes_words * sizeof(uint64_t));
  for (size_t s = 0; s < b->classes_states; s++) {
    const ink_nfa_state_t* st = &p->states[s];
    bool reads = st->op == INK_NFA_CODE ? valid && code == st->arg
                                        : st->op == INK_NFA_SET && ink_set_has(&prog->sets[st->arg], code);
    row[s / 64] |= (uint64_t)reads << (s % 64);
  }
  b->classes_ready[c] = 1;
}

// The row of the class `c` in the table of the classes, made if it is not
// yet.
static inline const uint64_t* class_row(pike_t* p, uint32_t c) {
  ink_pike_buffers_t* b = p->buf;
  uint64_t* row = b->classes + (size_t)c * b->classes_words;
  if (!b->classes_ready[c]) {
    make_row(p, c, row);
  }
  return row;
}

// The row of the table of the classes of the character at `pos` (before
// `len`), and its length in `*clen`.
static inline const uint64_t* row_at(pike_t* p, size_t pos, size_t* clen) {
  const ink_program_t* prog = p->prog;
  uint32_t c;
  if (p->ascii && p->str[pos] < 0x80) {
    *clen = 1;
    c = prog->ascii_classes[p->str[pos]];
  } else {
    nk_char_t ch = p->s == NK_SCHEME_UTF_8 ? nk_scheme_utf_8_next_inline(p->str + pos, p->len - pos)
                                           : nk_scheme_next(p->s, p->str + pos, p->len - pos);
    *clen = ch.len;
    c = ch.status == NK_CHAR_VALID ? ink_class_of_code(prog, ch.code, &p->range) : prog->alphabet.invalid;
  }
  return class_row(p, c);
}

// Empties the list `l`, with a new stamp.
static void clear_list(pike_t* p, int l) {
  ink_pike_buffers_t* b = p->buf;
  if (++b->stamp == 0) {
    memset(b->marks[0], 0, b->cap_states * sizeof(uint32_t));
    memset(b->marks[1], 0, b->cap_states * sizeof(uint32_t));
    p->stamp[1 - l] = 0;
    b->stamp = 1;
  }
  p->stamp[l] = b->stamp;
  p->count[l] = 0;
}

// An array of the pool, referred to once, or `SIZE_MAX` if none is left
// (which the bound of the pool rules out).
static inline ink_pike_cap_t new_array(pike_t* p) {
  ink_pike_buffers_t* b = p->buf;
  ink_pike_cap_t a;
  if (p->num_free > 0) {
    a = b->free_list[--p->num_free];
  } else if (p->fresh < p->num_arrays) {
    a = p->fresh++;
  } else {
    return SIZE_MAX;
  }
  b->refs[a] = 1;
  return a;
}

// One more reference to the slots `cap` of a thread.
static inline void retain(pike_t* p, ink_pike_cap_t cap) {
  if (p->cow) {
    p->buf->refs[cap]++;
  }
}

// One reference less to the slots `cap` of a thread: the array is free
// without one.
static inline void release(pike_t* p, ink_pike_cap_t cap) {
  if (p->cow && --p->buf->refs[cap] == 0) {
    p->buf->free_list[p->num_free++] = (uint32_t)cap;
  }
}

// Whether the assertion of the state `st` holds at `pos`.
static bool holds(const pike_t* p, const ink_nfa_state_t* st, size_t pos) {
  const uint8_t* str = p->str;
  size_t len = p->len;
  size_t clen;
  switch ((ink_nfa_op_t)st->op) {
    case INK_NFA_BEGIN_LINE:
      // A newline that ends the string begins no line.
      return pos == 0 || (pos != len && ink_char_before(p->s, p->ascii, str, len, pos) == INK_NEWLINE);
    case INK_NFA_END_LINE:
      return pos == len || ink_read_char(p->s, p->ascii, str, len, pos, &clen) == INK_NEWLINE;
    case INK_NFA_BEGIN_STRING:
      return pos == 0;
    case INK_NFA_END_STRING:
      return pos == len;
    case INK_NFA_END_STRING_LOOSE:
      return pos == len || (ink_read_char(p->s, p->ascii, str, len, pos, &clen) == INK_NEWLINE && pos + clen == len);
    case INK_NFA_BEGIN_MATCHING:
      return pos == p->begin_of_matching;
    case INK_NFA_WORD_BOUNDARY:
      return ink_word_boundary(&p->prog->sets[st->arg], p->s, p->ascii, str, len, pos);
    case INK_NFA_NOT_WORD_BOUNDARY:
      return !ink_word_boundary(&p->prog->sets[st->arg], p->s, p->ascii, str, len, pos);
    case INK_NFA_PEEK:
      return (p->prog->strs[st->arg].bytes[pos < len ? str[pos] : INK_PEEK_SIZE - 1] & 1) != 0;
    default:
      return false;
  }
}

// Adds the threads of the paths from the state `at` at `pos`, with the slots
// `cap` (a reference to which the caller gives if `owned`, and keeps
// otherwise), to the list `l` after its threads: in the order of the
// priority of the paths, those whose states are not in the list yet.
//
// A path records a position (unless the slot has it already) in its slots
// if it alone refers to them and no other path is left to take, and
// otherwise in a copy, which it sets back after it if another path is left.
static nk_error_t add(pike_t* p, int l, uint32_t at, size_t pos, ink_pike_cap_t cap, bool owned) {
  ink_pike_buffers_t* b = p->buf;
  uint32_t* marks = b->marks[l];
  uint32_t stamp = p->stamp[l];
  ink_pike_thread_t* threads = b->threads[l];
  size_t count = p->count[l];
  size_t num_slots = p->num_slots;
  size_t top = 0;
  // The paths left to take, on the stack.
  size_t alts = 0;
  nk_error_t err = NK_SUCCESS;
  uint32_t s = at;
  bool more = true;
  while (more && err == NK_SUCCESS) {
    bool goes_on = true;
    while (goes_on && marks[s] != stamp) {
      marks[s] = stamp;
      if (++p->steps > p->step_limit) {
        err = NK_ERR_MATCH_STEP_LIMIT_EXCEEDED;
        break;
      }
      const ink_nfa_state_t* st = &p->states[s];
      switch ((ink_nfa_op_t)st->op) {
        case INK_NFA_CODE:
        case INK_NFA_SET:
        case INK_NFA_MATCH:
          threads[count++] = (ink_pike_thread_t){.state = s, .cap = cap};
          retain(p, cap);
          goes_on = false;
          break;
        case INK_NFA_FAIL:
          goes_on = false;
          break;
        case INK_NFA_SPLIT:
          b->stack[top++] = (ink_pike_frame_t){.state = st->alt, .owned = false, .cap = 0};
          alts++;
          s = st->next;
          break;
        case INK_NFA_SAVE:
          if (p->cow && b->pool[cap * num_slots + st->arg] != pos) {
            if (alts > 0 || !owned || b->refs[cap] != 1) {
              ink_pike_cap_t copy = new_array(p);
              if (copy == SIZE_MAX) {
                err = NK_ERR_MATCH_STACK_LIMIT_EXCEEDED;
                goes_on = false;
                break;
              }
              memcpy(b->pool + copy * num_slots, b->pool + cap * num_slots, num_slots * sizeof(size_t));
              if (alts > 0) {
                b->stack[top++] = (ink_pike_frame_t){.state = UINT32_MAX, .owned = owned, .cap = cap};
              } else if (owned) {
                release(p, cap);
              }
              cap = copy;
              owned = true;
            }
            b->pool[cap * num_slots + st->arg] = pos;
          }
          s = st->next;
          break;
        default:
          goes_on = holds(p, st, pos);
          s = st->next;
          break;
      }
    }
    // The path ended: the next path left, with the slots set back.
    more = false;
    while (top > 0 && !more) {
      ink_pike_frame_t f = b->stack[--top];
      if (f.state == UINT32_MAX) {
        if (owned) {
          release(p, cap);
        }
        cap = f.cap;
        owned = f.owned;
      } else {
        alts--;
        s = f.state;
        more = true;
      }
    }
  }
  if (owned) {
    release(p, cap);
  }
  p->count[l] = count;
  return err;
}

// Reads the character at `pos` (before `len`), as `ink_read_char`, and
// whether it is valid.
static inline uint32_t read_valid(const pike_t* p, size_t pos, size_t* clen, bool* valid) {
  if (p->ascii && p->str[pos] < 0x80) {
    *clen = 1;
    *valid = true;
    return p->str[pos];
  }
  nk_char_t c = p->s == NK_SCHEME_UTF_8 ? nk_scheme_utf_8_next_inline(p->str + pos, p->len - pos)
                                        : nk_scheme_next(p->s, p->str + pos, p->len - pos);
  *clen = c.len;
  *valid = c.status == NK_CHAR_VALID;
  return c.code;
}

// The first position at or after `pos` from which the search may try, as the
// virtual machine tries them, or `SIZE_MAX` for none.
static size_t next_try(pike_t* p, size_t pos) {
  const ink_program_t* prog = p->prog;
  if (prog->search_next == INK_SEARCH_NEXT_SKIP) {
    return ink_prefilter_next(prog, p->s, p->ascii, p->str, p->len, pos, p->begin_of_matching, &p->cursor);
  }
  return ink_prefilter_next_try(prog, p->s, p->ascii, p->str, p->len, pos, p->begin_of_matching, &p->cursor);
}

// The position of the try after the one from `pos`, or `SIZE_MAX` for none,
// if a pattern that begins with `.*` rules out the positions before it: the
// next line, or none (`INK_SEARCH_NEXT_SKIP`). Otherwise `pos` itself: the
// next try is found from the next position.
static size_t try_after(pike_t* p, size_t pos) {
  const ink_program_t* prog = p->prog;
  if (prog->search_next != INK_SEARCH_NEXT_SKIP) {
    return pos;
  }
  if ((prog->prefilter.flags & INK_PREFILTER_ONCE) != 0) {
    return SIZE_MAX;
  }
  size_t line = ink_next_line(prog, &p->cursor, p->s, p->ascii, p->str, p->len, pos);
  return line == SIZE_MAX ? SIZE_MAX : next_try(p, line);
}

// Adds the thread tried from `pos` to the list `l`, after its threads.
static nk_error_t try_from(pike_t* p, int l, size_t pos) {
  ink_pike_cap_t cap = pos;
  if (p->cow) {
    cap = new_array(p);
    if (cap == SIZE_MAX) {
      return NK_ERR_MATCH_STACK_LIMIT_EXCEEDED;
    }
    size_t* slots = p->buf->pool + cap * p->num_slots;
    for (size_t i = 0; i < p->num_slots; i++) {
      slots[i] = INK_UNSET;
    }
    slots[0] = pos;
    slots[p->num_slots - 1] = pos;
  }
  return add(p, l, p->prog->nfa.start, pos, cap, true);
}

nk_error_t ink_pike_search(
  const ink_program_t* prog,
  ink_pike_buffers_t* buf,
  ink_check_t* check,
  size_t step_limit,
  size_t stack_limit,
  const uint8_t* str,
  size_t len,
  size_t start,
  size_t begin_of_matching,
  bool anchored,
  ink_match_t* match,
  bool* matched
) {
  *matched = false;
  const ink_nfa_t* nfa = &prog->nfa;
  size_t num_groups = 2 * (prog->num_captures + 1);
  // Without groups to record, a thread keeps where it was tried from in
  // place of its slots.
  bool cow = prog->nfa_saves;
  size_t num_slots = cow ? num_groups + 1 : 0;
  nk_error_t err = reserve(buf, nfa->num_states, num_slots, stack_limit);
  if (err != NK_SUCCESS) {
    return err;
  }
  nk_scheme_t s = prog->enc->scheme;
  pike_t p = {
    .prog = prog,
    .states = nfa->states,
    .buf = buf,
    .str = str,
    .len = len,
    .begin_of_matching = begin_of_matching,
    .s = s,
    .ascii = (nk_scheme_info(s)->flags & NK_SCHEME_FLAG_ASCII_COMPATIBLE) != 0,
    .cow = cow,
    .num_slots = num_slots,
    .fresh = 0,
    .num_arrays = cow ? pool_arrays(nfa->num_states) : 0,
    .num_free = 0,
    .steps = 0,
    .step_limit = step_limit,
    .stamp = {0, 0},
    .count = {0, 0},
    .cursor = {.check = check, .scan_left = INK_CHECK_SCAN_BYTES, .err = NK_SUCCESS},
    .by_classes = false,
    .range = 0,
  };
  // The position of the next try (`SIZE_MAX` for none). A position before
  // the current one was tried last: the next try is then the first position
  // from the current one that the prefilter lets through.
  size_t want = start;
  if (!anchored) {
    if (!ink_prefilter_begin(prog, len, check, &p.cursor)) {
      return NK_SUCCESS;
    }
    want = ink_prefilter_next(prog, s, p.ascii, str, len, start, begin_of_matching, &p.cursor);
    if (want == SIZE_MAX) {
      return p.cursor.err;
    }
  }
  if ((err = prepare_classes(buf, prog, stack_limit, &p.by_classes)) != NK_SUCCESS) {
    return err;
  }
  // The thread of the match (its slots in `best` of the buffers, or where it
  // was tried from), and where the match ends.
  ink_pike_cap_t best_cap = 0;
  size_t best_end = 0;
  int cur = 0;
  clear_list(&p, cur);
  size_t pos = want;
  // The bytes between two check points (`INK_CHECK_PIKE_WORK` divided by the
  // states of the NFA and the slots of a thread, at least one), and the
  // position of the next one (`SIZE_MAX` past the end). The scans of the
  // prefilter check as they read.
  size_t slots = num_slots > 0 ? num_slots : 1;
  size_t interval = 1;
  if (nfa->num_states < INK_CHECK_PIKE_WORK / slots) {
    interval = INK_CHECK_PIKE_WORK / (nfa->num_states * slots);
  }
  size_t check_at = len - pos > interval ? pos + interval : SIZE_MAX;
  for (;;) {
    // A check point, after the interval from the last one (or a jump of the
    // prefilter past it).
    if (pos >= check_at) {
      if ((err = ink_check(check)) != NK_SUCCESS) {
        return err;
      }
      check_at = len - pos > interval ? pos + interval : SIZE_MAX;
    }
    // The thread tried from the position, after the others.
    if (!*matched) {
      if (want < pos) {
        want = next_try(&p, pos);
      }
      if (want == pos) {
        if ((err = try_from(&p, cur, pos)) != NK_SUCCESS) {
          return err;
        }
        want = anchored ? SIZE_MAX : try_after(&p, pos);
      }
      // A check point that stopped a scan of the prefilter stops the search.
      if (p.cursor.err != NK_SUCCESS) {
        return p.cursor.err;
      }
    }
    // Without threads, the search goes on to the next try at once.
    if (p.count[cur] == 0) {
      if (*matched || pos >= len || want == SIZE_MAX) {
        break;
      }
      pos = want == pos ? ink_char_end(s, p.ascii, str, len, pos) : want;
      clear_list(&p, cur);
      continue;
    }
    // The character at the position, by its row of the table of the classes,
    // or by its code.
    size_t clen = 0;
    bool valid = false;
    uint32_t code = 0;
    const uint64_t* row = NULL;
    if (pos < len) {
      if (p.by_classes) {
        row = row_at(&p, pos, &clen);
      } else {
        code = read_valid(&p, pos, &clen, &valid);
      }
    }
    int next = 1 - cur;
    clear_list(&p, next);
    const ink_pike_thread_t* threads = buf->threads[cur];
    size_t count = p.count[cur];
    for (size_t i = 0; i < count; i++) {
      ink_pike_thread_t t = threads[i];
      const ink_nfa_state_t* st = &p.states[t.state];
      if (st->op == INK_NFA_MATCH) {
        if (cow) {
          memcpy(buf->best, buf->pool + t.cap * num_slots, num_slots * sizeof(size_t));
        }
        best_cap = t.cap;
        best_end = pos;
        *matched = true;
        // The threads after it are dropped.
        for (size_t j = i; j < count; j++) {
          release(&p, threads[j].cap);
        }
        break;
      }
      if (pos < len) {
        bool reads;
        if (row != NULL) {
          reads = ((row[t.state / 64] >> (t.state % 64)) & 1) != 0;
        } else {
          reads = st->op == INK_NFA_CODE ? valid && code == st->arg : ink_set_has(&prog->sets[st->arg], code);
        }
        // The thread gives its reference to the slots to its paths.
        if (reads) {
          if ((err = add(&p, next, st->next, pos + clen, t.cap, true)) != NK_SUCCESS) {
            return err;
          }
          continue;
        }
      }
      release(&p, t.cap);
    }
    if (pos >= len) {
      break;
    }
    cur = next;
    pos += clen;
  }
  if (*matched) {
    if (cow) {
      memcpy(match->captures, buf->best, num_groups * sizeof(size_t));
      match->tried_at = buf->best[num_groups];
    } else {
      // The groups that the NFA does not record (as in `x{0}`) are not set.
      match->captures[0] = best_cap;
      for (size_t i = 2; i < num_groups; i++) {
        match->captures[i] = INK_UNSET;
      }
      match->tried_at = best_cap;
    }
    match->captures[1] = best_end;
  }
  return NK_SUCCESS;
}
