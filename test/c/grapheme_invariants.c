/**
 * Invariants of the grapheme clusters (`nk_encoding_grapheme_next` and the
 * questions with a cache), for every encoding in both modes:
 *
 * - Agreement: the boundaries of the scan forward from the start with the
 *   state (the reference) are the answers of `nk_encoding_grapheme_is_boundary`,
 *   `nk_encoding_grapheme_next_boundary` and
 *   `nk_encoding_grapheme_prev_boundary` at every position: without a cache
 *   (each question goes back on its own), with a cache asked in order, with a
 *   cache whose first question is at a position in the middle and then asked
 *   in a random order, and with caches of small storage (one word, none).
 *   The scan from a boundary in the middle with the state there continues
 *   with the same boundaries, and `nk_encoding_grapheme_next_inline` and
 *   `nk_encoding_grapheme_next_simple` (when it decides) give the same
 *   cluster and state there. `nk_encoding_grapheme_count` is the number of
 *   the clusters.
 * - Form: the start and the end are boundaries, every boundary is the head of
 *   a unit of the scheme (`nk_scheme_next` from the start), and an invalid
 *   unit has a boundary before and after it.
 * - The characters: the boundaries of a text are the boundaries of the
 *   characters of Unicode of its units (read in UTF-32, where a unit without
 *   a character is U+0000, a control) at the heads of the units: CR LF or one
 *   unit in the compat mode of an encoding that is not of Unicode codes, the
 *   mapping to Unicode in the consistent mode.
 *
 * The texts are random: units of the scheme from the classes that the rules
 * look at (regional indicators, ZWJ, emoji, Extend, InCB consonants and
 * linkers, Hangul, CR and LF), with long runs of regional indicators and of
 * emoji joined by ZWJ, other valid codes, and invalid bytes.
 */

#include "test_support.h"

#include <naraku/internal/charset.h>

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

// ============================================================================
//
// Agreement of the functions on one text
//
// ============================================================================

static char disagreement[256];

#define DISAGREE(...)                                          \
  do {                                                         \
    snprintf(disagreement, sizeof(disagreement), __VA_ARGS__); \
    free(boundary);                                            \
    free(storage);                                             \
    return disagreement;                                       \
  } while (0)

/**
 * Checks that the functions of the grapheme clusters agree on `p[0..n)` (see
 * the comment of the file). Returns NULL, or a description of the first
 * disagreement (valid until the next call). `seed` chooses the positions of
 * the caches started in the middle and the order of their questions.
 */
