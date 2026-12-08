#include "test_support.h"

#include <naraku_prism.h>

#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

// ============================================================================
//
// Checks
//
// ============================================================================

static size_t printed_failures = 20;

static size_t failures;

void test_print_all_failures(void) {
  printed_failures = SIZE_MAX;
}

void test_reset_failures(void) {
  failures = 0;
}

size_t test_failure_count(void) {
  return failures;
}

static void vreport(const char* file, int line, const char* expr, const char* fmt, va_list args) {
  failures++;
  if (failures > printed_failures) {
    return;
  }
  if (line > 0) {
    fprintf(stderr, "    %s:%d: check failed: %s\n      ", file, line, expr);
  } else {
    fprintf(stderr, "    %s: check failed: %s\n      ", file, expr);
  }
  vfprintf(stderr, fmt, args);
  fputc('\n', stderr);
  if (failures == printed_failures) {
    fprintf(stderr, "    (the further failures of this test are only counted)\n");
  }
}

void test_fail(const char* file, int line, const char* expr, const char* fmt, ...) {
  va_list args;
  va_start(args, fmt);
  vreport(file, line, expr, fmt, args);
  va_end(args);
}

bool check_eq_impl(
  const char* file,
  int line,
  const char* expr,
  uint64_t actual,
  uint64_t expected,
  const char* fmt,
  ...
) {
  if (actual == expected) {
    return true;
  }
  if (failures < printed_failures) {
    fprintf(
      stderr,
      "    %s:%d: actual 0x%llX (%llu), expected 0x%llX (%llu)\n",
      file,
      line,
      (unsigned long long)actual,
      (unsigned long long)actual,
      (unsigned long long)expected,
      (unsigned long long)expected
    );
  }
  va_list args;
  va_start(args, fmt);
  vreport(file, line, expr, fmt, args);
  va_end(args);
  return false;
}

const char* test_hex(const uint8_t* p, size_t n) {
  static char ring[8][2 * 64 + 4];
  static size_t next;
  char* out = ring[next++ % 8];
  size_t shown = n < 64 ? n : 64;
  for (size_t i = 0; i < shown; i++) {
    snprintf(out + i * 2, 3, "%02x", p[i]);
  }
  if (shown < n) {
    memcpy(out + shown * 2, "...", 4);
  } else {
    out[shown * 2] = '\0';
  }
  return out;
}

// ============================================================================
//
// Allocation and buffers
//
// ============================================================================

void* test_xmalloc(size_t size) {
  void* p = malloc(size == 0 ? 1 : size);
  if (p == NULL) {
    fprintf(stderr, "out of memory\n");
    abort();
  }
  return p;
}

void* test_xcalloc(size_t count, size_t size) {
  void* p = calloc(count == 0 ? 1 : count, size == 0 ? 1 : size);
  if (p == NULL) {
    fprintf(stderr, "out of memory\n");
    abort();
  }
  return p;
}

void* test_xrealloc(void* p, size_t size) {
  void* q = realloc(p, size == 0 ? 1 : size);
  if (q == NULL) {
    fprintf(stderr, "out of memory\n");
    abort();
  }
  return q;
}

void test_buf_reserve(test_buf_t* buf, size_t extra) {
  if (buf->len + extra <= buf->cap) {
    return;
  }
  size_t cap = buf->cap == 0 ? 64 : buf->cap;
  while (cap < buf->len + extra) {
    cap *= 2;
  }
  buf->bytes = test_xrealloc(buf->bytes, cap);
  buf->cap = cap;
}

void test_buf_append(test_buf_t* buf, const uint8_t* p, size_t n) {
  test_buf_reserve(buf, n);
  if (n > 0) {
    memcpy(buf->bytes + buf->len, p, n);
  }
  buf->len += n;
}

void test_buf_free(test_buf_t* buf) {
  free(buf->bytes);
  buf->bytes = NULL;
  buf->len = 0;
  buf->cap = 0;
}

// ============================================================================
//
// Encodings and schemes
//
// ============================================================================

