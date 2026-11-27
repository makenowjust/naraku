/**
 * Invariants of the parser (`include/naraku_syntax.h`) on random patterns,
 * made of the fragments of the syntax, characters of the encoding and random
 * bytes, with random options:
 *
 * - Parsing ends with success or with an error code of the parser, never
 *   anything else, and the place of an error is within the pattern.
 * - A tree made owned (`nk_node_to_owned`) outlives the parser and the pattern.
 *
 * Each pattern is in its own allocation of its exact size, so that a read
 * beyond the end is caught by a checker of memory safety.
 */

#include "test_support.h"

#include <naraku_encoding.h>
#include <naraku_syntax.h>

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static const char* const FRAGMENTS[] = {
  "a",      "b",         "\\",          "(",          ")",         "(?:",    "(?<n>", "(?'n'", "\\k<n>",    "\\g<n>",
  "\\g<0>", "(?i)",      "(?i:",        "(?x)",       "(?m-i)",    "(?=",    "(?!",   "(?<=",  "(?<!",      "(?>",
  "(?~",    "(?(1)",     "(?(<n>)",     "\\1",        "\\2",       "\\10",   "[",     "]",     "[^",        "-",
  "&&",     "[:alpha:]", "[[:^word:]]", "\\p{Alpha}", "\\p{^Han}", "\\P{L}", "\\p{",  "}",     "*",         "+",
  "?",      "*?",        "++",          "{",          "{2}",       "{2,3}",  "{,3}",  "{1,}?", "|",         "^",
  "$",      ".",         "\\A",         "\\z",        "\\Z",       "\\b",    "\\B",   "\\G",   "\\K",       "\\R",
  "\\X",    "\\h",       "\\w",         "\\d",        "\\s",       "\\x",    "\\x4",  "\\x41", "\\x{3042}", "\\x{",
  "\\u",    "\\u3042",   "\\u{1F600}",  "\\0",        "\\07",      "\\c",    "\\cA",  "\\C-a", "\\M-a",     "\\M-\\C-a",
  "\\e",    "\\n",       "\\t",         "#",          "\n",        " ",      "(?#c)", "\\Q",   "\\E",       "\\y",
};

#define FRAGMENT_COUNT (sizeof(FRAGMENTS) / sizeof(FRAGMENTS[0]))

static const nk_encoding_t* const ENCODINGS[] = {
  &nk_encoding_utf_8,
  &nk_encoding_us_ascii,
  &nk_encoding_ascii_8bit,
  &nk_encoding_iso_8859_1,
  &nk_encoding_shift_jis,
  &nk_encoding_euc_jp,
  &nk_encoding_gb18030,
  &nk_encoding_big5,
  &nk_encoding_emacs_mule,
  &nk_encoding_utf_16le,
  &nk_encoding_utf_32be,
};

#define ENCODING_COUNT (sizeof(ENCODINGS) / sizeof(ENCODINGS[0]))

// Appends the code to the pattern in the scheme of the encoding (nothing if it
// is not a character of the scheme).
static void append_code(test_buf_t* buf, nk_scheme_t s, uint32_t code) {
  uint8_t bytes[NK_SCHEME_MAX_CHAR_LEN];
  size_t len = test_encode(s, code, bytes, sizeof(bytes));
  test_buf_append(buf, bytes, len);
}

static void random_pattern(const nk_encoding_t* enc, test_rng_t* rng, test_buf_t* buf) {
  nk_scheme_t s = enc->scheme;
  const test_codes_t* valid = test_valid_codes(s);
  buf->len = 0;
  size_t pieces = test_rng_range(rng, 1, 24);
  for (size_t i = 0; i < pieces; i++) {
    uint32_t kind = test_rng_below(rng, 20);
    if (kind < 14) {
      // The fragments are ASCII: as codes of the scheme.
      for (const char* p = FRAGMENTS[test_rng_below(rng, (uint32_t)FRAGMENT_COUNT)]; *p != '\0'; p++) {
        append_code(buf, s, (uint8_t)*p);
      }
    } else if (kind < 18) {
      append_code(buf, s, valid->codes[test_rng_below(rng, (uint32_t)valid->count)]);
    } else {
      uint8_t b = (uint8_t)test_rng_below(rng, 256);
      test_buf_append(buf, &b, 1);
    }
  }
}

