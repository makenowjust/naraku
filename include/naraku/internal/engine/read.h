#ifndef NARAKU_INTERNAL_ENGINE_READ_H
#define NARAKU_INTERNAL_ENGINE_READ_H

#include <naraku/internal/engine/engine.h>
#include <naraku/scheme.h>

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

// An invalid character is read as the scheme reads it.
static inline uint32_t
ink_read_char(nk_scheme_t s, bool ascii, const uint8_t* str, size_t len, size_t pos, size_t* clen) {
  if (ascii && str[pos] < 0x80) {
    *clen = 1;
    return str[pos];
  }
  nk_char_t c =
    s == NK_SCHEME_UTF_8 ? nk_scheme_utf_8_next_inline(str + pos, len - pos) : nk_scheme_next(s, str + pos, len - pos);
  *clen = c.len;
  return c.code;
}

static inline uint32_t
ink_read_char_valid(nk_scheme_t s, bool ascii, const uint8_t* str, size_t len, size_t pos, size_t* clen, bool* valid) {
  if (ascii && str[pos] < 0x80) {
    *clen = 1;
    *valid = true;
    return str[pos];
  }
  nk_char_t c =
    s == NK_SCHEME_UTF_8 ? nk_scheme_utf_8_next_inline(str + pos, len - pos) : nk_scheme_next(s, str + pos, len - pos);
  *clen = c.len;
  *valid = c.status == NK_CHAR_VALID;
  return c.code;
}

static inline size_t ink_char_end(nk_scheme_t s, bool ascii, const uint8_t* str, size_t len, size_t pos) {
  size_t clen;
  ink_read_char(s, ascii, str, len, pos, &clen);
  return pos + clen;
}

// `pos` must be after 0.
static inline uint32_t
ink_char_before_at(nk_scheme_t s, bool ascii, const uint8_t* str, size_t len, size_t pos, size_t* head) {
  *head = nk_scheme_char_head_inline(s, str, len, pos - 1);
  size_t clen;
  return ink_read_char(s, ascii, str, len, *head, &clen);
}

static inline uint32_t ink_char_before(nk_scheme_t s, bool ascii, const uint8_t* str, size_t len, size_t pos) {
  size_t head;
  return ink_char_before_at(s, ascii, str, len, pos, &head);
}

static inline bool ink_end_string_loose(nk_scheme_t s, bool ascii, const uint8_t* str, size_t len, size_t pos) {
  size_t clen;
  return pos == len || (ink_read_char(s, ascii, str, len, pos, &clen) == INK_NEWLINE && pos + clen == len);
}

// The verifier checks that STR and STR_BACK have a nonempty literal.
static inline bool ink_str_matches(const uint8_t* str, const uint8_t* bytes, size_t n) {
  return str[0] == bytes[0] && (n <= 1 || memcmp(str + 1, bytes + 1, n - 1) == 0);
}

static inline bool ink_set_has(const ink_code_set_t* set, uint32_t c) {
  if (c < 0x80) {
    return (set->ascii[c >> 5] >> (c & 31)) & 1;
  }
  size_t lo = 0;
  size_t hi = set->num_ranges;
  while (lo < hi) {
    size_t mid = lo + (hi - lo) / 2;
    if (c < set->ranges[2 * mid]) {
      hi = mid;
    } else if (c > set->ranges[2 * mid + 1]) {
      lo = mid + 1;
    } else {
      return true;
    }
  }
  return false;
}

// An end of the string is not a word character.
static inline bool
ink_word_boundary(const ink_code_set_t* word, nk_scheme_t s, bool ascii, const uint8_t* str, size_t len, size_t pos) {
  bool before = pos > 0 && ink_set_has(word, ink_char_before(s, ascii, str, len, pos));
  size_t clen;
  bool after = pos < len && ink_set_has(word, ink_read_char(s, ascii, str, len, pos, &clen));
  return before != after;
}

static inline size_t ink_fold_code(const nk_encoding_t* enc, const ink_fold_t* fold, uint32_t c, uint32_t* out) {
  if (c < 0x80 && fold->ascii[c] != INK_FOLD_MULTI) {
    out[0] = fold->ascii[c];
    return 1;
  }
  size_t n = nk_encoding_fold(enc, fold->mode, fold->case_fold, c, out);
  if (n == 0) {
    // Not for the case foldings of a program, which the verifier checks.
    out[0] = c;
    n = 1;
  }
  return n;
}

static inline bool ink_codes_equal(const uint32_t* a, const uint32_t* b, size_t n) {
  for (size_t i = 0; i < n; i++) {
    if (a[i] != b[i]) {
      return false;
    }
  }
  return true;
}

// The end of what STR_FOLD at `pc` reads from `pos`, or SIZE_MAX if it fails.
static inline size_t ink_str_fold_end(
  const ink_program_body_t* prog,
  nk_scheme_t s,
  bool ascii,
  const ink_insn_t* pc,
  const uint8_t* str,
  size_t len,
  size_t pos
) {
  const ink_codes_t* target = &prog->fold_strs[ink_insn_slot(pc, INK_ARG_STR_FOLD_STR)];
  const ink_fold_t* fold = &prog->folds[ink_insn_slot(pc, INK_ARG_STR_FOLD_FOLD)];
  size_t k = 0;
  do {
    if (pos >= len) {
      return SIZE_MAX;
    }
    size_t clen;
    uint32_t folded[NK_MAX_FOLD_LEN];
    size_t n = ink_fold_code(prog->enc, fold, ink_read_char(s, ascii, str, len, pos, &clen), folded);
    if (n > target->len - k || !ink_codes_equal(target->codes + k, folded, n)) {
      return SIZE_MAX;
    }
    k += n;
    pos += clen;
  } while (k < target->len);
  return pos;
}

// A run of a LOOP_SET is read by a scan of its characters of ASCII, and one
// character at a time for `INK_LOOP_SCAN_GAP` bytes after the scan stops. In a long
// string, `ink_vm_run` also reads so at the start if the run is shorter than
// two characters, and `ink_vm_match_one_pass` the first `INK_LOOP_SCAN_INLINE`
// bytes. After a scan shorter than `INK_LOOP_SCAN_SHORT`, the next one is twice as
// far. The last `INK_LOOP_SCAN_MIN` bytes are not scanned again.
#define INK_LOOP_SCAN_GAP 8
#define INK_LOOP_SCAN_SHORT 16
#define INK_LOOP_SCAN_MIN 32
#define INK_LOOP_SCAN_INLINE 16

static inline size_t ink_loop_scan_next(size_t from, size_t found, size_t until, size_t len, size_t* gap) {
  if (len - found < INK_LOOP_SCAN_MIN) {
    return SIZE_MAX;
  }
  *gap = found < until && found - from < INK_LOOP_SCAN_SHORT ? 2 * *gap : INK_LOOP_SCAN_GAP;
  return found + *gap;
}

#endif