static const char* const SCHEME_NAMES[NK_SCHEME_COUNT] = {
  "single_byte", "us_ascii", "utf_8",    "wtf_8",     "cesu_8",  "utf_16le",   "utf_16be", "wtf_16le",
  "wtf_16be",    "utf_32le", "utf_32be", "shift_jis", "euc_jp",  "euc_kr",     "euc_tw",   "big5",
  "big5_hkscs",  "big5_uao", "gbk",      "cp949",     "gb18030", "emacs_mule",
};

const char* test_scheme_name(nk_scheme_t s) {
  return (unsigned)s < NK_SCHEME_COUNT ? SCHEME_NAMES[s] : "unknown";
}

#define PRISM_PAIR(name) {#name, &nk_encoding_##name, &nk_prism_encoding_##name},
const test_prism_pair_t test_prism_pairs[] = {NK_PRISM_ENCODING_NAMES(PRISM_PAIR)};
#undef PRISM_PAIR
const size_t test_prism_pair_count = sizeof(test_prism_pairs) / sizeof(test_prism_pairs[0]);

nk_parse_light_result_t test_prism_parse_regexp(
  const nk_encoding_t* enc,
  const uint8_t* pattern,
  size_t n,
  nk_parser_options_t options,
  bool fixed_encoding,
  bool no_encoding
) {
  nk_prism_encoding_t of_scheme = {.scheme = enc->scheme, .constant_start = NULL};
  const nk_prism_encoding_t* prism = &of_scheme;
  for (size_t i = 0; i < test_prism_pair_count; i++) {
    if (test_prism_pairs[i].encoding == enc) {
      prism = test_prism_pairs[i].prism;
    }
  }
  nk_prism_regexp_result_t r =
    nk_prism_parse_regexp(pattern, pattern + n, prism, options, fixed_encoding, no_encoding, NULL);
  return (nk_parse_light_result_t){
    .error = r.error,
    .error_offset = r.error_offset,
    .error_length = r.error_length,
    .num_capture_groups = r.num_capture_groups,
    .has_named_captures = r.has_named_captures,
    .encoding = r.encoding,
  };
}

const nk_encoding_t* test_light_encoding(nk_parse_light_encoding_t encoding, const nk_encoding_t* given) {
  switch (encoding) {
    case NK_PARSE_LIGHT_ENCODING_NOT_FIXED:
      return &nk_encoding_us_ascii;
    case NK_PARSE_LIGHT_ENCODING_UTF_8:
      return &nk_encoding_utf_8;
    case NK_PARSE_LIGHT_ENCODING_ASCII_8BIT:
      return &nk_encoding_ascii_8bit;
    case NK_PARSE_LIGHT_ENCODING_GIVEN:
      break;
  }
  return given;
}