static nk_parser_options_t random_options(test_rng_t* rng) {
  nk_parser_options_t options = nk_parser_options_default();
  uint32_t bits = test_rng_below(rng, 1u << 8);
  options.is_extended_mode = (bits & 1) != 0;
  options.is_ignore_case = (bits & 2) != 0;
  options.dot_allows_newline = (bits & 4) != 0;
  options.char_class_is_strict = (bits & 8) != 0;
  options.char_type_is_ascii_only = (bits & 16) != 0;
  options.posix_char_class_is_ascii_only = (bits & 32) != 0;
  options.fold_flags = (bits & 64) != 0 ? NK_FOLD_FULL : NK_FOLD_DEFAULT;
  // Small limits sometimes, to reach the errors of the limits.
  if ((bits & 128) != 0) {
    options.max_parse_depth_limit = 4;
    options.max_capture_depth_limit = 3;
    options.range_quantifier_max_repetition_limit = 5;
  }
  return options;
}

typedef struct {
  const uint8_t* begin;
  const uint8_t* end;
  size_t warnings;
} warning_context_t;

static void count_warning(const nk_parser_t* parser, nk_warning_t warning, size_t offset, size_t length) {
  (void)warning;
  warning_context_t* context = parser->user_data;
  size_t n = (size_t)(context->end - context->begin);
  CHECK(offset <= n && length <= n - offset, "a warning at %zu+%zu out of %zu bytes", offset, length, n);
  context->warnings++;
}

static void test_random_patterns(const void* arg) {
  (void)arg;
  test_rng_t rng = test_rng_new(0x7061727365ULL);
  test_buf_t buf = {NULL, 0, 0};
  size_t patterns = test_by_depth(10000, 40000, 400000);
  size_t parsed = 0;
  for (size_t i = 0; i < patterns; i++) {
    const nk_encoding_t* enc = ENCODINGS[test_rng_below(&rng, (uint32_t)ENCODING_COUNT)];
    random_pattern(enc, &rng, &buf);
    uint8_t* pattern = test_xmalloc(buf.len);
    if (buf.len > 0) {
      memcpy(pattern, buf.bytes, buf.len);
    }
    const char* hex = test_hex(pattern, buf.len);
    warning_context_t context = {pattern, pattern + buf.len, 0};
    nk_parser_options_t options = random_options(&rng);
    options.warning_func = count_warning;
    options.user_data = &context;

    nk_parser_t parser;
    nk_error_t err = nk_parser_init(enc, pattern, pattern + buf.len, options, &parser);
    if (!CHECK(err == NK_SUCCESS, "init of %s: %d", hex, (int)err)) {
      free(pattern);
      continue;
    }
    nk_node_t* node = NULL;
    err = nk_parser_parse(&parser, &node);
    if (err == NK_SUCCESS) {
      parsed++;
      CHECK(node != NULL || buf.len == 0, "parse of %s: no tree", hex);
      if (node != NULL) {
        err = nk_node_to_owned(node);
        CHECK(err == NK_SUCCESS, "to_owned of %s: %d", hex, (int)err);
        err = nk_parser_postprocess(&parser, node);
      }
    } else {
      CHECK(node == NULL, "parse of %s: a tree with the error %d", hex, (int)err);
    }
    if (err != NK_SUCCESS) {
      // An error of the input (not of the memory or a bug), at a place within the pattern.
      CHECK(
        err <= NK_ERR_INVALID_BYTE_SEQUENCE,
        "parse of %s: error %d (%s)",
        hex,
        (int)err,
        err == NK_ERR_PARSER_BUG ? "a bug of the parser" : "not an error of the input"
      );
      CHECK(
        parser.error_bytes == NULL ||
          (parser.error_bytes >= pattern && parser.error_bytes <= pattern + buf.len &&
           parser.error_bytes_end >= parser.error_bytes && parser.error_bytes_end <= pattern + buf.len),
        "parse of %s: the place of the error %d is out of the pattern",
        hex,
        (int)err
      );
    }
    // The owned tree outlives the parser and the pattern.
    nk_parser_free(&parser);
    free(pattern);
    if (node != NULL) {
      nk_node_free(node);
    }
  }
  CHECK(parsed > patterns / 50, "only %zu of %zu patterns are parsed", parsed, patterns);
  test_buf_free(&buf);
}

