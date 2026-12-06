/**
 * The program of the sources for prism (the Makefile of this directory, `rake
 * test:builds`): it is linked with the objects of the sources with all the
 * encodings for prism (`NARAKU_PRISM_BUILD_SOURCES` of prism_sources.mk)
 * alone, so the link fails when one of them refers to a symbol out of them;
 * and with the objects of the common sources, of the sources of the parser and
 * of the sources of the API for prism (`NARAKU_PRISM_SOURCES` of sources.mk)
 * alone. It also checks a few answers through the encodings for prism.
 */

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
  // The width and the code of a character of Shift_JIS ("あ" 82 A0).
  static const uint8_t sjis[] = {0x82, 0xA0};
  check(nk_scheme_length_inline(nk_prism_encoding_shift_jis.scheme, sjis, 2) == 2, "the width in Shift_JIS");
  nk_char_t c = nk_scheme_next(nk_prism_encoding_shift_jis.scheme, sjis, 2);
  check(c.status == NK_CHAR_VALID && c.code == 0x82A0, "the code in Shift_JIS");

  // Constant names: Unicode by the version, the compat charsets by their sets.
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

  // A regexp literal: its named captures, and an error with its place.
  static const uint8_t named[] = "(?<a>x)(?<b>y)";
  nk_prism_regexp_result_t r =
    nk_prism_parse_regexp(&nk_prism_encoding_utf_8, named, named + 14, nk_parser_options_default(), NULL);
  check(r.error == NK_SUCCESS && r.num_capture_groups == 2 && r.has_named_captures, "the named captures of a regexp");
  static const uint8_t unclosed[] = "a(b";
  r = nk_prism_parse_regexp(&nk_prism_encoding_utf_8, unclosed, unclosed + 3, nk_parser_options_default(), NULL);
  check(
    r.error == NK_ERR_UNTERMINATED_GROUP && r.error_offset == 1 && r.error_length == 1,
    "the error of a regexp: the opening `(`"
  );

  if (failures == 0) {
    printf("the sources for prism link alone and answer\n");
  }
  return failures == 0 ? 0 : 1;
}
