// The earliest ends of the matches of X of the absence operators
// (`ink_absence_cache_t`), kept for the searches on a string with the memo
// table. The earliest end from a position i is the least of the ends of the
// matches of X from i (there is none if X does not match from i). `(?~X)`
// entered at a position p reads the ranges from p before the nearest end
// from p: the nearest end of a match of X from p or after it, that is, the
// least of the earliest ends from the positions from p on.
//
// The cache has the positions of a range, each read once (`ABSENCE_STEP`
// reads X from it every way), and keeps those whose earliest ends are less
// than those of all the positions after them in the range: their positions
// and their earliest ends grow. So the nearest end from a position p in the
// range is the earliest end from the first kept position at p or after it,
// if that end is at most the end of the range (a match from a position
// after the range ends after it); otherwise the range grows to the next
// position. Entering the operator at a position p before the range makes
// the range grow to it: the positions from p up to the range are read in
// their order, then joined before the range from the last one, and each is
// kept if its earliest end is less than that of the first of the kept
// positions.
//
// The range grows, and each position is read once in a search (and in the
// searches again on the string), so that the time is linear in the length
// of the string, when reading X from a position takes a time bounded by the
// pattern. The positions are those that the matching steps through from
// where the range began; an entry at a position that is not one of them (in
// an invalid character) begins the range again.

#include <naraku/internal/allocator.h>
#include <naraku/internal/engine_memo.h>

#include <string.h>

// Grows `*items` (`*cap` items of `size` bytes) to hold `need` items, within
// the limit of the memo table. On failure, sets `*err` if the program keeps
// the memo table (or the allocation failed), and returns false.
static bool absence_grow(
  ink_matching_state_t* state,
  const ink_program_t* prog,
  void** items,
  size_t* cap,
  size_t need,
  size_t size,
  nk_error_t* err
) {
  if (need <= *cap) {
    return true;
  }
  size_t new_cap = *cap < SIZE_MAX / 4 ? 2 * *cap + 16 : SIZE_MAX / 2;
  if (new_cap < need) {
    new_cap = need;
  }
  if (new_cap > SIZE_MAX / size) {
    *err = prog->memo_keeps ? NK_ERR_MATCH_MEMO_LIMIT_EXCEEDED : NK_SUCCESS;
    return false;
  }
  size_t added = (new_cap - *cap) * size;
  if (added > state->memo.limit || state->memo.bytes > state->memo.limit - added) {
    *err = prog->memo_keeps ? NK_ERR_MATCH_MEMO_LIMIT_EXCEEDED : NK_SUCCESS;
    return false;
  }
  void* grown = NARAKU_XREALLOC_SIZED(*items, new_cap * size, *cap * size);
  if (grown == NULL) {
    *err = NK_ERR_MEMORY_ALLOCATION_FAILED;
    return false;
  }
  *items = grown;
  *cap = new_cap;
  state->memo.bytes += added;
  return true;
}

static bool absence_bit(const ink_absence_cache_t* c, size_t pos) {
  return (c->bits[pos >> 6] >> (pos & 63)) & 1;
}

static void absence_set_bit(ink_absence_cache_t* c, size_t pos) {
  c->bits[pos >> 6] |= UINT64_C(1) << (pos & 63);
}

// Begins the range again at `pos`, of the string of `len` bytes.
static void absence_restart(ink_absence_cache_t* c, size_t len, size_t pos) {
  if (c->from < c->to) {
    size_t last = (c->to - 1 > len ? len : c->to - 1) >> 6;
    for (size_t w = c->from >> 6; w <= last; w++) {
      c->bits[w] = 0;
    }
  }
  c->count = 0;
  c->head = c->entries_cap / 2;
  c->from = pos;
  c->to = pos;
  c->growing_left = false;
  c->left_count = 0;
}

// Makes room for an entry before the first (`front`) or after the last.
static bool absence_reserve(
  ink_matching_state_t* state,
  const ink_program_t* prog,
  ink_absence_cache_t* c,
  bool front,
  nk_error_t* err
) {
  if (front ? c->head > 0 : c->head + c->count < c->entries_cap) {
    return true;
  }
  if (c->count > c->entries_cap / 2 || c->entries_cap - c->count < 2) {
    void* items = c->entries;
    if (!absence_grow(state, prog, &items, &c->entries_cap, c->entries_cap + 1, sizeof(ink_absence_entry_t), err)) {
      return false;
    }
    c->entries = items;
  }
  size_t head = (c->entries_cap - c->count) / 2;
  memmove(c->entries + head, c->entries + c->head, c->count * sizeof(ink_absence_entry_t));
  c->head = head;
  return true;
}

// The cache of the absence operator `k`, made for the string of `len` bytes
// if it is not (the range begins at `pos`), or NULL.
static ink_absence_cache_t* absence_cache(
  ink_matching_state_t* state,
  const ink_program_t* prog,
  uint32_t k,
  size_t len,
  size_t pos,
  nk_error_t* err
) {
  if (state->memo.absences_cap < prog->num_absences) {
    size_t cap = state->memo.absences_cap;
    void* items = state->memo.absences;
    if (!absence_grow(state, prog, &items, &cap, prog->num_absences, sizeof(ink_absence_cache_t), err)) {
      return NULL;
    }
    state->memo.absences = items;
    memset(
      state->memo.absences + state->memo.absences_cap,
      0,
      (cap - state->memo.absences_cap) * sizeof(ink_absence_cache_t)
    );
    state->memo.absences_cap = cap;
  }
  ink_absence_cache_t* c = &state->memo.absences[k];
  if (!c->active) {
    size_t words = (len >> 6) + 1;
    void* bits = c->bits;
    if (!absence_grow(state, prog, &bits, &c->bits_cap, words, sizeof(uint64_t), err)) {
      return NULL;
    }
    c->bits = bits;
    memset(c->bits, 0, words * sizeof(uint64_t));
    c->active = true;
    c->off = false;
    c->from = 0;
    c->to = 0;
    absence_restart(c, len, pos);
  }
  return c->off ? NULL : c;
}

