/**
 * The lookups of names on any bytes: the names of the properties
 * (`nk_prop_lookup`, `nk_prop_name_lookup`) and of the characters
 * (`nk_encoding_char_name_lookup`), against the sorted names of their tables
 * found by the loose matching written in the tests (`test_check_prop_name` of
 * test/c/prop_names.c, `test_check_char_name` of test/c/char_names.c). A
 * property found is answered by the functions of the properties of the
 * encoding (`nk_encoding_prop_ranges` as `nk_encoding_prop_kind` says, the
 * strings of a property of strings where they are available, static or
 * built into a cache as `nk_encoding_string_prop_kind` says); a character
 * found has, in the encoding, the codes of the same characters of Unicode, or
 * `NK_ERR_CHAR_NAME_NOT_IN_ENCODING` exactly when one of them has no code.
 *
 * The input:
 *
 * - byte 0: bit 0, the name of a property (0) or of a character (1);
 * - byte 1: the encoding (`test_encodings`, modulo their number);
 * - byte 2: bit 0, the mode (compat or consistent);
 * - the rest: the name, at most 300 bytes.
 */

#include "../fuzz_support.h"

#include <stdlib.h>
#include <string.h>

#define MAX_NAME 300

static void check_prop(const test_encoding_t* te, nk_charset_mode_t m, const uint8_t* name, size_t n) {
  const nk_encoding_t* enc = te->encoding;
  test_check_prop_name(name, n);
  nk_prop_name_t prop;
  if (nk_prop_name_lookup(name, n, &prop) != NK_SUCCESS) {
    return;
  }
  bool unicode_codes = (nk_scheme_info(enc->scheme)->flags & NK_SCHEME_FLAG_UNICODE_CODES) != 0;
  if (prop.kind == NK_PROP_NAME_CHAR) {
    CHECK(prop.char_prop <= NK_MAX_CHAR_PROP, "char_prop %u", prop.char_prop);
    nk_prop_kind_t kind = nk_encoding_prop_kind(enc, m, prop.char_prop);
    nk_ranges_t ranges;
    nk_error_t err = nk_encoding_prop_ranges(enc, m, prop.char_prop, &ranges);
    CHECK(
      (err == NK_SUCCESS) == (kind == NK_PROP_STATIC),
      "%s: char_prop %u: kind %d, prop_ranges %d",
      te->name,
      prop.char_prop,
      (int)kind,
      (int)err
    );
    return;
  }
  CHECK(
    prop.string_prop >= NK_MIN_STRING_PROP && prop.string_prop <= NK_MAX_STRING_PROP,
    "string_prop %u",
    prop.string_prop
  );
  nk_prop_kind_t kind = nk_encoding_string_prop_kind(enc, m, prop.string_prop);
  nk_strings_t plain;
  nk_error_t plain_err = nk_encoding_string_prop_strings(enc, m, prop.string_prop, &plain);
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "encoding_cache_new")) {
    return;
  }
  nk_strings_t strings;
  nk_error_t err = nk_encoding_string_prop_strings_cached(enc, m, prop.string_prop, cache, &strings);
  bool available = unicode_codes || m == NK_CHARSET_CONSISTENT;
  if (
    !CHECK(
      (err == NK_SUCCESS) == available && (kind != NK_PROP_UNSUPPORTED) == available &&
        (plain_err == NK_SUCCESS) == (kind == NK_PROP_STATIC),
      "%s: string_prop %u: kind %d, %d, %d without a cache",
      te->name,
      prop.string_prop,
      (int)kind,
      (int)err,
      (int)plain_err
    ) ||
    !available
  ) {
    nk_encoding_cache_free(cache);
    return;
  }
  CHECK(
    plain_err != NK_SUCCESS || (plain.data == strings.data && plain.count == strings.count),
    "%s: other static strings with a cache",
    te->name
  );
  const test_codes_t* valid = test_valid_codes(enc->scheme);
  size_t count = 0;
  size_t i = 0;
  while (i < strings.size) {
    uint32_t len = strings.data[i];
    if (!CHECK(len >= 1 && i + 1 + len <= strings.size, "%s: a string of %u codes at %zu", te->name, len, i)) {
      nk_encoding_cache_free(cache);
      return;
    }
    for (size_t k = 0; k < len; k++) {
      CHECK(
        test_codes_contain(valid, strings.data[i + 1 + k]),
        "%s: an invalid code %X",
        te->name,
        strings.data[i + 1 + k]
      );
    }
    count++;
    i += 1 + len;
  }
  CHECK(count == strings.count, "%s: %zu strings, count %zu", te->name, count, strings.count);
  nk_encoding_cache_free(cache);
}

