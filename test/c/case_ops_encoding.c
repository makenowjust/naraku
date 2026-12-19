/**
 * The operations of the case files for the scheme API and the charset API.
 */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "case_file.h"
#include "test_support.h"

#include <naraku/syntax.h>
#include <naraku/internal/charset.h>
#include <naraku/internal/syntax.h>

// ============================================================================
//
// Reading the arguments
//
// ============================================================================

static bool get_mode(case_call_t* call, const char* key, nk_charset_mode_t* out) {
  const char* mode = case_option(call, key, "compat");
  if (strcmp(mode, "compat") == 0) {
    *out = NK_CHARSET_COMPAT;
    return true;
  }
  if (strcmp(mode, "consistent") == 0) {
    *out = NK_CHARSET_CONSISTENT;
    return true;
  }
  case_bad_input(call, "unknown mode: %s", mode);
  return false;
}

static bool
get_case_fold_value(case_call_t* call, const char* option, const char* const* names, size_t name_count, uint32_t* out) {
  const char* text = case_option(call, option, names[0]);
  if (strncmp(text, "0x", 2) == 0) {
    return case_hex(call, text + 2, out);
  }
  for (size_t i = 0; i < name_count; i++) {
    if (strcmp(text, names[i]) == 0) {
      *out = (uint32_t)i;
      return true;
    }
  }
  case_bad_input(call, "unknown %s: %s", option, text);
  return false;
}

static bool get_case_fold(case_call_t* call, nk_case_fold_t* out) {
  static const char* const kinds[] = {"full", "simple"};
  static const char* const locales[] = {"none", "turkic", "lithuanian", "ascii"};
  uint32_t kind;
  uint32_t locale;
  if (
    !get_case_fold_value(call, "case_fold", kinds, sizeof(kinds) / sizeof(kinds[0]), &kind) ||
    !get_case_fold_value(call, "case_fold_locale", locales, sizeof(locales) / sizeof(locales[0]), &locale)
  ) {
    return false;
  }
  out->kind = (nk_case_fold_kind_t)kind;
  out->locale = (nk_case_fold_locale_t)locale;
  return true;
}

static const nk_case_fold_t SIMPLE_CASE_FOLD = {NK_CASE_FOLD_SIMPLE, NK_CASE_FOLD_LOCALE_NONE};

static bool get_case_map_locale(case_call_t* call, nk_case_map_locale_t* out) {
  const char* text = case_option(call, "locale", "none");
  static const char* const names[] = {"none", "turkic", "lithuanian", "ascii"};
  for (int i = 0; i < 4; i++) {
    if (strcmp(text, names[i]) == 0) {
      *out = (nk_case_map_locale_t)i;
      return true;
    }
  }
  uint64_t n;
  if (case_int(call, text, &n)) {
    *out = (nk_case_map_locale_t)n;
    return true;
  }
  return false;
}

static bool get_op(case_call_t* call, const char* text, nk_case_map_op_t* out) {
  static const char* const names[] = {"upcase", "downcase", "capitalize", "swapcase", "fold"};
  for (int i = 0; i < 5; i++) {
    if (strcmp(text, names[i]) == 0) {
      *out = (nk_case_map_op_t)i;
      return true;
    }
  }
  case_bad_input(call, "unknown case mapping: %s", text);
  return false;
}

static bool get_prop(case_call_t* call, const char* name, nk_char_prop_t* out) {
  size_t len = strlen(name);
  const uint8_t* p = (const uint8_t*)name;
  if (strchr(name, '\'') != NULL) {
    p = case_bytes(call, name, &len);
    if (p == NULL) {
      return false;
    }
  }
  nk_prop_name_t prop;
  if (nk_prop_name_lookup(p, len, &prop) != NK_SUCCESS || prop.kind != NK_PROP_NAME_CHAR) {
    case_bad_input(call, "unknown property: %s", name);
    return false;
  }
  *out = prop.char_prop;
  return true;
}

static uint8_t* get_bytes(case_call_t* call, nk_scheme_t scheme, const char* token, size_t* out_len) {
  uint8_t* bytes = case_bytes(call, token, out_len);
  if (bytes != NULL && strchr(token, '\'') != NULL) {
    bool ascii = true;
    for (size_t i = 0; i < *out_len; i++) {
      ascii = ascii && bytes[i] < 0x80;
    }
    bool ascii_compatible = (nk_scheme_info(scheme)->flags & NK_SCHEME_FLAG_ASCII_COMPATIBLE) != 0;
    if (!(scheme == NK_SCHEME_UTF_8 || (ascii && ascii_compatible))) {
      case_bad_input(call, "a text in an encoding other than UTF-8 (write the bytes in hexadecimal): %s", token);
      return NULL;
    }
  }
  return bytes;
}

static const char* error_name(nk_error_t err) {
  switch (err) {
    case NK_SUCCESS:
      return "success";
    case NK_ERR_INVALID_BYTE_SEQUENCE:
      return "invalid_byte_sequence";
    case NK_ERR_INVALID_CASE_MAP_LOCALE:
      return "invalid_case_map_locale";
    case NK_ERR_INVALID_CASE_FOLD:
      return "invalid_case_fold";
    case NK_ERR_UNSUPPORTED_CHAR_PROPERTY:
    case NK_ERR_UNSUPPORTED_CHAR_PROPERTY_IN_PATTERN:
      return "unsupported_char_property";
    case NK_ERR_INVALID_CHAR_PROP_NAME:
    case NK_ERR_INVALID_CHAR_PROP_NAME_IN_PATTERN:
      return "invalid_char_prop_name";
    case NK_ERR_UNSUPPORTED_ENCODING:
      return "unsupported_encoding";
    case NK_ERR_INVALID_NORMALIZATION_FORM:
      return "invalid_normalization_form";
    case NK_ERR_MEMORY_ALLOCATION_FAILED:
      return "memory_allocation_failed";
    case NK_ERR_INVALID_CHAR_NAME:
      return "invalid_char_name";
    case NK_ERR_CHAR_NAME_NOT_IN_ENCODING:
      return "char_name_not_in_encoding";
    default:
      return "other_error";
  }
}

#define ENC(i)                                                     \
  const nk_encoding_t* enc = case_encoding(call, call->args[(i)]); \
  if (enc == NULL) {                                               \
    return;                                                        \
  }

#define SCHEME(i)                                   \
  nk_scheme_t s;                                    \
  if (!case_scheme_of(call, call->args[(i)], &s)) { \
    return;                                         \
  }

// ============================================================================
//
// Schemes
//
// ============================================================================

static void op_scheme_info(case_call_t* call) {
  nk_scheme_t s;
  if (!case_scheme(call, call->args[0], &s)) {
    return;
  }
  const nk_scheme_info_t* info = nk_scheme_info(s);
  case_result_int(call, NULL, info->min_len);
  case_result_int(call, NULL, info->max_len);
  case_result_code(call, NULL, info->single_byte_below);
}

static void op_flag(case_call_t* call) {
  SCHEME(0);
  static const struct {
    const char* name;
    nk_scheme_flag_t flag;
  } flags[] = {
    {"ascii_compatible", NK_SCHEME_FLAG_ASCII_COMPATIBLE},
    {"unicode_codes", NK_SCHEME_FLAG_UNICODE_CODES},
    {"fixed_width", NK_SCHEME_FLAG_FIXED_WIDTH},
    {"self_sync", NK_SCHEME_FLAG_SELF_SYNC},
    {"back_needs_start", NK_SCHEME_FLAG_BACK_NEEDS_START},
    {"back_linear", NK_SCHEME_FLAG_BACK_LINEAR},
    {"compat_jis_script_names", NK_SCHEME_FLAG_COMPAT_JIS_SCRIPT_NAMES},
    {"unimplemented", NK_SCHEME_FLAG_UNIMPLEMENTED},
  };
  for (size_t i = 0; i < sizeof(flags) / sizeof(flags[0]); i++) {
    if (strcmp(flags[i].name, call->args[1]) == 0) {
      case_result_bool(call, NULL, (nk_scheme_info(s)->flags & flags[i].flag) != 0);
      return;
    }
  }
  case_bad_input(call, "unknown flag: %s", call->args[1]);
}

