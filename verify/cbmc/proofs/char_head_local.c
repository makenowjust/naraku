/**
 * Proof of `nk_scheme_char_head` for the schemes whose head is decided by the
 * bytes near the position (UTF-8, WTF-8, CESU-8, Emacs-Mule, UTF-16, UTF-32,
 * WTF-16), for every length of the bytes up to 2^40 and every position: the
 * properties of the proof of all schemes (see char_head.c) that do not need
 * the forward scan from the start, and, for UTF-8 and WTF-8, the definition of
 * the head of the containing sequence.
 *
 * The harness runs only for these schemes (for the others, the head may need
 * the bytes back to the start, and only the bounded proof applies).
 */

#include "proof_common.h"

static bool is_cont(uint8_t b) {
  return b >= 0x80 && b <= 0xBF;
}

static size_t utf_8_declared(uint8_t b) {
  if (b >= 0xC2 && b <= 0xDF) {
    return 2;
  }
  if (b >= 0xE0 && b <= 0xEF) {
    return 3;
  }
  if (b >= 0xF0 && b <= 0xF4) {
    return 4;
  }
  return 1;
}

void harness(void) {
  PROOF_ASSERT(
    proof_has_flag(NK_SCHEME_FLAG_SELF_SYNC) || proof_has_flag(NK_SCHEME_FLAG_BACK_NEEDS_START),
    "the head of the scheme is decided near the position"
  );

  size_t n = nondet_size_t();
  __CPROVER_assume(n >= 1 && n <= ((size_t)1 << 40));
  uint8_t* p = proof_bytes(n);
  size_t pos = nondet_size_t();
  __CPROVER_assume(pos < n);

  size_t head = nk_scheme_char_head(PROOF_SCHEME, p, n, pos);

  PROOF_ASSERT(nk_scheme_char_head(PROOF_SCHEME, p, n, n) == n, "the end of the bytes is a head");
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

  if (PROOF_SCHEME == NK_SCHEME_UTF_8 || PROOF_SCHEME == NK_SCHEME_WTF_8) {
    // A head before the position is a first byte that declares a length
    // covering the position, with only continuation bytes after it; the
    // position is its own head when no such first byte is within 3 bytes
    // before it.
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
