/**
 * The program of the sources of one encoding (the Makefile of this directory,
 * `rake test:builds`; `-DNARAKU_CHECK_ENCODING=nk_encoding_NAME`): it is
 * linked with the objects of the common sources and of the sources of the
 * encoding (sources.mk) alone, so the link fails when a source of the list
 * refers to a symbol out of them (e.g. a charset of another encoding). It also
 * asks a few answers through both charsets of the encoding.
 */

#include <naraku.h>

#include <stdio.h>

int main(void) {
  const nk_encoding_t* enc = &NARAKU_CHECK_ENCODING;
  int failures = 0;
  for (int m = NK_CHARSET_COMPAT; m <= NK_CHARSET_CONSISTENT; m++) {
    uint32_t folded[NK_MAX_FOLD_LEN];
    // `A` (0x41 in every encoding but those of UTF-16 and UTF-32, where it is
    // also the code) is alphabetic and folds to `a`.
    if (!nk_encoding_has(enc, (nk_charset_mode_t)m, 0x41, NK_CHAR_PROP_ALPHA)) {
      fprintf(stderr, "failed: `A` is alphabetic (mode %d)\n", m);
      failures++;
    }
    if (nk_encoding_fold(enc, (nk_charset_mode_t)m, nk_case_fold_default(), 0x41, folded) != 1 || folded[0] != 0x61) {
      fprintf(stderr, "failed: `A` folds to `a` (mode %d)\n", m);
      failures++;
    }
  }
  return failures == 0 ? 0 : 1;
}