static const char* const STATUS_NAMES[] = {"valid", "invalid", "incomplete"};

static void op_next_char(case_call_t* call) {
  SCHEME(0);
  size_t n;
  uint8_t* p = get_bytes(call, s, call->args[1], &n);
  if (p == NULL || n == 0) {
    if (p != NULL) {
      case_bad_input(call, "no bytes");
    }
    return;
  }
  nk_char_t r = nk_scheme_next(s, p, n);
  case_result_word(call, NULL, r.status < 3 ? STATUS_NAMES[r.status] : "unknown");
  case_result_int(call, NULL, r.len);
  case_result_code(call, NULL, r.code);
  case_result_int(call, NULL, r.missing);
}

static void op_invalid_span(case_call_t* call) {
  SCHEME(0);
  size_t n;
  uint8_t* p = get_bytes(call, s, call->args[1], &n);
  if (p != NULL && n > 0) {
    case_result_int(call, NULL, nk_scheme_invalid_span(s, p, n));
  } else if (p != NULL) {
    case_bad_input(call, "no bytes");
  }
}

static void op_segments(case_call_t* call) {
  SCHEME(0);
  size_t n;
  uint8_t* p = get_bytes(call, s, call->args[1], &n);
  if (p == NULL) {
    return;
  }
  size_t count = nk_scheme_count(s, p, n);
  if (count == 0) {
    case_result_none(call);
  }
  size_t* heads = test_xcalloc(count + 1, sizeof(size_t));
  for (size_t i = 0; i < count; i++) {
    heads[i] = nk_scheme_offset_of(s, p, n, i);
    case_result_int(call, NULL, heads[i]);
  }
  bool ends = nk_scheme_offset_of(s, p, n, count) == n && nk_scheme_offset_of(s, p, n, count + 1) == n;
  case_result_bool(call, "offset_of_end", ends);
  case_expect_by_default(call, "offset_of_end", "true");
  if (nk_scheme_scan(s, p, n).kind != NK_RANGE_BROKEN) {
    bool agree = nk_scheme_char_head(s, p, n, n) == n;
    for (size_t pos = 0, k = 0; pos < n; pos++) {
      while (k + 1 < count && heads[k + 1] <= pos) {
        k++;
      }
      agree = agree && nk_scheme_char_head(s, p, n, pos) == heads[k];
    }
    case_result_bool(call, "char_head_agrees", agree);
    case_expect_by_default(call, "char_head_agrees", "true");
  }
  free(heads);
}

static void op_char_head(case_call_t* call) {
  SCHEME(0);
  size_t n;
  uint8_t* p = get_bytes(call, s, call->args[1], &n);
  if (p == NULL) {
    return;
  }
  const char* at = case_option(call, "at", NULL);
  if (at != NULL) {
    uint64_t pos;
    if (case_int(call, at, &pos) && pos <= n) {
      case_result_int(call, NULL, nk_scheme_char_head(s, p, n, (size_t)pos));
    }
    return;
  }
  for (size_t pos = 0; pos <= n; pos++) {
    case_result_int(call, NULL, nk_scheme_char_head(s, p, n, pos));
  }
}

static void op_scan(case_call_t* call) {
  SCHEME(0);
  size_t n;
  uint8_t* p = get_bytes(call, s, call->args[1], &n);
  if (p == NULL) {
    return;
  }
  static const char* const kinds[] = {"seven_bit", "valid", "broken"};
  nk_scan_t r = nk_scheme_scan(s, p, n);
  case_result_word(call, NULL, (unsigned)r.kind < 3 ? kinds[r.kind] : "unknown");
  case_result_int(call, NULL, r.first_invalid);
}

static const char* const ENCODE_STATUS_NAMES[] = {"ok", "invalid_code", "out_of_range", "no_room"};

static void op_encode(case_call_t* call) {
  SCHEME(0);
  uint32_t code;
  if (!case_hex(call, call->args[1], &code)) {
    return;
  }
  uint64_t cap = NK_SCHEME_MAX_CHAR_LEN;
  const char* cap_text = case_option(call, "cap", NULL);
  if (cap_text != NULL && !case_int(call, cap_text, &cap)) {
    return;
  }
  uint8_t* buf = test_xmalloc(cap > 0 ? (size_t)cap : 1);
  nk_encode_t r = nk_scheme_encode(s, code, buf, (size_t)cap);
  case_result_word(call, NULL, r.status < 4 ? ENCODE_STATUS_NAMES[r.status] : "unknown");
  case_result_bytes(call, NULL, buf, r.written);
  if (cap_text == NULL) {
    nk_encode_t size = nk_scheme_encode(s, code, NULL, 0);
    case_result_bool(call, "size_agrees", size.status == r.status && size.written == r.written);
    case_expect_by_default(call, "size_agrees", "true");
  }
  free(buf);
}

static void op_count(case_call_t* call) {
  SCHEME(0);
  size_t n;
  uint8_t* p = get_bytes(call, s, call->args[1], &n);
  if (p != NULL) {
    case_result_int(call, NULL, nk_scheme_count(s, p, n));
  }
}

static void op_offset_of(case_call_t* call) {
  SCHEME(0);
  size_t n;
  uint64_t index;
  uint8_t* p = get_bytes(call, s, call->args[1], &n);
  if (p != NULL && case_int(call, call->args[2], &index)) {
    case_result_int(call, NULL, nk_scheme_offset_of(s, p, n, (size_t)index));
  }
}

static void op_byte_predicate(case_call_t* call) {
  SCHEME(0);
  uint32_t b;
  if (!case_hex(call, call->args[1], &b) || b > 0xFF) {
    return;
  }
  bool r = strcmp(call->op, "single_byte_char") == 0 ? nk_scheme_info_is_single_byte_char(nk_scheme_info(s), (uint8_t)b)
                                                     : nk_scheme_can_be_non_first_byte(s, (uint8_t)b);
  case_result_bool(call, NULL, r);
}

// ============================================================================
//
// Properties
//
// ============================================================================

static void op_has(case_call_t* call) {
  ENC(0);
  uint32_t code;
  nk_char_prop_t char_prop;
  nk_charset_mode_t m;
  if (case_hex(call, call->args[1], &code) && get_prop(call, call->args[2], &char_prop) && get_mode(call, "mode", &m)) {
    case_result_bool(call, NULL, nk_encoding_has(enc, m, code, char_prop));
  }
}

static void op_has_same_as(case_call_t* call) {
  ENC(0);
  const nk_encoding_t* other = case_encoding(call, call->args[1]);
  uint32_t code;
  nk_char_prop_t char_prop;
  nk_charset_mode_t m;
  if (
    other != NULL && case_hex(call, call->args[2], &code) && get_prop(call, call->args[3], &char_prop) &&
    get_mode(call, "mode", &m)
  ) {
    case_result_bool(
      call,
      NULL,
      nk_encoding_has(enc, m, code, char_prop) == nk_encoding_has(other, m, code, char_prop)
    );
  }
}

// Each byte of the token is a code, encoded in the encoding, or the byte itself without `enc`.
static bool name_in_encoding(
  case_call_t* call,
  const char* token,
  const nk_encoding_t* enc,
  uint8_t* out,
  size_t cap,
  size_t* out_len
) {
  size_t name_len = strlen(token);
  const uint8_t* name = (const uint8_t*)token;
  if (strchr(token, '\'') != NULL) {
    name = case_bytes(call, token, &name_len);
    if (name == NULL) {
      return false;
    }
  }
  size_t len = 0;
  for (size_t i = 0; i < name_len; i++) {
    if (len + NK_SCHEME_MAX_CHAR_LEN > cap) {
      case_bad_input(call, "too long a name: %s", token);
      return false;
    }
    if (enc == NULL) {
      out[len++] = name[i];
      continue;
    }
    size_t written = test_encode(enc->scheme, name[i], out + len, cap - len);
    if (written == 0) {
      case_bad_input(call, "a name not in the encoding: %s", token);
      return false;
    }
    len += written;
  }
  *out_len = len;
  return true;
}

