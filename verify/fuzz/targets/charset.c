/**
 * The charsets (`naraku/encoding.h`) on codes of an encoding, with the checks
 * of test/c/charset_invariants.c on each code: a property against its ranges
 * (`nk_encoding_prop_ranges`, or the derived ones), the case folding in
 * every mode and locale (the folded codes fold to themselves, `unfold` of
 * them has the code, and each of its items folds to them), the case mapping
 * of the code by every operation and tailoring (and of the text of the code
 * alone), and whether the code begins a constant name.
 *
 * The input:
 *
 * - byte 0: the encoding (`test_encodings`, modulo their number);
 * - byte 1: bit 0, the mode (compat or consistent); bit 1, how the data gives
 *   the codes: the valid characters of the data in the scheme, or (with the
 *   bit) the valid codes of the scheme indexed by each 4 bytes (big endian),
 *   so that every code is reached;
 * - bytes 2..3: the property (big endian, modulo the number of the properties
 *   of characters plus one: the last is a number out of them);
 * - the rest: the data, at most 64 codes.
 */

#include "../fuzz_support.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define MAX_CODES 64

static const nk_case_fold_t CASE_FOLDS[] = {
  {NK_CASE_FOLD_MODE_FULL, NK_CASE_FOLD_LOCALE_NONE},
  {NK_CASE_FOLD_MODE_SIMPLE, NK_CASE_FOLD_LOCALE_NONE},
  {NK_CASE_FOLD_MODE_FULL, NK_CASE_FOLD_LOCALE_ASCII},
  {NK_CASE_FOLD_MODE_SIMPLE, NK_CASE_FOLD_LOCALE_ASCII},
  {NK_CASE_FOLD_MODE_FULL, NK_CASE_FOLD_LOCALE_TURKIC},
  {NK_CASE_FOLD_MODE_SIMPLE, NK_CASE_FOLD_LOCALE_TURKIC},
  {NK_CASE_FOLD_MODE_FULL, NK_CASE_FOLD_LOCALE_LITHUANIAN},
  {NK_CASE_FOLD_MODE_SIMPLE, NK_CASE_FOLD_LOCALE_LITHUANIAN},
};

// The derived ranges are kept over the inputs (deriving them walks every code
// of a charset), and dropped after this many derived properties.
#define CACHE_RESET 512
static nk_prop_cache_t* prop_cache;
static size_t derived_asked;

int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size) {
  fuzz_input_t in = fuzz_input(data, size);
  const test_encoding_t* te = fuzz_encoding(&in);
  uint8_t options = fuzz_byte(&in);
  nk_charset_mode_t m = (options & 1) ? NK_CHARSET_CONSISTENT : NK_CHARSET_COMPAT;
  bool indexed = (options & 2) != 0;
  nk_char_prop_t char_prop = fuzz_below(&in, NK_MAX_CHAR_PROP + 2);
  const nk_encoding_t* enc = te->encoding;
  nk_scheme_t s = enc->scheme;
  const test_codes_t* valid = test_valid_codes(s);

  // The codes.
  uint32_t codes[MAX_CODES];
  size_t count = 0;
  if (indexed) {
    while (in.n > 0 && count < MAX_CODES) {
      codes[count++] = valid->codes[fuzz_u32(&in) % valid->count];
    }
  } else {
    size_t n;
    const uint8_t* text = fuzz_rest(&in, SIZE_MAX, &n);
    for (size_t i = 0; i < n && count < MAX_CODES;) {
      nk_char_t c = nk_scheme_next(s, text + i, n - i);
      if (c.status == NK_CHAR_VALID) {
        codes[count++] = c.code;
      }
      i += c.len;
    }
  }

  fuzz_begin();
  charset_unit_t unit = fuzz_charset_unit(te, m);
  if (prop_cache == NULL || derived_asked >= CACHE_RESET) {
    nk_prop_cache_free(prop_cache);
    prop_cache = nk_prop_cache_new();
    derived_asked = 0;
    if (prop_cache == NULL) {
      fuzz_fail("nk_prop_cache_new failed");
    }
  }
  derived_asked += nk_encoding_prop_kind(enc, m, char_prop) == NK_PROP_DERIVED;
  test_check_prop_codes(&unit, char_prop, codes, count, prop_cache);
  for (size_t i = 0; i < count; i++) {
    for (size_t k = 0; k < sizeof(CASE_FOLDS) / sizeof(CASE_FOLDS[0]); k++) {
      test_check_fold_code(&unit, CASE_FOLDS[k], codes[i]);
    }
    test_check_case_map_code(&unit, codes[i]);
    test_check_constant_start_code(&unit, codes[i]);
  }
  fuzz_end(unit.name);
  return 0;
}
