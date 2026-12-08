#include <naraku_prism.h>

#include <stdio.h>

static int failures;

static void check(int ok, const char* what) {
  if (!ok) {
    fprintf(stderr, "failed: %s\n", what);
    failures++;
  }
}

#define REFER(name) &nk_prism_encoding_##name,

int main(void) {
  static const nk_prism_encoding_t* const encodings[] = {NK_PRISM_MINIMAL_ENCODING_NAMES(REFER)};
  for (size_t i = 0; i < sizeof(encodings) / sizeof(encodings[0]); i++) {
    check(nk_prism_encoding_starts_constant(encodings[i], 'A', NK_UNICODE_VERSION), "`A` begins a constant name");
  }

  // "あ" is 82 A0 in Windows-31J.
  static const uint8_t sjis[] = {0x82, 0xA0};
  check(nk_scheme_length_inline(nk_prism_encoding_windows_31j.scheme, sjis, 2) == 2, "the width in Windows-31J");

  check(
    nk_prism_encoding_starts_constant(&nk_prism_encoding_utf_8, 0x1C89, NK_UNICODE_VERSION),
    "U+1C89 in the latest Unicode"
  );
  check(!nk_prism_encoding_starts_constant(&nk_prism_encoding_utf_8, 0x1C89, 0x0F0000), "U+1C89 in Unicode 15.0.0");
  check(
    nk_prism_encoding_starts_constant(&nk_prism_encoding_euc_jp, 0xA3C1, NK_UNICODE_VERSION),
    "FULLWIDTH LATIN CAPITAL LETTER A in EUC-JP"
  );
  check(
    !nk_prism_encoding_starts_constant(&nk_prism_encoding_ascii_8bit, 0xC0, NK_UNICODE_VERSION),
    "0xC0 in ASCII-8BIT"
  );

  static const uint8_t named[] = "(?<a>x)";
  nk_prism_regexp_result_t r =
    nk_prism_parse_regexp(named, named + 7, &nk_prism_encoding_utf_8, nk_parser_options_default(), false, false, NULL);
  check(r.error == NK_SUCCESS && r.num_capture_groups == 1 && r.has_named_captures, "the named capture of a regexp");

  static const uint8_t escaped[] = "\\xE9";
  static const uint8_t plain[] = "a";
  const nk_fragment_t fragments[] = {
    {.bytes = escaped, .bytes_end = escaped + 4, .after_interpolation = false},
    {.bytes = plain, .bytes_end = plain + 1, .after_interpolation = true},
  };
  nk_prism_fragments_result_t f = nk_prism_parse_regexp_fragments(
    fragments,
    2,
    &nk_prism_encoding_us_ascii,
    nk_parser_options_default(),
    false,
    false,
    NULL
  );
  check(f.error == NK_SUCCESS, "the fragments of a regexp");

  if (failures == 0) {
    printf("the sources for prism's minimal build link alone and answer\n");
  }
  return failures == 0 ? 0 : 1;
}