static void op_encoding_prop_name(case_call_t* call) {
  ENC(0);
  nk_charset_mode_t m;
  uint8_t bytes[128 * 4];
  size_t len = 0;
  if (!get_mode(call, "mode", &m) || !name_in_encoding(call, call->args[1], enc, bytes, sizeof(bytes), &len)) {
    return;
  }
  uint8_t* exact = test_xmalloc(len + 1);
  memcpy(exact, bytes, len);
  nk_prop_name_t prop;
  nk_error_t err = nk_encoding_prop_name_lookup(enc, m, exact, len, &prop);
  free(exact);
  case_result_word(call, NULL, err == NK_SUCCESS ? "ok" : error_name(err));
}

static void op_prop_kind(case_call_t* call) {
  ENC(0);
  nk_char_prop_t char_prop;
  nk_charset_mode_t m;
  static const char* const kinds[] = {"unsupported", "static", "derived"};
  if (get_prop(call, call->args[1], &char_prop) && get_mode(call, "mode", &m)) {
    nk_prop_kind_t kind = nk_encoding_prop_kind(enc, m, char_prop);
    case_result_word(call, NULL, (unsigned)kind < 3 ? kinds[kind] : "unknown");
  }
}

static void op_prop_id(case_call_t* call) {
  size_t len = strlen(call->args[0]);
  const uint8_t* p = (const uint8_t*)call->args[0];
  if (strchr(call->args[0], '\'') != NULL) {
    p = case_bytes(call, call->args[0], &len);
    if (p == NULL) {
      return;
    }
  }
  nk_prop_name_t prop;
  nk_error_t err = nk_prop_name_lookup(p, len, &prop);
  if (err == NK_SUCCESS && prop.kind != NK_PROP_NAME_CHAR) {
    err = NK_ERR_INVALID_CHAR_PROP_NAME;
  }
  if (err == NK_SUCCESS) {
    case_result_int(call, NULL, prop.char_prop);
  } else {
    case_result_word(call, NULL, error_name(err));
  }
}

static void op_same_prop(case_call_t* call) {
  nk_char_prop_t a;
  nk_char_prop_t b;
  if (get_prop(call, call->args[0], &a) && get_prop(call, call->args[1], &b)) {
    case_result_bool(call, NULL, a == b);
  }
}

typedef struct {
  nk_code_ranges_t ranges;
  nk_encoding_cache_t* cache;
} prop_ranges_t;

static bool get_ranges(case_call_t* call, const nk_encoding_t* enc, const char* key, prop_ranges_t* out) {
  nk_char_prop_t char_prop;
  nk_charset_mode_t m;
  if (!get_prop(call, call->args[1], &char_prop) || !get_mode(call, key, &m)) {
    return false;
  }
  out->cache = nk_encoding_cache_new();
  nk_error_t err = nk_encoding_prop_ranges(enc, m, char_prop, out->cache, &out->ranges);
  if (err != NK_SUCCESS) {
    case_result_word(call, NULL, error_name(err));
    nk_encoding_cache_free(out->cache);
    return false;
  }
  return true;
}

static bool covers(const nk_code_ranges_t* r, uint32_t code) {
  for (size_t i = 0; i < r->len; i++) {
    if (r->ranges[i].first <= code && code <= r->ranges[i].last) {
      return true;
    }
  }
  return false;
}

static void op_prop_covers(case_call_t* call) {
  ENC(0);
  uint32_t code;
  prop_ranges_t r;
  if (case_hex(call, call->args[2], &code) && get_ranges(call, enc, "mode", &r)) {
    case_result_bool(call, NULL, covers(&r.ranges, code));
    nk_encoding_cache_free(r.cache);
  }
}

static void op_prop_range(case_call_t* call) {
  ENC(0);
  uint32_t lo;
  uint32_t hi;
  prop_ranges_t r;
  if (case_hex(call, call->args[2], &lo) && case_hex(call, call->args[3], &hi) && get_ranges(call, enc, "mode", &r)) {
    bool found = false;
    for (size_t i = 0; i < r.ranges.len; i++) {
      found = found || (r.ranges.ranges[i].first == lo && r.ranges.ranges[i].last == hi);
    }
    case_result_bool(call, NULL, found);
    nk_encoding_cache_free(r.cache);
  }
}

static void op_prop_end_range(case_call_t* call) {
  ENC(0);
  prop_ranges_t r;
  if (get_ranges(call, enc, "mode", &r)) {
    if (r.ranges.len == 0) {
      case_result_none(call);
    } else {
      size_t i = strcmp(call->op, "prop_first_range") == 0 ? 0 : r.ranges.len - 1;
      case_result_code(call, "first", r.ranges.ranges[i].first);
      case_result_code(call, "last", r.ranges.ranges[i].last);
    }
    nk_encoding_cache_free(r.cache);
  }
}

static void op_prop_ends_have(case_call_t* call) {
  ENC(0);
  nk_char_prop_t char_prop;
  nk_charset_mode_t m;
  prop_ranges_t r;
  if (get_prop(call, call->args[1], &char_prop) && get_mode(call, "mode", &m) && get_ranges(call, enc, "mode", &r)) {
    bool all = true;
    for (size_t i = 0; i < r.ranges.len; i++) {
      all = all && nk_encoding_has(enc, m, r.ranges.ranges[i].first, char_prop) &&
            nk_encoding_has(enc, m, r.ranges.ranges[i].last, char_prop);
    }
    case_result_bool(call, NULL, all);
    nk_encoding_cache_free(r.cache);
  }
}

static void op_prop_size(case_call_t* call) {
  ENC(0);
  prop_ranges_t r;
  if (!get_ranges(call, enc, "mode", &r)) {
    return;
  }
  prop_ranges_t other = {{0}, NULL};
  bool minus = case_option(call, "minus", NULL) != NULL;
  if (minus && !get_ranges(call, enc, "minus", &other)) {
    nk_encoding_cache_free(r.cache);
    return;
  }
  uint64_t size = 0;
  for (size_t i = 0; i < r.ranges.len; i++) {
    for (uint64_t c = r.ranges.ranges[i].first; c <= r.ranges.ranges[i].last; c++) {
      size += !(minus && covers(&other.ranges, (uint32_t)c));
    }
  }
  case_result_int(call, NULL, size);
  nk_encoding_cache_free(r.cache);
  if (minus) {
    nk_encoding_cache_free(other.cache);
  }
}

// ============================================================================
//
// Properties of strings
//
// ============================================================================

static void op_prop_name(case_call_t* call) {
  nk_prop_name_t prop;
  nk_error_t err = nk_prop_name_lookup((const uint8_t*)call->args[0], strlen(call->args[0]), &prop);
  if (err != NK_SUCCESS) {
    case_result_word(call, NULL, error_name(err));
  } else {
    case_result_word(call, NULL, prop.kind == NK_PROP_NAME_STRING ? "string" : "char");
  }
}

static bool get_string_prop(case_call_t* call, const char* name, nk_string_prop_t* out) {
  nk_prop_name_t prop;
  nk_error_t err = nk_prop_name_lookup((const uint8_t*)name, strlen(name), &prop);
  if (err != NK_SUCCESS || prop.kind != NK_PROP_NAME_STRING) {
    case_bad_input(call, "not a property of strings: %s", name);
    return false;
  }
  *out = prop.string_prop;
  return true;
}

static void op_string_prop_id(case_call_t* call) {
  nk_string_prop_t p;
  if (get_string_prop(call, call->args[0], &p)) {
    case_result_int(call, NULL, p);
  }
}

typedef struct {
  nk_strings_t list;
  nk_encoding_cache_t* cache;
} prop_strings_t;