static void check_char(const test_encoding_t* te, nk_charset_mode_t m, const uint8_t* name, size_t n) {
  const nk_encoding_t* enc = te->encoding;
  test_check_char_name((const char*)name, n);
  nk_char_name_t base;
  nk_error_t base_err = nk_encoding_char_name_lookup(&nk_encoding_utf_8, NK_CHARSET_COMPAT, name, n, &base);
  nk_char_name_t got;
  nk_error_t err = nk_encoding_char_name_lookup(enc, m, name, n, &got);
  bool unicode_codes = (nk_scheme_info(enc->scheme)->flags & NK_SCHEME_FLAG_UNICODE_CODES) != 0;
  if (unicode_codes) {
    CHECK(
      err == base_err &&
        (err != NK_SUCCESS || (got.kind == base.kind && got.string[0] == base.string[0] &&
                               memcmp(got.string, base.string, (1 + base.string[0]) * sizeof(uint32_t)) == 0)),
      "%s: %d, not as in UTF-8 (%d)",
      te->name,
      (int)err,
      (int)base_err
    );
    return;
  }
  if (m == NK_CHARSET_COMPAT) {
    CHECK(err == NK_ERR_UNSUPPORTED_ENCODING, "%s (compat): %d", te->name, (int)err);
    return;
  }
  if (base_err != NK_SUCCESS) {
    CHECK(err == base_err, "%s: %d, not as in UTF-8 (%d)", te->name, (int)err, (int)base_err);
    return;
  }
  // The characters have codes exactly when the lookup gives them, and the
  // codes are of the same characters.
  test_buf_t text = {NULL, 0, 0};
  bool encodable = test_unicode_to_text(enc, base.string + 1, base.string[0], &text);
  test_buf_free(&text);
  if (!CHECK(
        err == (encodable ? NK_SUCCESS : NK_ERR_CHAR_NAME_NOT_IN_ENCODING),
        "%s: %d, but the characters %s codes",
        te->name,
        (int)err,
        encodable ? "have" : "do not have"
      )) {
    return;
  }
  if (err != NK_SUCCESS) {
    return;
  }
  CHECK(
    got.kind == base.kind && got.string[0] == base.string[0],
    "%s: kind %d, %u codes",
    te->name,
    (int)got.kind,
    got.string[0]
  );
  for (size_t i = 0; i < got.string[0] && i < NK_MAX_CHAR_NAME_CODES; i++) {
    uint8_t bytes[NK_SCHEME_MAX_CHAR_LEN];
    size_t len = test_encode(enc->scheme, got.string[1 + i], bytes, sizeof(bytes));
    uint32_t chars[4];
    size_t count = len > 0 ? test_text_to_unicode(enc, m, bytes, len, chars, 4) : 0;
    CHECK(
      count == 1 && chars[0] == base.string[1 + i],
      "%s: the code %X of U+%04X is %zu characters from U+%04X",
      te->name,
      got.string[1 + i],
      base.string[1 + i],
      count,
      count > 0 ? chars[0] : 0
    );
  }
}

int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size) {
  fuzz_input_t in = fuzz_input(data, size);
  bool char_name = (fuzz_byte(&in) & 1) != 0;
  const test_encoding_t* te = fuzz_encoding(&in);
  nk_charset_mode_t m = (fuzz_byte(&in) & 1) ? NK_CHARSET_CONSISTENT : NK_CHARSET_COMPAT;
  size_t n;
  const uint8_t* rest = fuzz_rest(&in, MAX_NAME, &n);

  fuzz_begin();
  uint8_t* name = fuzz_copy(rest, n, 0);
  if (char_name) {
    check_char(te, m, name, n);
  } else {
    check_prop(te, m, name, n);
  }
  fuzz_free_copy(name, 0);
  fuzz_end(te->name);
  return 0;
}
