/**
 * Proof of `nk_scheme_char_head`, for every position and every content of the
 * bytes up to `PROOF_BOUND` bytes.
 *
 * For all schemes:
 *
 * - the end of the bytes is always a head, and a head is at most the position
 *   and less than the maximum length of a character before it;
 * - the containing sequence covers every position from its head to the
 *   position (so the head of the head is itself);
 * - a byte that cannot be a non-first byte is its own head;
 * - on valid bytes, the head is the start of the character of the forward scan
 *   with `nk_scheme_next` that covers the position.
 *
 * On broken bytes, the head of the containing sequence by the definition of
 * the scheme (see `expected_head`).
 */

#include "proof_common.h"

static bool is_cont(uint8_t b) {
  return b >= 0x80 && b <= 0xBF;
}

// The length a UTF-8 first byte declares, valid or not (1 for a byte that is
// not a first byte; 0xC0, 0xC1 and 0xF5..0xFF are never first bytes). CESU-8
// has no 4-byte sequences.
static size_t utf_8_declared(uint8_t b) {
  if (b >= 0xC2 && b <= 0xDF) {
    return 2;
  }
  if (b >= 0xE0 && b <= 0xEF) {
    return 3;
  }
  if (b >= 0xF0 && b <= 0xF4 && PROOF_SCHEME != NK_SCHEME_CESU_8) {
    return 4;
  }
  return 1;
}

// UTF-8: the first byte at most 3 bytes back, with only continuation bytes
// after it up to `pos`, whose declared length covers `pos`; otherwise `pos`.
// (Written as the search for that byte; the harness also checks the result
// declaratively.)
static size_t utf_8_containing_head(const uint8_t* p, size_t pos) {
  for (size_t k = 1; k <= 3 && k <= pos; k++) {
    size_t q = pos - k;
    if (!is_cont(p[q + 1])) {
      return pos;
    }
    if (!is_cont(p[q])) {
      return q + utf_8_declared(p[q]) > pos ? q : pos;
    }
  }
  return pos;
}

// The head of the step that covers `pos` in the forward walk from the start,
// where a step is a valid character or the maximal invalid subpart (the rest
// of the bytes for an incomplete character at the end).
static size_t walk_head(const uint8_t* p, size_t n, size_t pos) {
  size_t i = 0;
  while (i < n) {
    nk_char_t r = nk_scheme_next(PROOF_SCHEME, p + i, n - i);
    size_t len = r.status == NK_CHAR_VALID ? r.len : nk_scheme_invalid_span(PROOF_SCHEME, p + i, n - i);
    if (pos < i + len) {
      return i;
    }
    i += len;
  }
  return n;
}

static uint32_t unit16(const uint8_t* p, size_t i) {
  bool big = PROOF_SCHEME == NK_SCHEME_UTF_16BE || PROOF_SCHEME == NK_SCHEME_WTF_16BE;
  return big ? ((uint32_t)p[i] << 8) | p[i + 1] : ((uint32_t)p[i + 1] << 8) | p[i];
}

// UTF-16 and WTF-16: the code units from the start, where a high surrogate and
// a low surrogate after it are one sequence (a byte left at the end is its own
// sequence).
static size_t utf_16_pairing_head(const uint8_t* p, size_t n, size_t pos) {
  size_t i = 0;
  while (i < n) {
    size_t len;
    if (n - i < 2) {
      len = n - i;
    } else if (
      n - i >= 4 && unit16(p, i) >= 0xD800 && unit16(p, i) <= 0xDBFF && unit16(p, i + 2) >= 0xDC00 &&
      unit16(p, i + 2) <= 0xDFFF
    ) {
      len = 4;
    } else {
      len = 2;
    }
    if (pos < i + len) {
      return i;
    }
    i += len;
  }
  return n;
}