static bool get_strings(case_call_t* call, prop_strings_t* out) {
  const nk_encoding_t* enc = case_encoding(call, call->args[0]);
  nk_string_prop_t p;
  nk_charset_mode_t m;
  if (enc == NULL || !get_string_prop(call, call->args[1], &p) || !get_mode(call, "mode", &m)) {
    return false;
  }
  out->cache = nk_encoding_cache_new();
  nk_error_t err = nk_encoding_string_prop_strings(enc, m, p, out->cache, &out->list);
  if (err != NK_SUCCESS) {
    case_result_word(call, NULL, error_name(err));
    nk_encoding_cache_free(out->cache);
    return false;
  }
  return true;
}

static void op_string_prop_kind(case_call_t* call) {
  ENC(0);
  nk_string_prop_t p;
  nk_charset_mode_t m;
  static const char* const kinds[] = {"unsupported", "static", "derived"};
  if (get_string_prop(call, call->args[1], &p) && get_mode(call, "mode", &m)) {
    nk_prop_kind_t kind = nk_encoding_string_prop_kind(enc, m, p);
    case_result_word(call, NULL, (unsigned)kind < 3 ? kinds[kind] : "unknown");
  }
}

static void op_string_prop_count(case_call_t* call) {
  prop_strings_t s;
  if (get_strings(call, &s)) {
    case_result_int(call, NULL, s.list.count);
    nk_encoding_cache_free(s.cache);
  }
}

static void op_string_prop_max_len(case_call_t* call) {
  prop_strings_t s;
  if (get_strings(call, &s)) {
    uint32_t max = 0;
    for (size_t i = 0; i < s.list.size; i += 1 + s.list.data[i]) {
      max = s.list.data[i] > max ? s.list.data[i] : max;
    }
    case_result_int(call, NULL, max);
    nk_encoding_cache_free(s.cache);
  }
}

static void op_string_prop_has(case_call_t* call) {
  uint32_t codes[16];
  size_t len;
  prop_strings_t s;
  if (!case_codes(call, call->args[2], codes, 16, &len) || !get_strings(call, &s)) {
    return;
  }
  bool found = false;
  for (size_t i = 0; i < s.list.size && !found; i += 1 + s.list.data[i]) {
    found = s.list.data[i] == len && memcmp(&s.list.data[i + 1], codes, len * sizeof(uint32_t)) == 0;
  }
  case_result_bool(call, NULL, found);
  nk_encoding_cache_free(s.cache);
}

// ============================================================================
//
// Names of characters
//
// ============================================================================

// Returns NK_ERR_INTERNAL_ERROR for a token that is not bytes; `enc` NULL looks up the name in ASCII.
static nk_error_t lookup_char_name(
  case_call_t* call,
  const char* token,
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_char_name_t* out
) {
  uint8_t bytes[256 * 4];
  size_t len = 0;
  if (!name_in_encoding(call, token, enc, bytes, sizeof(bytes), &len)) {
    return NK_ERR_INTERNAL_ERROR;
  }
  // An allocation of the exact size, for the checkers of memory.
  uint8_t* exact = test_xmalloc(len + 1);
  memcpy(exact, bytes, len);
  memset(out, 0xA5, sizeof(*out));
  nk_error_t err =
    enc == NULL ? nk_char_name_lookup(exact, len, out) : nk_encoding_char_name_lookup(enc, m, exact, len, out);
  free(exact);
  if (err == NK_SUCCESS) {
    size_t count = out->codes_len;
    CHECK(
      count >= 1 && count <= NK_CHAR_NAME_MAX_CODES && (out->kind == NK_CHAR_NAME_SEQUENCE) == (count > 1),
      "the codes of %s: kind %d, %zu codes",
      token,
      (int)out->kind,
      count
    );
  }
  return err;
}

static void char_name_result(case_call_t* call, nk_error_t err, const nk_char_name_t* char_name, bool with_kind) {
  if (err == NK_ERR_INTERNAL_ERROR) {
    return;
  }
  if (err != NK_SUCCESS) {
    case_result_word(call, NULL, error_name(err));
    return;
  }
  if (with_kind) {
    case_result_word(call, NULL, char_name->kind == NK_CHAR_NAME_SEQUENCE ? "sequence" : "char");
  }
  for (size_t i = 0; i < char_name->codes_len && i < NK_CHAR_NAME_MAX_CODES; i++) {
    case_result_code(call, NULL, char_name->codes[i]);
  }
}

static void op_char_name(case_call_t* call) {
  ENC(0);
  nk_charset_mode_t m;
  nk_char_name_t char_name;
  if (get_mode(call, "mode", &m)) {
    nk_error_t err = lookup_char_name(call, call->args[1], enc, m, &char_name);
    char_name_result(call, err, &char_name, true);
  }
}

static void op_ucd_name(case_call_t* call) {
  nk_char_name_t char_name;
  nk_error_t err = lookup_char_name(call, call->args[0], NULL, NK_CHARSET_COMPAT, &char_name);
  char_name_result(call, err, &char_name, false);
}

// ============================================================================
//
// Case folding
//
// ============================================================================

static void op_fold(case_call_t* call) {
  ENC(0);
  uint32_t code;
  nk_case_fold_t case_fold;
  nk_charset_mode_t m;
  if (case_hex(call, call->args[1], &code) && get_case_fold(call, &case_fold) && get_mode(call, "mode", &m)) {
    uint32_t out[NK_MAX_FOLD_LEN];
    size_t n = nk_encoding_fold(enc, m, case_fold, code, out);
    if (n == 0) {
      case_result_none(call);
    }
    for (size_t i = 0; i < n && i < NK_MAX_FOLD_LEN; i++) {
      case_result_code(call, NULL, out[i]);
    }
  }
}

static void op_fold_to_itself(case_call_t* call) {
  ENC(0);
  uint32_t code;
  nk_case_fold_t case_fold;
  nk_charset_mode_t m;
  if (case_hex(call, call->args[1], &code) && get_case_fold(call, &case_fold) && get_mode(call, "mode", &m)) {
    uint32_t out[NK_MAX_FOLD_LEN];
    size_t n = nk_encoding_fold(enc, m, case_fold, code, out);
    case_result_bool(call, NULL, n == 1 && out[0] == code);
  }
}

static void op_ci(case_call_t* call) {
  ENC(0);
  uint32_t a;
  uint32_t b;
  nk_charset_mode_t m;
  if (case_hex(call, call->args[1], &a) && case_hex(call, call->args[2], &b) && get_mode(call, "mode", &m)) {
    uint32_t fa[NK_MAX_FOLD_LEN];
    uint32_t fb[NK_MAX_FOLD_LEN];
    size_t na = nk_encoding_fold(enc, m, SIMPLE_CASE_FOLD, a, fa);
    size_t nb = nk_encoding_fold(enc, m, SIMPLE_CASE_FOLD, b, fb);
    case_result_bool(call, NULL, na == nb && memcmp(fa, fb, na * sizeof(uint32_t)) == 0);
  }
}

static bool get_unfold_args(
  case_call_t* call,
  const char* codes_token,
  uint32_t* codes,
  size_t* len,
  nk_case_fold_t* case_fold,
  nk_charset_mode_t* m
) {
  return case_codes(call, codes_token, codes, NK_MAX_FOLD_LEN, len) && get_case_fold(call, case_fold) &&
         get_mode(call, "mode", m);
}

static void op_unfold(case_call_t* call) {
  ENC(0);
  uint32_t codes[NK_MAX_FOLD_LEN];
  size_t len;
  nk_case_fold_t case_fold;
  nk_charset_mode_t m;
  if (!get_unfold_args(call, call->args[1], codes, &len, &case_fold, &m)) {
    return;
  }
  uint32_t unfolded[NK_MAX_UNFOLD_LEN];
  size_t n = nk_encoding_unfold(enc, m, case_fold, codes, len, unfolded);
  if (n == 0) {
    case_result_none(call);
  }
  for (size_t i = 0; i < n && i < NK_MAX_UNFOLD_LEN; i++) {
    case_result_code(call, NULL, unfolded[i]);
  }
}