const char*
test_grapheme_disagreement(const nk_encoding_t* enc, nk_charset_mode_t m, const uint8_t* p, size_t n, uint64_t seed) {
  bool* boundary = test_xcalloc(n + 1, sizeof(bool));
  size_t words = n / 64 + 2;
  uint64_t* storage = test_xmalloc(words * sizeof(uint64_t));
  nk_grapheme_state_t* states = NULL;

  // The reference: the scan from the start.
  nk_grapheme_state_t state = NK_GRAPHEME_STATE_INIT;
  boundary[0] = true;
  for (size_t i = 0; i < n;) {
    size_t len = nk_encoding_grapheme_next(enc, m, &state, p + i, n - i);
    if (len == 0 || len > n - i) {
      DISAGREE("next at %zu gives %zu", i, len);
    }
    i += len;
    boundary[i] = true;
  }
  // (`p` may be NULL for the empty text, to which no offset is added.)
  if (nk_encoding_grapheme_next(enc, m, &state, n == 0 ? p : p + n, 0) != 0) {
    DISAGREE("next at the end is not 0");
  }
  size_t clusters = 0;
  for (size_t i = 1; i <= n; i++) {
    clusters += boundary[i];
  }
  if (nk_encoding_grapheme_count(enc, m, p, n) != clusters) {
    DISAGREE("count gives %zu, not %zu", nk_encoding_grapheme_count(enc, m, p, n), clusters);
  }

  // Form: the boundaries are heads of units; an invalid unit is alone.
  for (size_t i = 0, prev = 0; i < n;) {
    nk_char_t c = nk_scheme_next(enc->scheme, p + i, n - i);
    for (size_t k = i + 1; k < i + c.len; k++) {
      if (boundary[k]) {
        DISAGREE("a boundary at %zu in the unit at %zu", k, i);
      }
    }
    if (c.status != NK_CHAR_VALID && !(boundary[i] && boundary[i + c.len])) {
      DISAGREE("the invalid unit at %zu is not alone", i);
    }
    (void)prev;
    prev = i;
    i += c.len;
  }

  // The scan from each boundary with its state continues as from the start.
  states = test_xmalloc((n + 1) * sizeof(nk_grapheme_state_t));
  state = (nk_grapheme_state_t)NK_GRAPHEME_STATE_INIT;
  for (size_t i = 0; i < n;) {
    states[i] = state;
    i += nk_encoding_grapheme_next(enc, m, &state, p + i, n - i);
  }
  for (size_t i = 0; i < n; i++) {
    if (!boundary[i]) {
      continue;
    }
    nk_grapheme_state_t s = states[i];
    size_t len = nk_encoding_grapheme_next(enc, m, &s, p + i, n - i);
    size_t next = i + 1;
    while (!boundary[next]) {
      next++;
    }
    if (len != next - i) {
      free(states);
      DISAGREE("next from the boundary %zu with its state gives %zu, not %zu", i, len, next - i);
    }
    // The inline functions agree with it, also on the state after the cluster.
    nk_grapheme_state_t t = states[i];
    size_t inline_len = nk_encoding_grapheme_next_inline(enc, m, &t, p + i, n - i);
    nk_grapheme_state_t u = states[i];
    size_t simple_len = nk_encoding_grapheme_next_simple(enc, m, &u, p + i, n - i);
    if (inline_len != len || t.value != s.value || (simple_len != 0 && (simple_len != len || u.value != s.value))) {
      free(states);
      DISAGREE(
        "next_inline (%zu) or next_simple (%zu) from the boundary %zu disagrees with next (%zu)",
        inline_len,
        simple_len,
        i,
        len
      );
    }
  }
  free(states);

  // The expected answers of next_boundary and prev_boundary.
  size_t* next_of = test_xmalloc((n + 1) * sizeof(size_t));
  size_t* prev_of = test_xmalloc((n + 1) * sizeof(size_t));
  next_of[n] = n;
  for (size_t i = n; i-- > 0;) {
    next_of[i] = boundary[i + 1] ? i + 1 : next_of[i + 1];
  }
  prev_of[0] = 0;
  for (size_t i = 1; i <= n; i++) {
    prev_of[i] = boundary[i - 1] ? i - 1 : prev_of[i - 1];
  }

#define EXPECT_ALL(cache, pos, what)                                               \
  do {                                                                             \
    size_t q_ = (pos);                                                             \
    bool b_ = nk_encoding_grapheme_is_boundary(enc, m, p, n, q_, (cache));         \
    size_t nb_ = nk_encoding_grapheme_next_boundary(enc, m, p, n, q_, (cache));    \
    size_t pb_ = nk_encoding_grapheme_prev_boundary(enc, m, p, n, q_, (cache));    \
    size_t next_ = next_of[q_];                                                    \
    size_t prev_ = prev_of[q_];                                                    \
    if (b_ != boundary[q_] || nb_ != next_ || pb_ != prev_) {                      \
      free(next_of);                                                               \
      free(prev_of);                                                               \
      DISAGREE(                                                                    \
        "%s at %zu: is_boundary %d (expected %d), next %zu (%zu), prev %zu (%zu)", \
        what,                                                                      \
        q_,                                                                        \
        b_,                                                                        \
        boundary[q_],                                                              \
        nb_,                                                                       \
        next_,                                                                     \
        pb_,                                                                       \
        prev_                                                                      \
      );                                                                           \
    }                                                                              \
  } while (0)

  // Without a cache.
  for (size_t i = 0; i <= n; i++) {
    EXPECT_ALL(NULL, i, "no cache");
  }

  // With a cache asked in order, with enough storage, one word, and none.
  size_t caps[3] = {words, 1, 0};
  for (int k = 0; k < 3; k++) {
    nk_grapheme_cache_t cache;
    nk_grapheme_cache_init(&cache, caps[k] > 0 ? storage : NULL, caps[k]);
    for (size_t i = 0; i <= n; i++) {
      EXPECT_ALL(
        &cache,
        i,
        caps[k] == words ? "cache in order"
        : caps[k] == 1   ? "cache of a word"
                         : "cache without storage"
      );
    }
  }

  // With a cache whose first question is in the middle, then asked in a random order.
  test_rng_t rng = test_rng_new(seed);
  for (int round = 0; round < 3; round++) {
    size_t cap = round == 2 ? 1 : words;
    nk_grapheme_cache_t cache;
    nk_grapheme_cache_init(&cache, storage, cap);
    size_t first = test_rng_below(&rng, (uint32_t)n + 1);
    EXPECT_ALL(&cache, first, "cache from the middle");
    for (size_t k = 0; k < 2 * n + 2; k++) {
      EXPECT_ALL(&cache, test_rng_below(&rng, (uint32_t)n + 1), "cache in a random order");
    }
  }
#undef EXPECT_ALL

  free(next_of);
  free(prev_of);
  free(boundary);
  free(storage);
  return NULL;
}

