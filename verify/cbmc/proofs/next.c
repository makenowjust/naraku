/**
 * Proof of `nk_scheme_next`, for every length `n >= 1` of the remaining bytes
 * and every content of the bytes.
 *
 * Only the first `min(n, lookahead)` bytes exist as an object (see
 * `proof_lookahead`): a read beyond them would be reported as an
 * out-of-bounds read. So the proof also shows that the function reads nothing
 * else, and its result for a longer `n` is the result for the window.
 */

#include <string.h>

#include "proof_common.h"

void harness(void) {
  const nk_scheme_info_t* info = proof_info();
  size_t n = nondet_size_t();
  __CPROVER_assume(n >= 1);
  size_t window = proof_min(n, proof_lookahead());
  uint8_t* p = proof_bytes(window);

  nk_char_t r = nk_scheme_next(PROOF_SCHEME, p, n);

  PROOF_ASSERT(r.len >= 1 && r.len <= n, "the advance is at least 1 and at most the remaining bytes");
  PROOF_ASSERT(r.len <= info->max_len, "the advance is at most the maximum length of a character");
  PROOF_ASSERT(r.status <= NK_CHAR_INCOMPLETE, "the status is a value of nk_char_status_t");
  PROOF_ASSERT(
    proof_char_equal(r, nk_scheme_next(PROOF_SCHEME, p, window)),
    "the result depends only on the bytes of the window"
  );

  if (r.status == NK_CHAR_VALID) {
    PROOF_ASSERT(r.missing == 0, "a valid character has no missing bytes");
    PROOF_ASSERT(r.len >= info->min_len, "a valid character is at least the minimum length");
    if (proof_has_flag(NK_SCHEME_FLAG_FIXED_WIDTH)) {
      PROOF_ASSERT(r.len == info->min_len, "a character of a fixed-width scheme has the fixed width");
    }
    PROOF_ASSERT(
      proof_char_equal(r, nk_scheme_next(PROOF_SCHEME, p, r.len)),
      "a valid character is the same without the bytes after it"
    );

    // The proper prefixes of a valid character are incomplete characters. Not
    // in WTF-16, where a high surrogate alone is a character, so the first
    // code unit of a surrogate pair is a valid character by itself.
    if (PROOF_SCHEME != NK_SCHEME_WTF_16LE && PROOF_SCHEME != NK_SCHEME_WTF_16BE) {
      size_t k = nondet_size_t();
      if (k >= 1 && k < r.len) {
        PROOF_ASSERT(
          nk_scheme_next(PROOF_SCHEME, p, k).status == NK_CHAR_INCOMPLETE,
          "a proper prefix of a valid character is incomplete"
        );
      }
    }

    // The code.
    if (proof_has_flag(NK_SCHEME_FLAG_UNICODE_CODES)) {
      PROOF_ASSERT(r.code <= 0x10FFFF, "a code point is at most U+10FFFF");
      bool wtf =
        PROOF_SCHEME == NK_SCHEME_WTF_8 || PROOF_SCHEME == NK_SCHEME_WTF_16LE || PROOF_SCHEME == NK_SCHEME_WTF_16BE;
      if (!wtf) {
        PROOF_ASSERT(r.code < 0xD800 || r.code > 0xDFFF, "a code point is not a surrogate (except in WTF)");
      }
    } else {
      PROOF_ASSERT(r.code == proof_pack(p, r.len), "the code is the bytes of the character packed, big endian");
    }

    // Decoding, then encoding gives back the bytes.
    uint8_t buf[NK_SCHEME_MAX_CHAR_LEN];
    nk_encode_t e = nk_scheme_encode(PROOF_SCHEME, r.code, buf, sizeof(buf));
    PROOF_ASSERT(e.status == NK_ENCODE_OK, "the code of a valid character can be encoded");
    PROOF_ASSERT(e.written == r.len, "the code of a valid character is encoded to as many bytes");
    PROOF_ASSERT(e.written != r.len || memcmp(buf, p, r.len) == 0, "the code of a valid character is encoded to its bytes");
  } else {
    PROOF_ASSERT(r.code == 0, "the code of an invalid or incomplete character is 0");
    PROOF_ASSERT(
      r.len == proof_min(n, info->min_len),
      "an invalid or incomplete character advances by the minimal unit"
    );
    if (r.status == NK_CHAR_INCOMPLETE) {
      PROOF_ASSERT(r.missing >= 1, "an incomplete character misses at least 1 byte");
      PROOF_ASSERT(n + r.missing <= info->max_len, "an incomplete character with the missing bytes is not too long");
      size_t k = nondet_size_t();
      if (k >= 1 && k < n) {
        PROOF_ASSERT(
          nk_scheme_next(PROOF_SCHEME, p, k).status == NK_CHAR_INCOMPLETE,
          "a proper prefix of an incomplete character is incomplete"
        );
      }
    } else {
      PROOF_ASSERT(r.missing == 0, "an invalid character has no missing bytes");
    }
  }

  // The bytes that are characters by themselves.
  if (proof_has_flag(NK_SCHEME_FLAG_ASCII_COMPATIBLE) && p[0] < 0x80) {
    PROOF_ASSERT(
      r.status == NK_CHAR_VALID && r.len == 1 && r.code == p[0],
      "an ASCII byte is a character by itself in an ASCII-compatible scheme"
    );
  }
  if (nk_scheme_info_is_single_byte_char(info, p[0])) {
    PROOF_ASSERT(
      r.status == NK_CHAR_VALID && r.len == 1,
      "a byte of the single-byte characters of the scheme is a character by itself"
    );
  }
  if (p[0] < info->single_byte_below) {
    PROOF_ASSERT(
      r.status == NK_CHAR_VALID && r.len == 1,
      "a first byte below single_byte_below is a character by itself"
    );
  }
}