static size_t get_unfold_prefixes(
  case_call_t* call,
  const nk_encoding_t* enc,
  const char* codes_token,
  nk_unfold_prefix_t* prefixes
) {
  uint32_t codes[NK_MAX_FOLD_LEN];
  size_t len;
  nk_case_fold_t case_fold;
  nk_charset_mode_t m;
  if (!get_unfold_args(call, codes_token, codes, &len, &case_fold, &m)) {
    return SIZE_MAX;
  }
  size_t n = nk_encoding_unfold_prefixes(enc, m, case_fold, codes, len, prefixes);
  return n < NK_MAX_UNFOLD_PREFIXES ? n : NK_MAX_UNFOLD_PREFIXES;
}

static void prefix_text(const nk_unfold_prefix_t* prefix, char* buf, size_t cap) {
  snprintf(buf, cap, "%zu:%X", prefix->folded_len, (unsigned)prefix->code);
}

static void op_unfold_prefixes(case_call_t* call) {
  ENC(0);
  nk_unfold_prefix_t prefixes[NK_MAX_UNFOLD_PREFIXES];
  size_t n = get_unfold_prefixes(call, enc, call->args[1], prefixes);
  if (n == SIZE_MAX) {
    return;
  }
  if (n == 0) {
    case_result_none(call);
  }
  for (size_t i = 0; i < n; i++) {
    char buf[32];
    prefix_text(&prefixes[i], buf, sizeof(buf));
    case_result_word(call, NULL, buf);
  }
}

static void op_unfold_prefixes_has(case_call_t* call) {
  ENC(0);
  nk_unfold_prefix_t prefixes[NK_MAX_UNFOLD_PREFIXES];
  size_t n = get_unfold_prefixes(call, enc, call->args[1], prefixes);
  if (n == SIZE_MAX) {
    return;
  }
  bool found = false;
  for (size_t i = 0; i < n; i++) {
    char buf[32];
    prefix_text(&prefixes[i], buf, sizeof(buf));
    found = found || strcmp(buf, call->args[2]) == 0;
  }
  case_result_bool(call, NULL, found);
}

static int compare_u32(const void* a, const void* b) {
  uint32_t x = *(const uint32_t*)a;
  uint32_t y = *(const uint32_t*)b;
  return x < y ? -1 : x > y;
}

static void op_fold_class(case_call_t* call) {
  ENC(0);
  uint32_t folded;
  nk_charset_mode_t m;
  if (!case_hex(call, call->args[1], &folded) || !get_mode(call, "mode", &m)) {
    return;
  }
  uint32_t codes[NK_MAX_UNFOLD_LEN];
  size_t n = nk_encoding_unfold(enc, m, SIMPLE_CASE_FOLD, &folded, 1, codes);
  size_t count = n < NK_MAX_UNFOLD_LEN ? n : NK_MAX_UNFOLD_LEN;
  qsort(codes, count, sizeof(uint32_t), compare_u32);
  if (count == 0) {
    case_result_none(call);
  }
  bool all_fold = true;
  for (size_t i = 0; i <= count; i++) {
    uint32_t out[NK_MAX_FOLD_LEN];
    uint32_t code = i < count ? codes[i] : folded;
    size_t k = nk_encoding_fold(enc, m, SIMPLE_CASE_FOLD, code, out);
    all_fold = all_fold && k == 1 && out[0] == folded;
    if (i < count) {
      case_result_code(call, NULL, codes[i]);
    }
  }
  case_result_bool(call, "fold_to_it", all_fold);
  case_expect_by_default(call, "fold_to_it", "true");
}

typedef struct {
  const uint32_t* data;
  size_t size;
  nk_encoding_cache_t* cache;
} fold_classes_t;

static bool get_fold_classes(
  case_call_t* call,
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_case_fold_t case_fold,
  fold_classes_t* out
) {
  out->cache = nk_encoding_cache_new();
  nk_fold_classes_t classes;
  nk_error_t err = nk_encoding_fold_classes(enc, m, case_fold, out->cache, &classes);
  out->data = classes.elements;
  out->size = classes.len;
  if (err != NK_SUCCESS) {
    case_result_word(call, NULL, error_name(err));
    nk_encoding_cache_free(out->cache);
    return false;
  }
  return true;
}

static void op_fold_class_codes(case_call_t* call) {
  ENC(0);
  uint32_t folded[NK_MAX_FOLD_LEN];
  size_t folded_len;
  nk_case_fold_t case_fold;
  nk_charset_mode_t m;
  if (
    !case_codes(call, call->args[1], folded, NK_MAX_FOLD_LEN, &folded_len) || !get_case_fold(call, &case_fold) ||
    !get_mode(call, "mode", &m)
  ) {
    return;
  }
  fold_classes_t classes;
  if (!get_fold_classes(call, enc, m, case_fold, &classes)) {
    return;
  }
  const uint32_t* data = classes.data;
  size_t size = classes.size;
  bool found = false;
  for (size_t i = 0; i < size && !found;) {
    const uint32_t* class_folded = &data[i + 1];
    size_t class_folded_len = data[i];
    i += 1 + data[i];
    const uint32_t* codes = &data[i + 1];
    size_t count = data[i];
    i += 1 + data[i];
    if (class_folded_len == folded_len && memcmp(class_folded, folded, folded_len * sizeof(uint32_t)) == 0) {
      found = true;
      for (size_t k = 0; k < count; k++) {
        case_result_code(call, NULL, codes[k]);
      }
    }
  }
  if (!found) {
    case_result_word(call, NULL, "none");
  }
  nk_encoding_cache_free(classes.cache);
}

static void op_fold_classes(case_call_t* call) {
  ENC(0);
  nk_case_fold_t case_fold;
  nk_charset_mode_t m;
  if (!get_case_fold(call, &case_fold) || !get_mode(call, "mode", &m)) {
    return;
  }
  fold_classes_t classes;
  if (!get_fold_classes(call, enc, m, case_fold, &classes)) {
    return;
  }
  size_t count = 0;
  for (size_t i = 0; i < classes.size; count++) {
    i += 1 + classes.data[i];
    i += 1 + classes.data[i];
  }
  if (count == 0) {
    case_result_none(call);
  } else {
    case_result_int(call, NULL, count);
  }
  nk_encoding_cache_free(classes.cache);
}

// ============================================================================
//
// Case mapping
//
// ============================================================================

static void op_case_map(case_call_t* call) {
  ENC(0);
  nk_case_map_op_t op;
  nk_case_map_locale_t locale;
  nk_charset_mode_t m;
  size_t n;
  if (!get_op(call, call->args[1], &op) || !get_case_map_locale(call, &locale) || !get_mode(call, "mode", &m)) {
    return;
  }
  uint8_t* src = get_bytes(call, enc->scheme, call->args[2], &n);
  if (src == NULL) {
    return;
  }
  size_t bound = nk_encoding_case_map_bound(enc, op, n);
  uint64_t cap = bound;
  const char* cap_text = case_option(call, "cap", NULL);
  if (cap_text != NULL && !case_int(call, cap_text, &cap)) {
    return;
  }
  uint8_t* dst = test_xmalloc(cap > 0 ? (size_t)cap : 1);
  nk_case_map_t r = nk_encoding_case_map(enc, m, op, locale, NULL, src, n, dst, (size_t)cap);
  case_result_bytes(call, NULL, dst, r.written <= cap ? r.written : 0);
  case_result_int(call, "read", r.read);
  case_result_word(call, "error", error_name(r.error));
  case_result_bool(call, "no_room", r.no_room);
  case_result_bool(call, "modified", r.modified);
  case_result_bool(call, "within_bound", r.written <= bound);
  char n_text[32];
  snprintf(n_text, sizeof(n_text), "%zu", n);
  case_expect_by_default(call, "read", n_text);
  case_expect_by_default(call, "error", "success");
  case_expect_by_default(call, "no_room", "false");
  free(dst);
}

