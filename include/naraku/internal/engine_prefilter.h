#ifndef NARAKU_INTERNAL_ENGINE_PREFILTER_H
#define NARAKU_INTERNAL_ENGINE_PREFILTER_H

// The prefilters of the programs (`ink_prefilter_t`), for the searches of the
// engine (the virtual machine and the DFA): the positions from which a
// matching may succeed.

#include <naraku/internal/engine.h>
#include <naraku/internal/engine_bytes.h>
#include <naraku/internal/engine_read.h>
#include <naraku/scheme.h>

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

// Where a search is in the prefilter of its program: the positions that it
// may try (from `low` to `last`, by the lengths of the matches), and the
// first position at or after `needle_from` where the needle of the prefilter
// (`INK_PREFILTER_LITERAL`, `INK_PREFILTER_SETS` or
// `INK_PREFILTER_LITERALS`) is, `needle_at`
// (`SIZE_MAX` for none; `needle_from` is `SIZE_MAX` before the first), with
// the last position from which it is at the least distance or more,
// `needle_limit` (`SIZE_MAX` before the first).
typedef struct {
  size_t low;
  size_t last;
  size_t needle_from;
  size_t needle_at;
  size_t needle_limit;
} ink_prefilter_cursor_t;

// The first position at or after `from` of the string of `len` bytes where
// the needle of the prefilter of `prog` is, or `SIZE_MAX` for none (by the
// bytes alone: it may not be a boundary of the characters).
static inline size_t ink_needle_find(const ink_program_t* prog, const uint8_t* str, size_t len, size_t from) {
  const ink_prefilter_t* pf = &prog->prefilter;
  const ink_bytes_t* s = &prog->strs[pf->str];
  size_t at = from;
  if (pf->kind == INK_PREFILTER_LITERAL) {
    size_t n = s->len;
    if (at > len || len - at < n) {
      return SIZE_MAX;
    }
    // The positions from which the literal fits in the string.
    size_t end = len - n + 1;
    size_t k1 = pf->offset;
    size_t k2 = pf->offset2;
    uint8_t b1 = s->bytes[k1];
    uint8_t b2 = s->bytes[k2];
    // The searches for the pair, by the first byte where it is rare, go on
    // with one state past the positions of the pair that the literal is not
    // at.
    ink_pair_scan_t scan = ink_pair_scan_begin(at);
    while (at < end) {
      if (k1 == k2) {
        const uint8_t* found = memchr(str + at + k1, b1, end - at);
        if (found == NULL) {
          break;
        }
        at = (size_t)(found - str) - k1;
      } else {
        at = ink_find_pair_adaptive(&scan, str, at, end, k1, b1, k2, b2);
        if (at == end) {
          break;
        }
      }
      if (memcmp(str + at, s->bytes, n) == 0) {
        return at;
      }
      at++;
    }
    return SIZE_MAX;
  }
  if (pf->kind == INK_PREFILTER_LITERALS) {
    return ink_teddy_find(&prog->prefilter_teddy, s->bytes, str, len, from);
  }
  // INK_PREFILTER_SETS
  size_t n = s->len / 32;
  const uint8_t* sets = s->bytes;
  while (at <= len && len - at >= n) {
    size_t i = 0;
    while (i < n && ((sets[32 * i + (str[at + i] >> 3)] >> (str[at + i] & 7)) & 1) != 0) {
      i++;
    }
    if (i == n) {
      return at;
    }
    if (len - at == n) {
      break;
    }
    at += prog->prefilter_shift[str[at + n]];
  }
  return SIZE_MAX;
}

// The first position at or after `from` where the needle is, by the one
// found last if it is still the first (see `ink_prefilter_cursor_t`).
static inline size_t
ink_needle_after(const ink_program_t* prog, ink_prefilter_cursor_t* cur, const uint8_t* str, size_t len, size_t from) {
  if (cur->needle_from == SIZE_MAX || from < cur->needle_from || from > cur->needle_at) {
    cur->needle_from = from;
    cur->needle_at = ink_needle_find(prog, str, len, from);
    cur->needle_limit = cur->needle_at == SIZE_MAX ? 0 : cur->needle_at - prog->prefilter.min_distance;
  }
  return cur->needle_at;
}

// How far back from a position a search looks for a byte that begins a
// character wherever it is, to find the boundaries from there.
#define INK_BOUNDARY_LOOKBACK 64

// The first position at or after `at` (at most `len`) whose byte the table
// of the prefilter of `prog` lets through, or `len`: by a search of the
// bytes if the table lets through at most 3.
static inline size_t ink_table_skip(const ink_program_t* prog, const uint8_t* str, size_t len, size_t at) {
  if (at >= len) {
    return at;
  }
  const uint8_t* bytes = prog->prefilter_bytes;
  switch (prog->prefilter_num_bytes) {
    case 0:
      return len;
    case 1:
    {
      const uint8_t* found = memchr(str + at, bytes[0], len - at);
      return found == NULL ? len : (size_t)(found - str);
    }
    case 2:
      return ink_find_byte2(str, len, at, bytes[0], bytes[1]);
    case 3:
      return ink_find_byte3(str, len, at, bytes[0], bytes[1], bytes[2]);
    default:
      break;
  }
  const uint8_t* table = prog->prefilter_table;
  while (at < len && table[str[at]] == 0) {
    at++;
  }
  return at;
}

