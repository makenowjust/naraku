/**
 * The Unicode normalization on any bytes. When the encoding has every
 * character of Unicode, the forms also agree with each other.
 *
 * The input:
 *
 * - byte 0: the encoding;
 * - byte 1: bit 0, the mode; bits 1..3, the form (modulo 5: 4 is an invalid one);
 * - bytes 2..9: the seed of the sizes of the outputs;
 * - the rest: the text.
 */

#include "../fuzz_support.h"

#include <stdlib.h>
#include <string.h>

#define MAX_TEXT 512

static const char* const FORM_NAMES[] = {"NFC", "NFD", "NFKC", "NFKD"};

// Normalizes `p[0..n)`, all valid, into `out`; returns its length.
static size_t
normalize(const nk_encoding_t* enc, nk_charset_mode_t m, int form, const uint8_t* p, size_t n, uint8_t** out) {
  size_t bound = nk_encoding_normalize_bound(enc, (nk_normalization_form_t)form, n);
  *out = test_xmalloc(bound + 1);
  nk_normalize_t r = nk_encoding_normalize(enc, m, (nk_normalization_form_t)form, p, n, *out, bound);
  if (r.error != NK_SUCCESS || r.read != n) {
    fuzz_fail("%s of %s: error %d, read %zu of %zu", FORM_NAMES[form], test_hex(p, n), (int)r.error, r.read, n);
  }
  return r.written;
}

static void check_forms(const nk_encoding_t* enc, nk_charset_mode_t m, const uint8_t* p, size_t n) {
  uint8_t* forms[4];
  size_t lens[4];
  for (int f = 0; f < 4; f++) {
    lens[f] = normalize(enc, m, f, p, n, &forms[f]);
  }
  for (int inner = 0; inner < 4; inner++) {
    for (int outer = 0; outer < 4; outer++) {
      // The outer form decides the composition or the decomposition; the
      // result is a compatibility form when either form is one.
      bool compat = outer >= 2 || inner >= 2;
      int expected = compat ? 2 + (outer & 1) : outer;
      uint8_t* twice;
      size_t len = normalize(enc, m, outer, forms[inner], lens[inner], &twice);
      if (len != lens[expected] || memcmp(twice, forms[expected], len) != 0) {
        fuzz_fail(
          "%s(%s(%s)) is %s, but %s is %s",
          FORM_NAMES[outer],
          FORM_NAMES[inner],
          test_hex(p, n),
          test_hex(twice, len),
          FORM_NAMES[expected],
          test_hex(forms[expected], lens[expected])
        );
      }
      free(twice);
    }
  }
  for (int f = 0; f < 4; f++) {
    free(forms[f]);
  }
}

int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size) {
  fuzz_input_t in = fuzz_input(data, size);
  const test_encoding_t* te = fuzz_encoding(&in);
  uint8_t options = fuzz_byte(&in);
  nk_charset_mode_t m = (options & 1) ? NK_CHARSET_CONSISTENT : NK_CHARSET_COMPAT;
  int form = ((options >> 1) & 7) % 5;
  uint64_t seed = fuzz_u64(&in);
  size_t n;
  const uint8_t* text = fuzz_rest(&in, MAX_TEXT, &n);
  const nk_encoding_t* enc = te->encoding;

  fuzz_begin();
  uint8_t* src = fuzz_copy(text, n, 0);
  if (form == 4) {
    uint8_t dst[8];
    bool normalized = false;
    nk_normalize_t r = nk_encoding_normalize(enc, m, (nk_normalization_form_t)form, src, n, dst, sizeof(dst));
    nk_error_t check = nk_encoding_is_normalized(enc, m, (nk_normalization_form_t)form, src, n, &normalized);
    if (
      r.error != NK_ERR_INVALID_NORMALIZATION_FORM || r.read != 0 || r.written != 0 ||
      check != NK_ERR_INVALID_NORMALIZATION_FORM
    ) {
      fuzz_fail("%s: an invalid form: error %d, read %zu, check %d", te->name, (int)r.error, r.read, (int)check);
    }
  } else {
    const char* d = test_normalization_disagreement(enc, m, (nk_normalization_form_t)form, src, n, seed);
    if (d != NULL) {
      fuzz_fail("%s (%s): %s", te->name, m == NK_CHARSET_COMPAT ? "compat" : "consistent", d);
    }
    bool every_character =
      (nk_scheme_info(enc->scheme)->flags & NK_SCHEME_FLAG_UNICODE_CODES) != 0 || enc->scheme == NK_SCHEME_GB18030;
    size_t valid_n = nk_scheme_scan(enc->scheme, src, n).first_invalid;
    if (every_character) {
      check_forms(enc, m, src, valid_n);
    }
  }
  fuzz_free_copy(src, 0);
  fuzz_end(te->name);
  return 0;
}