// ============================================================================
//
// Random texts
//
// ============================================================================

// Code points of the classes that the rules look at.
static const uint32_t INTERESTING_CHARS[] = {
  0x000D,   // CR
  0x000A,   // LF
  0x0001,   // Control
  0x0041,   // Other
  0x0020,   // Other
  0x0308,   // Extend (InCB Extend)
  0x200C,   // Extend
  0x200D,   // ZWJ
  0x1F1EF,  // Regional_Indicator
  0x1F1F5,  // Regional_Indicator
  0x1F1FA,  // Regional_Indicator
  0x1F600,  // Extended_Pictographic
  0x2764,   // Extended_Pictographic
  0x00A9,   // Extended_Pictographic
  0x1F3FB,  // Extend (an emoji modifier)
  0xFE0F,   // Extend
  0x0600,   // Prepend
  0x0903,   // SpacingMark
  0x0915,   // InCB Consonant
  0x094D,   // InCB Linker
  0x1CF5,   // InCB Linker of the class Other
  0x093C,   // InCB Extend
  0x1100,   // L
  0x1161,   // V
  0x11A8,   // T
  0xAC00,   // LV
  0xAC01,   // LVT
  0x3042,   // Other
  0x3099,   // Extend
};

#define INTERESTING_COUNT (sizeof(INTERESTING_CHARS) / sizeof(INTERESTING_CHARS[0]))

// The codes of an encoding for a pool of the random texts: the codes of the
// interesting characters, the codes mapped to a sequence (consistent mode of a
// mapped charset), and CR and LF.
typedef struct {
  uint32_t codes[INTERESTING_COUNT + 64];
  size_t count;
} code_pool_t;

static void add_code(code_pool_t* pool, const nk_encoding_t* enc, uint32_t code) {
  uint8_t buf[8];
  if (
    pool->count < sizeof(pool->codes) / sizeof(pool->codes[0]) && test_encode(enc->scheme, code, buf, sizeof(buf)) > 0
  ) {
    pool->codes[pool->count++] = code;
  }
}