// The first boundary of the characters at or after `at`, from `known`, a
// boundary at or before it: from a byte that begins a character wherever it
// is, if one is near before `at`.
static inline size_t ink_boundary_from(
  const ink_program_t* prog,
  nk_scheme_t s,
  bool ascii,
  const uint8_t* str,
  size_t len,
  size_t known,
  size_t at
) {
  if (at >= len) {
    return len;
  }
  if (prog->heads[str[at]]) {
    return at;
  }
  size_t lo = at - known > INK_BOUNDARY_LOOKBACK ? at - INK_BOUNDARY_LOOKBACK : known;
  for (size_t i = at; i > lo; i--) {
    if (prog->heads[str[i - 1]]) {
      known = i - 1;
      break;
    }
  }
  while (known < at) {
    known = ink_char_end(s, ascii, str, len, known);
  }
  return known;
}

// Whether a line begins at `at` (a boundary), as `^`: a newline that ends
// the string begins none.
static inline bool
ink_line_head_at(const ink_program_t* prog, nk_scheme_t s, bool ascii, const uint8_t* str, size_t len, size_t at) {
  if (at == 0) {
    return true;
  }
  if (at == len) {
    return false;
  }
  return prog->newline_byte ? str[at - 1] == '\n' : ink_char_before(s, ascii, str, len, at) == INK_NEWLINE;
}

// The position after the first newline at or after `at` (a boundary), or
// `SIZE_MAX` for none.
static inline size_t ink_next_line(
  const ink_program_t* prog,
  nk_scheme_t s,
  bool ascii,
  const uint8_t* str,
  size_t len,
  size_t at
) {
  if (prog->newline_byte) {
    const uint8_t* found = at < len ? memchr(str + at, '\n', len - at) : NULL;
    return found == NULL ? SIZE_MAX : (size_t)(found - str) + 1;
  }
  while (at < len) {
    size_t clen;
    uint32_t c = ink_read_char(s, ascii, str, len, at, &clen);
    at += clen;
    if (c == INK_NEWLINE) {
      return at;
    }
  }
  return SIZE_MAX;
}

// With `INK_PREFILTER_LOOP_BEFORE_NEEDLE`, the first position at or after
// `at` from which the matching may succeed by the needle at `found` (the
// first at or after `at` at the least distance) or after it: the beginning
// of the run of the bytes that the table lets through up to the needle.
// Without the flag, `at`.
static inline size_t ink_loop_run_start(const ink_program_t* prog, const uint8_t* str, size_t at, size_t found) {
  if ((prog->prefilter.flags & INK_PREFILTER_LOOP_BEFORE_NEEDLE) == 0) {
    return at;
  }
  size_t run = found;
  while (run > at && prog->prefilter_table[str[run - 1]] != 0) {
    run--;
  }
  return run;
}

// `ink_prefilter_next` for `INK_SEARCH_NEXT_TABLE` and `INK_SEARCH_NEXT_NEEDLE`:
// the first byte that the table lets through, then the boundary at or after
// it, and the needle somewhere after it at its least distance.
static inline size_t ink_prefilter_next_table(
  const ink_program_t* prog,
  nk_scheme_t s,
  bool ascii,
  const uint8_t* str,
  size_t len,
  size_t pos,
  ink_prefilter_cursor_t* cur
) {
  const uint8_t* table = prog->prefilter_table;
  size_t known = pos;
  size_t at = pos < cur->low ? cur->low : pos;
  for (;;) {
    at = ink_table_skip(prog, str, len, at);
    if (at > cur->last) {
      return SIZE_MAX;
    }
    if (at == len) {
      if (table[INK_PEEK_SIZE - 1] == 0) {
        return SIZE_MAX;
      }
    } else if (!prog->heads[str[at]]) {
      // The table lets through the byte, so it is 1 for a byte that begins
      // a character wherever it is (`heads`).
      known = ink_boundary_from(prog, s, ascii, str, len, known, at);
      if (known != at) {
        at = known;
        continue;
      }
    }
    if (prog->search_next == INK_SEARCH_NEXT_NEEDLE) {
      uint32_t min = prog->prefilter.min_distance;
      size_t found = min > len - at ? SIZE_MAX : ink_needle_after(prog, cur, str, len, at + min);
      if (found == SIZE_MAX) {
        return SIZE_MAX;
      }
      size_t run = ink_loop_run_start(prog, str, at, found);
      if (run != at) {
        at = run;
        continue;
      }
    }
    return at;
  }
}