const test_encoding_t test_encodings[] = {
  {"ASCII-8BIT", &nk_encoding_ascii_8bit},
  {"US-ASCII", &nk_encoding_us_ascii},
  {"UTF-8", &nk_encoding_utf_8},
  {"ISO-8859-1", &nk_encoding_iso_8859_1},
  {"Shift_JIS", &nk_encoding_shift_jis},
  {"EUC-JP", &nk_encoding_euc_jp},
  {"Windows-31J", &nk_encoding_windows_31j},
  {"SJIS-DoCoMo", &nk_encoding_sjis_docomo},
  {"SJIS-KDDI", &nk_encoding_sjis_kddi},
  {"SJIS-SoftBank", &nk_encoding_sjis_softbank},
  {"CP51932", &nk_encoding_cp51932},
  {"eucJP-ms", &nk_encoding_eucjp_ms},
  {"EUC-JIS-2004", &nk_encoding_euc_jis_2004},
  {"Shift_JIS-2004", &nk_encoding_shift_jis_2004},
  {"UTF-16LE", &nk_encoding_utf_16le},
  {"UTF-16BE", &nk_encoding_utf_16be},
  {"UTF-32LE", &nk_encoding_utf_32le},
  {"UTF-32BE", &nk_encoding_utf_32be},
  {"CESU-8", &nk_encoding_cesu_8},
  {"WTF-8", &nk_encoding_wtf_8},
  {"WTF-16LE", &nk_encoding_wtf_16le},
  {"WTF-16BE", &nk_encoding_wtf_16be},
  {"UTF8-MAC", &nk_encoding_utf8_mac},
  {"UTF8-DoCoMo", &nk_encoding_utf8_docomo},
  {"UTF8-KDDI", &nk_encoding_utf8_kddi},
  {"UTF8-SoftBank", &nk_encoding_utf8_softbank},
  {"EUC-KR", &nk_encoding_euc_kr},
  {"CP949", &nk_encoding_cp949},
  {"GB2312", &nk_encoding_gb2312},
  {"GB12345", &nk_encoding_gb12345},
  {"GBK", &nk_encoding_gbk},
  {"GB18030", &nk_encoding_gb18030},
  {"Big5", &nk_encoding_big5},
  {"CP950", &nk_encoding_cp950},
  {"Big5-HKSCS", &nk_encoding_big5_hkscs},
  {"CP951", &nk_encoding_cp951},
  {"Big5-UAO", &nk_encoding_big5_uao},
  {"EUC-TW", &nk_encoding_euc_tw},
  {"MacJapanese", &nk_encoding_mac_japanese},
  {"Emacs-Mule", &nk_encoding_emacs_mule},
  {"stateless-ISO-2022-JP", &nk_encoding_stateless_iso_2022_jp},
  {"stateless-ISO-2022-JP-KDDI", &nk_encoding_stateless_iso_2022_jp_kddi},
  {"ISO-8859-2", &nk_encoding_iso_8859_2},
  {"ISO-8859-3", &nk_encoding_iso_8859_3},
  {"ISO-8859-4", &nk_encoding_iso_8859_4},
  {"ISO-8859-5", &nk_encoding_iso_8859_5},
  {"ISO-8859-6", &nk_encoding_iso_8859_6},
  {"ISO-8859-7", &nk_encoding_iso_8859_7},
  {"ISO-8859-8", &nk_encoding_iso_8859_8},
  {"ISO-8859-9", &nk_encoding_iso_8859_9},
  {"ISO-8859-10", &nk_encoding_iso_8859_10},
  {"ISO-8859-11", &nk_encoding_iso_8859_11},
  {"ISO-8859-13", &nk_encoding_iso_8859_13},
  {"ISO-8859-14", &nk_encoding_iso_8859_14},
  {"ISO-8859-15", &nk_encoding_iso_8859_15},
  {"ISO-8859-16", &nk_encoding_iso_8859_16},
  {"Windows-1250", &nk_encoding_windows_1250},
  {"Windows-1251", &nk_encoding_windows_1251},
  {"Windows-1252", &nk_encoding_windows_1252},
  {"Windows-1253", &nk_encoding_windows_1253},
  {"Windows-1254", &nk_encoding_windows_1254},
  {"Windows-1255", &nk_encoding_windows_1255},
  {"Windows-1256", &nk_encoding_windows_1256},
  {"Windows-1257", &nk_encoding_windows_1257},
  {"Windows-1258", &nk_encoding_windows_1258},
  {"Windows-874", &nk_encoding_windows_874},
  {"KOI8-R", &nk_encoding_koi8_r},
  {"KOI8-U", &nk_encoding_koi8_u},
  {"TIS-620", &nk_encoding_tis_620},
  {"IBM437", &nk_encoding_ibm437},
  {"IBM720", &nk_encoding_ibm720},
  {"IBM737", &nk_encoding_ibm737},
  {"IBM775", &nk_encoding_ibm775},
  {"CP850", &nk_encoding_cp850},
  {"IBM852", &nk_encoding_ibm852},
  {"CP852", &nk_encoding_cp852},
  {"IBM855", &nk_encoding_ibm855},
  {"CP855", &nk_encoding_cp855},
  {"IBM857", &nk_encoding_ibm857},
  {"IBM860", &nk_encoding_ibm860},
  {"IBM861", &nk_encoding_ibm861},
  {"IBM862", &nk_encoding_ibm862},
  {"IBM863", &nk_encoding_ibm863},
  {"IBM864", &nk_encoding_ibm864},
  {"IBM865", &nk_encoding_ibm865},
  {"IBM866", &nk_encoding_ibm866},
  {"IBM869", &nk_encoding_ibm869},
  {"macCentEuro", &nk_encoding_mac_cent_euro},
  {"macCroatian", &nk_encoding_mac_croatian},
  {"macCyrillic", &nk_encoding_mac_cyrillic},
  {"macGreek", &nk_encoding_mac_greek},
  {"macIceland", &nk_encoding_mac_iceland},
  {"macRoman", &nk_encoding_mac_roman},
  {"macRomania", &nk_encoding_mac_romania},
  {"macThai", &nk_encoding_mac_thai},
  {"macTurkish", &nk_encoding_mac_turkish},
  {"macUkraine", &nk_encoding_mac_ukraine},
  {"GB1988", &nk_encoding_gb1988},
};