static void op_case_map_pieces(case_call_t* call) {
  ENC(0);
  nk_case_map_op_t op;
  nk_case_map_locale_t locale;
  nk_charset_mode_t m;
  size_t n;
  uint64_t cap;
  if (
    !get_op(call, call->args[1], &op) || !get_case_map_locale(call, &locale) || !get_mode(call, "mode", &m) ||
    !case_int(call, case_option(call, "cap", "0"), &cap) || cap == 0
  ) {
    return;
  }
  uint8_t* src = get_bytes(call, enc->scheme, call->args[2], &n);
  if (src == NULL) {
    return;
  }
  test_buf_t out = {NULL, 0, 0};
  nk_case_map_state_t state = NK_CASE_MAP_STATE_INIT;
  size_t offset = 0;
  bool ok = true;
  while (offset < n && ok) {
    test_buf_reserve(&out, (size_t)cap);
    nk_case_map_t r =
      nk_encoding_case_map(enc, m, op, locale, &state, src + offset, n - offset, out.bytes + out.len, (size_t)cap);
    ok = r.error == NK_SUCCESS && r.read > 0;
    offset += r.read;
    out.len += r.written;
  }
  case_result_bytes(call, NULL, out.bytes, out.len);
  case_result_bool(call, "all_read", ok);
  case_expect_by_default(call, "all_read", "true");
  test_buf_free(&out);
}

static void op_case_map_code(case_call_t* call) {
  ENC(0);
  nk_case_map_op_t op;
  nk_case_map_locale_t locale;
  nk_charset_mode_t m;
  uint32_t code;
  if (
    !get_op(call, call->args[1], &op) || !get_case_map_locale(call, &locale) || !get_mode(call, "mode", &m) ||
    !case_hex(call, call->args[2], &code)
  ) {
    return;
  }
  uint32_t out[NK_MAX_CASE_MAP_LEN];
  size_t k = nk_encoding_case_map_code(enc, m, op, locale, code, out);
  if (k == 0) {
    case_result_none(call);
  }
  for (size_t i = 0; i < k && i < NK_MAX_CASE_MAP_LEN; i++) {
    case_result_code(call, NULL, out[i]);
  }
}

static void op_case_map_bound(case_call_t* call) {
  ENC(0);
  nk_case_map_op_t op;
  uint64_t n;
  if (get_op(call, call->args[1], &op) && case_int(call, call->args[2], &n)) {
    case_result_int(call, NULL, nk_encoding_case_map_bound(enc, op, (size_t)n));
  }
}

static bool get_unicode_version(case_call_t* call, const char* text, uint32_t* out) {
  if (strcmp(text, "latest") == 0) {
    *out = NK_UNICODE_VERSION;
    return true;
  }
  unsigned major, minor, update;
  char rest;
  if (sscanf(text, "%u.%u.%u%c", &major, &minor, &update, &rest) != 3 || minor > 0xFF || update > 0xFF) {
    case_bad_input(call, "not a version: %s", text);
    return false;
  }
  *out = (uint32_t)major << 16 | (uint32_t)minor << 8 | (uint32_t)update;
  return true;
}

static void op_upper_or_title(case_call_t* call) {
  uint32_t code;
  uint32_t version;
  if (case_hex(call, call->args[0], &code) && get_unicode_version(call, call->args[1], &version)) {
    case_result_bool(call, NULL, ink_unicode_is_upper_or_titlecase(code, version));
  }
}

static void op_starts_constant(case_call_t* call) {
  ENC(0);
  uint32_t code;
  nk_charset_mode_t m;
  if (case_hex(call, call->args[1], &code) && get_mode(call, "mode", &m)) {
    case_result_bool(call, NULL, nk_encoding_starts_constant(enc, m, code));
  }
}

static void op_prism_starts_constant(case_call_t* call) {
  const nk_prism_encoding_t* enc = NULL;
  for (size_t i = 0; i < test_prism_pair_count; i++) {
    if (strcmp(test_prism_pairs[i].name, call->args[0]) == 0) {
      enc = test_prism_pairs[i].prism;
    }
  }
  if (enc == NULL) {
    case_bad_input(call, "unknown encoding for prism: %s", call->args[0]);
    return;
  }
  uint32_t code;
  uint32_t version;
  if (
    case_hex(call, call->args[1], &code) && get_unicode_version(call, case_option(call, "version", "latest"), &version)
  ) {
    case_result_bool(call, NULL, nk_prism_encoding_starts_constant(enc, code, version));
  }
}

// ============================================================================
//
// Grapheme clusters
//
// ============================================================================

static void grapheme_boundaries(
  case_call_t* call,
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  const uint8_t* p,
  size_t n,
  bool* boundary
) {
  nk_grapheme_state_t state = NK_GRAPHEME_STATE_INIT;
  boundary[0] = true;
  for (size_t i = 0; i < n;) {
    i += nk_encoding_grapheme_next(enc, m, &state, p + i, n - i);
    boundary[i] = true;
  }
  const char* d = test_grapheme_disagreement(enc, m, p, n, n);
  if (d != NULL) {
    fprintf(stderr, "%s: %s\n", call->where, d);
  }
  case_result_bool(call, "agree", d == NULL);
  case_expect_by_default(call, "agree", "true");
}

static void op_grapheme_boundaries(case_call_t* call) {
  ENC(0);
  nk_charset_mode_t m;
  size_t n;
  uint8_t* p = get_bytes(call, enc->scheme, call->args[1], &n);
  if (p == NULL || !get_mode(call, "mode", &m)) {
    return;
  }
  bool* boundary = test_xcalloc(n + 1, sizeof(bool));
  grapheme_boundaries(call, enc, m, p, n, boundary);
  for (size_t i = 0; i <= n; i++) {
    if (boundary[i]) {
      case_result_int(call, NULL, i);
    }
  }
  free(boundary);
}

static void op_grapheme_breaks(case_call_t* call) {
  ENC(0);
  nk_charset_mode_t m;
  uint32_t codes[CASE_MAX_RESULTS];
  size_t len;
  if (!case_codes(call, call->args[1], codes, CASE_MAX_RESULTS, &len) || !get_mode(call, "mode", &m)) {
    return;
  }
  test_buf_t buf = {NULL, 0, 0};
  size_t* offsets = test_xmalloc((len + 1) * sizeof(size_t));
  for (size_t i = 0; i < len; i++) {
    uint8_t bytes[NK_SCHEME_MAX_CHAR_LEN];
    size_t k = test_encode(enc->scheme, codes[i], bytes, sizeof(bytes));
    if (k == 0) {
      case_bad_input(call, "not a code of the scheme: %X", codes[i]);
      free(offsets);
      test_buf_free(&buf);
      return;
    }
    offsets[i] = buf.len;
    test_buf_append(&buf, bytes, k);
  }
  offsets[len] = buf.len;
  bool* boundary = test_xcalloc(buf.len + 1, sizeof(bool));
  grapheme_boundaries(call, enc, m, buf.bytes, buf.len, boundary);
  for (size_t i = 0; i <= len; i++) {
    if (boundary[offsets[i]]) {
      case_result_int(call, NULL, i);
    }
  }
  free(boundary);
  free(offsets);
  test_buf_free(&buf);
}

// ============================================================================
//
// Unicode normalization
//
// ============================================================================

static const char* const FORM_NAMES[] = {"nfc", "nfd", "nfkc", "nfkd"};

static bool get_form(case_call_t* call, const char* text, nk_normalization_form_t* out) {
  for (int i = 0; i < 4; i++) {
    if (strcmp(text, FORM_NAMES[i]) == 0) {
      *out = (nk_normalization_form_t)i;
      return true;
    }
  }
  uint64_t n;
  if (case_int(call, text, &n)) {
    *out = (nk_normalization_form_t)n;
    return true;
  }
  return false;
}

