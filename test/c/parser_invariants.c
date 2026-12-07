/**
 * Invariants of the parser (`include/naraku/syntax.h`) on random patterns,
 * made of the fragments of the syntax, characters of the encoding and random
 * bytes, with random options:
 *
 * - Parsing ends with success or with an error code of the parser, never
 *   anything else, and the place of an error is within the pattern.
 * - The tree lives in the arena of the parser until the parser is freed.
 * - The light parser (`nk_prism_parse_regexp`, with the encoding for prism of
 *   the same name) decides as the parser and the resolution of the references
 *   do: the same error at the same place, the same warnings, and the same
 *   table of the captures (but the limits of the size of the tree and of the
 *   stack).
 *
 * Each pattern is in its own allocation of its exact size, so that a read
 * beyond the end is caught by a checker of memory safety.
 */

#include "test_support.h"

#include <naraku/encoding.h>
#include <naraku_prism.h>
#include <naraku/syntax.h>
#include <naraku/internal/syntax.h>

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static const char* const FRAGMENTS[] = {
  "a",
  "b",
  "\\",
  "(",
  ")",
  "(?:",
  "(?<n>",
  "(?'n'",
  "\\k<n>",
  "\\g<n>",
  "\\g<0>",
  "(?i)",
  "(?i:",
  "(?x)",
  "(?m-i)",
  "(?=",
  "(?!",
  "(?<=",
  "(?<!",
  "(?>",
  "(?~",
  "(?(1)",
  "(?(<n>)",
  "\\1",
  "\\2",
  "\\10",
  "[",
  "]",
  "[^",
  "-",
  "&&",
  "[:alpha:]",
  "[[:^word:]]",
  "\\p{Alpha}",
  "\\p{^Han}",
  "\\P{L}",
  "\\p{",
  "}",
  "*",
  "+",
  "?",
  "*?",
  "??",
  "+?",
  "++",
  "{",
  "{2}",
  "{2,3}",
  "{,3}",
  "{1,}?",
  "|",
  "^",
  "$",
  ".",
  "\\A",
  "\\z",
  "\\Z",
  "\\b",
  "\\B",
  "\\G",
  "\\K",
  "\\R",
  "\\X",
  "\\h",
  "\\w",
  "\\d",
  "\\s",
  "\\x",
  "\\x4",
  "\\x41",
  "\\x{3042}",
  "\\x{41 42}",
  "\\x{",
  "\\N{",
  "\\u",
  "\\u3042",
  "\\u{1F600}",
  "\\u{61 62}",
  "\\q{",
  "\\q",
  "\\0",
  "\\07",
  "\\c",
  "\\cA",
  "\\C-a",
  "\\M-a",
  "\\M-\\C-a",
  "\\e",
  "\\n",
  "\\t",
  "#",
  "\n",
  " ",
  "(?#c)",
  "\\Q",
  "\\E",
  "\\y",
  "(*class_sets)",
  "(*string_escapes)",
  "(*unicode_consistent)",
  "(*strict_escapes=off)",
  "(*grapheme_cluster_boundaries)",
  "(*strict_assertion_quantifiers)",
  "(*character_names)",
  "(*possessive_intervals)",
  "(*max_interval_bound=1)",
  "(*max_parse_depth=1)",
  "(*timeout=0.5)",
  "(**max_memo_table_size=1)",
  "(**no_backtrack)",
  "(**must_be_memoizable)",
  "(**memo_table=none)",
  "(**foo=1)",
  "(**",
  "--",
  "~~",
  "\\N{LATIN SMALL LETTER A}",
  "\\N{KEYCAP DIGIT ONE}",
  "\\p{RGI_Emoji}",
  "\\k<-1>",
  "\\g<+1>",
  "(?(<m>)",
  "(?<m>",
  "\\k<m>",
  "\\o",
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

void test_random_parser_pattern(const nk_encoding_t* enc, test_rng_t* rng, test_buf_t* buf) {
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

nk_parser_options_t test_parser_options(uint32_t bits) {
  nk_parser_options_t options = nk_parser_options_default();
  options.extended_mode = (bits & 1) != 0;
  options.ignore_case = (bits & 2) != 0;
  options.dot_allows_newline = (bits & 4) != 0;
  options.class_sets = (bits & 8) != 0;
  options.unicode_consistent = (bits & 256) != 0;
  options.strict_escapes = (bits & 512) != 0;
  options.grapheme_cluster_boundaries = (bits & 1024) != 0;
  options.strict_assertion_quantifiers = (bits & 2048) != 0;
  options.character_names = (bits & 4096) != 0;
  options.possessive_intervals = (bits & 8192) != 0;
  options.string_escapes = (bits & 16384) != 0;
  options.char_type_is_ascii_only = (bits & 16) != 0;
  options.posix_char_class_is_ascii_only = (bits & 32) != 0;
  options.case_fold.kind = (bits & 64) != 0 ? NK_CASE_FOLD_FULL : NK_CASE_FOLD_SIMPLE;
  // Small limits sometimes, to reach the errors of the limits.
  if ((bits & 128) != 0) {
    options.limits.max_parse_depth = 2;
    options.limits.max_interval_bound = 5;
    // One chunk of the arena: a large tree fails in the middle of parsing.
    options.limits.max_parse_arena_size = 4096;
  }
  return options;
}

static nk_parser_options_t random_options(test_rng_t* rng) {
  return test_parser_options(test_rng_below(rng, 1u << TEST_PARSER_OPTION_BITS));
}

// Checks that the warnings of `parser` are within the pattern of `n` bytes.
static void check_warnings(const nk_parser_t* parser, size_t n, const char* hex) {
  size_t len;
  const nk_parser_warning_t* warnings = nk_parser_warnings(parser, &len);
  for (size_t i = 0; i < len; i++) {
    CHECK(
      warnings[i].offset <= n && warnings[i].length <= n - warnings[i].offset,
      "%s: a warning at %zu+%zu out of %zu bytes",
      hex,
      warnings[i].offset,
      warnings[i].length,
      n
    );
  }
}

static bool same_pbuf(const nk_pbuf_t* a, const nk_pbuf_t* b) {
  size_t len = (size_t)(a->bytes_end - a->bytes);
  return len == (size_t)(b->bytes_end - b->bytes) && (len == 0 || memcmp(a->bytes, b->bytes, len) == 0);
}

// The encoding for prism of the same name as `enc`, or `NULL`.
static const nk_prism_encoding_t* prism_encoding_of(const nk_encoding_t* enc) {
#define PRISM_ENCODING_OF(name)       \
  if (enc == &nk_encoding_##name) {   \
    return &nk_prism_encoding_##name; \
  }
  NK_PRISM_ENCODING_NAMES(PRISM_ENCODING_OF)
#undef PRISM_ENCODING_OF
  return NULL;
}

// Compares the light parser with the parser and the resolution of the
// references on a pattern.
// Returns whether they were compared.
// Compares what the light parser gives to its callbacks with the parser.
typedef struct {
  const nk_parser_t* full;
  size_t warnings_len;
  bool same_warnings;
  size_t names_len;
  bool same_names;
} light_record_t;

static void light_warning(void* data, nk_warning_t warning, size_t offset, size_t length) {
  light_record_t* r = data;
  size_t full_len;
  const nk_parser_warning_t* full = nk_parser_warnings(r->full, &full_len);
  size_t i = r->warnings_len++;
  if (i >= full_len || full[i].warning != warning || full[i].offset != offset || full[i].length != length) {
    r->same_warnings = false;
  }
}

static void light_named_capture(
  void* data,
  const uint8_t* name_bytes,
  const uint8_t* name_bytes_end,
  size_t name_offset,
  size_t name_length,
  const uint32_t* capture_nums,
  size_t capture_nums_len
) {
  light_record_t* r = data;
  size_t i = r->names_len++;
  if (!r->full->has_named_captures || i >= r->full->capture_entries_len) {
    r->same_names = false;
    return;
  }
  const nk_capture_entry_t* entry = &r->full->capture_entries[i];
  nk_pbuf_t name = {.bytes = name_bytes, .bytes_end = name_bytes_end};
  if (
    !same_pbuf(&entry->name_buf, &name) || entry->name_offset != name_offset || entry->name_length != name_length ||
    entry->capture_nums_len != capture_nums_len ||
    memcmp(entry->capture_nums, capture_nums, capture_nums_len * sizeof(uint32_t)) != 0
  ) {
    r->same_names = false;
  }
}

// The errors that the light parser reports when it recovers from them.
typedef struct {
  size_t len;
  // The error of the result, to be found among them.
  nk_error_t error;
  size_t error_offset;
  size_t error_length;
  bool has_error;
  size_t last_offset;
  bool in_order;  // in the order of their places
  size_t n;       // the length of the pattern
  bool in_pattern;
  bool of_pattern;  // all the errors are of the pattern or the limits
} light_errors_t;

static void light_error(void* data, nk_error_t error, size_t offset, size_t length) {
  light_errors_t* r = data;
  if (r->len++ > 0 && offset < r->last_offset) {
    r->in_order = false;
  }
  r->last_offset = offset;
  if (error == r->error && offset == r->error_offset && length == r->error_length) {
    r->has_error = true;
  }
  if (offset > r->n || length > r->n - offset) {
    r->in_pattern = false;
  }
  nk_error_category_t category = nk_error_category(error);
  if (category != NK_ERROR_CATEGORY_PATTERN && category != NK_ERROR_CATEGORY_LIMIT) {
    r->of_pattern = false;
  }
}

bool test_check_light_parser(const nk_encoding_t* enc, const uint8_t* pattern, size_t n, nk_parser_options_t options) {
  if (prism_encoding_of(enc) == NULL) {
    return false;
  }
  const char* hex = test_hex(pattern, n);
  nk_parser_t full;
  if (nk_parser_init(pattern, pattern + n, enc, options, &full) != NK_SUCCESS) {
    CHECK(false, "init of %s", hex);
    return false;
  }

  nk_node_t* node = NULL;
  nk_error_t full_err = nk_parser_parse(&full, &node);
  if (full_err == NK_SUCCESS) {
    full_err = nk_parser_postprocess(&full, node);
  }

  light_record_t record = {.full = &full, .same_warnings = true, .same_names = true};
  nk_prism_regexp_callbacks_t callbacks = {
    .data = &record,
    .warning = light_warning,
    .named_capture = light_named_capture,
  };
  nk_prism_regexp_result_t light =
    nk_prism_parse_regexp(pattern, pattern + n, prism_encoding_of(enc), options, &callbacks);
  nk_error_t light_err = light.error;

  bool compared = false;
  if (full_err == NK_ERR_ARENA_SIZE_LIMIT_EXCEEDED || light_err == NK_ERR_ARENA_SIZE_LIMIT_EXCEEDED) {
    // The tree is not made by the light parser.
  } else if (full_err == NK_ERR_STACK_LIMIT_EXCEEDED || light_err == NK_ERR_STACK_LIMIT_EXCEEDED) {
    // The frames of the two parsers are not of the same size (e.g., under a
    // limit of the stack written at the head of the pattern).
  } else {
    // The warnings are of the lexer, which reads the same tokens; but the
    // parser may have no room for one in the arena with the tree, and stop at
    // an error of the pattern before it returns the failure of the warning.
    size_t full_len;
    nk_parser_warnings(&full, &full_len);
    CHECK(
      full.warnings_error != NK_SUCCESS || (record.same_warnings && record.warnings_len == full_len),
      "%s: the warnings (%zu and %zu of the light parser)",
      hex,
      full_len,
      record.warnings_len
    );

    compared = true;
    CHECK(full_err == light_err, "%s: error %d, and %d of the light parser", hex, (int)full_err, (int)light_err);
    if (full_err != NK_SUCCESS && full_err == light_err) {
      size_t offset = full.error_bytes == NULL ? 0 : (size_t)(full.error_bytes - pattern);
      size_t length =
        full.error_bytes == NULL || full.error_bytes_end == NULL || full.error_bytes_end < full.error_bytes
          ? 0
          : (size_t)(full.error_bytes_end - full.error_bytes);
      CHECK(
        offset == light.error_offset && length == light.error_length,
        "%s: the place of the error %d",
        hex,
        (int)full_err
      );
    }
    // Reading on after the errors, the light parser reports the error of the
    // parser among the others, all within the pattern and in the order of
    // their places.
    light_errors_t errors = {
      .error = light_err,
      .error_offset = light.error_offset,
      .error_length = light.error_length,
      .in_order = true,
      .n = n,
      .in_pattern = true,
      .of_pattern = true,
    };
    nk_prism_regexp_callbacks_t error_callbacks = {.data = &errors, .error = light_error};
    nk_prism_regexp_result_t recovering =
      nk_prism_parse_regexp(pattern, pattern + n, prism_encoding_of(enc), options, &error_callbacks);
    if (recovering.error != NK_ERR_ARENA_SIZE_LIMIT_EXCEEDED) {
      CHECK(
        recovering.error == light_err && recovering.error_offset == light.error_offset &&
          recovering.error_length == light.error_length,
        "%s: error %d recovering, and %d",
        hex,
        (int)recovering.error,
        (int)light_err
      );
      CHECK(
        light_err == NK_SUCCESS ? errors.len == 0 : errors.has_error,
        "%s: the error of the parser among %zu errors recovering",
        hex,
        errors.len
      );
      CHECK(errors.in_order, "%s: the errors recovering out of the order of their places", hex);
      CHECK(errors.in_pattern, "%s: an error recovering out of the pattern", hex);
      CHECK(errors.of_pattern, "%s: an error recovering not of the pattern or a limit", hex);
    }

    if (full_err == NK_SUCCESS && light_err == NK_SUCCESS) {
      // Without the names, the light parser gives no names.
      bool same_table = full.num_capture_groups == light.num_capture_groups &&
                        full.has_named_captures == light.has_named_captures && record.same_names &&
                        (full.has_named_captures ? full.capture_entries_len : 0) == record.names_len;
      CHECK(same_table, "%s: the table of the captures", hex);
    }
  }

  nk_parser_free(&full);
  return compared;
}

bool test_check_parser(const nk_encoding_t* enc, const uint8_t* pattern, size_t n, nk_parser_options_t options) {
  const char* hex = test_hex(pattern, n);
  bool parsed = false;
  nk_parser_t parser;
  nk_error_t err = nk_parser_init(pattern, pattern + n, enc, options, &parser);
  if (!CHECK(err == NK_SUCCESS, "init of %s: %d", hex, (int)err)) {
    return false;
  }
  nk_node_t* node = NULL;
  err = nk_parser_parse(&parser, &node);
  if (err == NK_SUCCESS) {
    parsed = true;
    CHECK(node != NULL || n == 0, "parse of %s: no tree", hex);
    if (node != NULL) {
      err = nk_parser_postprocess(&parser, node);
    }
  } else {
    CHECK(node == NULL, "parse of %s: a tree with the error %d", hex, (int)err);
  }
  if (err != NK_SUCCESS) {
    // An error of the pattern or of a limit (not of the memory or a bug),
    // at a place within the pattern.
    nk_error_category_t category = nk_error_category(err);
    CHECK(
      category == NK_ERROR_CATEGORY_PATTERN || category == NK_ERROR_CATEGORY_LIMIT,
      "parse of %s: error %d (%s)",
      hex,
      (int)err,
      err == NK_ERR_PARSER_BUG ? "a bug of the parser" : "not an error of the pattern or a limit"
    );
    CHECK(
      parser.error_bytes == NULL ||
        (parser.error_bytes >= pattern && parser.error_bytes <= pattern + n &&
         parser.error_bytes_end >= parser.error_bytes && parser.error_bytes_end <= pattern + n),
      "parse of %s: the place of the error %d is out of the pattern",
      hex,
      (int)err
    );
  }
  check_warnings(&parser, n, hex);
  // The tree is freed with the parser.
  nk_parser_free(&parser);
  return parsed;
}

static void test_light_parser(const void* arg) {
  (void)arg;
  test_rng_t rng = test_rng_new(0x6c69676874ULL);
  test_buf_t buf = {NULL, 0, 0};
  size_t patterns = test_by_depth(10000, 40000, 400000);
  size_t compared = 0;
  for (size_t i = 0; i < patterns; i++) {
    // Only the encodings for prism (not UTF-16 and UTF-32).
    const nk_encoding_t* enc;
    do {
      enc = ENCODINGS[test_rng_below(&rng, (uint32_t)ENCODING_COUNT)];
    } while (prism_encoding_of(enc) == NULL);
    test_random_parser_pattern(enc, &rng, &buf);
    uint8_t* pattern = test_xmalloc(buf.len);
    if (buf.len > 0) {
      memcpy(pattern, buf.bytes, buf.len);
    }
    if (test_check_light_parser(enc, pattern, buf.len, random_options(&rng))) {
      compared++;
    }
    free(pattern);
  }
  CHECK(compared > patterns / 2, "only %zu of %zu patterns are compared", compared, patterns);
  test_buf_free(&buf);
}

static void test_random_patterns(const void* arg) {
  (void)arg;
  test_rng_t rng = test_rng_new(0x7061727365ULL);
  test_buf_t buf = {NULL, 0, 0};
  size_t patterns = test_by_depth(10000, 40000, 400000);
  size_t parsed = 0;
  for (size_t i = 0; i < patterns; i++) {
    const nk_encoding_t* enc = ENCODINGS[test_rng_below(&rng, (uint32_t)ENCODING_COUNT)];
    test_random_parser_pattern(enc, &rng, &buf);
    uint8_t* pattern = test_xmalloc(buf.len);
    if (buf.len > 0) {
      memcpy(pattern, buf.bytes, buf.len);
    }
    if (test_check_parser(enc, pattern, buf.len, random_options(&rng))) {
      parsed++;
    }
    free(pattern);
  }
  CHECK(parsed > patterns / 50, "only %zu of %zu patterns are parsed", parsed, patterns);
  test_buf_free(&buf);
}

// Parses `pattern` with `enc` (under `unicode_consistent` when `consistent`),
// whose last item is `\p{...}`, and looks up its name at its place (the stage
// after parsing does). Returns the error; on success, `*out_char_prop` is the
// property of the name.
static nk_error_t
parse_char_prop_with(const nk_encoding_t* enc, const char* pattern, bool consistent, nk_char_prop_t* out_char_prop) {
  nk_parser_options_t options = nk_parser_options_default();
  options.unicode_consistent = consistent;
  nk_parser_t parser;
  nk_error_t err =
    nk_parser_init((const uint8_t*)pattern, (const uint8_t*)pattern + strlen(pattern), enc, options, &parser);
  *out_char_prop = NK_MAX_CHAR_PROP + 1;
  if (err == NK_SUCCESS) {
    nk_node_t* node = NULL;
    err = nk_parser_parse(&parser, &node);
    if (err == NK_SUCCESS) {
      err = nk_parser_postprocess(&parser, node);
    }
    if (err == NK_SUCCESS && node != NULL && node->type == NK_NODE_TYPE_CONCAT) {
      const nk_concat_node_t* concat = (const nk_concat_node_t*)node;
      node = concat->children[concat->children_len - 1];
    }
    if (err == NK_SUCCESS) {
      if (node == NULL || node->type != NK_NODE_TYPE_CHAR_PROP) {
        err = NK_ERR_PARSER_BUG;
      } else {
        const nk_char_prop_node_t* char_prop = (const nk_char_prop_node_t*)node;
        nk_prop_name_t prop;
        err = ink_lookup_prop_name(
          enc,
          char_prop->char_settings.charset_mode,
          char_prop->class_sets,
          char_prop->string_escapes,
          &char_prop->name_buf,
          &prop
        );
        if (err == NK_SUCCESS) {
          *out_char_prop = prop.char_prop;
        }
      }
    }
  }
  nk_parser_free(&parser);
  return err;
}

// US-ASCII and ASCII-8BIT under `(*unicode_consistent)`: `\p{...}` takes the names of Unicode, and
// the consistent charset (the Unicode charset limited to 0x00..0x7F) has the
// properties of Unicode: `\p{Lu}` is A..Z, and the bytes 0x80..0xFF of
// ASCII-8BIT are Cn. From the parser to the sets that a match under the switch uses
// (the ranges and the membership of the property of the node in the
// consistent charset).
static void test_strict_char_prop_ascii(const void* arg) {
  (void)arg;
  const nk_encoding_t* const encodings[] = {&nk_encoding_us_ascii, &nk_encoding_ascii_8bit};
  nk_char_prop_t lu;
  nk_char_prop_t cn;
  CHECK(nk_prop_lookup((const uint8_t*)"Lu", 2, &lu) == NK_SUCCESS, "Lu");
  CHECK(nk_prop_lookup((const uint8_t*)"Cn", 2, &cn) == NK_SUCCESS, "Cn");
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  for (size_t e = 0; e < sizeof(encodings) / sizeof(encodings[0]); e++) {
    const nk_encoding_t* enc = encodings[e];
    nk_char_prop_t parsed;
    nk_error_t err = parse_char_prop_with(enc, "\\p{Lu}", true, &parsed);
    CHECK(err == NK_SUCCESS && parsed == lu, "encoding %zu: \\p{Lu} under unicode_consistent: %d", e, (int)err);
    nk_char_prop_t ignored;
    err = parse_char_prop_with(enc, "(*unicode_consistent)\\p{Lu}", false, &ignored);
    CHECK(err == NK_SUCCESS, "encoding %zu: (*unicode_consistent)\\p{Lu}: %d", e, (int)err);
    err = parse_char_prop_with(enc, "(?:(*unicode_consistent)a)\\p{Lu}", false, &ignored);
    CHECK(
      err == NK_ERR_UNSUPPORTED_CHAR_PROPERTY_IN_PATTERN,
      "encoding %zu: \\p{Lu} after a group with the switch: %d",
      e,
      (int)err
    );
    err = parse_char_prop_with(enc, "\\p{Lu}", false, &ignored);
    CHECK(
      err == NK_ERR_UNSUPPORTED_CHAR_PROPERTY_IN_PATTERN,
      "encoding %zu: \\p{Lu} without the switch: %d",
      e,
      (int)err
    );

    nk_ranges_t ranges;
    // The set of the node: the char_prop of the node in the consistent charset.
    err = nk_encoding_prop_ranges_cached(enc, NK_CHARSET_CONSISTENT, parsed, cache, &ranges);
    CHECK(
      err == NK_SUCCESS && ranges.len == 1 && ranges.ranges[0].first == 0x41 && ranges.ranges[0].last == 0x5A,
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
  nk_encoding_cache_free(cache);
}

// Parses `pattern` (of UTF-8), whose last item is `\p{...}` or `\N{...}`, and
// looks up its name at its place with the switches of the node, as the stage
// after parsing does. Returns the error.
static nk_error_t parse_and_look_up_name(const char* pattern) {
  nk_parser_options_t options = nk_parser_options_default();
  options.character_names = true;
  const nk_encoding_t* enc = &nk_encoding_utf_8;
  nk_parser_t parser;
  nk_error_t err =
    nk_parser_init((const uint8_t*)pattern, (const uint8_t*)pattern + strlen(pattern), enc, options, &parser);
  if (err == NK_SUCCESS) {
    nk_node_t* node = NULL;
    err = nk_parser_parse(&parser, &node);
    if (err == NK_SUCCESS && node != NULL && node->type == NK_NODE_TYPE_CONCAT) {
      const nk_concat_node_t* concat = (const nk_concat_node_t*)node;
      node = concat->children[concat->children_len - 1];
    }
    while (err == NK_SUCCESS && node != NULL && node->type == NK_NODE_TYPE_GROUP) {
      node = ((const nk_group_node_t*)node)->child;
    }
    if (err == NK_SUCCESS && node != NULL && node->type == NK_NODE_TYPE_CHAR_PROP) {
      const nk_char_prop_node_t* char_prop = (const nk_char_prop_node_t*)node;
      nk_prop_name_t prop;
      err = ink_lookup_prop_name(
        enc,
        char_prop->char_settings.charset_mode,
        char_prop->class_sets,
        char_prop->string_escapes,
        &char_prop->name_buf,
        &prop
      );
    } else if (err == NK_SUCCESS && node != NULL && node->type == NK_NODE_TYPE_CHAR_NAME) {
      const nk_char_name_node_t* char_name_node = (const nk_char_name_node_t*)node;
      nk_char_name_t char_name;
      err = ink_lookup_char_name(
        enc,
        char_name_node->char_settings.charset_mode,
        char_name_node->string_escapes,
        &char_name_node->name.name_buf,
        &char_name
      );
    } else if (err == NK_SUCCESS) {
      err = NK_ERR_PARSER_BUG;
    }
  }
  nk_parser_free(&parser);
  return err;
}

// A named character sequence needs `(*string_escapes)`, and a property of
// strings both `(*string_escapes)` and `(*class_sets)`, where the node is.
static void test_names_of_strings_need_switches(const void* arg) {
  (void)arg;
  static const struct {
    const char* pattern;
    nk_error_t error;
  } CASES[] = {
    {"\\N{KEYCAP DIGIT ONE}", NK_ERR_STRING_ESCAPES_REQUIRED},
    {"(*class_sets)\\N{KEYCAP DIGIT ONE}", NK_ERR_STRING_ESCAPES_REQUIRED},
    {"(*string_escapes)\\N{KEYCAP DIGIT ONE}", NK_SUCCESS},
    {"(*string_escapes)(?:(*string_escapes=off)\\N{KEYCAP DIGIT ONE})", NK_ERR_STRING_ESCAPES_REQUIRED},
    {"\\N{LATIN SMALL LETTER A}", NK_SUCCESS},
    {"\\p{RGI_Emoji}", NK_ERR_STRING_ESCAPES_REQUIRED},
    {"(*class_sets)\\p{RGI_Emoji}", NK_ERR_STRING_ESCAPES_REQUIRED},
    {"(*string_escapes)\\p{RGI_Emoji}", NK_ERR_CLASS_SETS_REQUIRED},
    {"(*string_escapes)(*class_sets)\\p{RGI_Emoji}", NK_SUCCESS},
    {"\\p{Lu}", NK_SUCCESS},
  };
  for (size_t i = 0; i < sizeof(CASES) / sizeof(CASES[0]); i++) {
    nk_error_t err = parse_and_look_up_name(CASES[i].pattern);
    CHECK(err == CASES[i].error, "%s: %d (expected %d)", CASES[i].pattern, (int)err, (int)CASES[i].error);
  }
}

void parser_invariants_register(test_add_fn_t add) {
  add("parser/random_patterns", test_random_patterns, NULL);
  add("parser/light_parser", test_light_parser, NULL);
  add("parser/strict_char_prop_ascii", test_strict_char_prop_ascii, NULL);
  add("parser/names_of_strings_need_switches", test_names_of_strings_need_switches, NULL);
}
