/**
 * The program of the sources of one encoding, linked with the common sources
 * and those of the encoding alone.
 */

#include <naraku.h>

#include <stdio.h>

int main(void) {
  const nk_encoding_t* enc = &NARAKU_CHECK_ENCODING;
  int failures = 0;
  for (int m = NK_CHARSET_COMPAT; m <= NK_CHARSET_CONSISTENT; m++) {
    uint32_t folded[NK_MAX_FOLD_LEN];
    // 0x41 is `A` in every encoding, as a byte or as a code.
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
