/**
 * Each pattern is in its own allocation of its exact size, so that a checker of memory safety catches a read beyond
 * the end.
 */

#include "test_support.h"

#include <naraku/encoding.h>
#include <naraku/engine.h>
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
  "(*strict_class_ranges)",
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
  "\\N{line feed}",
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
  options.strict_class_ranges = (bits & 32768) != 0;
  options.char_type_is_ascii_only = (bits & 16) != 0;
  options.posix_bracket_is_ascii_only = (bits & 32) != 0;
  options.case_fold.kind = (bits & 64) != 0 ? NK_CASE_FOLD_FULL : NK_CASE_FOLD_SIMPLE;
  if ((bits & 128) != 0) {
    options.limits.max_parse_depth = 2;
    options.limits.max_interval_bound = 5;
    // One chunk of the arena, so that a large tree fails in the middle of parsing.
    options.limits.max_parse_arena_size = 4096;
  }
  return options;
}

static nk_parser_options_t random_options(test_rng_t* rng) {
  return test_parser_options(test_rng_below(rng, 1u << TEST_PARSER_OPTION_BITS));
}

static void check_warnings(const nk_parse_result_t* result, size_t n, const char* hex) {
  size_t len;
  const nk_parser_warning_t* warnings = nk_parse_result_warnings(result, &len);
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

static bool same_bytes(const uint8_t* a, size_t a_len, const uint8_t* b, size_t b_len) {
  return a_len == b_len && (a_len == 0 || memcmp(a, b, a_len) == 0);
}

typedef struct {
  const nk_parse_result_t* full;
  size_t warnings_len;
  bool same_warnings;
  size_t names_len;
  bool same_names;
} light_record_t;

static void light_warning(void* data, nk_warning_t warning, size_t offset, size_t length) {
  light_record_t* r = data;
  size_t full_len;
  const nk_parser_warning_t* full = nk_parse_result_warnings(r->full, &full_len);
  size_t i = r->warnings_len++;
  if (i >= full_len || full[i].warning != warning || full[i].offset != offset || full[i].length != length) {
    r->same_warnings = false;
  }
}

static void light_named_capture(
  void* data,
  const uint8_t* name_bytes,
  size_t name_bytes_len,
  size_t name_offset,
  size_t name_length,
  const uint32_t* capture_nums,
  size_t capture_nums_len
) {
  light_record_t* r = data;
  size_t i = r->names_len++;
  size_t entries_len;
  const nk_capture_entry_t* entries = nk_parse_result_capture_entries(r->full, &entries_len);
  if (!nk_parse_result_has_named_captures(r->full) || i >= entries_len) {
    r->same_names = false;
    return;
  }
  const nk_capture_entry_t* entry = &entries[i];
  if (
    !same_bytes(entry->name_bytes, entry->name_bytes_len, name_bytes, name_bytes_len) ||
    entry->name_offset != name_offset || entry->name_length != name_length ||
    entry->capture_nums_len != capture_nums_len ||
    memcmp(entry->capture_nums, capture_nums, capture_nums_len * sizeof(uint32_t)) != 0
  ) {
    r->same_names = false;
  }
}

typedef struct {
  size_t len;
  // The error of the result, to be found among them.
  nk_error_t error;
  size_t error_offset;
  size_t error_length;
  bool has_error;
  size_t last_offset;
  bool in_order;
  size_t n;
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

// The encoding of the light parser is that of a pattern compiled without an
// error.
static void check_light_encoding(
  const nk_encoding_t* enc,
  const uint8_t* pattern,
  size_t n,
  nk_parser_options_t options,
  bool no_encoding,
  const char* hex
) {
  nk_parse_light_result_t light = nk_parse_light(pattern, n, enc, options, false, no_encoding, NULL);
  nk_parse_light_result_t prism = test_prism_parse_regexp(enc, pattern, n, options, false, no_encoding);
  CHECK(
    prism.error == light.error && prism.encoding == light.encoding,
    "%s: error %d of prism and %d of the light parser, the encoding %d and %d",
    hex,
    (int)prism.error,
    (int)light.error,
    (int)prism.encoding,
    (int)light.encoding
  );
  nk_pattern_options_t pattern_options = nk_pattern_options_default();
  pattern_options.parser_options = options;
  pattern_options.no_encoding = no_encoding;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  nk_pattern_t* compiled = NULL;
  nk_program_t* program = NULL;
  nk_error_t err = nk_pattern_new(pattern, n, enc, pattern_options, cache, NULL, &compiled, &program);
  if (err == NK_SUCCESS) {
    CHECK(light.error == NK_SUCCESS, "%s: error %d of the light parser, compiled", hex, (int)light.error);
    CHECK(
      light.error != NK_SUCCESS ||
        (test_light_encoding(light.encoding, enc) == nk_pattern_encoding(compiled) &&
         (light.encoding != NK_PARSE_LIGHT_ENCODING_NOT_FIXED) == nk_pattern_fixed_encoding(compiled)),
      "%s: the encoding %d of the light parser, and that of the scheme %d%s compiled",
      hex,
      (int)light.encoding,
      (int)nk_pattern_encoding(compiled)->scheme,
      nk_pattern_fixed_encoding(compiled) ? " (fixed)" : ""
    );
  }
  nk_program_free(program);
  nk_pattern_free(compiled);
  nk_encoding_cache_free(cache);
}

#define MAX_RECORDED_ERRORS 32

typedef struct {
  size_t len;
  nk_parser_error_t errors[MAX_RECORDED_ERRORS];
  bool in_first_fragment;
} recorded_errors_t;

static void record_error(recorded_errors_t* r, nk_error_t error, size_t offset, size_t length) {
  if (r->len < MAX_RECORDED_ERRORS) {
    r->errors[r->len] = (nk_parser_error_t){.error = error, .offset = offset, .length = length};
  }
  r->len++;
}

static void record_light_error(void* data, nk_error_t error, size_t offset, size_t length) {
  record_error(data, error, offset, length);
}

static void record_fragment_error(void* data, nk_error_t error, size_t fragment_index, size_t offset, size_t length) {
  recorded_errors_t* r = data;
  if (fragment_index != 0) {
    r->in_first_fragment = false;
  }
  record_error(r, error, offset, length);
}

static bool is_escape_error(nk_error_t error) {
  switch (error) {
    case NK_ERR_INCOMPLETE_ESCAPE:
    case NK_ERR_UNKNOWN_ESCAPE:
    case NK_ERR_INVALID_ESCAPED_BYTE_SEQUENCE:
    case NK_ERR_INCOMPLETE_ESCAPED_BYTE_SEQUENCE:
    case NK_ERR_INCOMPLETE_HEX_ESCAPE:
    case NK_ERR_INCOMPLETE_META_ESCAPE:
    case NK_ERR_INCOMPLETE_CONTROL_ESCAPE:
    case NK_ERR_INVALID_META_ESCAPE_CODE:
    case NK_ERR_INVALID_CONTROL_ESCAPE_CODE:
    case NK_ERR_DUPLICATE_META_ESCAPE:
    case NK_ERR_DUPLICATE_CONTROL_ESCAPE:
    case NK_ERR_TOO_LARGE_OCTAL_ESCAPE:
    case NK_ERR_INCOMPLETE_UNICODE_ESCAPE:
    case NK_ERR_EMPTY_CODE_ESCAPE_BRACE:
    case NK_ERR_INVALID_CODE_ESCAPE:
    case NK_ERR_UNTERMINATED_CODE_ESCAPE:
    case NK_ERR_UNICODE_ESCAPE_IN_NON_UNICODE_ENCODING:
    case NK_ERR_INVALID_CODE_POINT:
    case NK_ERR_CODE_POINT_OUT_OF_RANGE:
      return true;
    default:
      return false;
  }
}

// The pattern in ASCII without the line continuations, with another byte for
// each character out of ASCII.
static char* ascii_of_pattern(const nk_encoding_t* enc, const uint8_t* pattern, size_t n) {
  char* text = test_xmalloc(n + 1);
  size_t len = 0;
  for (size_t i = 0; i < n;) {
    nk_char_t c = nk_scheme_next(enc->scheme, pattern + i, n - i);
    bool is_ascii = c.status == NK_CHAR_VALID && c.code > 0 && c.code < 0x80;
    i += c.status == NK_CHAR_VALID ? c.len : 1;
    if (is_ascii && c.code == '\n' && len > 0 && text[len - 1] == '\\') {
      len--;
    } else {
      text[len++] = is_ascii ? (char)c.code : '\x7F';
    }
  }
  text[len] = '\0';
  return text;
}

static size_t count_in_text(const char* text, const char* word) {
  size_t count = 0;
  for (const char* p = strstr(text, word); p != NULL; p = strstr(p + 1, word)) {
    count++;
  }
  return count;
}

static void check_one_fragment(
  const nk_encoding_t* enc,
  const uint8_t* pattern,
  size_t n,
  nk_parser_options_t options,
  bool fixed_encoding,
  const char* hex
) {
  // The fragments are read without the switches in them, the number of the
  // groups, which `\10` may refer to, and the names of the POSIX brackets.
  char* text = ascii_of_pattern(enc, pattern, n);
  bool has_posix_bracket = count_in_text(text, "[:") > 0;
  bool is_read_alike = count_in_text(text, "(*strict_escapes") == 0 && count_in_text(text, "(*character_names") == 0 &&
                       count_in_text(text, "(*string_escapes") == 0 && count_in_text(text, "(") < 10 &&
                       !(has_posix_bracket && options.strict_escapes);
  free(text);
  if (!is_read_alike) {
    return;
  }

  recorded_errors_t light_errors = {.in_first_fragment = true};
  nk_parse_light_callbacks_t light_callbacks = {.data = &light_errors, .error = record_light_error};
  nk_parse_light_result_t light = nk_parse_light(pattern, n, enc, options, fixed_encoding, false, &light_callbacks);
  recorded_errors_t fragment_errors = {.in_first_fragment = true};
  nk_parse_fragments_callbacks_t callbacks = {.data = &fragment_errors, .error = record_fragment_error};
  const nk_fragment_t fragment = {.bytes = pattern, .bytes_len = n, .after_interpolation = false};
  nk_parse_fragments_result_t fragments =
    nk_parse_fragments(&fragment, 1, enc, options, fixed_encoding, false, &callbacks);
  CHECK(fragment_errors.in_first_fragment, "%s: an error out of the one fragment", hex);

  if (light.error == NK_SUCCESS) {
    CHECK(fragments.error == NK_SUCCESS, "%s: error %d of the fragment", hex, (int)fragments.error);
    return;
  }
  // The light parser reads a POSIX bracket not closed twice.
  if (!fixed_encoding || has_posix_bracket || light_errors.len > MAX_RECORDED_ERRORS) {
    return;
  }
  for (size_t i = 0; i < light_errors.len; i++) {
    if (!is_escape_error(light_errors.errors[i].error)) {
      return;
    }
  }
  bool same_errors = fragment_errors.len == light_errors.len;
  for (size_t i = 0; same_errors && i < light_errors.len; i++) {
    const nk_parser_error_t* e = &light_errors.errors[i];
    const nk_parser_error_t* f = &fragment_errors.errors[i];
    same_errors = f->error == e->error && f->offset == e->offset && f->length == e->length;
  }
  CHECK(
    same_errors,
    "%s: %zu errors of the fragment, and %zu of the light parser",
    hex,
    fragment_errors.len,
    light_errors.len
  );
  const nk_parser_error_t* first = &light_errors.errors[0];
  CHECK(
    light_errors.len == 0 || (fragments.error == first->error && fragments.error_offset == first->offset &&
                              fragments.error_length == first->length),
    "%s: error %d of the fragment, and %d of the light parser",
    hex,
    (int)fragments.error,
    (int)first->error
  );
}

bool test_check_light_parser(const nk_encoding_t* enc, const uint8_t* pattern, size_t n, nk_parser_options_t options) {
  const char* hex = test_hex(pattern, n);
  nk_parse_result_t* full = NULL;
  nk_parser_error_t full_error;
  nk_error_t full_err = nk_parse(pattern, n, enc, options, &full_error, &full);
  if (full == NULL) {
    CHECK(false, "init of %s", hex);
    return false;
  }

  light_record_t record = {.full = full, .same_warnings = true, .same_names = true};
  nk_parse_light_callbacks_t callbacks = {
    .data = &record,
    .warning = light_warning,
    .named_capture = light_named_capture,
  };
  nk_parse_light_result_t light = nk_parse_light(pattern, n, enc, options, true, false, &callbacks);
  nk_error_t light_err = light.error;

  bool compared = false;
  if (full_err == NK_ERR_ARENA_SIZE_LIMIT_EXCEEDED || light_err == NK_ERR_ARENA_SIZE_LIMIT_EXCEEDED) {
    // The tree is not made by the light parser.
  } else if (full_err == NK_ERR_STACK_LIMIT_EXCEEDED || light_err == NK_ERR_STACK_LIMIT_EXCEEDED) {
    // The frames of the two parsers are not of the same size.
  } else {
    // The parser may have no room for a warning in the arena with the nodes, and stop at an error of the pattern first.
    size_t full_len;
    nk_parse_result_warnings(full, &full_len);
    bool no_room = options.limits.max_parse_arena_size < nk_pattern_limits_default().max_parse_arena_size &&
                   full_err != NK_SUCCESS && full_len < record.warnings_len;
    CHECK(
      no_room || (record.same_warnings && record.warnings_len == full_len),
      "%s: the warnings (%zu and %zu of the light parser)",
      hex,
      full_len,
      record.warnings_len
    );

    compared = true;
    CHECK(full_err == light_err, "%s: error %d, and %d of the light parser", hex, (int)full_err, (int)light_err);
    if (full_err != NK_SUCCESS && full_err == light_err) {
      CHECK(
        full_error.offset == light.error_offset && full_error.length == light.error_length,
        "%s: the place of the error %d",
        hex,
        (int)full_err
      );
    }
    light_errors_t errors = {
      .error = light_err,
      .error_offset = light.error_offset,
      .error_length = light.error_length,
      .in_order = true,
      .n = n,
      .in_pattern = true,
      .of_pattern = true,
    };
    nk_parse_light_callbacks_t error_callbacks = {.data = &errors, .error = light_error};
    nk_parse_light_result_t recovering = nk_parse_light(pattern, n, enc, options, true, false, &error_callbacks);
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

    check_one_fragment(enc, pattern, n, options, false, hex);
    check_one_fragment(enc, pattern, n, options, true, hex);
    if (light_err == NK_SUCCESS || nk_error_category(light_err) == NK_ERROR_CATEGORY_PATTERN) {
      check_light_encoding(enc, pattern, n, options, false, hex);
      if (enc == &nk_encoding_ascii_8bit) {
        check_light_encoding(enc, pattern, n, options, true, hex);
      }
    }
    if (full_err == NK_SUCCESS && light_err == NK_SUCCESS) {
      // Without the names, the light parser gives no names.
      size_t entries_len;
      nk_parse_result_capture_entries(full, &entries_len);
      bool named = nk_parse_result_has_named_captures(full);
      bool same_table = nk_parse_result_num_capture_groups(full) == light.num_capture_groups &&
                        named == light.has_named_captures && record.same_names &&
                        (named ? entries_len : 0) == record.names_len;
      CHECK(same_table, "%s: the table of the captures", hex);
    }
  }

  nk_parse_result_free(full);
  return compared;
}

bool test_check_parser(const nk_encoding_t* enc, const uint8_t* pattern, size_t n, nk_parser_options_t options) {
  const char* hex = test_hex(pattern, n);
  nk_parse_result_t* result = NULL;
  nk_parser_error_t error;
  nk_error_t err = nk_parse(pattern, n, enc, options, &error, &result);
  if (!CHECK(result != NULL, "init of %s: %d", hex, (int)err)) {
    return false;
  }
  nk_node_t* root = NULL;
  nk_error_t root_err = nk_parse_result_root(result, &root);
  if (err == NK_SUCCESS) {
    CHECK(root_err == NK_SUCCESS || root_err == NK_ERR_MEMORY_ALLOCATION_FAILED, "parse of %s: no tree", hex);
  } else {
    CHECK(root_err == NK_ERR_INVALID_PARSE_RESULT, "parse of %s: a tree with the error %d", hex, (int)err);
  }
  nk_node_free(root);
  if (err != NK_SUCCESS) {
    nk_error_category_t category = nk_error_category(err);
    CHECK(
      category == NK_ERROR_CATEGORY_PATTERN || category == NK_ERROR_CATEGORY_LIMIT,
      "parse of %s: error %d (%s)",
      hex,
      (int)err,
      err == NK_ERR_PARSER_BUG ? "a bug of the parser" : "not an error of the pattern or a limit"
    );
    CHECK(
      error.offset <= n && error.length <= n - error.offset,
      "parse of %s: the place of the error %d is out of the pattern",
      hex,
      (int)err
    );
  }
  check_warnings(result, n, hex);
  nk_parse_result_free(result);
  return err == NK_SUCCESS;
}

static void test_light_parser(const void* arg) {
  (void)arg;
  test_rng_t rng = test_rng_new(0x6c69676874ULL);
  test_buf_t buf = {NULL, 0, 0};
  size_t patterns = test_by_depth(10000, 40000, 400000);
  size_t compared = 0;
  for (size_t i = 0; i < patterns; i++) {
    const nk_encoding_t* enc = ENCODINGS[test_rng_below(&rng, (uint32_t)ENCODING_COUNT)];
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

static nk_error_t
parse_char_prop_with(const nk_encoding_t* enc, const char* pattern, bool consistent, nk_char_prop_t* out_char_prop) {
  nk_parser_options_t options = nk_parser_options_default();
  options.unicode_consistent = consistent;
  nk_parse_result_t* result = NULL;
  nk_error_t err = nk_parse((const uint8_t*)pattern, strlen(pattern), enc, options, NULL, &result);
  *out_char_prop = NK_MAX_CHAR_PROP + 1;
  nk_node_t* root = NULL;
  if (err == NK_SUCCESS) {
    err = nk_parse_result_root(result, &root);
    const nk_node_t* node = root;
    if (err == NK_SUCCESS && node->type == NK_NODE_TYPE_CONCAT) {
      const nk_concat_node_t* concat = (const nk_concat_node_t*)node;
      node = concat->children[concat->children_len - 1];
    }
    if (err == NK_SUCCESS) {
      if (node == NULL || node->type != NK_NODE_TYPE_CHAR_PROP) {
        err = NK_ERR_PARSER_BUG;
      } else {
        const nk_char_prop_node_t* char_prop = (const nk_char_prop_node_t*)node;
        nk_prop_name_t prop;
        err = nk_encoding_prop_name_lookup(
          enc,
          char_prop->char_settings.charset_mode,
          char_prop->name_bytes,
          char_prop->name_bytes_len,
          &prop
        );
        if (err == NK_SUCCESS) {
          *out_char_prop = prop.char_prop;
        }
      }
    }
  }
  nk_node_free(root);
  nk_parse_result_free(result);
  return err;
}

static void test_strict_char_prop_ascii(const void* arg) {
  (void)arg;
  const nk_encoding_t* const encodings[] = {&nk_encoding_us_ascii, &nk_encoding_ascii_8bit};
  nk_prop_name_t lu_name;
  nk_prop_name_t cn_name;
  CHECK(nk_prop_name_lookup((const uint8_t*)"Lu", 2, &lu_name) == NK_SUCCESS, "Lu");
  CHECK(nk_prop_name_lookup((const uint8_t*)"Cn", 2, &cn_name) == NK_SUCCESS, "Cn");
  nk_char_prop_t lu = lu_name.char_prop;
  nk_char_prop_t cn = cn_name.char_prop;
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
      err == NK_ERR_UNSUPPORTED_CHAR_PROPERTY,
      "encoding %zu: \\p{Lu} after a group with the switch: %d",
      e,
      (int)err
    );
    err = parse_char_prop_with(enc, "\\p{Lu}", false, &ignored);
    CHECK(err == NK_ERR_UNSUPPORTED_CHAR_PROPERTY, "encoding %zu: \\p{Lu} without the switch: %d", e, (int)err);

    nk_code_ranges_t ranges;
    err = nk_encoding_prop_ranges(enc, NK_CHARSET_CONSISTENT, parsed, cache, &ranges);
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

static nk_error_t compile_name(const char* pattern) {
  nk_pattern_options_t options = nk_pattern_options_default();
  options.parser_options.character_names = true;
  nk_pattern_t* compiled = NULL;
  nk_program_t* program = NULL;
  nk_error_t err = nk_pattern_new(
    (const uint8_t*)pattern,
    strlen(pattern),
    &nk_encoding_utf_8,
    options,
    NULL,
    NULL,
    &compiled,
    &program
  );
  nk_program_free(program);
  nk_pattern_free(compiled);
  return err;
}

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
    nk_error_t err = compile_name(CASES[i].pattern);
    CHECK(err == CASES[i].error, "%s: %d (expected %d)", CASES[i].pattern, (int)err, (int)CASES[i].error);
  }
}

static void test_longest_names(const void* arg) {
  (void)arg;
  static const struct {
    const char* head;
    const char* tail;
    nk_error_t error;
  } NAMES[] = {
    {"\\p{L", "u}", NK_ERR_INVALID_CHAR_PROP_NAME_IN_PATTERN},
    {"\\N{LATIN SMALL LETTER", "A}", NK_ERR_INVALID_CHAR_NAME_IN_PATTERN},
  };
  for (size_t i = 0; i < sizeof(NAMES) / sizeof(NAMES[0]); i++) {
    size_t head_len = strlen(NAMES[i].head);
    size_t tail_len = strlen(NAMES[i].tail);
    size_t padding = 256 - (head_len - 3) - (tail_len - 1);
    for (size_t extra = 0; extra <= 1; extra++) {
      char pattern[300];
      memcpy(pattern, NAMES[i].head, head_len);
      memset(pattern + head_len, '_', padding + extra);
      memcpy(pattern + head_len + padding + extra, NAMES[i].tail, tail_len + 1);
      nk_error_t expected = extra == 0 ? NK_SUCCESS : NAMES[i].error;
      nk_error_t err = compile_name(pattern);
      CHECK(err == expected, "%s: %d (expected %d)", pattern, (int)err, (int)expected);
    }
  }
}

static void test_parse_result(const void* arg) {
  (void)arg;
  const char* pattern = "(*max_parse_depth=10)(?<a>x)(?<a>y)\\k<a>\\q";
  const uint8_t* p = (const uint8_t*)pattern;
  nk_parser_error_t error;
  nk_parse_result_t* result = NULL;
  nk_error_t err = nk_parse(p, strlen(pattern), &nk_encoding_utf_8, nk_parser_options_default(), &error, &result);
  if (!CHECK_EQ(err, NK_SUCCESS, "parse") || !CHECK(result != NULL, "the result")) {
    nk_parse_result_free(result);
    return;
  }
  CHECK_EQ(error.error, NK_SUCCESS, "no error");
  nk_node_t* root = NULL;
  CHECK_EQ(nk_parse_result_root(result, &root), NK_SUCCESS, "the tree");
  if (root != NULL && CHECK_EQ(root->type, NK_NODE_TYPE_CONCAT, "the root")) {
    const nk_concat_node_t* concat = (const nk_concat_node_t*)root;
    if (CHECK_EQ(concat->children_len, 4u, "the children")) {
      uint32_t nums[2] = {0};
      CHECK_EQ(nk_node_get_resolved_capture_nums(result, concat->children[2], nums), NK_SUCCESS, "the numbers");
      CHECK(nums[0] == 1 && nums[1] == 2, "the numbers: %u, %u", nums[0], nums[1]);
    }
  }
  nk_node_free(root);
  size_t len = 0;
  const nk_parser_warning_t* warnings = nk_parse_result_warnings(result, &len);
  if (CHECK_EQ(len, 1u, "the warnings")) {
    CHECK_EQ(warnings[0].warning, NK_WARN_UNKNOWN_ESCAPE, "the warning");
  }
  const nk_execution_settings_t* settings = nk_parse_result_execution_settings(result);
  CHECK_EQ(settings->specified, NK_EXECUTION_SETTING_MAX_PARSE_DEPTH, "the settings");
  CHECK_EQ(settings->pattern_limits.max_parse_depth, 10u, "max_parse_depth");
  CHECK_EQ(nk_parse_result_limits(result)->max_parse_depth, 10u, "the limits");
  CHECK_EQ(nk_parse_result_num_capture_groups(result), 2u, "the groups");
  CHECK(nk_parse_result_has_named_captures(result), "the names");
  const nk_capture_entry_t* entries = nk_parse_result_capture_entries(result, &len);
  if (CHECK_EQ(len, 1u, "the entries")) {
    CHECK(entries[0].name_bytes_len == 1 && entries[0].name_bytes[0] == 'a', "the name");
    CHECK_EQ(entries[0].name_offset, 24u, "the offset of the name");
    CHECK_EQ(entries[0].capture_nums_len, 2u, "the numbers of the name");
  }
  nk_parse_result_free(result);

  pattern = "(a)(b)";
  p = (const uint8_t*)pattern;
  CHECK_EQ(
    nk_parse(p, strlen(pattern), &nk_encoding_utf_8, nk_parser_options_default(), NULL, &result),
    NK_SUCCESS,
    "unnamed"
  );
  entries = nk_parse_result_capture_entries(result, &len);
  if (CHECK_EQ(len, 2u, "the entries without names")) {
    CHECK(entries[0].name_bytes == NULL, "no name");
    CHECK(entries[1].capture_nums_len == 1 && entries[1].capture_nums[0] == 2, "the number of the group");
  }
  CHECK(!nk_parse_result_has_named_captures(result), "no names");
  nk_parse_result_free(result);
}

static void test_parse_error(const void* arg) {
  (void)arg;
  const char* pattern = "(*max_parse_depth=10)\\qab(c";
  const uint8_t* p = (const uint8_t*)pattern;
  nk_parser_error_t error;
  nk_parse_result_t* result = NULL;
  nk_error_t err = nk_parse(p, strlen(pattern), &nk_encoding_utf_8, nk_parser_options_default(), &error, &result);
  CHECK_EQ(nk_error_category(err), NK_ERROR_CATEGORY_PATTERN, "the error");
  CHECK_EQ(error.error, err, "the error with its place");
  CHECK_EQ(error.offset, 25u, "the offset");
  if (CHECK(result != NULL, "the result")) {
    nk_node_t* root = NULL;
    CHECK_EQ(nk_parse_result_root(result, &root), NK_ERR_INVALID_PARSE_RESULT, "no tree");
    CHECK(root == NULL, "no root");
    size_t len = 0;
    nk_parse_result_warnings(result, &len);
    CHECK_EQ(len, 1u, "the warnings up to the error");
    CHECK_EQ(
      nk_parse_result_execution_settings(result)->specified,
      NK_EXECUTION_SETTING_MAX_PARSE_DEPTH,
      "the settings"
    );
    CHECK_EQ(nk_parse_result_limits(result)->max_parse_depth, 10u, "the limits");
    nk_parse_result_capture_entries(result, &len);
    CHECK_EQ(len, 0u, "no entries");
  }
  nk_parse_result_free(result);
  result = NULL;

  nk_parser_options_t options = nk_parser_options_default();
  options.case_fold.kind = (nk_case_fold_kind_t)9;
  err = nk_parse(p, 2, &nk_encoding_utf_8, options, &error, &result);
  CHECK_EQ(err, NK_ERR_INVALID_CASE_FOLD, "the options");
  CHECK_EQ(error.error, NK_SUCCESS, "no place");
  CHECK(result == NULL, "no result of the options");
}

typedef struct {
  nk_error_t error;
  size_t fragment_index;
  size_t offset;
  size_t length;
} placed_error_t;

#define MAX_PLACED_ERRORS 16
#define MAX_PIECES 24

typedef struct {
  size_t len;
  placed_error_t errors[MAX_PLACED_ERRORS];
} placed_errors_t;

static void record_placed_error(void* data, nk_error_t error, size_t fragment_index, size_t offset, size_t length) {
  placed_errors_t* r = data;
  if (r->len < MAX_PLACED_ERRORS) {
    r->errors[r->len] = (placed_error_t){error, fragment_index, offset, length};
  }
  r->len++;
}

typedef enum {
  FRAGMENTS_ADJACENT,
  FRAGMENTS_APART,
  FRAGMENTS_DESCENDING,
  FRAGMENT_LAYOUTS_LEN,
} fragment_layout_t;

// A piece that begins with `|` is a fragment after an interpolation.
static void check_fragment_errors(
  const char* const* pieces,
  size_t pieces_len,
  const placed_error_t* expected,
  size_t expected_len
) {
  size_t size = 1;
  for (size_t i = 0; i < pieces_len; i++) {
    size += strlen(pieces[i]) + 1;
  }
  for (int layout = 0; layout < FRAGMENT_LAYOUTS_LEN; layout++) {
    uint8_t* buf = malloc(size);
    if (!CHECK(buf != NULL, "the buffer")) {
      return;
    }
    memset(buf, '#', size);
    nk_fragment_t fragments[MAX_PIECES];
    size_t pos = layout == FRAGMENTS_DESCENDING ? size : 0;
    for (size_t i = 0; i < pieces_len; i++) {
      const char* piece = pieces[i];
      bool after_interpolation = piece[0] == '|';
      if (after_interpolation) {
        piece++;
      }
      size_t len = strlen(piece);
      if (layout == FRAGMENTS_DESCENDING) {
        pos -= len + 1;
      } else if (layout == FRAGMENTS_APART && after_interpolation) {
        pos++;
      }
      memcpy(buf + pos, piece, len);
      fragments[i] = (nk_fragment_t){.bytes = buf + pos, .bytes_len = len, .after_interpolation = after_interpolation};
      if (layout != FRAGMENTS_DESCENDING) {
        pos += len;
      }
    }

    placed_errors_t errors = {0};
    nk_parse_fragments_callbacks_t callbacks = {.data = &errors, .error = record_placed_error};
    nk_parse_fragments_result_t result = nk_parse_fragments(
      fragments,
      pieces_len,
      &nk_encoding_utf_8,
      nk_parser_options_default(),
      false,
      false,
      &callbacks
    );
    CHECK_EQ(errors.len, expected_len, "%s...: layout %d: the errors", pieces[0], layout);
    for (size_t i = 0; i < errors.len && i < expected_len; i++) {
      const placed_error_t* e = &errors.errors[i];
      const placed_error_t* x = &expected[i];
      CHECK(
        e->error == x->error && e->fragment_index == x->fragment_index && e->offset == x->offset &&
          e->length == x->length,
        "%s...: layout %d: error %zu is %d at %zu+%zu, %zu long, not %d at %zu+%zu, %zu long",
        pieces[0],
        layout,
        i,
        (int)e->error,
        e->fragment_index,
        e->offset,
        e->length,
        (int)x->error,
        x->fragment_index,
        x->offset,
        x->length
      );
    }
    placed_error_t first = expected_len > 0 ? expected[0] : (placed_error_t){0};
    CHECK(
      result.error == first.error && result.error_fragment_index == first.fragment_index &&
        result.error_offset == first.offset && result.error_length == first.length,
      "%s...: layout %d: the first error is %d at %zu+%zu, %zu long",
      pieces[0],
      layout,
      (int)result.error,
      result.error_fragment_index,
      result.error_offset,
      result.error_length
    );
    free(buf);
  }
}

static void test_fragment_errors(const void* arg) {
  (void)arg;
  static const struct {
    const char* pieces[8];
    size_t pieces_len;
    placed_error_t errors[3];
    size_t errors_len;
  } cases[] = {
    {{"a", "", "|", "|\\xZZ"}, 4, {{NK_ERR_INCOMPLETE_HEX_ESCAPE, 3, 0, 2}}, 1},
    {{"\\xZZ", "", "|\\xZZ", ""},
     4,
     {{NK_ERR_INCOMPLETE_HEX_ESCAPE, 0, 0, 2}, {NK_ERR_INCOMPLETE_HEX_ESCAPE, 2, 0, 2}},
     2},
    {{"\\xZZ", "|", "|", "|\\xZZ\\xZZ", "|"},
     5,
     {{NK_ERR_INCOMPLETE_HEX_ESCAPE, 0, 0, 2},
      {NK_ERR_INCOMPLETE_HEX_ESCAPE, 3, 0, 2},
      {NK_ERR_INCOMPLETE_HEX_ESCAPE, 3, 4, 2}},
     3},
    {{"a\\x", "|41"}, 2, {{NK_ERR_INCOMPLETE_HEX_ESCAPE, 0, 1, 2}}, 1},
    {{"\\x", "", "|41"}, 3, {{NK_ERR_INCOMPLETE_HEX_ESCAPE, 0, 0, 2}}, 1},
    {{"a", "|\\"}, 2, {{NK_ERR_INCOMPLETE_ESCAPE, 1, 0, 1}}, 1},
    {{"\\", "|", "|a"}, 3, {{NK_ERR_INCOMPLETE_ESCAPE, 0, 0, 1}}, 1},
    {{"a\\", "", ""}, 3, {{NK_ERR_INCOMPLETE_ESCAPE, 0, 1, 1}}, 1},
  };
  for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
    check_fragment_errors(cases[i].pieces, cases[i].pieces_len, cases[i].errors, cases[i].errors_len);
  }

  const char* pieces[19];
  placed_error_t errors[10];
  for (size_t i = 0; i < 19; i++) {
    pieces[i] = i % 2 == 0 ? "|\\xZZ" : "|";
    if (i % 2 == 0) {
      errors[i / 2] = (placed_error_t){NK_ERR_INCOMPLETE_HEX_ESCAPE, i, 0, 2};
    }
  }
  check_fragment_errors(pieces, 19, errors, 10);
}

static nk_parse_fragments_result_t parse_fragments_placed(
  const nk_fragment_t* fragments,
  size_t len,
  const nk_encoding_t* enc,
  nk_parser_options_t options,
  bool fixed_encoding,
  placed_errors_t* out_errors
) {
  *out_errors = (placed_errors_t){0};
  nk_parse_fragments_callbacks_t callbacks = {.data = out_errors, .error = record_placed_error};
  return nk_parse_fragments(fragments, len, enc, options, fixed_encoding, false, &callbacks);
}

static bool same_placed_error(placed_error_t a, placed_error_t b) {
  return a.error == b.error && a.fragment_index == b.fragment_index && a.offset == b.offset && a.length == b.length;
}

#define MAX_RANDOM_FRAGMENTS 6

// The errors of the fragments are those of each part alone.
static void check_parts_alone(
  const nk_fragment_t* fragments,
  size_t len,
  const nk_encoding_t* enc,
  nk_parser_options_t options,
  bool fixed_encoding,
  const char* hex
) {
  placed_errors_t expected = {0};
  for (size_t begin = 0, end; begin < len; begin = end) {
    end = begin + 1;
    while (end < len && !fragments[end].after_interpolation) {
      end++;
    }
    placed_errors_t part;
    parse_fragments_placed(fragments + begin, end - begin, enc, options, fixed_encoding, &part);
    for (size_t i = 0; i < part.len && i < MAX_PLACED_ERRORS; i++) {
      const placed_error_t* e = &part.errors[i];
      record_placed_error(&expected, e->error, begin + e->fragment_index, e->offset, e->length);
    }
    expected.len += part.len > MAX_PLACED_ERRORS ? part.len - MAX_PLACED_ERRORS : 0;
  }

  placed_errors_t errors;
  nk_parse_fragments_result_t result = parse_fragments_placed(fragments, len, enc, options, fixed_encoding, &errors);
  bool same = errors.len == expected.len;
  for (size_t i = 0; same && errors.len <= MAX_PLACED_ERRORS && i < errors.len; i++) {
    same = same_placed_error(errors.errors[i], expected.errors[i]);
  }
  CHECK(same, "%s: %zu errors, and %zu of the parts alone", hex, errors.len, expected.len);

  placed_error_t first = {result.error, result.error_fragment_index, result.error_offset, result.error_length};
  CHECK(
    same_placed_error(first, errors.len > 0 ? errors.errors[0] : (placed_error_t){0}),
    "%s: the first error is %d",
    hex,
    (int)first.error
  );
  result = nk_parse_fragments(fragments, len, enc, options, fixed_encoding, false, NULL);
  placed_error_t alone = {result.error, result.error_fragment_index, result.error_offset, result.error_length};
  CHECK(same_placed_error(alone, first), "%s: the error without the callbacks is %d", hex, (int)alone.error);
}

static void test_random_fragments(const void* arg) {
  (void)arg;
  test_rng_t rng = test_rng_new(0x667261676dULL);
  test_buf_t buf = {NULL, 0, 0};
  size_t patterns = test_by_depth(10000, 40000, 400000);
  for (size_t i = 0; i < patterns; i++) {
    const nk_encoding_t* enc = ENCODINGS[test_rng_below(&rng, (uint32_t)ENCODING_COUNT)];
    test_random_parser_pattern(enc, &rng, &buf);
    size_t len = 1 + test_rng_below(&rng, MAX_RANDOM_FRAGMENTS);
    nk_fragment_t fragments[MAX_RANDOM_FRAGMENTS];
    uint8_t* blocks[MAX_RANDOM_FRAGMENTS];
    size_t begin = 0;
    for (size_t k = 0; k < len; k++) {
      size_t rest = buf.len - begin;
      size_t size = k + 1 == len ? rest : test_rng_below(&rng, (uint32_t)rest + 1);
      blocks[k] = test_xmalloc(size);
      if (size > 0) {
        memcpy(blocks[k], buf.bytes + begin, size);
      }
      fragments[k] = (nk_fragment_t){
        .bytes = blocks[k],
        .bytes_len = size,
        .after_interpolation = test_rng_below(&rng, 3) > 0,
      };
      begin += size;
    }
    nk_parser_options_t options = random_options(&rng);
    options.limits = nk_pattern_limits_default();  // which are for all the parts
    check_parts_alone(fragments, len, enc, options, test_rng_below(&rng, 2) == 0, test_hex(buf.bytes, buf.len));
    for (size_t k = 0; k < len; k++) {
      free(blocks[k]);
    }
  }
  test_buf_free(&buf);
}

// The limit of the arena is for all the parts, and stops the check.
static void test_fragments_arena_limit(const void* arg) {
  (void)arg;
  nk_fragment_t fragments[16];
  static const uint8_t bytes[200] = {0};
  for (size_t i = 0; i < 16; i++) {
    fragments[i] = (nk_fragment_t){.bytes = bytes, .bytes_len = sizeof(bytes), .after_interpolation = i % 2 == 0};
  }
  nk_parser_options_t options = nk_parser_options_default();
  placed_errors_t errors;
  nk_parse_fragments_result_t result =
    parse_fragments_placed(fragments, 16, &nk_encoding_utf_8, options, false, &errors);
  CHECK_EQ(result.error, NK_SUCCESS, "without the limit");
  options.limits.max_parse_arena_size = 1024;
  result = parse_fragments_placed(fragments, 2, &nk_encoding_utf_8, options, false, &errors);
  CHECK_EQ(result.error, NK_SUCCESS, "a part in the limit");
  result = parse_fragments_placed(fragments, 16, &nk_encoding_utf_8, options, false, &errors);
  CHECK_EQ(result.error, NK_ERR_ARENA_SIZE_LIMIT_EXCEEDED, "the parts over the limit");
  CHECK_EQ(errors.len, 1u, "the errors over the limit");
}

void parser_invariants_register(test_add_fn_t add) {
  add("parser/random_patterns", test_random_patterns, NULL);
  add("parser/light_parser", test_light_parser, NULL);
  add("parser/strict_char_prop_ascii", test_strict_char_prop_ascii, NULL);
  add("parser/names_of_strings_need_switches", test_names_of_strings_need_switches, NULL);
  add("parser/longest_names", test_longest_names, NULL);
  add("parser/parse_result", test_parse_result, NULL);
  add("parser/parse_error", test_parse_error, NULL);
  add("parser/fragment_errors", test_fragment_errors, NULL);
  add("parser/random_fragments", test_random_fragments, NULL);
  add("parser/fragments_arena_limit", test_fragments_arena_limit, NULL);
}