static code_pool_t code_pool(const nk_encoding_t* enc, nk_charset_mode_t m) {
  code_pool_t pool = {{0}, 0};
  bool unicode_codes = (nk_scheme_info(enc->scheme)->flags & NK_SCHEME_FLAG_UNICODE_CODES) != 0;
  add_code(&pool, enc, 0x0D);
  add_code(&pool, enc, 0x0A);
  add_code(&pool, enc, 0x41);
  if (unicode_codes) {
    for (size_t i = 0; i < INTERESTING_COUNT; i++) {
      add_code(&pool, enc, INTERESTING_CHARS[i]);
    }
    return pool;
  }
  const ink_charset_t* cs = enc->consistent_charset;
  if (cs->kind != INK_CHARSET_KIND_MAPPED) {
    return pool;
  }
  // The codes of the interesting characters (found by the reverse mapping),
  // and the codes mapped to a sequence.
  (void)m;
  for (size_t i = 0; i < INTERESTING_COUNT; i++) {
    uint32_t code = ink_charset_mapped_from_unicode_near(cs, INTERESTING_CHARS[i], INK_CHARSET_UNMAPPED);
    if (code != INK_CHARSET_UNMAPPED) {
      add_code(&pool, enc, code);
    }
  }
  for (size_t i = 0; i < cs->sequence_count && i < 24; i++) {
    add_code(&pool, enc, cs->sequence_codes[i]);
  }
  return pool;
}

static void append_code(test_buf_t* buf, nk_scheme_t s, uint32_t code) {
  uint8_t bytes[8];
  size_t len = test_encode(s, code, bytes, sizeof(bytes));
  test_buf_append(buf, bytes, len);
}

// A random text of about `units` units.
static void
random_text(test_buf_t* buf, test_rng_t* rng, const nk_encoding_t* enc, const code_pool_t* pool, size_t units) {
  nk_scheme_t s = enc->scheme;
  const test_codes_t* valid = test_valid_codes(s);
  buf->len = 0;
  for (size_t k = 0; k < units; k++) {
    uint32_t r = test_rng_below(rng, 100);
    if (r < 55 && pool->count > 0) {
      append_code(buf, s, pool->codes[test_rng_below(rng, (uint32_t)pool->count)]);
    } else if (r < 62 && pool->count > 0) {
      // A run of one code of the pool (e.g. regional indicators).
      uint32_t code = pool->codes[test_rng_below(rng, (uint32_t)pool->count)];
      for (uint32_t i = test_rng_range(rng, 2, 9); i > 0; i--) {
        append_code(buf, s, code);
      }
    } else if (r < 85 && valid->count > 0) {
      append_code(buf, s, valid->codes[test_rng_below(rng, (uint32_t)valid->count)]);
    } else {
      uint8_t b = (uint8_t)test_rng_next(rng);
      test_buf_append(buf, &b, 1);
    }
  }
}

// A text of `count` codes joined: `a` and `b` alternately after `first`.
static void pattern_text(test_buf_t* buf, nk_scheme_t s, uint32_t first, uint32_t a, uint32_t b, size_t count) {
  buf->len = 0;
  if (first != UINT32_MAX) {
    append_code(buf, s, first);
  }
  for (size_t i = 0; i < count; i++) {
    append_code(buf, s, i % 2 == 0 ? a : b);
  }
}

static void
check_text(const char* name, const nk_encoding_t* enc, nk_charset_mode_t m, const test_buf_t* buf, uint64_t seed) {
  const char* d = test_grapheme_disagreement(enc, m, buf->bytes, buf->len, seed);
  CHECK(d == NULL, "%s: %s: %s", name, test_hex(buf->bytes, buf->len < 48 ? buf->len : 48), d);
}

// ============================================================================
//
// The characters of the units
//
// ============================================================================