static void op_normalize(case_call_t* call) {
  ENC(0);
  nk_normalization_form_t form;
  nk_charset_mode_t m;
  size_t n;
  if (!get_form(call, call->args[1], &form) || !get_mode(call, "mode", &m)) {
    return;
  }
  uint8_t* src = get_bytes(call, enc->scheme, call->args[2], &n);
  if (src == NULL) {
    return;
  }
  size_t bound = nk_encoding_normalize_bound(enc, form, n);
  uint64_t cap = bound;
  const char* cap_text = case_option(call, "cap", NULL);
  if (cap_text != NULL && !case_int(call, cap_text, &cap)) {
    return;
  }
  uint8_t* dst = test_xmalloc(cap > 0 ? (size_t)cap : 1);
  nk_normalize_t r = nk_encoding_normalize(enc, m, form, src, n, dst, (size_t)cap);
  case_result_bytes(call, NULL, dst, r.written <= cap ? r.written : 0);
  case_result_int(call, "read", r.read);
  case_result_word(call, "error", error_name(r.error));
  case_result_bool(call, "no_room", r.no_room);
  case_result_bool(call, "modified", r.modified);
  case_result_bool(call, "within_bound", r.written <= bound);
  const char* d = (unsigned)form < 4 ? test_normalization_disagreement(enc, m, form, src, n, n) : NULL;
  if (d != NULL) {
    fprintf(stderr, "%s: %s\n", call->where, d);
  }
  case_result_bool(call, "agree", d == NULL);
  char n_text[32];
  snprintf(n_text, sizeof(n_text), "%zu", n);
  case_expect_by_default(call, "read", n_text);
  case_expect_by_default(call, "error", "success");
  case_expect_by_default(call, "no_room", "false");
  case_expect_by_default(call, "agree", "true");
  free(dst);
}

static void op_is_normalized(case_call_t* call) {
  ENC(0);
  nk_normalization_form_t form;
  nk_charset_mode_t m;
  size_t n;
  if (!get_form(call, call->args[1], &form) || !get_mode(call, "mode", &m)) {
    return;
  }
  uint8_t* src = get_bytes(call, enc->scheme, call->args[2], &n);
  if (src == NULL) {
    return;
  }
  bool normalized = false;
  nk_error_t err = nk_encoding_is_normalized(enc, m, form, src, n, &normalized);
  if (err != NK_SUCCESS) {
    case_result_word(call, NULL, error_name(err));
  } else {
    case_result_bool(call, NULL, normalized);
  }
}

static void op_normalized_span(case_call_t* call) {
  ENC(0);
  nk_normalization_form_t form;
  nk_charset_mode_t m;
  size_t n;
  if (!get_form(call, call->args[1], &form) || !get_mode(call, "mode", &m)) {
    return;
  }
  uint8_t* src = get_bytes(call, enc->scheme, call->args[2], &n);
  if (src == NULL) {
    return;
  }
  size_t span = 0;
  nk_error_t err = nk_encoding_normalized_span(enc, m, form, src, n, &span);
  if (err != NK_SUCCESS) {
    case_result_word(call, NULL, error_name(err));
  } else {
    case_result_int(call, NULL, span);
  }
}

static void op_normalize_bound(case_call_t* call) {
  ENC(0);
  nk_normalization_form_t form;
  uint64_t n;
  if (get_form(call, call->args[1], &form) && case_int(call, call->args[2], &n)) {
    case_result_int(call, NULL, nk_encoding_normalize_bound(enc, form, (size_t)n));
  }
}

static bool normalize_chars(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_normalization_form_t form,
  const uint32_t* codes,
  size_t len,
  uint32_t* out,
  size_t cap,
  size_t* out_len,
  bool* out_normalized,
  const char** what
) {
  test_buf_t text = {NULL, 0, 0};
  if (!test_unicode_to_text(enc, codes, len, &text)) {
    test_buf_free(&text);
    *what = "no_code";
    return false;
  }
  size_t bound = nk_encoding_normalize_bound(enc, form, text.len);
  uint8_t* dst = test_xmalloc(bound + 1);
  nk_normalize_t r = nk_encoding_normalize(enc, m, form, text.bytes, text.len, dst, bound);
  nk_error_t check = nk_encoding_is_normalized(enc, m, form, text.bytes, text.len, out_normalized);
  bool ok = r.error == NK_SUCCESS && r.read == text.len && check == NK_SUCCESS;
  if (ok) {
    *out_len = test_text_to_unicode(enc, m, dst, r.written, out, cap);
  } else {
    *what = error_name(r.error != NK_SUCCESS ? r.error : check);
  }
  free(dst);
  test_buf_free(&text);
  return ok;
}

static void op_normalize_codes(case_call_t* call) {
  ENC(0);
  nk_normalization_form_t form;
  nk_charset_mode_t m;
  uint32_t codes[CASE_MAX_RESULTS];
  size_t len;
  if (
    !get_form(call, call->args[1], &form) || !get_mode(call, "mode", &m) ||
    !case_codes(call, call->args[2], codes, CASE_MAX_RESULTS, &len)
  ) {
    return;
  }
  uint32_t out[CASE_MAX_RESULTS];
  size_t out_len = 0;
  bool normalized;
  const char* what = NULL;
  if (!normalize_chars(enc, m, form, codes, len, out, CASE_MAX_RESULTS, &out_len, &normalized, &what)) {
    case_result_word(call, NULL, what);
    return;
  }
  if (out_len == 0) {
    case_result_none(call);
  }
  for (size_t i = 0; i < out_len && i < CASE_MAX_RESULTS; i++) {
    case_result_code(call, NULL, out[i]);
  }
}

static const char* codes_text(const uint32_t* codes, size_t len, char* buf, size_t cap) {
  size_t k = 0;
  buf[0] = '\0';
  for (size_t i = 0; i < len && k + 10 < cap; i++) {
    k += (size_t)snprintf(buf + k, cap - k, i == 0 ? "%04X" : "+%04X", codes[i]);
  }
  return buf;
}

static bool check_normalization(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_normalization_form_t form,
  const char* column,
  const uint32_t* codes,
  size_t len,
  const uint32_t* expected,
  size_t expected_len,
  char* failure,
  size_t failure_cap
) {
  uint32_t out[CASE_MAX_RESULTS];
  size_t out_len = 0;
  bool normalized = false;
  const char* what = NULL;
  char text[256];
  if (!normalize_chars(enc, m, form, codes, len, out, CASE_MAX_RESULTS, &out_len, &normalized, &what)) {
    snprintf(failure, failure_cap, "%s(%s)=%s", FORM_NAMES[form], column, what);
    return false;
  }
  if (out_len != expected_len || memcmp(out, expected, out_len * sizeof(uint32_t)) != 0) {
    snprintf(failure, failure_cap, "%s(%s)=%s", FORM_NAMES[form], column, codes_text(out, out_len, text, sizeof(text)));
    return false;
  }
  bool same = len == expected_len && memcmp(codes, expected, len * sizeof(uint32_t)) == 0;
  if (normalized != same) {
    snprintf(failure, failure_cap, "is_normalized_%s(%s)=%s", FORM_NAMES[form], column, normalized ? "true" : "false");
    return false;
  }
  return true;
}

static void op_normalization_test(case_call_t* call) {
  ENC(0);
  nk_charset_mode_t modes[2] = {NK_CHARSET_COMPAT, NK_CHARSET_CONSISTENT};
  size_t mode_count = 2;
  if (case_option(call, "mode", NULL) != NULL) {
    mode_count = 1;
    if (!get_mode(call, "mode", &modes[0])) {
      return;
    }
  }
  uint32_t columns[5][CASE_MAX_RESULTS];
  size_t lens[5];
  for (int i = 0; i < 5; i++) {
    if (!case_codes(call, call->args[1 + i], columns[i], CASE_MAX_RESULTS, &lens[i])) {
      return;
    }
  }
  static const char* const names[] = {"c1", "c2", "c3", "c4", "c5"};
  // The conformance conditions in the header of NormalizationTest.txt.
  static const int expected[4][5] = {{1, 1, 1, 3, 3}, {2, 2, 2, 4, 4}, {3, 3, 3, 3, 3}, {4, 4, 4, 4, 4}};
  char failure[512];
  for (size_t mi = 0; mi < mode_count; mi++) {
    for (int f = 0; f < 4; f++) {
      for (int c = 0; c < 5; c++) {
        int e = expected[f][c];
        if (!check_normalization(
              enc,
              modes[mi],
              (nk_normalization_form_t)f,
              names[c],
              columns[c],
              lens[c],
              columns[e],
              lens[e],
              failure,
              sizeof(failure)
            )) {
          case_result_word(call, NULL, failure);
          return;
        }
      }
    }
  }
  case_result_word(call, NULL, "conformant");
}