// The first boundary of the characters at or after `pos` (a boundary) of the
// string of `len` bytes from which the matching by `prog` may succeed by its
// prefilter, or `SIZE_MAX` for none. `\G` matches at `begin`.
static inline size_t ink_prefilter_next(
  const ink_program_t* prog,
  nk_scheme_t s,
  bool ascii,
  const uint8_t* str,
  size_t len,
  size_t pos,
  size_t begin,
  ink_prefilter_cursor_t* cur
) {
  if (prog->search_next == INK_SEARCH_NEXT_TABLE || prog->search_next == INK_SEARCH_NEXT_NEEDLE) {
    return ink_prefilter_next_table(prog, s, ascii, str, len, pos, cur);
  }
  const ink_prefilter_t* pf = &prog->prefilter;
  size_t limit = SIZE_MAX;
  bool needle = false;
  switch (pf->kind) {
    case INK_PREFILTER_NONE:
      break;
    case INK_PREFILTER_BEGIN_STRING:
      limit = 0;
      break;
    case INK_PREFILTER_BEGIN_MATCHING:
      // A search from after `begin` fails; one from before it is not cut.
      limit = begin;
      break;
    case INK_PREFILTER_LITERAL:
    case INK_PREFILTER_SETS:
    case INK_PREFILTER_LITERALS:
      needle = true;
      break;
  }
  size_t known = pos;
  size_t at = pos < cur->low ? cur->low : pos;
  // Each check either lets `at` through or moves it on.
  for (;;) {
    if (at > cur->last || at > limit) {
      return SIZE_MAX;
    }
    if (needle) {
      if (pf->min_distance > len - at) {
        return SIZE_MAX;
      }
      size_t found = ink_needle_after(prog, cur, str, len, at + pf->min_distance);
      if (found == SIZE_MAX) {
        return SIZE_MAX;
      }
      if (pf->max_distance != INK_PREFILTER_NO_BOUND && found - at > pf->max_distance) {
        at = found - pf->max_distance;
        continue;
      }
      size_t run = ink_loop_run_start(prog, str, at, found);
      if (run != at) {
        at = run;
        continue;
      }
    }
    if (prog->prefilter_table[at < len ? str[at] : INK_PEEK_SIZE - 1] == 0) {
      at = ink_table_skip(prog, str, len, at + 1);
      if (at == len && prog->prefilter_table[INK_PEEK_SIZE - 1] == 0) {
        return SIZE_MAX;
      }
      continue;
    }
    size_t boundary = ink_boundary_from(prog, s, ascii, str, len, known, at);
    known = boundary;
    if (boundary != at) {
      at = boundary;
      continue;
    }
    if ((pf->flags & INK_PREFILTER_LINE_HEAD) != 0 && !ink_line_head_at(prog, s, ascii, str, len, at)) {
      at = ink_next_line(prog, s, ascii, str, len, at);
      if (at == SIZE_MAX) {
        return SIZE_MAX;
      }
      known = at;
      continue;
    }
    return at;
  }
}

// The first boundary at or after `pos` (a boundary) from which the next try
// of a search may begin, as the virtual machine goes on after a try that
// fails (`search_next` of `prog`, but `INK_SEARCH_NEXT_SKIP`), or `SIZE_MAX`
// for none: `pos` itself if the table of the prefilter lets it through and
// the needle found last is still after it, otherwise by the prefilter. The
// automata, which go on from any position, take a position that may fail,
// but never pass one from which the matching may succeed.
static inline size_t ink_prefilter_next_try(
  const ink_program_t* prog,
  nk_scheme_t s,
  bool ascii,
  const uint8_t* str,
  size_t len,
  size_t pos,
  size_t begin,
  ink_prefilter_cursor_t* cur
) {
  uint8_t next = prog->search_next;
  if (
    next == INK_SEARCH_NEXT_PREFILTER || prog->prefilter_table[pos < len ? str[pos] : INK_PEEK_SIZE - 1] == 0 ||
    pos > cur->needle_limit
  ) {
    return next == INK_SEARCH_NEXT_PREFILTER ? ink_prefilter_next(prog, s, ascii, str, len, pos, begin, cur)
                                             : ink_prefilter_next_table(prog, s, ascii, str, len, pos, cur);
  }
  return pos > cur->last ? SIZE_MAX : pos;
}

// Begins the prefilter of a search of the string of `len` bytes (see
// `ink_prefilter_cursor_t`): false if no match is long enough for it.
static inline bool ink_prefilter_begin(const ink_program_t* prog, size_t len, ink_prefilter_cursor_t* cur) {
  const ink_prefilter_t* pf = &prog->prefilter;
  if (len < pf->min_len) {
    return false;
  }
  cur->last = len - pf->min_len;
  cur->low = pf->max_to_end != INK_PREFILTER_NO_BOUND && len > pf->max_to_end ? len - pf->max_to_end : 0;
  cur->needle_from = SIZE_MAX;
  cur->needle_at = SIZE_MAX;
  cur->needle_limit = SIZE_MAX;
  return true;
}

#endif
