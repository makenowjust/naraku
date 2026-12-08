#include <naraku_prism.h>

#include <stdio.h>

static int failures;

static void check(int ok, const char* what) {
  if (!ok) {
    fprintf(stderr, "failed: %s\n", what);
    failures++;
  }
}

int main(void) {
  // "あ" is 82 A0 in Shift_JIS.
  static const uint8_t sjis[] = {0x82, 0xA0};
  check(nk_scheme_length_inline(nk_prism_encoding_shift_jis.scheme, sjis, 2) == 2, "the width in Shift_JIS");
  nk_char_t c = nk_scheme_next(nk_prism_encoding_shift_jis.scheme, sjis, 2);
  check(c.status == NK_CHAR_VALID && c.code == 0x82A0, "the code in Shift_JIS");

  check(
    nk_prism_encoding_starts_constant(&nk_prism_encoding_utf_8, 0x1C89, NK_UNICODE_VERSION),
    "U+1C89 in the latest Unicode"
  );
  check(!nk_prism_encoding_starts_constant(&nk_prism_encoding_utf_8, 0x1C89, 0x0F0000), "U+1C89 in Unicode 15.0.0");
  check(
    nk_prism_encoding_starts_constant(&nk_prism_encoding_shift_jis, 0x8260, NK_UNICODE_VERSION),
    "FULLWIDTH LATIN CAPITAL LETTER A in Shift_JIS"
  );
  check(
    !nk_prism_encoding_starts_constant(&nk_prism_encoding_windows_1252, 0xD7, NK_UNICODE_VERSION),
    "MULTIPLICATION SIGN in Windows-1252"
  );
  check(
    nk_prism_encoding_starts_constant(&nk_prism_encoding_windows_1252, 0xC0, NK_UNICODE_VERSION),
    "LATIN CAPITAL LETTER A WITH GRAVE in Windows-1252"
  );

  static const uint8_t named[] = "(?<a>x)(?<b>y)";
  nk_prism_regexp_result_t r =
    nk_prism_parse_regexp(named, named + 14, &nk_prism_encoding_utf_8, nk_parser_options_default(), false, false, NULL);
  check(r.error == NK_SUCCESS && r.num_capture_groups == 2 && r.has_named_captures, "the named captures of a regexp");
  check(r.encoding == &nk_prism_encoding_us_ascii && !r.fixed_encoding, "the encoding of a regexp of ASCII");
  static const uint8_t names[] = "(*unicode_consistent)(*character_names)\\N{LINE FEED}\\N{LATIN SMALL LETTER A}";
  r = nk_prism_parse_regexp(
    names,
    names + sizeof(names) - 1,
    &nk_prism_encoding_shift_jis,
    nk_parser_options_default(),
    false,
    false,
    NULL
  );
  check(r.error == NK_SUCCESS && r.encoding == &nk_prism_encoding_us_ascii, "the names of ASCII of a regexp");
  static const uint8_t unclosed[] = "a(b";
  r = nk_prism_parse_regexp(
    unclosed,
    unclosed + 3,
    &nk_prism_encoding_utf_8,
    nk_parser_options_default(),
    false,
    false,
    NULL
  );
  check(
    r.error == NK_ERR_UNTERMINATED_GROUP && r.error_offset == 1 && r.error_length == 1,
    "the error of a regexp: the opening `(`"
  );

  if (failures == 0) {
    printf("the sources for prism link alone and answer\n");
  }
  return failures == 0 ? 0 : 1;
}