const size_t test_encoding_count = sizeof(test_encodings) / sizeof(test_encodings[0]);

size_t test_encode(nk_scheme_t s, uint32_t code, uint8_t* buf, size_t cap) {
  nk_encode_t r = nk_scheme_encode(s, code, buf, cap);
  return r.status == NK_ENCODE_OK ? r.written : 0;
}

// ============================================================================
//
// The valid codes of each scheme
//
// ============================================================================

typedef struct {
  uint32_t* codes;
  size_t count;
  size_t cap;
} code_list_t;

static void code_list_push(code_list_t* list, uint32_t code) {
  if (list->count == list->cap) {
    list->cap = list->cap == 0 ? 1024 : list->cap * 2;
    list->codes = test_xrealloc(list->codes, list->cap * sizeof(uint32_t));
  }
  list->codes[list->count++] = code;
}

static void walk_valid_sequences(nk_scheme_t s, uint8_t* prefix, size_t len, code_list_t* out) {
  for (unsigned b = 0; b < 256; b++) {
    prefix[len] = (uint8_t)b;
    nk_char_t r = nk_scheme_next(s, prefix, len + 1);
    if (r.status == NK_CHAR_VALID && r.len == len + 1) {
      code_list_push(out, r.code);
    } else if (r.status == NK_CHAR_INCOMPLETE && len + 1 < NK_SCHEME_MAX_CHAR_LEN) {
      walk_valid_sequences(s, prefix, len + 1, out);
    }
  }
}

static int compare_codes(const void* a, const void* b) {
  uint32_t x = *(const uint32_t*)a;
  uint32_t y = *(const uint32_t*)b;
  return x < y ? -1 : x > y;
}

static test_codes_t valid_codes[NK_SCHEME_COUNT];
static bool valid_codes_ready[NK_SCHEME_COUNT];

const test_codes_t* test_valid_codes(nk_scheme_t s) {
  if (valid_codes_ready[s]) {
    return &valid_codes[s];
  }
  code_list_t list = {NULL, 0, 0};
  if (nk_scheme_info(s)->flags & NK_SCHEME_FLAG_UNICODE_CODES) {
    for (uint32_t code = 0; code <= 0x10FFFF; code++) {
      if (nk_scheme_encode(s, code, NULL, 0).status == NK_ENCODE_OK) {
        code_list_push(&list, code);
      }
    }
  } else {
    uint8_t prefix[NK_SCHEME_MAX_CHAR_LEN];
    walk_valid_sequences(s, prefix, 0, &list);
    qsort(list.codes, list.count, sizeof(uint32_t), compare_codes);
  }
  valid_codes[s].count = list.count;
  valid_codes[s].codes = list.codes;
  valid_codes_ready[s] = true;
  return &valid_codes[s];
}

void test_free_valid_codes(void) {
  for (int s = 0; s < NK_SCHEME_COUNT; s++) {
    if (valid_codes_ready[s]) {
      free((void*)valid_codes[s].codes);
      valid_codes[s].codes = NULL;
      valid_codes_ready[s] = false;
    }
  }
}

size_t test_codes_lower_bound(const test_codes_t* codes, uint32_t code) {
  size_t lo = 0;
  size_t hi = codes->count;
  while (lo < hi) {
    size_t mid = lo + (hi - lo) / 2;
    if (codes->codes[mid] < code) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  return lo;
}

bool test_codes_contain(const test_codes_t* codes, uint32_t code) {
  size_t i = test_codes_lower_bound(codes, code);
  return i < codes->count && codes->codes[i] == code;
}