ink_absence_result_t ink_absence_resolve(
  ink_matching_state_t* state,
  const ink_program_t* prog,
  uint32_t k,
  size_t len,
  size_t entered,
  size_t* at,
  size_t* end,
  nk_error_t* err
) {
  ink_absence_cache_t* c = absence_cache(state, prog, k, len, entered, err);
  if (c == NULL) {
    return INK_ABSENCE_OFF;
  }
  for (;;) {
    if (c->growing_left) {
      if (c->left_next < c->from) {
        *at = c->left_next;
        return INK_ABSENCE_READ;
      }
      if (c->left_next > c->from) {
        absence_restart(c, len, entered);
        continue;
      }
      for (size_t j = c->left_count; j-- > 0;) {
        ink_absence_entry_t e = c->left[j];
        absence_set_bit(c, e.pos);
        if (c->count == 0 || e.end < c->entries[c->head].end) {
          if (!absence_reserve(state, prog, c, true, err)) {
            c->off = true;
            return INK_ABSENCE_OFF;
          }
          c->entries[--c->head] = e;
          c->count++;
        }
      }
      c->from = c->left[0].pos;
      c->growing_left = false;
      c->left_count = 0;
      continue;
    }
    if (entered < c->from) {
      c->growing_left = true;
      c->left_next = entered;
      c->left_count = 0;
      continue;
    }
    if (entered >= c->to) {
      if (c->to > len) {
        // Not reached: the range is to the end of the string.
        c->off = true;
        return INK_ABSENCE_OFF;
      }
      *at = c->to;
      return INK_ABSENCE_READ;
    }
    if (!absence_bit(c, entered)) {
      absence_restart(c, len, entered);
      continue;
    }
    size_t lo = c->head;
    size_t hi = c->head + c->count;
    while (lo < hi) {
      size_t mid = lo + (hi - lo) / 2;
      if (c->entries[mid].pos < entered) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    size_t nearest = lo < c->head + c->count ? c->entries[lo].end : INK_UNSET;
    if (c->to > len || (nearest != INK_UNSET && nearest <= c->to)) {
      *end = nearest;
      return INK_ABSENCE_END;
    }
    *at = c->to;
    return INK_ABSENCE_READ;
  }
}

nk_error_t ink_absence_record(
  ink_matching_state_t* state,
  const ink_program_t* prog,
  uint32_t k,
  size_t at,
  size_t end,
  size_t next
) {
  nk_error_t err = NK_SUCCESS;
  if (k >= state->memo.absences_cap) {
    return NK_SUCCESS;
  }
  ink_absence_cache_t* c = &state->memo.absences[k];
  if (!c->active || c->off) {
    return NK_SUCCESS;
  }
  if (c->growing_left) {
    if (at != c->left_next) {
      c->off = true;
      return NK_SUCCESS;
    }
    void* items = c->left;
    if (!absence_grow(state, prog, &items, &c->left_cap, c->left_count + 1, sizeof(ink_absence_entry_t), &err)) {
      c->off = true;
      return err;
    }
    c->left = items;
    c->left[c->left_count++] = (ink_absence_entry_t){at, end};
    c->left_next = next;
    return NK_SUCCESS;
  }
  if (at != c->to) {
    c->off = true;
    return NK_SUCCESS;
  }
  while (c->count > 0 && c->entries[c->head + c->count - 1].end >= end) {
    c->count--;
  }
  if (!absence_reserve(state, prog, c, false, &err)) {
    c->off = true;
    return err;
  }
  c->entries[c->head + c->count++] = (ink_absence_entry_t){at, end};
  absence_set_bit(c, at);
  c->to = next;
  return NK_SUCCESS;
}

size_t ink_absence_last_before(const ink_matching_state_t* state, uint32_t k, size_t entered, size_t end) {
  const ink_absence_cache_t* c = &state->memo.absences[k];
  for (size_t pos = end; pos-- > entered;) {
    if (absence_bit(c, pos)) {
      return pos;
    }
  }
  return entered;
}

void ink_absence_clear(ink_matching_state_t* state) {
  for (size_t k = 0; k < state->memo.absences_cap; k++) {
    state->memo.absences[k].active = false;
  }
}

size_t ink_absence_bytes(const ink_matching_state_t* state) {
  size_t bytes = state->memo.absences_cap * sizeof(ink_absence_cache_t);
  for (size_t k = 0; k < state->memo.absences_cap; k++) {
    const ink_absence_cache_t* c = &state->memo.absences[k];
    bytes += (c->entries_cap + c->left_cap) * sizeof(ink_absence_entry_t) + c->bits_cap * sizeof(uint64_t);
  }
  return bytes;
}

void ink_absence_free(ink_matching_state_t* state) {
  for (size_t k = 0; k < state->memo.absences_cap; k++) {
    ink_absence_cache_t* c = &state->memo.absences[k];
    NARAKU_XFREE_SIZED(c->entries, c->entries_cap * sizeof(ink_absence_entry_t));
    NARAKU_XFREE_SIZED(c->left, c->left_cap * sizeof(ink_absence_entry_t));
    NARAKU_XFREE_SIZED(c->bits, c->bits_cap * sizeof(uint64_t));
  }
  NARAKU_XFREE_SIZED(state->memo.absences, state->memo.absences_cap * sizeof(ink_absence_cache_t));
  state->memo.absences = NULL;
  state->memo.absences_cap = 0;
}
