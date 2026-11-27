/**
 * The program of `make check-profile-parser`: it is linked with the objects of
 * the sources of profiles/parser.txt alone, so the link fails when one of them
 * refers to a symbol out of the profile. It also checks a few answers through
 * the encodings with only their compat charset.
 */

#include <naraku_compat_only_encodings.h>

#include <stdio.h>

static int failures;

static void check(int ok, const char* what) {
  if (!ok) {
    fprintf(stderr, "failed: %s\n", what);
    failures++;
  }
}

int main(void) {
  // The width of a character of Shift_JIS ("あ" 82 A0).
  static const uint8_t sjis[] = {0x82, 0xA0};
  check(nk_scheme_length_inline(NK_SCHEME_SHIFT_JIS, sjis, 2) == 2, "the width in Shift_JIS");
  nk_char_t c = nk_scheme_next(nk_encoding_shift_jis_compat_only.scheme, sjis, 2);
  check(c.status == NK_CHAR_VALID && c.code == 0x82A0, "the code in Shift_JIS");

  // Constant names: Unicode by the version, the compat charsets by their sets.
  check(
    nk_encoding_starts_constant(&nk_encoding_utf_8_compat_only, NK_CHARSET_COMPAT, 0x1C89, NK_UNICODE_VERSION),
    "U+1C89 in the latest Unicode"
  );
  check(
    !nk_encoding_starts_constant(&nk_encoding_utf_8_compat_only, NK_CHARSET_COMPAT, 0x1C89, 0x0F0000),
    "U+1C89 in Unicode 15.0.0"
  );
  check(
    nk_encoding_starts_constant(&nk_encoding_shift_jis_compat_only, NK_CHARSET_COMPAT, 0x8260, NK_UNICODE_VERSION),
    "FULLWIDTH LATIN CAPITAL LETTER A in Shift_JIS"
  );
  check(
    !nk_encoding_starts_constant(&nk_encoding_windows_1252_compat_only, NK_CHARSET_COMPAT, 0xD7, NK_UNICODE_VERSION),
    "MULTIPLICATION SIGN in Windows-1252"
  );
  check(
    nk_encoding_starts_constant(&nk_encoding_windows_1252_compat_only, NK_CHARSET_COMPAT, 0xC0, NK_UNICODE_VERSION),
    "LATIN CAPITAL LETTER A WITH GRAVE in Windows-1252"
  );
  // No consistent charset.
  check(
    !nk_encoding_starts_constant(&nk_encoding_shift_jis_compat_only, NK_CHARSET_CONSISTENT, 0x41, NK_UNICODE_VERSION),
    "no consistent charset"
  );

  if (failures == 0) {
    printf("the profile `parser` links alone and answers\n");
  }
  return failures == 0 ? 0 : 1;
}
