/**
 * The program of the build with the imported data (the Makefile of this
 * directory, `rake test:builds`): it is linked with the objects of the common
 * sources and of the sources of a few encodings (sources.mk), built with
 * `NARAKU_SHARED_DATA_IMPORTED` (naraku/internal/charset.h) and without it,
 * and prints the answers of some operations through both charsets of the
 * encodings; the two outputs must be the same. With
 * `NARAKU_SHARED_DATA_IMPORTED` it first checks that the pointers of the
 * encodings of `NARAKU_INIT_ENCODINGS` to the data of the common sources are
 * NULL and that the other encodings have no NULL pointer, calls the functions
 * of those encodings twice, and checks that no pointer is left NULL.
 */

#include <naraku.h>
#include <naraku/internal/charset.h>

#include <stdio.h>

static const struct {
  const char* name;
  const nk_encoding_t* encoding;
  /**
   * The codes to ask: `0..last`, and `first_wide..last_wide` (none when
   * `first_wide` is larger than `last_wide`).
   */
  uint32_t last;
  uint32_t first_wide;
  uint32_t last_wide;
  /** Whether it is of `NARAKU_INIT_ENCODINGS`. */
  int imported;
} ENCODINGS[] = {
  {"UTF-16LE", &nk_encoding_utf_16le, 0x5FF, 0x1E00, 0x1FFF, 1},
  {"IBM437", &nk_encoding_ibm437, 0xFF, 1, 0, 1},
  {"ISO-8859-2", &nk_encoding_iso_8859_2, 0xFF, 1, 0, 0},
  {"MacJapanese", &nk_encoding_mac_japanese, 0xFF, 0x8140, 0x84FF, 0},
};
#define ENCODING_COUNT (sizeof(ENCODINGS) / sizeof(ENCODINGS[0]))

static const nk_char_prop_t PROPS[] = {NK_CHAR_PROP_ALPHA, NK_CHAR_PROP_UPPER, NK_CHAR_PROP_LOWER, NK_CHAR_PROP_WORD};
static const nk_case_map_op_t OPS[] = {NK_CASE_MAP_UPCASE, NK_CASE_MAP_DOWNCASE, NK_CASE_MAP_CAPITALIZE};

#if defined(NARAKU_SHARED_DATA_IMPORTED)
static int failures = 0;

static void check_pointers(const char* name, const nk_encoding_t* enc, int imported, int initialized) {
  // Before the functions run, the pointers of an encoding of
  // NARAKU_INIT_ENCODINGS to the data of the common sources are NULL (the
  // others are not: those to the data of the sources of its base). A table
  // charset has its case mapping of strings and its set.
  const ink_charset_t* compat = enc->compat_charset;
  int nulls = (compat == NULL) + (enc->consistent_charset == NULL);
  if (compat == NULL || compat->kind == INK_CHARSET_KIND_TABLE) {
    nulls += enc->case_map_table == NULL;
  }
  if (compat != NULL && compat->kind == INK_CHARSET_KIND_TABLE) {
    nulls += compat->constant_start == NULL;
  }
  if (imported && !initialized ? nulls == 0 : nulls != 0) {
    fprintf(
      stderr,
      "failed: %s has %d NULL pointers %s the functions\n",
      name,
      nulls,
      initialized ? "after" : "before"
    );
    failures++;
  }
}

static void initialize(void) {
  INK_ENCODING_UTF_16LE_INIT();
  INK_ENCODING_IBM437_INIT();
}
#endif

static void print_answers(const char* name, const nk_encoding_t* enc, nk_charset_mode_t m, uint32_t code) {
  printf("%s %d %04X:", name, (int)m, code);
  for (size_t p = 0; p < sizeof(PROPS) / sizeof(PROPS[0]); p++) {
    printf(" %d", nk_encoding_has(enc, m, code, PROPS[p]));
  }
  printf(" %d", nk_encoding_starts_constant(enc, m, code, NK_UNICODE_VERSION));
  uint32_t codes[NK_MAX_CASE_MAP_LEN + NK_MAX_FOLD_LEN];
  size_t len = nk_encoding_fold(enc, m, nk_case_fold_default(), code, codes);
  printf(" fold");
  for (size_t i = 0; i < len; i++) {
    printf(" %04X", codes[i]);
  }
  for (size_t o = 0; o < sizeof(OPS) / sizeof(OPS[0]); o++) {
    len = nk_encoding_case_map_code(enc, m, OPS[o], NK_CASE_MAP_LOCALE_NONE, code, codes);
    printf(" map");
    for (size_t i = 0; i < len; i++) {
      printf(" %04X", codes[i]);
    }
  }
  printf("\n");
}

int main(void) {
#if defined(NARAKU_SHARED_DATA_IMPORTED)
  for (size_t e = 0; e < ENCODING_COUNT; e++) {
    check_pointers(ENCODINGS[e].name, ENCODINGS[e].encoding, ENCODINGS[e].imported, 0);
  }
  initialize();
  initialize();
  for (size_t e = 0; e < ENCODING_COUNT; e++) {
    check_pointers(ENCODINGS[e].name, ENCODINGS[e].encoding, ENCODINGS[e].imported, 1);
  }
  if (failures != 0) {
    return 1;
  }
#endif
  for (size_t e = 0; e < ENCODING_COUNT; e++) {
    const char* name = ENCODINGS[e].name;
    const nk_encoding_t* enc = ENCODINGS[e].encoding;
    for (int m = NK_CHARSET_COMPAT; m <= NK_CHARSET_CONSISTENT; m++) {
      for (uint32_t code = 0; code <= ENCODINGS[e].last; code++) {
        print_answers(name, enc, (nk_charset_mode_t)m, code);
      }
      for (uint32_t code = ENCODINGS[e].first_wide; code <= ENCODINGS[e].last_wide; code++) {
        print_answers(name, enc, (nk_charset_mode_t)m, code);
      }
    }
  }
  return 0;
}
