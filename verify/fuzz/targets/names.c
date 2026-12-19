/** The input: a property (0) or a character (1) (bit 0); encoding; mode (bit 0); name, a byte for each character. */

#include "fuzz_support.h"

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
    if (kind == NK_PROP_DERIVED) {
      return;
    }
    nk_encoding_cache_t* cache = nk_encoding_cache_new();
    if (!CHECK(cache != NULL, "encoding_cache_new")) {
      return;
    }
    nk_code_ranges_t ranges;
    nk_error_t err = nk_encoding_prop_ranges(enc, m, prop.char_prop, cache, &ranges);
    CHECK(
      (err == NK_SUCCESS) == (kind == NK_PROP_STATIC),
      "%s: char_prop %u: kind %d, prop_ranges %d",
      te->name,
      prop.char_prop,
      (int)kind,
      (int)err
    );
    nk_encoding_cache_free(cache);
    return;
  }
  CHECK(
    prop.string_prop >= NK_MIN_STRING_PROP && prop.string_prop <= NK_MAX_STRING_PROP,
    "string_prop %u",
    prop.string_prop
  );
  nk_prop_kind_t kind = nk_encoding_string_prop_kind(enc, m, prop.string_prop);
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "encoding_cache_new")) {
    return;
  }
  nk_strings_t strings;
  nk_error_t err = nk_encoding_string_prop_strings(enc, m, prop.string_prop, cache, &strings);
  bool available = unicode_codes || m == NK_CHARSET_CONSISTENT;
  if (
    !CHECK(
      (err == NK_SUCCESS) == available && (kind != NK_PROP_UNSUPPORTED) == available,
      "%s: string_prop %u: kind %d, %d",
      te->name,
      prop.string_prop,
      (int)kind,
      (int)err
    ) ||
    !available
  ) {
    nk_encoding_cache_free(cache);
    return;
  }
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
  uint8_t written[MAX_NAME * NK_SCHEME_MAX_CHAR_LEN];
  size_t written_len = 0;
  for (size_t i = 0; i < n; i++) {
    size_t len = test_encode(enc->scheme, name[i], written + written_len, sizeof(written) - written_len);
    if (len == 0) {
      return;
    }
    written_len += len;
  }
  nk_char_name_t got;
  nk_error_t err = nk_encoding_char_name_lookup(enc, m, written, written_len, &got);
  bool unicode_codes = (nk_scheme_info(enc->scheme)->flags & NK_SCHEME_FLAG_UNICODE_CODES) != 0;
  if (unicode_codes) {
    CHECK(
      err == base_err && (err != NK_SUCCESS || (got.kind == base.kind && got.codes_len == base.codes_len &&
                                                memcmp(got.codes, base.codes, base.codes_len * sizeof(uint32_t)) == 0)),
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
  test_buf_t text = {NULL, 0, 0};
  bool encodable = test_unicode_to_text(enc, base.codes, base.codes_len, &text);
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
    got.kind == base.kind && got.codes_len == base.codes_len,
    "%s: kind %d, %zu codes",
    te->name,
    (int)got.kind,
    got.codes_len
  );
  for (size_t i = 0; i < got.codes_len && i < NK_CHAR_NAME_MAX_CODES; i++) {
    uint8_t bytes[NK_SCHEME_MAX_CHAR_LEN];
    size_t len = test_encode(enc->scheme, got.codes[i], bytes, sizeof(bytes));
    uint32_t chars[4];
    size_t count = len > 0 ? test_text_to_unicode(enc, m, bytes, len, chars, 4) : 0;
    CHECK(
      count == 1 && chars[0] == base.codes[i],
      "%s: the code %X of U+%04X is %zu characters from U+%04X",
      te->name,
      got.codes[i],
      base.codes[i],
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
