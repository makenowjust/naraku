/**
 * Proof of `nk_scheme_encode`, for every code and every capacity (with a
 * buffer of exactly that capacity, or without a buffer).
 *
 * - Encoding, then decoding gives back the code: the written bytes are one
 *   valid character of that code.
 * - On failure, nothing is written and the length is 0.
 * - `NK_ENCODE_NO_ROOM` exactly when the length without a buffer does not fit.
 */

#include <string.h>

#include "proof_common.h"

#define PROOF_CAP_MAX (NK_SCHEME_MAX_CHAR_LEN + 1)

void harness(void) {
  const nk_scheme_info_t* info = proof_info();
  uint32_t code = nondet_uint32_t();

  // The length without a buffer.
  nk_encode_t measured = nk_scheme_encode(PROOF_SCHEME, code, NULL, nondet_size_t());
  PROOF_ASSERT(measured.status != NK_ENCODE_NO_ROOM, "encoding without a buffer never lacks room");
  PROOF_ASSERT(measured.status <= NK_ENCODE_NO_ROOM, "the status is a value of nk_encode_status_t");
  if (measured.status == NK_ENCODE_OK) {
    PROOF_ASSERT(
      measured.written >= info->min_len && measured.written <= info->max_len,
      "an encoded character is between the minimum and the maximum length"
    );
  } else {
    PROOF_ASSERT(measured.written == 0, "a failed encoding has the length 0");
  }

  // Unicode: every scalar value is a character, and nothing above U+10FFFF.
  if (proof_has_flag(NK_SCHEME_FLAG_UNICODE_CODES)) {
    bool wtf =
      PROOF_SCHEME == NK_SCHEME_WTF_8 || PROOF_SCHEME == NK_SCHEME_WTF_16LE || PROOF_SCHEME == NK_SCHEME_WTF_16BE;
    bool surrogate = code >= 0xD800 && code <= 0xDFFF;
    PROOF_ASSERT(
      (measured.status == NK_ENCODE_OK) == (code <= 0x10FFFF && (wtf || !surrogate)),
      "a code point can be encoded iff it is at most U+10FFFF and not a surrogate (a surrogate is allowed in WTF)"
    );
    PROOF_ASSERT(
      (measured.status == NK_ENCODE_OUT_OF_RANGE) == (code > 0x10FFFF),
      "a code point above U+10FFFF is out of range"
    );
  }

  // With a buffer of exactly `cap` bytes.
  size_t cap = nondet_size_t();
  __CPROVER_assume(cap <= PROOF_CAP_MAX);
  uint8_t* buf = proof_bytes(cap);
  uint8_t before[PROOF_CAP_MAX];
  memcpy(before, buf, cap);

  nk_encode_t e = nk_scheme_encode(PROOF_SCHEME, code, buf, cap);
  if (measured.status == NK_ENCODE_OK) {
    PROOF_ASSERT(
      (e.status == NK_ENCODE_NO_ROOM) == (cap < measured.written),
      "encoding lacks room iff the length does not fit in the capacity"
    );
    if (cap >= measured.written) {
      PROOF_ASSERT(e.status == NK_ENCODE_OK && e.written == measured.written, "encoding into enough room writes the length");
    }
  } else {
    PROOF_ASSERT(e.status == measured.status, "a code that cannot be encoded fails with or without a buffer");
  }

  if (e.status == NK_ENCODE_OK) {
    PROOF_ASSERT(memcmp(buf + e.written, before + e.written, cap - e.written) == 0, "nothing is written after the character");
    nk_char_t r = nk_scheme_next(PROOF_SCHEME, buf, e.written);
    PROOF_ASSERT(
      r.status == NK_CHAR_VALID && r.len == e.written && r.code == code,
      "the written bytes are one valid character of the code"
    );
  } else {
    PROOF_ASSERT(e.written == 0, "a failed encoding has the length 0");
    PROOF_ASSERT(memcmp(buf, before, cap) == 0, "a failed encoding writes nothing");
  }
}
