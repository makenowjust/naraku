/**
 * Invariants of the Unicode normalization (`nk_encoding_normalize`,
 * `nk_encoding_is_normalized` and `nk_encoding_normalized_span`), for every
 * encoding in both modes and in every form:
 *
 * - The result is normalized: `nk_encoding_is_normalized` tells it, and its
 *   normalization is itself (unchanged, not modified).
 * - `nk_encoding_is_normalized` of a text tells whether its normalization is
 *   itself, and `modified` whether the result differs from the text. The
 *   result starts with the text before `nk_encoding_normalized_span`.
 * - The scan by the quick check and the normalization of every piece (without
 *   the quick check) give the same result.
 * - The normalization continued over calls with small outputs gives the same
 *   result, and the result fits in `nk_encoding_normalize_bound`.
 * - An invalid character stops the normalization (and the check) at it, after
 *   the normalization of the text before it.
 * - For the encodings that have every character of Unicode (the encodings of
 *   Unicode codes, and GB18030), the result is the normalization of the
 *   characters in UTF-32.
 * - Errors: the encodings without the normalization in a mode give
 *   `NK_ERR_UNSUPPORTED_ENCODING` in both functions.
 *
 * The texts are random: characters that the normalization changes or looks
 * at (combining characters of several classes, Hangul, compatibility
 * characters, composites and the characters they decompose to), other valid
 * codes, and invalid bytes; and long runs of combining characters (longer than
 * the buffer on the stack).
 */

#include "test_support.h"

#include <naraku/internal/charset.h>

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

// ============================================================================
//
// Unicode characters and the codes of an encoding
//
// ============================================================================

// The codes of the Unicode characters of a mapped charset: `{unicode, code}`
// sorted (the smallest code of each character first), made once per charset.
typedef struct reverse_table {
  const ink_charset_t* cs;
  size_t count;
  uint32_t (*pairs)[2];
  struct reverse_table* next;
} reverse_table_t;

static reverse_table_t* reverse_tables;

static int compare_pairs(const void* a, const void* b) {
  const uint32_t* x = a;
  const uint32_t* y = b;
  if (x[0] != y[0]) {
    return x[0] < y[0] ? -1 : 1;
  }
  return x[1] < y[1] ? -1 : x[1] > y[1];
}

static const reverse_table_t* reverse_table_of(const nk_encoding_t* enc) {
  const ink_charset_t* cs = enc->consistent_charset;
  for (reverse_table_t* t = reverse_tables; t != NULL; t = t->next) {
    if (t->cs == cs) {
      return t;
    }
  }
  const test_codes_t* valid = test_valid_codes(enc->scheme);
  reverse_table_t* t = test_xcalloc(1, sizeof(reverse_table_t));
  t->cs = cs;
  t->pairs = test_xmalloc((valid->count + 1) * sizeof(*t->pairs));
  for (size_t i = 0; i < valid->count; i++) {
    uint32_t code = valid->codes[i];
    if (ink_charset_mapped_sequence_chars(cs, code) != NULL) {
      continue;
    }
    uint32_t u = ink_charset_mapped_to_unicode(cs, code);
    if (u != INK_CHARSET_UNMAPPED) {
      t->pairs[t->count][0] = u;
      t->pairs[t->count][1] = code;
      t->count++;
    }
  }
  qsort(t->pairs, t->count, sizeof(*t->pairs), compare_pairs);
  t->next = reverse_tables;
  reverse_tables = t;
  return t;
}

void test_free_normalization_tables(void) {
  while (reverse_tables != NULL) {
    reverse_table_t* next = reverse_tables->next;
    free(reverse_tables->pairs);
    free(reverse_tables);
    reverse_tables = next;
  }
}

// Whether the characters of the encoding in the mode are read as Unicode
// characters by the normalization: the encodings of Unicode codes, GB18030,
// and the consistent mode of the others.
static bool reads_unicode(const nk_encoding_t* enc, nk_charset_mode_t m) {
  return (nk_scheme_info(enc->scheme)->flags & NK_SCHEME_FLAG_UNICODE_CODES) != 0 || enc->scheme == NK_SCHEME_GB18030 ||
         m == NK_CHARSET_CONSISTENT;
}