// Writes the characters of Unicode of the unit at `p` (UTF-32LE) to `out`, as
// the mode reads them, and returns their number.
static size_t
unit_chars(const nk_encoding_t* enc, nk_charset_mode_t m, const uint8_t* p, size_t n, size_t* len, uint32_t* out) {
  nk_char_t c = nk_scheme_next(enc->scheme, p, n);
  *len = c.len;
  out[0] = 0;  // a control: alone
  if (c.status != NK_CHAR_VALID) {
    return 1;
  }
  bool unicode_codes = (nk_scheme_info(enc->scheme)->flags & NK_SCHEME_FLAG_UNICODE_CODES) != 0;
  if (unicode_codes) {
    // A surrogate (a valid code of WTF-8 and WTF-16) is of the class Other,
    // as U+E000, which UTF-32 has.
    out[0] = c.code >= 0xD800 && c.code <= 0xDFFF ? 0xE000 : c.code;
    return 1;
  }
  if (m == NK_CHARSET_COMPAT) {
    out[0] = c.code == 0x0D || c.code == 0x0A ? c.code : 0;
    return 1;
  }
  const ink_charset_t* cs = enc->consistent_charset;
  if (cs->kind != INK_CHARSET_KIND_MAPPED) {
    out[0] = c.code <= cs->max_code ? c.code : 0;
    return 1;
  }
  for (size_t i = 0; i < cs->sequence_count; i++) {
    if (cs->sequence_codes[i] == c.code) {
      size_t k = 0;
      while (k < INK_CHARSET_SEQUENCE_MAX_CHARS && cs->sequence_chars[i][k] != 0) {
        out[k] = cs->sequence_chars[i][k];
        k++;
      }
      return k;
    }
  }
  uint32_t u = ink_charset_mapped_to_unicode(cs, c.code);
  out[0] = u != INK_CHARSET_UNMAPPED ? u : 0;
  return 1;
}

void test_check_grapheme_characters(
  const char* name,
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  const uint8_t* p,
  size_t n
) {
  test_buf_t utf32 = {NULL, 0, 0};
  size_t* unit_at = test_xmalloc((n + 1) * sizeof(size_t));  // the index of the first character of each unit head
  bool* head = test_xcalloc(n + 1, sizeof(bool));
  size_t chars = 0;
  for (size_t i = 0; i < n;) {
    uint32_t codes[INK_CHARSET_SEQUENCE_MAX_CHARS];
    size_t len;
    size_t count = unit_chars(enc, m, p + i, n - i, &len, codes);
    head[i] = true;
    unit_at[i] = chars;
    for (size_t k = 0; k < count; k++) {
      uint8_t b[4] =
        {(uint8_t)codes[k], (uint8_t)(codes[k] >> 8), (uint8_t)(codes[k] >> 16), (uint8_t)(codes[k] >> 24)};
      test_buf_append(&utf32, b, 4);
    }
    chars += count;
    i += len;
  }
  head[n] = true;
  unit_at[n] = chars;

  bool* char_boundary = test_xcalloc(chars + 1, sizeof(bool));
  nk_grapheme_state_t state = NK_GRAPHEME_STATE_INIT;
  char_boundary[0] = true;
  for (size_t i = 0; i < utf32.len;) {
    i += nk_encoding_grapheme_next(&nk_encoding_utf_32le, NK_CHARSET_COMPAT, &state, utf32.bytes + i, utf32.len - i);
    char_boundary[i / 4] = true;
  }
  for (size_t i = 0; i <= n; i++) {
    bool expected = head[i] && char_boundary[unit_at[i]];
    if (!CHECK(
          nk_encoding_grapheme_is_boundary(enc, m, p, n, i, NULL) == expected,
          "%s: the boundary at %zu is not the boundary of the characters (the bytes from %zu: %s)",
          name,
          i,
          i > 32 ? i - 32 : 0,
          test_hex(p + (i > 32 ? i - 32 : 0), n - (i > 32 ? i - 32 : 0) < 48 ? n - (i > 32 ? i - 32 : 0) : 48)
        )) {
      break;
    }
  }
  free(char_boundary);
  free(unit_at);
  free(head);
  test_buf_free(&utf32);
}

// ============================================================================
//
// The tests
//
// ============================================================================

