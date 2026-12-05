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

#include <naraku/internal/allocator.h>
#include <naraku/internal/engine.h>
#include <naraku/internal/engine_nfa.h>
#include <naraku/internal/engine_prefilter.h>
#include <naraku/internal/engine_read.h>
#include <naraku/scheme.h>

#include <string.h>

void ink_pike_buffers_free(ink_pike_buffers_t* buf) {
  if (buf->bytes != 0) {
    NARAKU_XFREE_SIZED(buf->marks[0], buf->bytes);
  }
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

// Makes the buffers large enough for `states` states and `slots` slots (in
// at most `limit` bytes).
static nk_error_t reserve(ink_pike_buffers_t* buf, size_t states, size_t slots, size_t limit) {
  if (states <= buf->cap_states && slots <= buf->cap_slots) {
    return NK_SUCCESS;
  }
  states = states > buf->cap_states ? states : buf->cap_states;
  slots = slots > buf->cap_slots ? slots : buf->cap_slots;
  size_t size = 0;
  size_t marks_at[2], order_at[2], slots_at[2], stack_at, path_at, best_at;
  bool fits = states < SIZE_MAX && (slots == 0 || states <= SIZE_MAX / slots);
  for (int l = 0; l < 2 && fits; l++) {
    fits = take(&size, states, sizeof(uint32_t), 8, &marks_at[l]) &&
           take(&size, states, sizeof(uint32_t), 8, &order_at[l]) &&
           take(&size, states * slots, sizeof(size_t), 8, &slots_at[l]);
  }
  fits = fits && take(&size, states + 1, sizeof(ink_pike_frame_t), 8, &stack_at) &&
         take(&size, slots, sizeof(size_t), 8, &path_at) && take(&size, slots, sizeof(size_t), 8, &best_at);
  if (!fits || size > limit) {
    return NK_ERR_MATCH_STACK_LIMIT_EXCEEDED;
  }
  uint8_t* block = NARAKU_XMALLOC(size);
  if (block == NULL) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  ink_pike_buffers_free(buf);
  for (int l = 0; l < 2; l++) {
    buf->marks[l] = (uint32_t*)(void*)(block + marks_at[l]);
    buf->order[l] = (uint32_t*)(void*)(block + order_at[l]);
    buf->slots[l] = (size_t*)(void*)(block + slots_at[l]);
    memset(buf->marks[l], 0, states * sizeof(uint32_t));
  }
  buf->stack = (ink_pike_frame_t*)(void*)(block + stack_at);
  buf->path = (size_t*)(void*)(block + path_at);
  buf->best = (size_t*)(void*)(block + best_at);
  buf->cap_states = states;
  buf->cap_slots = slots;
  buf->bytes = size;
  buf->stamp = 0;
  return NK_SUCCESS;
}

// A matching: its program, string and buffers, the number of the slots of a
// thread (those of the groups, then where it was tried from), the steps it
// took and their limit, of each list of the threads, its stamp and the
// number of its threads, and where the search is in the prefilter.
typedef struct {
  const ink_program_t* prog;
  const ink_nfa_state_t* states;
  ink_pike_buffers_t* buf;
  const uint8_t* str;
  size_t len;
  size_t begin_of_matching;
  nk_scheme_t s;
  bool ascii;
  size_t num_slots;
  size_t steps;
  size_t step_limit;
  uint32_t stamp[2];
  size_t count[2];
  ink_prefilter_cursor_t cursor;
} pike_t;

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
// of the path (`path` of the buffers), to the list `l` after its threads: in
// the order of the priority of the paths, those whose states are not in the
// list yet.
static nk_error_t add(pike_t* p, int l, uint32_t at, size_t pos) {
  ink_pike_buffers_t* b = p->buf;
  uint32_t* marks = b->marks[l];
  uint32_t stamp = p->stamp[l];
  size_t top = 0;
  b->stack[top++] = (ink_pike_frame_t){.state = at, .slot = 0, .value = 0};
  while (top > 0) {
    ink_pike_frame_t f = b->stack[--top];
    if (f.state == UINT32_MAX) {
      b->path[f.slot] = f.value;
      continue;
    }
    uint32_t s = f.state;
    bool goes_on = true;
    while (goes_on && marks[s] != stamp) {
      marks[s] = stamp;
      if (++p->steps > p->step_limit) {
        return NK_ERR_MATCH_STEP_LIMIT_EXCEEDED;
      }
      const ink_nfa_state_t* st = &p->states[s];
      switch ((ink_nfa_op_t)st->op) {
        case INK_NFA_CODE:
        case INK_NFA_SET:
        case INK_NFA_MATCH:
          b->order[l][p->count[l]++] = s;
          memcpy(b->slots[l] + (size_t)s * p->num_slots, b->path, p->num_slots * sizeof(size_t));
          goes_on = false;
          break;
        case INK_NFA_FAIL:
          goes_on = false;
          break;
        case INK_NFA_SPLIT:
          b->stack[top++] = (ink_pike_frame_t){.state = st->alt, .slot = 0, .value = 0};
          s = st->next;
          break;
        case INK_NFA_SAVE:
          b->stack[top++] = (ink_pike_frame_t){.state = UINT32_MAX, .slot = st->arg, .value = b->path[st->arg]};
          b->path[st->arg] = pos;
          s = st->next;
          break;
        default:
          goes_on = holds(p, st, pos);
          s = st->next;
          break;
      }
    }
  }
  return NK_SUCCESS;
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
  size_t line = ink_next_line(prog, p->s, p->ascii, p->str, p->len, pos);
  return line == SIZE_MAX ? SIZE_MAX : next_try(p, line);
}

nk_error_t ink_pike_search(
  const ink_program_t* prog,
  ink_pike_buffers_t* buf,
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
  nk_error_t err = reserve(buf, nfa->num_states, num_groups + 1, stack_limit);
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
    .num_slots = num_groups + 1,
    .steps = 0,
    .step_limit = step_limit,
    .stamp = {0, 0},
    .count = {0, 0},
  };
  // The position of the next try (`SIZE_MAX` for none). A position before
  // the current one was tried last: the next try is then the first position
  // from the current one that the prefilter lets through.
  size_t want = start;
  if (!anchored) {
    if (!ink_prefilter_begin(prog, len, &p.cursor)) {
      return NK_SUCCESS;
    }
    want = ink_prefilter_next(prog, s, p.ascii, str, len, start, begin_of_matching, &p.cursor);
    if (want == SIZE_MAX) {
      return NK_SUCCESS;
    }
  }
  int cur = 0;
  clear_list(&p, cur);
  size_t pos = want;
  for (;;) {
    // The thread tried from the position, after the others.
    if (!*matched) {
      if (want < pos) {
        want = next_try(&p, pos);
      }
      if (want == pos) {
        for (size_t i = 0; i < p.num_slots; i++) {
          buf->path[i] = INK_UNSET;
        }
        buf->path[0] = pos;
        buf->path[num_groups] = pos;
        if ((err = add(&p, cur, nfa->start, pos)) != NK_SUCCESS) {
          return err;
        }
        want = anchored ? SIZE_MAX : try_after(&p, pos);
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
    size_t clen = 0;
    bool valid = false;
    uint32_t code = pos < len ? read_valid(&p, pos, &clen, &valid) : 0;
    int next = 1 - cur;
    clear_list(&p, next);
    for (size_t i = 0; i < p.count[cur]; i++) {
      uint32_t at = buf->order[cur][i];
      const ink_nfa_state_t* st = &p.states[at];
      const size_t* slots = buf->slots[cur] + (size_t)at * p.num_slots;
      if (st->op == INK_NFA_MATCH) {
        memcpy(buf->best, slots, p.num_slots * sizeof(size_t));
        buf->best[1] = pos;
        *matched = true;
        break;
      }
      if (pos >= len) {
        continue;
      }
      bool reads = st->op == INK_NFA_CODE ? valid && code == st->arg : ink_set_has(&prog->sets[st->arg], code);
      if (reads) {
        memcpy(buf->path, slots, p.num_slots * sizeof(size_t));
        if ((err = add(&p, next, st->next, pos + clen)) != NK_SUCCESS) {
          return err;
        }
      }
    }
    if (pos >= len) {
      break;
    }
    cur = next;
    pos += clen;
  }
  if (*matched) {
    memcpy(match->captures, buf->best, num_groups * sizeof(size_t));
    match->tried_at = buf->best[num_groups];
  }
  return NK_SUCCESS;
}