// U+0000 separates the characters: a starter that composes with nothing.
static bool all_unchanged(const nk_encoding_t* enc, nk_charset_mode_t m, const uint32_t* codes, size_t len) {
  uint32_t* separated = test_xmalloc(2 * len * sizeof(uint32_t) + 1);
  for (size_t i = 0; i < len; i++) {
    separated[2 * i] = 0;
    separated[2 * i + 1] = codes[i];
  }
  test_buf_t text = {NULL, 0, 0};
  test_buf_t out = {NULL, 0, 0};
  bool ok = test_unicode_to_text(enc, separated, 2 * len, &text);
  for (int f = 0; f < 4 && ok; f++) {
    nk_normalization_form_t form = (nk_normalization_form_t)f;
    size_t bound = nk_encoding_normalize_bound(enc, form, text.len);
    test_buf_reserve(&out, bound + 1);
    nk_normalize_t r = nk_encoding_normalize(enc, m, form, text.bytes, text.len, out.bytes, bound);
    bool normalized = false;
    ok = r.error == NK_SUCCESS && r.read == text.len && !r.modified && r.written == text.len &&
         memcmp(out.bytes, text.bytes, text.len) == 0 &&
         nk_encoding_is_normalized(enc, m, form, text.bytes, text.len, &normalized) == NK_SUCCESS && normalized;
  }
  test_buf_free(&out);
  test_buf_free(&text);
  free(separated);
  return ok;
}

static void op_normalization_unchanged(case_call_t* call) {
  ENC(0);
  nk_charset_mode_t modes[2] = {NK_CHARSET_COMPAT, NK_CHARSET_CONSISTENT};
  size_t mode_count = 2;
  if (case_option(call, "mode", NULL) != NULL) {
    mode_count = 1;
    if (!get_mode(call, "mode", &modes[0])) {
      return;
    }
  }
  uint32_t first;
  uint32_t last;
  if (!case_hex(call, call->args[1], &first) || !case_hex(call, call->args[2], &last) || first > last) {
    return;
  }
  enum { CHUNK = 4096 };
  uint32_t* chunk = test_xmalloc(CHUNK * sizeof(uint32_t));
  test_buf_t text = {NULL, 0, 0};
  char failure[512];
  char column[16];
  for (uint64_t from = first; from <= last; from += CHUNK) {
    size_t len = 0;
    for (uint64_t u = from; u <= last && u < from + CHUNK; u++) {
      uint32_t code = (uint32_t)u;
      if (test_unicode_to_text(enc, &code, 1, &text)) {
        chunk[len++] = code;
      }
    }
    for (size_t mi = 0; mi < mode_count; mi++) {
      if (len == 0 || all_unchanged(enc, modes[mi], chunk, len)) {
        continue;
      }
      for (size_t i = 0; i < len; i++) {
        snprintf(column, sizeof(column), "%04X", chunk[i]);
        for (int f = 0; f < 4; f++) {
          if (!check_normalization(
                enc,
                modes[mi],
                (nk_normalization_form_t)f,
                column,
                &chunk[i],
                1,
                &chunk[i],
                1,
                failure,
                sizeof(failure)
              )) {
            case_result_word(call, NULL, failure);
            free(chunk);
            test_buf_free(&text);
            return;
          }
        }
      }
      case_result_word(call, NULL, "separated_by_nul_changes");
      free(chunk);
      test_buf_free(&text);
      return;
    }
  }
  free(chunk);
  test_buf_free(&text);
  case_result_word(call, NULL, "conformant");
}

// ============================================================================
//
// The table
//
// ============================================================================

const case_op_t case_encoding_ops[] = {
  {"scheme_info", 1, 1, op_scheme_info, ""},
  {"flag", 2, 2, op_flag, ""},
  {"next_char", 2, 2, op_next_char, ""},
  {"invalid_span", 2, 2, op_invalid_span, ""},
  {"segments", 2, 2, op_segments, ""},
  {"char_head", 2, 2, op_char_head, "at"},
  {"scan", 2, 2, op_scan, ""},
  {"encode", 2, 2, op_encode, "cap"},
  {"count", 2, 2, op_count, ""},
  {"offset_of", 3, 3, op_offset_of, ""},
  {"single_byte_char", 2, 2, op_byte_predicate, ""},
  {"can_be_non_first_byte", 2, 2, op_byte_predicate, ""},
  {"has", 3, 3, op_has, "mode"},
  {"has_same_as", 4, 4, op_has_same_as, "mode"},
  {"encoding_prop_name", 2, 2, op_encoding_prop_name, "mode"},
  {"prop_kind", 2, 2, op_prop_kind, "mode"},
  {"prop_id", 1, 1, op_prop_id, ""},
  {"same_prop", 2, 2, op_same_prop, ""},
  {"prop_covers", 3, 3, op_prop_covers, "mode"},
  {"prop_range", 4, 4, op_prop_range, "mode"},
  {"prop_first_range", 2, 2, op_prop_end_range, "mode"},
  {"prop_last_range", 2, 2, op_prop_end_range, "mode"},
  {"prop_ends_have", 2, 2, op_prop_ends_have, "mode"},
  {"prop_size", 2, 2, op_prop_size, "mode minus"},
  {"prop_name", 1, 1, op_prop_name, ""},
  {"string_prop_id", 1, 1, op_string_prop_id, ""},
  {"string_prop_kind", 2, 2, op_string_prop_kind, "mode"},
  {"string_prop_count", 2, 2, op_string_prop_count, "mode"},
  {"string_prop_max_len", 2, 2, op_string_prop_max_len, "mode"},
  {"string_prop_has", 3, 3, op_string_prop_has, "mode"},
  {"char_name", 2, 2, op_char_name, "mode"},
  {"ucd_name", 1, 1, op_ucd_name, ""},
  {"fold", 2, 2, op_fold, "case_fold case_fold_locale mode"},
  {"fold_to_itself", 2, 2, op_fold_to_itself, "case_fold case_fold_locale mode"},
  {"ci", 3, 3, op_ci, "mode"},
  {"unfold", 2, 2, op_unfold, "case_fold case_fold_locale mode"},
  {"unfold_prefixes", 2, 2, op_unfold_prefixes, "case_fold case_fold_locale mode"},
  {"unfold_prefixes_has", 3, 3, op_unfold_prefixes_has, "case_fold case_fold_locale mode"},
  {"fold_class", 2, 2, op_fold_class, "mode"},
  {"fold_class_codes", 2, 2, op_fold_class_codes, "case_fold case_fold_locale mode"},
  {"fold_classes", 1, 1, op_fold_classes, "case_fold case_fold_locale mode"},
  {"case_map", 3, 3, op_case_map, "locale mode cap"},
  {"case_map_pieces", 3, 3, op_case_map_pieces, "locale mode cap"},
  {"case_map_code", 3, 3, op_case_map_code, "locale mode"},
  {"case_map_bound", 3, 3, op_case_map_bound, ""},
  {"upper_or_title", 2, 2, op_upper_or_title, ""},
  {"starts_constant", 2, 2, op_starts_constant, "mode"},
  {"prism_starts_constant", 2, 2, op_prism_starts_constant, "version"},
  {"grapheme_boundaries", 2, 2, op_grapheme_boundaries, "mode"},
  {"grapheme_breaks", 2, 2, op_grapheme_breaks, "mode"},
  {"normalize", 3, 3, op_normalize, "mode cap"},
  {"is_normalized", 3, 3, op_is_normalized, "mode"},
  {"normalized_span", 3, 3, op_normalized_span, "mode"},
  {"normalize_bound", 3, 3, op_normalize_bound, ""},
  {"normalize_codes", 3, 3, op_normalize_codes, "mode"},
  {"normalization_test", 6, 6, op_normalization_test, "mode"},
  {"normalization_unchanged", 3, 3, op_normalization_unchanged, "mode"},
};

const size_t case_encoding_op_count = sizeof(case_encoding_ops) / sizeof(case_encoding_ops[0]);
