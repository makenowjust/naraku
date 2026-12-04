/**
 * The case mapping of strings (`nk_encoding_case_map`) on any bytes, with the
 * checks of `test_check_case_map_text` (test/c/case_map_invariants.c): the
 * text is read up to its first invalid character within the bound, and the
 * output is that of the text before it; `modified` tells whether the output
 * differs from the input; the mapping continued over calls into outputs of
 * random sizes (down to none: `no_room`, then the bound of a character) gives
 * the same output; and without a tailoring, the output is the mappings of the
 * codes (`nk_encoding_case_map_code`) when no code depends on the codes
 * around it (but Σ, by Final_Sigma). And in an encoding of Unicode codes,
 * the output is the mapping of the same characters in UTF-32 (whose ASCII
 * and other paths differ).
 *
 * The input:
 *
 * - byte 0: the encoding (`test_encodings`, modulo their number);
 * - byte 1: bit 0, the mode (compat or consistent); bits 1..3, the operation
 *   (modulo 5); bits 4..6, the tailoring (modulo 5: 4 is an invalid one);
 * - bytes 2..9: the seed of the sizes of the outputs (big endian);
 * - the rest: the text, at most 1024 bytes.
 */

#include "../fuzz_support.h"

#include <stdlib.h>

#define MAX_TEXT 1024

// The codes of the valid characters of `p[0..n)` (up to an invalid one) into
// `out` (allocated); returns their number.
static size_t codes_of(nk_scheme_t s, const uint8_t* p, size_t n, uint32_t** out) {
  *out = test_xmalloc((n + 1) * sizeof(uint32_t));
  size_t count = 0;
  for (size_t i = 0; i < n;) {
    nk_char_t c = nk_scheme_next(s, p + i, n - i);
    if (c.status != NK_CHAR_VALID) {
      break;
    }
    (*out)[count++] = c.code;
    i += c.len;
  }
  return count;
}

// The case mapping of the characters of `src` is that of the same characters
// in UTF-32LE (the Unicode charset in both).
static void check_as_utf_32(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_casemap_op_t op,
  nk_casemap_tailoring_t tailoring,
  const uint8_t* src,
  size_t n
) {
  uint32_t* codes;
  size_t count = codes_of(enc->scheme, src, n, &codes);
  test_buf_t utf_32 = {NULL, 0, 0};
  bool surrogate = false;
  for (size_t i = 0; i < count; i++) {
    surrogate = surrogate || (codes[i] >= 0xD800 && codes[i] <= 0xDFFF);
    uint8_t b[4] = {(uint8_t)codes[i], (uint8_t)(codes[i] >> 8), (uint8_t)(codes[i] >> 16), (uint8_t)(codes[i] >> 24)};
    test_buf_append(&utf_32, b, 4);
  }
  // (A surrogate of WTF-8 and WTF-16 is not a character of UTF-32.)
  if (!surrogate) {
    size_t bound = nk_encoding_case_map_bound(enc, op, n);
    size_t utf_32_bound = nk_encoding_case_map_bound(&nk_encoding_utf_32le, op, utf_32.len);
    uint8_t* out = test_xmalloc(bound + 1);
    uint8_t* utf_32_out = test_xmalloc(utf_32_bound + 1);
    nk_casemap_t r = nk_encoding_case_map(enc, m, op, tailoring, NULL, src, n, out, bound);
    nk_casemap_t u = nk_encoding_case_map(
      &nk_encoding_utf_32le,
      NK_CHARSET_COMPAT,
      op,
      tailoring,
      NULL,
      utf_32.bytes,
      utf_32.len,
      utf_32_out,
      utf_32_bound
    );
    uint32_t* mapped;
    size_t mapped_count = codes_of(enc->scheme, out, r.written, &mapped);
    bool same = u.error == NK_SUCCESS && mapped_count * 4 == u.written && r.modified == u.modified;
    for (size_t i = 0; same && i < mapped_count; i++) {
      const uint8_t* b = utf_32_out + 4 * i;
      same = mapped[i] == ((uint32_t)b[0] | (uint32_t)b[1] << 8 | (uint32_t)b[2] << 16 | (uint32_t)b[3] << 24);
    }
    if (!same) {
      fuzz_fail(
        "%s/%d of %s gives %s, but in UTF-32 %s",
        test_scheme_name(enc->scheme),
        (int)op,
        test_hex(src, n),
        test_hex(out, r.written),
        test_hex(utf_32_out, u.written)
      );
    }
    free(mapped);
    free(out);
    free(utf_32_out);
  }
  test_buf_free(&utf_32);
  free(codes);
}

int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size) {
  fuzz_input_t in = fuzz_input(data, size);
  const test_encoding_t* te = fuzz_encoding(&in);
  uint8_t options = fuzz_byte(&in);
  nk_charset_mode_t m = (options & 1) ? NK_CHARSET_CONSISTENT : NK_CHARSET_COMPAT;
  nk_casemap_op_t op = (nk_casemap_op_t)(((options >> 1) & 7) % 5);
  nk_casemap_tailoring_t tailoring = (nk_casemap_tailoring_t)(((options >> 4) & 7) % 5);
  uint64_t seed = fuzz_u64(&in);
  size_t n;
  const uint8_t* text = fuzz_rest(&in, MAX_TEXT, &n);

  fuzz_begin();
  charset_unit_t unit = fuzz_charset_unit(te, m);
  uint8_t* src = fuzz_copy(text, n, 0);
  test_check_case_map_text(&unit, op, tailoring, src, n, seed);
  bool unicode_codes = (nk_scheme_info(te->encoding->scheme)->flags & NK_SCHEME_FLAG_UNICODE_CODES) != 0;
  if (unicode_codes && tailoring <= NK_CASEMAP_TAILORING_LITHUANIAN) {
    check_as_utf_32(te->encoding, m, op, tailoring, src, n);
  }
  fuzz_free_copy(src, 0);
  fuzz_end(unit.name);
  return 0;
}