// Parses `pattern` with `enc` (and `v` when `strict`), and returns the error;
// the tree is in `*out_node` on success (to free).
static nk_error_t parse_with(const nk_encoding_t* enc, const char* pattern, bool strict, nk_node_t** out_node) {
  nk_parser_options_t options = nk_parser_options_default();
  options.char_class_is_strict = strict;
  nk_parser_t parser;
  nk_error_t err =
    nk_parser_init(enc, (const uint8_t*)pattern, (const uint8_t*)pattern + strlen(pattern), options, &parser);
  *out_node = NULL;
  if (err == NK_SUCCESS) {
    err = nk_parser_parse(&parser, out_node);
    if (err == NK_SUCCESS && *out_node != NULL) {
      err = nk_node_to_owned(*out_node);
    }
  }
  nk_parser_free(&parser);
  return err;
}

// US-ASCII and ASCII-8BIT under `v`: `\p{...}` takes the names of Unicode, and
// the consistent charset (the Unicode charset limited to 0x00..0x7F) has the
// properties of Unicode: `\p{Lu}` is A..Z, and the bytes 0x80..0xFF of
// ASCII-8BIT are Cn. From the parser to the sets that a match under `v` uses
// (the ranges and the membership of the property of the node in the
// consistent charset).
static void test_strict_char_prop_ascii(const void* arg) {
  (void)arg;
  const nk_encoding_t* const encodings[] = {&nk_encoding_us_ascii, &nk_encoding_ascii_8bit};
  nk_char_prop_t lu;
  nk_char_prop_t cn;
  CHECK(nk_prop_lookup((const uint8_t*)"Lu", 2, &lu) == NK_SUCCESS, "Lu");
  CHECK(nk_prop_lookup((const uint8_t*)"Cn", 2, &cn) == NK_SUCCESS, "Cn");
  nk_prop_cache_t* cache = nk_prop_cache_new();
  for (size_t e = 0; e < sizeof(encodings) / sizeof(encodings[0]); e++) {
    const nk_encoding_t* enc = encodings[e];
    nk_node_t* node;
    nk_error_t err = parse_with(enc, "\\p{Lu}", true, &node);
    nk_char_prop_t parsed =
      node != NULL && node->base.type == NK_NODE_TYPE_CHAR_PROP ? node->char_prop.char_prop : NK_MAX_CHAR_PROP + 1;
    CHECK(err == NK_SUCCESS && parsed == lu, "encoding %zu: \\p{Lu} under v: %d", e, (int)err);
    if (node != NULL) {
      nk_node_free(node);
    }
    err = parse_with(enc, "(?v)\\p{Lu}", false, &node);
    CHECK(err == NK_SUCCESS, "encoding %zu: (?v)\\p{Lu}: %d", e, (int)err);
    if (node != NULL) {
      nk_node_free(node);
    }
    err = parse_with(enc, "\\p{Lu}", false, &node);
    CHECK(err == NK_ERR_UNSUPPORTED_CHAR_PROPERTY, "encoding %zu: \\p{Lu} without v: %d", e, (int)err);
    if (node != NULL) {
      nk_node_free(node);
    }

    nk_ranges_t ranges;
    // The set of the node: the char_prop of the node in the consistent charset.
    err = nk_encoding_prop_ranges_cached(enc, NK_CHARSET_CONSISTENT, parsed, cache, &ranges);
    CHECK(
      err == NK_SUCCESS && ranges.len == 1 && ranges.intervals[0] == 0x41 && ranges.intervals[1] == 0x5A,
      "encoding %zu: the ranges of Lu",
      e
    );
    uint32_t last = enc->scheme == NK_SCHEME_US_ASCII ? 0x7F : 0xFF;
    for (uint32_t code = 0; code <= last; code++) {
      CHECK(
        nk_encoding_has(enc, NK_CHARSET_CONSISTENT, code, parsed) == (code >= 0x41 && code <= 0x5A),
        "encoding %zu: 0x%X in Lu",
        e,
        code
      );
      CHECK(
        nk_encoding_has(enc, NK_CHARSET_CONSISTENT, code, cn) == (code >= 0x80),
        "encoding %zu: 0x%X in Cn",
        e,
        code
      );
    }
  }
  nk_prop_cache_free(cache);
}

void parser_invariants_register(test_add_fn_t add) {
  add("parser/random_patterns", test_random_patterns, NULL);
  add("parser/strict_char_prop_ascii", test_strict_char_prop_ascii, NULL);
}