// The code of the Unicode character `u` in the encoding (read as Unicode), or
// INK_CHARSET_UNMAPPED.
static uint32_t code_of_unicode(const nk_encoding_t* enc, uint32_t u) {
  if ((nk_scheme_info(enc->scheme)->flags & NK_SCHEME_FLAG_UNICODE_CODES) != 0) {
    return u;
  }
  const ink_charset_t* cs = enc->consistent_charset;
  if (cs->kind != INK_CHARSET_KIND_MAPPED) {
    return u <= cs->max_code ? u : INK_CHARSET_UNMAPPED;
  }
  const reverse_table_t* t = reverse_table_of(enc);
  size_t lo = 0;
  size_t hi = t->count;
  while (lo < hi) {
    size_t mid = lo + (hi - lo) / 2;
    if (t->pairs[mid][0] < u) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  return lo < t->count && t->pairs[lo][0] == u ? t->pairs[lo][1] : INK_CHARSET_UNMAPPED;
}

bool test_unicode_to_text(const nk_encoding_t* enc, const uint32_t* codes, size_t len, test_buf_t* out) {
  out->len = 0;
  for (size_t i = 0; i < len; i++) {
    uint32_t code = code_of_unicode(enc, codes[i]);
    uint8_t bytes[NK_SCHEME_MAX_CHAR_LEN];
    size_t k = code != INK_CHARSET_UNMAPPED ? test_encode(enc->scheme, code, bytes, sizeof(bytes)) : 0;
    if (k == 0) {
      return false;
    }
    test_buf_append(out, bytes, k);
  }
  return true;
}

size_t test_text_to_unicode(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  const uint8_t* p,
  size_t n,
  uint32_t* out,
  size_t cap
) {
  bool unicode_codes = (nk_scheme_info(enc->scheme)->flags & NK_SCHEME_FLAG_UNICODE_CODES) != 0;
  const ink_charset_t* cs = enc->consistent_charset;
  // The consistent charset of the UTF-8 of the Japanese mobile carriers reads
  // their emoji as other characters.
  bool by_charset = !unicode_codes || (m == NK_CHARSET_CONSISTENT && cs->kind == INK_CHARSET_KIND_MAPPED);
  size_t count = 0;
  for (size_t i = 0; i < n;) {
    nk_char_t c = nk_scheme_next(enc->scheme, p + i, n - i);
    uint32_t chars[INK_CHARSET_SEQUENCE_MAX_CHARS] = {c.status == NK_CHAR_VALID ? c.code : INK_CHARSET_UNMAPPED};
    size_t k = 1;
    if (c.status == NK_CHAR_VALID && by_charset) {
      const uint32_t* sequence =
        cs->kind == INK_CHARSET_KIND_MAPPED ? ink_charset_mapped_sequence_chars(cs, c.code) : NULL;
      if (sequence != NULL) {
        for (k = 0; k < INK_CHARSET_SEQUENCE_MAX_CHARS && sequence[k] != 0; k++) {
          chars[k] = sequence[k];
        }
      } else if (cs->kind == INK_CHARSET_KIND_MAPPED) {
        chars[0] = ink_charset_mapped_to_unicode(cs, c.code);
      } else if (c.code > cs->max_code) {
        chars[0] = INK_CHARSET_UNMAPPED;
      }
    }
    for (size_t j = 0; j < k; j++) {
      if (count < cap) {
        out[count] = chars[j];
      }
      count++;
    }
    i += c.len;
  }
  return count;
}

// ============================================================================
//
// Agreement on one text
//
// ============================================================================

static char disagreement[512];

static const char* form_name(nk_normalization_form_t form) {
  static const char* const names[] = {"NFC", "NFD", "NFKC", "NFKD"};
  return (unsigned)form < 4 ? names[form] : "?";
}

#define DISAGREE(...)                                                                    \
  do {                                                                                   \
    int prefix = snprintf(disagreement, sizeof(disagreement), "%s: ", form_name(form));  \
    snprintf(disagreement + prefix, sizeof(disagreement) - (size_t)prefix, __VA_ARGS__); \
    goto done;                                                                           \
  } while (0)

// Normalizes `p[0..n)` into `out` with a capacity of the bound.
static nk_normalize_t normalize_all(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_normalization_form_t form,
  const uint8_t* p,
  size_t n,
  test_buf_t* out,
  unsigned options
) {
  size_t bound = nk_encoding_normalize_bound(enc, form, n);
  out->len = 0;
  test_buf_reserve(out, bound + 1);
  nk_normalize_t r = options != 0 ? ink_encoding_normalize_for_test(enc, m, form, options, p, n, out->bytes, bound)
                                  : nk_encoding_normalize(enc, m, form, p, n, out->bytes, bound);
  out->len = r.written;
  return r;
}

const char* test_normalization_disagreement(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_normalization_form_t form,
  const uint8_t* p,
  size_t n,
  uint64_t seed
) {
  const char* result = NULL;
  disagreement[0] = '\0';
  test_buf_t out = {NULL, 0, 0};
  test_buf_t other = {NULL, 0, 0};
  test_buf_t pieces = {NULL, 0, 0};
  uint32_t* chars = NULL;
  uint32_t* expected_chars = NULL;

  nk_normalize_t r = normalize_all(enc, m, form, p, n, &out, 0);
  bool normalized = false;
  nk_error_t check = nk_encoding_is_normalized(enc, m, form, p, n, &normalized);
  if (r.error == NK_ERR_UNSUPPORTED_ENCODING) {
    if (check != NK_ERR_UNSUPPORTED_ENCODING || r.read != 0 || r.written != 0) {
      DISAGREE("unsupported, but the check gives %d (read %zu)", (int)check, r.read);
    }
    goto done;
  }
  if (r.error != NK_SUCCESS && r.error != NK_ERR_INVALID_BYTE_SEQUENCE) {
    DISAGREE("the error %d at %zu", (int)r.error, r.read);
  }
  if (r.error == NK_SUCCESS && r.read != n) {
    DISAGREE("read %zu of %zu with the bound", r.read, n);
  }
  if (r.written > nk_encoding_normalize_bound(enc, form, n)) {
    DISAGREE("wrote %zu, beyond the bound", r.written);
  }
  if (r.error == NK_ERR_INVALID_BYTE_SEQUENCE) {
    if (check != NK_ERR_INVALID_BYTE_SEQUENCE) {
      DISAGREE("an invalid character at %zu, but the check gives %d", r.read, (int)check);
    }
    if (nk_scheme_next(enc->scheme, p + r.read, n - r.read).status == NK_CHAR_VALID) {
      DISAGREE("stopped at a valid character at %zu", r.read);
    }
    // The text before the invalid character normalizes to the same result.
    nk_normalize_t prefix = normalize_all(enc, m, form, p, r.read, &other, 0);
    if (prefix.error != NK_SUCCESS || other.len != out.len || memcmp(other.bytes, out.bytes, out.len) != 0) {
      DISAGREE(
        "the text before the invalid character at %zu normalizes to %s",
        r.read,
        test_hex(other.bytes, other.len)
      );
    }
    n = r.read;
    check = nk_encoding_is_normalized(enc, m, form, p, n, &normalized);
  }
  if (check != NK_SUCCESS) {
    DISAGREE("the check gives %d", (int)check);
  }
  bool same = out.len == n && memcmp(out.bytes, p, n) == 0;
  if (r.modified == same) {
    DISAGREE("modified is %d for %s -> %s", r.modified, test_hex(p, n), test_hex(out.bytes, out.len));
  }
  if (normalized != same) {
    DISAGREE("the check says %d for %s -> %s", normalized, test_hex(p, n), test_hex(out.bytes, out.len));
  }
  // The span: the text before the first piece that changes starts the result.
  size_t span = 0;
  if (
    nk_encoding_normalized_span(enc, m, form, p, n, &span) != NK_SUCCESS || (span == n) != same || out.len < span ||
    memcmp(out.bytes, p, span) != 0
  ) {
    DISAGREE("the span %zu for %s -> %s", span, test_hex(p, n), test_hex(out.bytes, out.len));
  }

  // The result is normalized.
  bool result_normalized = false;
  if (
    nk_encoding_is_normalized(enc, m, form, out.bytes, out.len, &result_normalized) != NK_SUCCESS || !result_normalized
  ) {
    DISAGREE("the result %s is not normalized", test_hex(out.bytes, out.len));
  }
  nk_normalize_t again = normalize_all(enc, m, form, out.bytes, out.len, &other, 0);
  if (
    again.error != NK_SUCCESS || again.modified || other.len != out.len || memcmp(other.bytes, out.bytes, out.len) != 0
  ) {
    DISAGREE("the result %s normalizes to %s", test_hex(out.bytes, out.len), test_hex(other.bytes, other.len));
  }

  // Without the quick check, and with every piece as a stream (the way of
  // the long pieces), in both functions.
  static const unsigned option_sets[] = {
    INK_NORMALIZE_WITHOUT_QUICK_CHECK,
    INK_NORMALIZE_STREAM_PIECES,
    INK_NORMALIZE_WITHOUT_QUICK_CHECK | INK_NORMALIZE_STREAM_PIECES,
  };
  for (size_t k = 0; k < sizeof(option_sets) / sizeof(option_sets[0]); k++) {
    unsigned options = option_sets[k];
    nk_normalize_t full = normalize_all(enc, m, form, p, n, &other, options);
    if (
      full.error != NK_SUCCESS || full.read != n || full.modified != r.modified || other.len != out.len ||
      memcmp(other.bytes, out.bytes, out.len) != 0
    ) {
      DISAGREE(
        "%s gives %s by the quick check, %s with the options %u",
        test_hex(p, n),
        test_hex(out.bytes, out.len),
        test_hex(other.bytes, other.len),
        options
      );
    }
    nk_normalize_t check = ink_encoding_normalize_for_test(enc, m, form, options, p, n, NULL, 0);
    if (check.error != NK_SUCCESS || check.modified != r.modified) {
      DISAGREE("the check with the options %u says modified %d for %s", options, check.modified, test_hex(p, n));
    }
  }

  // Continued over calls with small outputs.
  {
    test_rng_t rng = test_rng_new(seed);
    size_t read = 0;
    pieces.len = 0;
    while (read < n) {
      size_t cap = test_rng_range(&rng, 1, 12);
      test_buf_reserve(&pieces, cap);
      nk_normalize_t part = nk_encoding_normalize(enc, m, form, p + read, n - read, pieces.bytes + pieces.len, cap);
      if (part.no_room) {
        size_t bound = nk_encoding_normalize_bound(enc, form, n - read);
        test_buf_reserve(&pieces, bound);
        part = nk_encoding_normalize(enc, m, form, p + read, n - read, pieces.bytes + pieces.len, bound);
        if (part.read == 0) {
          DISAGREE("no progress with the bound at %zu", read);
        }
      }
      if (part.error != NK_SUCCESS) {
        DISAGREE("the error %d at %zu with a small output", (int)part.error, read + part.read);
      }
      read += part.read;
      pieces.len += part.written;
    }
    if (pieces.len != out.len || (out.len != 0 && memcmp(pieces.bytes, out.bytes, out.len) != 0)) {
      DISAGREE("%s gives %s over calls", test_hex(p, n), test_hex(pieces.bytes, pieces.len));
    }
  }

  // The normalization of the characters in UTF-32.
  // (Not for a text with a code without a character.)
  size_t count = 0;
  bool all_characters =
    (nk_scheme_info(enc->scheme)->flags & NK_SCHEME_FLAG_UNICODE_CODES) != 0 || enc->scheme == NK_SCHEME_GB18030;
  if (all_characters) {
    count = test_text_to_unicode(enc, m, p, n, NULL, 0);
    chars = test_xmalloc((count + 1) * sizeof(uint32_t));
    test_text_to_unicode(enc, m, p, n, chars, count);
    for (size_t i = 0; i < count; i++) {
      // (A surrogate code point of WTF-8 and WTF-16 is not a character of UTF-32.)
      all_characters = all_characters && chars[i] != INK_CHARSET_UNMAPPED && (chars[i] < 0xD800 || chars[i] > 0xDFFF);
    }
  }
  if (all_characters) {
    test_buf_t utf32 = {NULL, 0, 0};
    for (size_t i = 0; i < count; i++) {
      uint8_t b[4] =
        {(uint8_t)chars[i], (uint8_t)(chars[i] >> 8), (uint8_t)(chars[i] >> 16), (uint8_t)(chars[i] >> 24)};
      test_buf_append(&utf32, b, 4);
    }
    nk_normalize_t u = normalize_all(&nk_encoding_utf_32le, NK_CHARSET_COMPAT, form, utf32.bytes, utf32.len, &other, 0);
    test_buf_free(&utf32);
    size_t expected_count = other.len / 4;
    size_t actual_count = test_text_to_unicode(enc, m, out.bytes, out.len, NULL, 0);
    expected_chars = test_xmalloc((actual_count + 1) * sizeof(uint32_t));
    test_text_to_unicode(enc, m, out.bytes, out.len, expected_chars, actual_count);
    bool agree = u.error == NK_SUCCESS && expected_count == actual_count;
    for (size_t i = 0; agree && i < actual_count; i++) {
      const uint8_t* b = other.bytes + 4 * i;
      agree = expected_chars[i] == ((uint32_t)b[0] | (uint32_t)b[1] << 8 | (uint32_t)b[2] << 16 | (uint32_t)b[3] << 24);
    }
    if (!agree) {
      DISAGREE(
        "%s gives %s, not the result in UTF-32 %s",
        test_hex(p, n),
        test_hex(out.bytes, out.len),
        test_hex(other.bytes, other.len)
      );
    }
  }

done:
  if (disagreement[0] != '\0') {
    result = disagreement;
  }
  test_buf_free(&out);
  test_buf_free(&other);
  test_buf_free(&pieces);
  free(chars);
  free(expected_chars);
  return result;
}

// ============================================================================
//
// Random texts
//
// ============================================================================

// Characters that the normalization changes or looks at.
static const uint32_t INTERESTING_CHARS[] = {
  // Starters that compose, and composites.
  0x0041,
  0x0045,
  0x0061,
  0x0065,
  0x006F,
  0x00C5,
  0x00E9,
  0x00EA,
  0x00F4,
  0x01A1,
  0x1EC7,
  0x1E0A,
  0x1E0C,
  0x212B,
  0x2126,
  0x0399,
  0x03B9,
  0x1F80,
  0x1F82,
  // Combining characters of several classes.
  0x0300,
  0x0301,
  0x0302,
  0x0303,
  0x0307,
  0x0308,
  0x0316,
  0x031B,
  0x0323,
  0x0327,
  0x0328,
  0x0345,
  0x0313,
  0x05B0,
  0x05BC,
  0x0F71,
  0x0F72,
  0x0F80,
  0x0F73,
  0x0F75,
  0x0344,
  0x0340,
  0x0F81,
  0x1D165,
  0x1D16E,
  0x1D15E,
  0x1D160,
  // Starters that combine with a starter before them, and their composites.
  0x09C7,
  0x09BE,
  0x09CB,
  0x0B47,
  0x0B3E,
  0x0B4B,
  0x0CC6,
  0x0CD5,
  0x0CC0,
  0x113C2,
  0x113C5,
  0x113B8,
  0x113C7,
  // Hangul: jamo L, V, T, and syllables LV and LVT, and compatibility jamo.
  0x1100,
  0x1112,
  0x1161,
  0x1175,
  0x11A8,
  0x11C2,
  0xAC00,
  0xAC01,
  0xD7A3,
  0x3131,
  0x314F,
  // Compatibility characters.
  0x00A0,
  0x00A8,
  0x00BD,
  0x00B5,
  0x2460,
  0x3300,
  0xFB01,
  0xFDFA,
  0xFF21,
  0xFF41,
  0xFF11,
  0xFF76,
  0xFF9E,
  0xFF9F,
  0x2002,
  0x1E9B,
  0x0958,
  0x2ADC,
  0xF900,
  0x2F00,
  0x32FF,
  0x1F1F1,
  // Kana and the (semi-)voiced sound marks.
  0x304B,
  0x304C,
  0x3099,
  0x309A,
  0x309B,
  0x30AB,
  0x30AC,
  0x30CF,
  0x30D1,
  0x31F7,
  // Others.
  0x0020,
  0x000A,
  0x4E00,
  0x1F600,
};

#define INTERESTING_COUNT (sizeof(INTERESTING_CHARS) / sizeof(INTERESTING_CHARS[0]))

typedef struct {
  uint32_t codes[INTERESTING_COUNT + 32];
  size_t count;
} code_pool_t;

static code_pool_t code_pool(const nk_encoding_t* enc, nk_charset_mode_t m) {
  code_pool_t pool = {{0}, 0};
  if (!reads_unicode(enc, m)) {
    return pool;
  }
  for (size_t i = 0; i < INTERESTING_COUNT; i++) {
    uint32_t code = code_of_unicode(enc, INTERESTING_CHARS[i]);
    if (code != INK_CHARSET_UNMAPPED) {
      pool.codes[pool.count++] = code;
    }
  }
  const ink_charset_t* cs = enc->consistent_charset;
  if (cs->kind == INK_CHARSET_KIND_MAPPED && (nk_scheme_info(enc->scheme)->flags & NK_SCHEME_FLAG_UNICODE_CODES) == 0) {
    for (size_t i = 0; i < cs->sequence_count && i < 24; i++) {
      pool.codes[pool.count++] = cs->sequence_codes[i];
    }
  }
  return pool;
}

static void append_code(test_buf_t* buf, nk_scheme_t s, uint32_t code) {
  uint8_t bytes[NK_SCHEME_MAX_CHAR_LEN];
  size_t len = test_encode(s, code, bytes, sizeof(bytes));
  test_buf_append(buf, bytes, len);
}

// A random text of `units` units: mostly codes of the pool, some other valid
// codes, and (with `invalid`) some invalid bytes.
static void random_text(
  test_buf_t* buf,
  test_rng_t* rng,
  const nk_encoding_t* enc,
  const code_pool_t* pool,
  size_t units,
  bool invalid
) {
  nk_scheme_t s = enc->scheme;
  const test_codes_t* valid = test_valid_codes(s);
  buf->len = 0;
  for (size_t k = 0; k < units; k++) {
    uint32_t r = test_rng_below(rng, 100);
    if (r < 75 && pool->count > 0) {
      append_code(buf, s, pool->codes[test_rng_below(rng, (uint32_t)pool->count)]);
    } else if (r < 97 || !invalid) {
      append_code(buf, s, valid->codes[test_rng_below(rng, (uint32_t)valid->count)]);
    } else {
      uint8_t b = (uint8_t)test_rng_next(rng);
      test_buf_append(buf, &b, 1);
    }
  }
}

static void check_text(
  const char* name,
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_normalization_form_t form,
  const test_buf_t* buf,
  uint64_t seed
) {
  const char* d = test_normalization_disagreement(enc, m, form, buf->bytes, buf->len, seed);
  CHECK(d == NULL, "%s: %s (the text %s)", name, d, test_hex(buf->bytes, buf->len < 64 ? buf->len : 64));
}

// ============================================================================
//
// The tests
//
// ============================================================================

static void test_normalization(const void* arg) {
  const test_encoding_t* te = arg;
  const nk_encoding_t* enc = te->encoding;
  test_buf_t buf = {NULL, 0, 0};
  for (int mi = 0; mi < 2; mi++) {
    nk_charset_mode_t m = (nk_charset_mode_t)mi;
    code_pool_t pool = code_pool(enc, m);
    for (int fi = 0; fi < 4; fi++) {
      nk_normalization_form_t form = (nk_normalization_form_t)fi;
      char name[160];
      snprintf(
        name,
        sizeof(name),
        "%s (%s, %s)",
        te->name,
        m == NK_CHARSET_COMPAT ? "compat" : "consistent",
        form_name(form)
      );
      test_rng_t rng = test_rng_new(UINT64_C(0x6E6F726D616C697A) ^ (uint64_t)(mi * 4 + fi));
      size_t texts = test_by_depth(40, 300, 3000);
      for (size_t t = 0; t < texts && test_failure_count() < 20; t++) {
        random_text(&buf, &rng, enc, &pool, test_rng_range(&rng, 0, 24), t % 4 == 3);
        check_text(name, enc, m, form, &buf, test_rng_next(&rng));
      }
    }
  }
  test_buf_free(&buf);
}

// A starter followed by a long run of non-starters in a random order (longer
// than the buffer on the stack): the NFD is the starter and the run sorted by
// the combining classes, stably, and the NFC composes the first of them that
// the starter composes with.
static void test_long_run(const void* arg) {
  (void)arg;
  static const struct {
    uint32_t code;
    uint8_t ccc;
  } marks[] = {{0x0301, 230}, {0x0300, 230}, {0x0323, 220}, {0x0316, 220}, {0x0327, 202}, {0x0334, 1}, {0x05B0, 10}};
  test_rng_t rng = test_rng_new(0x6C6F6E6772756E00ULL);
  test_buf_t text = {NULL, 0, 0};
  test_buf_t out = {NULL, 0, 0};
  size_t lengths[] = {47, 63, 64, 65, 200, 1000};
  for (size_t li = 0; li < sizeof(lengths) / sizeof(lengths[0]); li++) {
    size_t len = lengths[li];
    uint32_t* codes = test_xmalloc((len + 1) * sizeof(uint32_t));
    uint8_t* classes = test_xmalloc(len + 1);
    codes[0] = 'a';
    classes[0] = 0;
    for (size_t i = 1; i <= len; i++) {
      size_t k = test_rng_below(&rng, sizeof(marks) / sizeof(marks[0]));
      codes[i] = marks[k].code;
      classes[i] = marks[k].ccc;
    }
    CHECK(test_unicode_to_text(&nk_encoding_utf_8, codes, len + 1, &text), "the text in UTF-8");
    // The expected NFD: a stable sort of the run by the classes.
    for (size_t i = 2; i <= len; i++) {
      uint32_t code = codes[i];
      uint8_t ccc = classes[i];
      size_t j = i;
      while (j > 1 && classes[j - 1] > ccc) {
        codes[j] = codes[j - 1];
        classes[j] = classes[j - 1];
        j--;
      }
      codes[j] = code;
      classes[j] = ccc;
    }
    test_buf_t expected = {NULL, 0, 0};
    test_unicode_to_text(&nk_encoding_utf_8, codes, len + 1, &expected);
    out.len = 0;
    test_buf_reserve(&out, nk_encoding_normalize_bound(&nk_encoding_utf_8, NK_NORMALIZATION_NFD, text.len));
    nk_normalize_t r = nk_encoding_normalize(
      &nk_encoding_utf_8,
      NK_CHARSET_COMPAT,
      NK_NORMALIZATION_NFD,
      text.bytes,
      text.len,
      out.bytes,
      nk_encoding_normalize_bound(&nk_encoding_utf_8, NK_NORMALIZATION_NFD, text.len)
    );
    CHECK(
      r.error == NK_SUCCESS && r.read == text.len && r.written == expected.len &&
        memcmp(out.bytes, expected.bytes, expected.len) == 0,
      "the NFD of a run of %zu non-starters",
      len
    );
    for (int fi = 0; fi < 4; fi++) {
      const char* d = test_normalization_disagreement(
        &nk_encoding_utf_8,
        NK_CHARSET_COMPAT,
        (nk_normalization_form_t)fi,
        text.bytes,
        text.len,
        len
      );
      CHECK(d == NULL, "a run of %zu non-starters: %s", len, d);
    }
    test_buf_free(&expected);
    free(codes);
    free(classes);
  }
  test_buf_free(&text);
  test_buf_free(&out);
}

// Normalizes `p[0..n)` from a small output, grown (doubled) when a piece
// does not fit, continuing from where the last call stopped. Returns false on
// an error.
static bool normalize_growing(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_normalization_form_t form,
  const uint8_t* p,
  size_t n,
  test_buf_t* out,
  size_t* grows
) {
  size_t cap = 1;
  size_t read = 0;
  out->len = 0;
  *grows = 0;
  while (read < n) {
    test_buf_reserve(out, cap);
    nk_normalize_t r = nk_encoding_normalize(enc, m, form, p + read, n - read, out->bytes + out->len, cap);
    if (r.no_room) {
      cap *= 2;
      (*grows)++;
      continue;
    }
    if (r.error != NK_SUCCESS) {
      return false;
    }
    read += r.read;
    out->len += r.written;
  }
  return true;
}

// Long pieces (a starter followed by hundreds of non-starters, longer than
// the buffer on the stack) in several encodings and every form: the
// normalization from a small output that grows gives the result of one call
// with the bound, the result agrees with the forms of each other (the NFC of
// the NFD is the NFC, the NFD of the NFC is the NFD), and the invariants hold.
static void test_long_pieces(const void* arg) {
  (void)arg;
  static const uint32_t marks[] = {0x0301, 0x0300, 0x0302, 0x0323, 0x0316, 0x0327, 0x0334, 0x05B0, 0x0308, 0x0345};
  static const uint32_t starters[] = {'a', 'e', 0x1EA1, 0x03B1, 0x1100};
  static const struct {
    const nk_encoding_t* enc;
    nk_charset_mode_t m;
  } targets[] = {
    {&nk_encoding_utf_8, NK_CHARSET_COMPAT},
    {&nk_encoding_utf_16be, NK_CHARSET_COMPAT},
    {&nk_encoding_utf_32le, NK_CHARSET_COMPAT},
    {&nk_encoding_cesu_8, NK_CHARSET_COMPAT},
    {&nk_encoding_gb18030, NK_CHARSET_CONSISTENT},
  };
  test_rng_t rng = test_rng_new(0x6C6F6E6770696563ULL);
  test_buf_t text = {NULL, 0, 0};
  test_buf_t grown = {NULL, 0, 0};
  test_buf_t whole = {NULL, 0, 0};
  test_buf_t other = {NULL, 0, 0};
  test_buf_t again = {NULL, 0, 0};
  for (size_t ti = 0; ti < sizeof(targets) / sizeof(targets[0]); ti++) {
    const nk_encoding_t* enc = targets[ti].enc;
    nk_charset_mode_t m = targets[ti].m;
    for (size_t len = 100; len <= 700; len += 300) {
      uint32_t codes[1024];
      size_t count = 0;
      // Two long pieces, with a starter between them that composes (a Hangul V after L).
      for (int half = 0; half < 2; half++) {
        codes[count++] = starters[test_rng_below(&rng, sizeof(starters) / sizeof(starters[0]))];
        if (codes[count - 1] == 0x1100) {
          codes[count++] = 0x1161;
        }
        for (size_t i = 0; i < len / 2; i++) {
          codes[count++] = marks[test_rng_below(&rng, sizeof(marks) / sizeof(marks[0]))];
        }
      }
      if (!CHECK(test_unicode_to_text(enc, codes, count, &text), "the text in the encoding %zu", ti)) {
        continue;
      }
      for (int fi = 0; fi < 4; fi++) {
        nk_normalization_form_t form = (nk_normalization_form_t)fi;
        size_t bound = nk_encoding_normalize_bound(enc, form, text.len);
        whole.len = 0;
        test_buf_reserve(&whole, bound);
        nk_normalize_t r = nk_encoding_normalize(enc, m, form, text.bytes, text.len, whole.bytes, bound);
        whole.len = r.written;
        CHECK(r.error == NK_SUCCESS && r.read == text.len, "%zu: one call with the bound (%s)", ti, form_name(form));
        size_t grows = 0;
        bool ok = normalize_growing(enc, m, form, text.bytes, text.len, &grown, &grows);
        CHECK(
          ok && grown.len == whole.len && memcmp(grown.bytes, whole.bytes, whole.len) == 0 && grows > 0,
          "%zu: the result from a growing output (%s, %zu marks, %zu grows)",
          ti,
          form_name(form),
          len,
          grows
        );
        const char* d = test_normalization_disagreement(enc, m, form, text.bytes, text.len, len);
        CHECK(d == NULL, "%zu: %zu marks: %s", ti, len, d);
        // The composed form of the decomposed form, and the reverse.
        nk_normalization_form_t other_form = (nk_normalization_form_t)(fi ^ 1);
        size_t other_bound = nk_encoding_normalize_bound(enc, other_form, whole.len);
        test_buf_reserve(&other, other_bound);
        nk_normalize_t o = nk_encoding_normalize(enc, m, other_form, whole.bytes, whole.len, other.bytes, other_bound);
        other.len = o.written;
        test_buf_reserve(&again, nk_encoding_normalize_bound(enc, other_form, text.len));
        nk_normalize_t a = nk_encoding_normalize(
          enc,
          m,
          other_form,
          text.bytes,
          text.len,
          again.bytes,
          nk_encoding_normalize_bound(enc, other_form, text.len)
        );
        again.len = a.written;
        CHECK(
          o.error == NK_SUCCESS && a.error == NK_SUCCESS && other.len == again.len &&
            memcmp(other.bytes, again.bytes, again.len) == 0,
          "%zu: the %s of the %s is the %s",
          ti,
          form_name(other_form),
          form_name(form),
          form_name(other_form)
        );
      }
    }
  }
  // A code mapped to a sequence (か゚ of Shift_JIS-2004) followed by many
  // combining characters: the code stays.
  {
    test_buf_t sjis = {NULL, 0, 0};
    uint8_t ka[] = {0x82, 0xF5};
    test_buf_append(&sjis, ka, 2);
    uint32_t acute = 0x0301;
    test_buf_t mark = {NULL, 0, 0};
    if (CHECK(test_unicode_to_text(&nk_encoding_shift_jis_2004, &acute, 1, &mark), "U+0301 in Shift_JIS-2004")) {
      for (int i = 0; i < 300; i++) {
        test_buf_append(&sjis, mark.bytes, mark.len);
      }
      for (int fi = 0; fi < 4; fi++) {
        size_t grows = 0;
        bool ok = normalize_growing(
          &nk_encoding_shift_jis_2004,
          NK_CHARSET_CONSISTENT,
          (nk_normalization_form_t)fi,
          sjis.bytes,
          sjis.len,
          &grown,
          &grows
        );
        CHECK(
          ok && grown.len == sjis.len && memcmp(grown.bytes, sjis.bytes, sjis.len) == 0,
          "か゚ and 300 U+0301 in Shift_JIS-2004 (%s)",
          form_name((nk_normalization_form_t)fi)
        );
      }
    }
    test_buf_free(&mark);
    test_buf_free(&sjis);
  }
  test_buf_free(&text);
  test_buf_free(&grown);
  test_buf_free(&whole);
  test_buf_free(&other);
  test_buf_free(&again);
}

// Invalid forms.
static void test_invalid_form(const void* arg) {
  (void)arg;
  uint8_t out[8];
  bool normalized = true;
  nk_normalize_t r = nk_encoding_normalize(
    &nk_encoding_utf_8,
    NK_CHARSET_COMPAT,
    (nk_normalization_form_t)4,
    (const uint8_t*)"a",
    1,
    out,
    8
  );
  CHECK(r.error == NK_ERR_INVALID_NORMALIZATION_FORM && r.read == 0 && r.written == 0, "an invalid form");
  CHECK(
    nk_encoding_is_normalized(
      &nk_encoding_utf_8,
      NK_CHARSET_COMPAT,
      (nk_normalization_form_t)99,
      (const uint8_t*)"a",
      1,
      &normalized
    ) == NK_ERR_INVALID_NORMALIZATION_FORM,
    "an invalid form in the check"
  );
}

void normalization_invariants_register(test_add_fn_t add) {
  char name[160];
  for (size_t i = 0; i < test_encoding_count; i++) {
    snprintf(name, sizeof(name), "normalization/%.96s", test_encodings[i].name);
    add(name, test_normalization, &test_encodings[i]);
  }
  add("normalization/long run of non-starters", test_long_run, NULL);
  add("normalization/long pieces from a growing output", test_long_pieces, NULL);
  add("normalization/invalid form", test_invalid_form, NULL);
}