// CESU-8: as UTF-8 (without 4-byte sequences), and the 3 bytes of a low
// surrogate (ED B0..BF and a continuation byte) are covered by the 3 bytes of
// a high surrogate just before them (ED A0..AF and a continuation byte).
static size_t cesu_8_head(const uint8_t* p, size_t n, size_t pos) {
  size_t q = utf_8_containing_head(p, pos);
  bool low = q + 3 <= n && p[q] == 0xED && p[q + 1] >= 0xB0 && p[q + 1] <= 0xBF && is_cont(p[q + 2]);
  bool high_before = q >= 3 && p[q - 3] == 0xED && p[q - 2] >= 0xA0 && p[q - 2] <= 0xAF && is_cont(p[q - 1]);
  return low && high_before ? q - 3 : q;
}

static size_t expected_head(const uint8_t* p, size_t n, size_t pos) {
  switch (PROOF_SCHEME) {
    case NK_SCHEME_UTF_8:
    case NK_SCHEME_WTF_8:
      return utf_8_containing_head(p, pos);
    case NK_SCHEME_CESU_8:
      return cesu_8_head(p, n, pos);
    case NK_SCHEME_UTF_16LE:
    case NK_SCHEME_UTF_16BE:
    case NK_SCHEME_WTF_16LE:
    case NK_SCHEME_WTF_16BE:
      return utf_16_pairing_head(p, n, pos);
    case NK_SCHEME_UTF_32LE:
    case NK_SCHEME_UTF_32BE:
      return pos - pos % 4;
    case NK_SCHEME_SINGLE_BYTE:
    case NK_SCHEME_US_ASCII:
      return pos;
    default:
      return walk_head(p, n, pos);
  }
}

void harness(void) {
  size_t n = nondet_size_t();
  __CPROVER_assume(n <= PROOF_BOUND);
  uint8_t* p = proof_bounded_bytes(n);
  size_t pos = nondet_size_t();
  __CPROVER_assume(pos <= n);

  size_t head = nk_scheme_char_head(PROOF_SCHEME, p, n, pos);

  if (pos == n) {
    PROOF_ASSERT(head == n, "the end of the bytes is a head");
    return;
  }
  PROOF_ASSERT(head <= pos, "the head is at most the position");
  PROOF_ASSERT(pos - head < proof_info()->max_len, "the head is less than the maximum length before the position");

  size_t between = nondet_size_t();
  __CPROVER_assume(between >= head && between <= pos);
  PROOF_ASSERT(
    nk_scheme_char_head(PROOF_SCHEME, p, n, between) == head,
    "the containing sequence covers every position from its head to the position"
  );

  if (!nk_scheme_can_be_non_first_byte(PROOF_SCHEME, p[pos])) {
    PROOF_ASSERT(head == pos, "a byte that cannot be a non-first byte is its own head");
  }

  proof_walk_t w;
  proof_walk(p, n, &w);
  if (w.first_invalid == n) {
    PROOF_ASSERT(head == w.heads[pos], "on valid bytes, the head is the start of the character of the forward scan");
  } else {
    PROOF_ASSERT(head == expected_head(p, n, pos), "on broken bytes, the head of the containing sequence");
  }

  if (PROOF_SCHEME == NK_SCHEME_UTF_8 || PROOF_SCHEME == NK_SCHEME_WTF_8) {
    // The definition of UTF-8 declaratively: a head before the position is a
    // first byte that declares a length covering the position, with only
    // continuation bytes after it; the position is its own head when no such
    // first byte is within 3 bytes before it.
    if (head < pos) {
      PROOF_ASSERT(!is_cont(p[head]) && head + utf_8_declared(p[head]) > pos, "a head before the position covers it");
      size_t i = nondet_size_t();
      if (i > head && i <= pos) {
        PROOF_ASSERT(is_cont(p[i]), "only continuation bytes follow the head up to the position");
      }
    } else {
      size_t q = nondet_size_t();
      if (q < pos && pos - q <= 3 && !is_cont(p[q])) {
        bool conts = true;
        for (size_t i = q + 1; i <= pos; i++) {
          conts = conts && is_cont(p[i]);
        }
        PROOF_ASSERT(
          !conts || q + utf_8_declared(p[q]) <= pos,
          "no first byte within 3 bytes before covers the position"
        );
      }
    }
  }
}
