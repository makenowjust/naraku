/**
 * The program of `make check-prism-sources` for the sources for prism
 * (`ruby tools/prism_encodings.rb --sources`): it is linked with their objects
 * alone, so the link fails when one of them refers to a symbol out of them. It
 * also checks a few answers through the encodings for prism.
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

  if (failures == 0) {
    printf("the sources for prism link alone and answer\n");
  }
  return failures == 0 ? 0 : 1;
}