static void test_grapheme(const void* arg) {
  const test_encoding_t* te = arg;
  const nk_encoding_t* enc = te->encoding;
  test_buf_t buf = {NULL, 0, 0};
  for (int mi = 0; mi < 2; mi++) {
    nk_charset_mode_t m = (nk_charset_mode_t)mi;
    char name[128];
    snprintf(name, sizeof(name), "%s (%s)", te->name, m == NK_CHARSET_COMPAT ? "compat" : "consistent");
    code_pool_t pool = code_pool(enc, m);
    test_rng_t rng = test_rng_new(UINT64_C(0x6772617068656D65) ^ (uint64_t)mi);
    size_t texts = test_by_depth(60, 400, 4000);
    for (size_t t = 0; t < texts; t++) {
      random_text(&buf, &rng, enc, &pool, test_rng_range(&rng, 0, 40));
      check_text(name, enc, m, &buf, test_rng_next(&rng));
      test_check_grapheme_characters(name, enc, m, buf.bytes, buf.len);
    }
    // Long runs: regional indicators (odd and even, after another character),
    // emoji joined by ZWJ, consonants joined by linkers, CR LF.
    struct {
      uint32_t first, a, b;
    } patterns[] = {
      {UINT32_MAX, 0x1F1EF, 0x1F1F5},
      {0x41, 0x1F1EF, 0x1F1F5},
      {0x1F1FA, 0x1F1EF, 0x1F1F5},
      {UINT32_MAX, 0x1F600, 0x200D},
      {0x0308, 0x200D, 0x2764},
      {UINT32_MAX, 0x0915, 0x094D},
      {UINT32_MAX, 0x0D, 0x0A},
      {0x0A, 0x0D, 0x0A},
    };
    for (size_t k = 0; k < sizeof(patterns) / sizeof(patterns[0]); k++) {
      for (size_t count = 1; count < 200; count += count < 10 ? 1 : 37) {
        pattern_text(&buf, enc->scheme, patterns[k].first, patterns[k].a, patterns[k].b, count);
        if (buf.len > 0) {
          check_text(name, enc, m, &buf, count);
          test_check_grapheme_characters(name, enc, m, buf.bytes, buf.len);
        }
      }
    }
    // The codes mapped to a sequence, in runs.
    const ink_charset_t* cs = enc->consistent_charset;
    if (cs->kind == INK_CHARSET_KIND_MAPPED) {
      for (size_t i = 0; i < cs->sequence_count; i++) {
        for (size_t count = 1; count < 6; count++) {
          pattern_text(&buf, enc->scheme, UINT32_MAX, cs->sequence_codes[i], cs->sequence_codes[i], count);
          check_text(name, enc, m, &buf, count);
          test_check_grapheme_characters(name, enc, m, buf.bytes, buf.len);
        }
      }
    }
  }
  test_buf_free(&buf);
}

// A long run of regional indicators with a cache: the questions in order go
// back once, at the first question.
static void test_long_run(const void* arg) {
  (void)arg;
  size_t count = 100000;
  uint8_t* p = test_xmalloc(count * 4);
  for (size_t i = 0; i < count; i++) {
    memcpy(p + i * 4, "\xF0\x9F\x87\xAF", 4);  // U+1F1EF
  }
  size_t n = count * 4;
  uint64_t* storage = test_xmalloc((n / 64 + 1) * sizeof(uint64_t));
  nk_grapheme_cache_t cache;
  nk_grapheme_cache_init(&cache, storage, n / 64 + 1);
  size_t start = n / 2 + 4;
  for (size_t pos = start; pos <= n; pos++) {
    bool expected = pos % 8 == 0;
    if (!CHECK(
          nk_encoding_grapheme_is_boundary(&nk_encoding_utf_8, NK_CHARSET_COMPAT, p, n, pos, &cache) == expected,
          "at %zu",
          pos
        )) {
      break;
    }
  }
  CHECK_EQ(cache.origin, 0, "the origin of a run of regional indicators from the start");
  free(storage);
  free(p);
}

void grapheme_invariants_register(test_add_fn_t add) {
  char name[160];
  for (size_t i = 0; i < test_encoding_count; i++) {
    snprintf(name, sizeof(name), "grapheme/%.96s", test_encodings[i].name);
    add(name, test_grapheme, &test_encodings[i]);
  }
  add("grapheme/long run of regional indicators", test_long_run, NULL);
}
