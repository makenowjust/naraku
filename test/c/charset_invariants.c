/**
 * Invariants of the charsets of every encoding, on a sample of the valid codes.
 */

#include "test_support.h"

#include <naraku/internal/charset.h>
#include <naraku/internal/encoding_cache.h>

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

// ============================================================================
//
// The charsets under test
//
// ============================================================================

#define MAX_UNITS 256
static charset_unit_t units[MAX_UNITS];
static size_t unit_count;

static const ink_charset_t* charset_of(const nk_encoding_t* enc, nk_charset_mode_t m) {
  return m == NK_CHARSET_COMPAT ? enc->compat_charset : enc->consistent_charset;
}

size_t test_charset_units(const charset_unit_t** out_units) {
  if (unit_count > 0) {
    *out_units = units;
    return unit_count;
  }
  for (size_t i = 0; i < test_encoding_count; i++) {
    const nk_encoding_t* enc = test_encodings[i].encoding;
    for (int mi = 0; mi < 2; mi++) {
      nk_charset_mode_t m = (nk_charset_mode_t)mi;
      const ink_charset_t* cs = charset_of(enc, m);
      bool seen_with_scheme = false;
      bool seen = false;
      for (size_t u = 0; u < unit_count; u++) {
        if (charset_of(units[u].encoding, units[u].mode) == cs) {
          seen = true;
          seen_with_scheme = seen_with_scheme || units[u].encoding->scheme == enc->scheme;
        }
      }
      if (seen_with_scheme || unit_count == MAX_UNITS) {
        continue;
      }
      charset_unit_t* unit = &units[unit_count++];
      snprintf(
        unit->name,
        sizeof(unit->name),
        "%s/%s",
        test_encodings[i].name,
        m == NK_CHARSET_COMPAT ? "compat" : "consistent"
      );
      unit->encoding = enc;
      unit->mode = m;
      unit->first_of_charset = !seen;
    }
  }
  *out_units = units;
  return unit_count;
}

// ============================================================================
//
// Codes to check
//
// ============================================================================

typedef struct {
  uint32_t* codes;
  size_t count;
} code_sample_t;

static int compare_u32(const void* a, const void* b) {
  uint32_t x = *(const uint32_t*)a;
  uint32_t y = *(const uint32_t*)b;
  return x < y ? -1 : x > y;
}

#define SAMPLE_ABOVE 200000

// Deriving a property walks every code.
#define DERIVED_SAMPLE_ABOVE 100000

typedef enum {
  CODES_ALL,
  CODES_DENSE_SAMPLE,
  CODES_SPARSE_SAMPLE,
} code_coverage_t;

static code_coverage_t coverage_of(const charset_unit_t* unit, bool all_codes_of_first) {
  switch (test_depth()) {
    case TEST_DEPTH_EXHAUSTIVE:
      return CODES_ALL;
    case TEST_DEPTH_FULL:
      return unit->first_of_charset && all_codes_of_first ? CODES_ALL : CODES_DENSE_SAMPLE;
    case TEST_DEPTH_SAMPLE:
      break;
  }
  return unit->first_of_charset ? CODES_DENSE_SAMPLE : CODES_SPARSE_SAMPLE;
}

static code_sample_t
sample_codes(const test_codes_t* valid, code_coverage_t coverage, const nk_code_range_t* extra, size_t extra_count) {
  code_sample_t sample;
  if (coverage == CODES_ALL) {
    sample.codes = test_xmalloc(valid->count * sizeof(uint32_t));
    memcpy(sample.codes, valid->codes, valid->count * sizeof(uint32_t));
    sample.count = valid->count;
    return sample;
  }
  size_t first = coverage == CODES_DENSE_SAMPLE ? 0x3100 : 0x800;
  size_t every = coverage == CODES_DENSE_SAMPLE ? 97 : 997;
  sample.codes = test_xmalloc((valid->count / every + first + extra_count * 6 + 1) * sizeof(uint32_t));
  sample.count = 0;
  for (size_t i = 0; i < valid->count; i++) {
    if (i < first || i % every == 0) {
      sample.codes[sample.count++] = valid->codes[i];
    }
  }
  for (size_t i = 0; i < extra_count; i++) {
    uint32_t around[6] = {
      extra[i].first - 1,
      extra[i].first,
      extra[i].first + 1,
      extra[i].last - 1,
      extra[i].last,
      extra[i].last + 1,
    };
    for (int k = 0; k < 6; k++) {
      if (test_codes_contain(valid, around[k])) {
        sample.codes[sample.count++] = around[k];
      }
    }
  }
  qsort(sample.codes, sample.count, sizeof(uint32_t), compare_u32);
  size_t unique = 0;
  for (size_t i = 0; i < sample.count; i++) {
    if (unique == 0 || sample.codes[unique - 1] != sample.codes[i]) {
      sample.codes[unique++] = sample.codes[i];
    }
  }
  sample.count = unique;
  return sample;
}

static bool ranges_contain(const nk_code_ranges_t* ranges, uint32_t code) {
  size_t lo = 0;
  size_t hi = ranges->len;
  while (lo < hi) {
    size_t mid = lo + (hi - lo) / 2;
    if (ranges->ranges[mid].last < code) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  return lo < ranges->len && ranges->ranges[lo].first <= code;
}

// ============================================================================
//
// Properties
//
// ============================================================================

static const nk_char_prop_t COMMON_CHAR_PROPS[] = {
  NK_CHAR_PROP_NEWLINE,
  NK_CHAR_PROP_ALPHA,
  NK_CHAR_PROP_BLANK,
  NK_CHAR_PROP_CNTRL,
  NK_CHAR_PROP_DIGIT,
  NK_CHAR_PROP_GRAPH,
  NK_CHAR_PROP_LOWER,
  NK_CHAR_PROP_PRINT,
  NK_CHAR_PROP_XPOSIXPUNCT,
  NK_CHAR_PROP_SPACE,
  NK_CHAR_PROP_UPPER,
  NK_CHAR_PROP_XDIGIT,
  NK_CHAR_PROP_WORD,
  NK_CHAR_PROP_ALNUM,
  NK_CHAR_PROP_ASCII,
  NK_CHAR_PROP_PUNCT,
  NK_CHAR_PROP_ANY,
  NK_CHAR_PROP_ASSIGNED,
  NK_CHAR_PROP_SCRIPT_COMMON,
  NK_CHAR_PROP_SCRIPT_LATIN,
  NK_CHAR_PROP_SCRIPT_GREEK,
  NK_CHAR_PROP_SCRIPT_CYRILLIC,
  NK_CHAR_PROP_SCRIPT_HAN,
  NK_CHAR_PROP_SCRIPT_HIRAGANA,
  NK_CHAR_PROP_SCRIPT_KATAKANA,
  NK_CHAR_PROP_SCRIPT_HANGUL,
  NK_CHAR_PROP_GENERAL_CATEGORY_LETTER,
  NK_CHAR_PROP_GENERAL_CATEGORY_UPPERCASE_LETTER,
  NK_CHAR_PROP_GENERAL_CATEGORY_LOWERCASE_LETTER,
  NK_CHAR_PROP_GENERAL_CATEGORY_DECIMAL_NUMBER,
  NK_CHAR_PROP_GENERAL_CATEGORY_PRIVATE_USE,
  NK_CHAR_PROP_GENERAL_CATEGORY_UNASSIGNED,
};

static const nk_char_prop_t DERIVED_SAMPLE_CHAR_PROPS[] = {
  NK_CHAR_PROP_ALPHA,
  NK_CHAR_PROP_UPPER,
  NK_CHAR_PROP_LOWER,
  NK_CHAR_PROP_WORD,
  NK_CHAR_PROP_ASSIGNED,
  NK_CHAR_PROP_SCRIPT_HAN,
  NK_CHAR_PROP_GENERAL_CATEGORY_LETTER,
  NK_CHAR_PROP_GENERAL_CATEGORY_PRIVATE_USE,
};

static void check_prop(
  const charset_unit_t* unit,
  nk_char_prop_t char_prop,
  const test_codes_t* valid,
  code_coverage_t coverage,
  nk_encoding_cache_t* cache,
  const uint32_t* codes,
  size_t count
) {
  const nk_encoding_t* enc = unit->encoding;
  nk_charset_mode_t m = unit->mode;
  nk_prop_kind_t kind = nk_encoding_prop_kind(enc, m, char_prop);
  nk_scheme_flag_t flags = nk_scheme_info(enc->scheme)->flags;
  bool named;
  if (char_prop > NK_MAX_CHAR_PROP) {
    named = false;
    CHECK(kind == NK_PROP_UNSUPPORTED, "%s: char_prop %u beyond the last: kind %d", unit->name, char_prop, (int)kind);
  } else if (m == NK_CHARSET_CONSISTENT || (flags & NK_SCHEME_FLAG_UNICODE_CODES) != 0) {
    named = char_prop != NK_CHAR_PROP_NEWLINE;
  } else if (char_prop >= NK_CHAR_PROP_ALPHA && char_prop <= NK_CHAR_PROP_PUNCT) {
    named = char_prop != NK_CHAR_PROP_XPOSIXPUNCT;
  } else {
    named = (flags & NK_SCHEME_FLAG_COMPAT_JIS_SCRIPT_NAMES) != 0 &&
            (char_prop == NK_CHAR_PROP_SCRIPT_LATIN || char_prop == NK_CHAR_PROP_SCRIPT_GREEK ||
             char_prop == NK_CHAR_PROP_SCRIPT_CYRILLIC || char_prop == NK_CHAR_PROP_SCRIPT_HIRAGANA ||
             char_prop == NK_CHAR_PROP_SCRIPT_KATAKANA || char_prop == NK_CHAR_PROP_SCRIPT_HAN);
  }
  CHECK(!named || kind != NK_PROP_UNSUPPORTED, "%s: char_prop %u has a name but no property", unit->name, char_prop);

  nk_code_ranges_t ranges = {0};
  nk_error_t err = nk_encoding_prop_ranges(enc, m, char_prop, cache, &ranges);
  if (kind == NK_PROP_UNSUPPORTED) {
    CHECK(err == NK_ERR_UNSUPPORTED_CHAR_PROPERTY, "%s: char_prop %u: prop_ranges %d", unit->name, char_prop, (int)err);
    for (size_t i = 0; i < valid->count; i += valid->count / 61 + 1) {
      CHECK(!nk_encoding_has(enc, m, valid->codes[i], char_prop), "%s: char_prop %u: has", unit->name, char_prop);
    }
    for (size_t i = 0; codes != NULL && i < count; i++) {
      CHECK(
        !nk_encoding_has(enc, m, codes[i], char_prop),
        "%s: char_prop %u: has(%X)",
        unit->name,
        char_prop,
        codes[i]
      );
    }
    return;
  }
  if (!CHECK(err == NK_SUCCESS, "%s: char_prop %u: prop_ranges %d", unit->name, char_prop, (int)err)) {
    return;
  }
  if (kind != NK_PROP_STATIC) {
    CHECK(kind == NK_PROP_DERIVED, "%s: char_prop %u: kind %u", unit->name, char_prop, (unsigned)kind);
    nk_code_ranges_t again = {0};
    CHECK(
      nk_encoding_prop_ranges(enc, m, char_prop, cache, &again) == NK_SUCCESS && again.len == ranges.len &&
        again.ranges == ranges.ranges,
      "%s: char_prop %u: cached twice",
      unit->name,
      char_prop
    );
  }

  // In the area mapped by linear ranges (the four-byte codes of GB18030), a derived range
  // spans the invalid codes between, so only its ends are checked.
  const ink_charset_t* cs = m == NK_CHARSET_COMPAT ? enc->compat_charset : enc->consistent_charset;
  for (size_t i = 0; i < ranges.len; i++) {
    uint32_t lo = ranges.ranges[i].first;
    uint32_t hi = ranges.ranges[i].last;
    CHECK(lo <= hi, "%s: char_prop %u: range %zu [%X, %X]", unit->name, char_prop, i, lo, hi);
    if (i > 0) {
      uint32_t prev_hi = ranges.ranges[i - 1].last;
      CHECK(prev_hi < lo && prev_hi + 1 < lo, "%s: char_prop %u: ranges %zu and %zu", unit->name, char_prop, i - 1, i);
    }
    bool linear_area = cs->linear_form != INK_CHARSET_LINEAR_NONE &&
                       ink_charset_linear_index(cs->linear_form, lo) != INK_CHARSET_UNMAPPED &&
                       ink_charset_linear_index(cs->linear_form, hi) != INK_CHARSET_UNMAPPED;
    if (kind == NK_PROP_DERIVED && linear_area) {
      CHECK(
        test_codes_contain(valid, lo) && test_codes_contain(valid, hi),
        "%s: char_prop %u: the derived range [%X, %X] has an invalid end",
        unit->name,
        char_prop,
        lo,
        hi
      );
    } else if (kind == NK_PROP_DERIVED && lo <= hi) {
      size_t valid_in_range =
        test_codes_lower_bound(valid, hi) + test_codes_contain(valid, hi) - test_codes_lower_bound(valid, lo);
      CHECK(
        valid_in_range == (uint64_t)hi - lo + 1,
        "%s: char_prop %u: the derived range [%X, %X] has invalid codes (%zu valid)",
        unit->name,
        char_prop,
        lo,
        hi,
        valid_in_range
      );
    }
  }

  code_sample_t sample = {NULL, 0};
  if (codes == NULL) {
    sample = sample_codes(valid, coverage, ranges.ranges, ranges.len);
    codes = sample.codes;
    count = sample.count;
  }
  for (size_t i = 0; i < count; i++) {
    uint32_t code = codes[i];
    bool member = ranges_contain(&ranges, code);
    CHECK(
      nk_encoding_has(enc, m, code, char_prop) == member,
      "%s: char_prop %u: has(%X) is not %d",
      unit->name,
      char_prop,
      code,
      (int)member
    );
  }
  free(sample.codes);
}

// The encodings that share a charset may differ in the codes of their schemes.
static void test_props_shared_cache(const void* arg) {
  (void)arg;
  static const nk_char_prop_t char_props[] = {
    NK_CHAR_PROP_GENERAL_CATEGORY_UNASSIGNED,
    NK_CHAR_PROP_ASSIGNED,
    NK_CHAR_PROP_ALPHA,
  };
  nk_encoding_cache_t* shared = nk_encoding_cache_new();
  if (!CHECK(shared != NULL, "encoding_cache_new")) {
    return;
  }
  for (size_t u = 0; u < unit_count; u++) {
    const charset_unit_t* unit = &units[u];
    nk_encoding_cache_t* own = nk_encoding_cache_new();
    if (!CHECK(own != NULL, "encoding_cache_new")) {
      break;
    }
    for (size_t i = 0; i < sizeof(char_props) / sizeof(char_props[0]); i++) {
      nk_code_ranges_t expected;
      nk_code_ranges_t got;
      nk_error_t err = nk_encoding_prop_ranges(unit->encoding, unit->mode, char_props[i], own, &expected);
      nk_error_t shared_err = nk_encoding_prop_ranges(unit->encoding, unit->mode, char_props[i], shared, &got);
      // A compat charset of a table has no derived properties but those of the
      // table.
      if (
        !CHECK(err == shared_err, "%s: char_prop %u: %d, %d", unit->name, char_props[i], (int)err, (int)shared_err) ||
        err != NK_SUCCESS
      ) {
        continue;
      }
      CHECK(
        got.len == expected.len && memcmp(got.ranges, expected.ranges, got.len * sizeof(nk_code_range_t)) == 0,
        "%s: char_prop %u: %zu ranges from the shared cache, %zu from its own",
        unit->name,
        char_props[i],
        got.len,
        expected.len
      );
    }
    nk_encoding_cache_free(own);
  }
  nk_encoding_cache_free(shared);
}

static void
check_sorted_and_apart(const charset_unit_t* unit, nk_char_prop_t char_prop, const nk_code_ranges_t* ranges) {
  for (size_t i = 0; i < ranges->len; i++) {
    nk_code_range_t r = ranges->ranges[i];
    CHECK(r.first <= r.last, "%s: char_prop %u: range %zu [%X, %X]", unit->name, char_prop, i, r.first, r.last);
    if (i > 0) {
      uint32_t prev_last = ranges->ranges[i - 1].last;
      CHECK(
        prev_last < r.first && prev_last + 1 < r.first,
        "%s: char_prop %u: ranges %zu [.., %X] and %zu [%X, ..]",
        unit->name,
        char_prop,
        i - 1,
        prev_last,
        i,
        r.first
      );
    }
  }
}

static void test_prop_ranges_sorted_and_apart(const void* arg) {
  const charset_unit_t* unit = arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "%s: encoding_cache_new", unit->name)) {
    return;
  }
  for (nk_char_prop_t char_prop = 0; char_prop <= NK_MAX_CHAR_PROP; char_prop++) {
    nk_prop_kind_t kind = nk_encoding_prop_kind(unit->encoding, unit->mode, char_prop);
    nk_code_ranges_t ranges = {0};
    nk_error_t err = nk_encoding_prop_ranges(unit->encoding, unit->mode, char_prop, cache, &ranges);
    if (kind == NK_PROP_UNSUPPORTED) {
      CHECK(
        err == NK_ERR_UNSUPPORTED_CHAR_PROPERTY,
        "%s: char_prop %u: prop_ranges %d",
        unit->name,
        char_prop,
        (int)err
      );
    } else if (CHECK(err == NK_SUCCESS, "%s: char_prop %u: prop_ranges %d", unit->name, char_prop, (int)err)) {
      check_sorted_and_apart(unit, char_prop, &ranges);
    }
  }
  nk_encoding_cache_free(cache);
}

void test_check_prop_codes(
  const charset_unit_t* unit,
  nk_char_prop_t char_prop,
  const uint32_t* codes,
  size_t count,
  nk_encoding_cache_t* cache
) {
  check_prop(unit, char_prop, test_valid_codes(unit->encoding->scheme), CODES_ALL, cache, codes, count);
}

static void test_props(const void* arg) {
  const charset_unit_t* unit = arg;
  const test_codes_t* valid = test_valid_codes(unit->encoding->scheme);
  bool large = valid->count >= SAMPLE_ABOVE;
  code_coverage_t coverage = coverage_of(unit, !large);
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "%s: encoding_cache_new", unit->name)) {
    return;
  }
  bool derived = nk_encoding_prop_kind(unit->encoding, unit->mode, NK_CHAR_PROP_ALPHA) == NK_PROP_DERIVED;
  bool derived_large =
    derived && valid->count >= (test_depth() == TEST_DEPTH_SAMPLE ? DERIVED_SAMPLE_ABOVE : SAMPLE_ABOVE);
  bool common_only = test_depth() != TEST_DEPTH_EXHAUSTIVE &&
                     (derived_large || (test_depth() == TEST_DEPTH_SAMPLE && !unit->first_of_charset));
  if (common_only) {
    // Deriving every property of a large charset takes long, and the
    // properties of a charset do not depend on the scheme: the common ones.
    bool fewer = derived_large && test_depth() == TEST_DEPTH_SAMPLE;
    const nk_char_prop_t* char_props = fewer ? DERIVED_SAMPLE_CHAR_PROPS : COMMON_CHAR_PROPS;
    size_t count = fewer ? sizeof(DERIVED_SAMPLE_CHAR_PROPS) / sizeof(DERIVED_SAMPLE_CHAR_PROPS[0])
                         : sizeof(COMMON_CHAR_PROPS) / sizeof(COMMON_CHAR_PROPS[0]);
    for (size_t i = 0; i < count; i++) {
      check_prop(unit, char_props[i], valid, coverage == CODES_ALL ? CODES_DENSE_SAMPLE : coverage, cache, NULL, 0);
    }
  } else {
    for (nk_char_prop_t char_prop = 0; char_prop <= NK_MAX_CHAR_PROP; char_prop++) {
      check_prop(unit, char_prop, valid, coverage, cache, NULL, 0);
    }
  }

  nk_code_ranges_t ranges;
  CHECK(
    nk_encoding_prop_ranges(unit->encoding, unit->mode, NK_MAX_CHAR_PROP + 1, cache, &ranges) != NK_SUCCESS,
    "%s: a char_prop beyond the last",
    unit->name
  );
  nk_encoding_cache_free(cache);
  CHECK(
    !nk_encoding_has(unit->encoding, unit->mode, 0x41, NK_MAX_CHAR_PROP + 1),
    "%s: a char_prop beyond the last",
    unit->name
  );
}

// ============================================================================
//
// Case folding
//
// ============================================================================

static const nk_case_fold_t CASE_FOLDS[] = {
  {NK_CASE_FOLD_SIMPLE, NK_CASE_FOLD_LOCALE_NONE},
  {NK_CASE_FOLD_FULL, NK_CASE_FOLD_LOCALE_NONE},
  {NK_CASE_FOLD_SIMPLE, NK_CASE_FOLD_LOCALE_ASCII},
  {NK_CASE_FOLD_FULL, NK_CASE_FOLD_LOCALE_ASCII},
  {NK_CASE_FOLD_SIMPLE, NK_CASE_FOLD_LOCALE_TURKIC},
  {NK_CASE_FOLD_FULL, NK_CASE_FOLD_LOCALE_TURKIC},
  {NK_CASE_FOLD_SIMPLE, NK_CASE_FOLD_LOCALE_LITHUANIAN},
  {NK_CASE_FOLD_FULL, NK_CASE_FOLD_LOCALE_LITHUANIAN},
};

static unsigned case_fold_id(nk_case_fold_t case_fold) {
  return (unsigned)case_fold.kind + 2 * (unsigned)case_fold.locale;
}

static uint32_t ascii_lower(uint32_t c) {
  return c >= 'A' && c <= 'Z' ? c + 0x20 : c;
}

static uint32_t ascii_upper(uint32_t c) {
  return c >= 'a' && c <= 'z' ? c - 0x20 : c;
}

typedef struct {
  uint32_t code;
  uint32_t folded[NK_MAX_FOLD_LEN];
  size_t folded_len;
} fold_entry_t;

typedef struct {
  uint32_t folded[NK_MAX_FOLD_LEN];
  size_t folded_len;
  size_t first;  // the index of the first code in `class_codes`
  size_t count;
} fold_class_t;

typedef struct {
  const charset_unit_t* unit;
  nk_case_fold_t case_fold;
  fold_entry_t* entries;
  size_t entry_count;
  size_t entry_cap;
  fold_class_t* classes;
  size_t class_count;
  size_t class_cap;
  uint32_t* class_codes;
  size_t class_code_count;
  size_t class_code_cap;
} fold_collect_t;

static void add_fold_entry(fold_collect_t* c, uint32_t code, const fold_class_t* k) {
  if (c->entry_count == c->entry_cap) {
    c->entry_cap = c->entry_cap == 0 ? 256 : c->entry_cap * 2;
    c->entries = test_xrealloc(c->entries, c->entry_cap * sizeof(fold_entry_t));
  }
  fold_entry_t* e = &c->entries[c->entry_count++];
  e->code = code;
  e->folded_len = k->folded_len;
  memcpy(e->folded, k->folded, sizeof(e->folded));
}

static bool collect_classes(fold_collect_t* c) {
  const charset_unit_t* unit = c->unit;
  const nk_encoding_t* enc = unit->encoding;
  const char* name = unit->name;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "%s: encoding_cache_new", name)) {
    return false;
  }
  nk_fold_classes_t classes;
  nk_error_t err = nk_encoding_fold_classes(enc, unit->mode, c->case_fold, cache, &classes);
  const uint32_t* data = classes.elements;
  size_t size = classes.len;
  bool ok = CHECK(err == NK_SUCCESS, "%s: fold_classes(%u): %d", name, case_fold_id(c->case_fold), (int)err);

  for (size_t i = 0; ok && i < size;) {
    size_t folded_len = data[i];
    size_t count = i + 1 + folded_len < size ? data[i + 1 + folded_len] : 0;
    ok = CHECK(
      folded_len >= 1 && folded_len <= NK_MAX_FOLD_LEN && count >= 1 && i + 2 + folded_len + count <= size,
      "%s: fold_classes(%u): a malformed class at %zu",
      name,
      case_fold_id(c->case_fold),
      i
    );
    if (!ok) {
      break;
    }
    if (c->class_count == c->class_cap) {
      c->class_cap = c->class_cap == 0 ? 256 : c->class_cap * 2;
      c->classes = test_xrealloc(c->classes, c->class_cap * sizeof(fold_class_t));
    }
    fold_class_t* k = &c->classes[c->class_count++];
    k->folded_len = folded_len;
    for (size_t j = 0; j < NK_MAX_FOLD_LEN; j++) {
      k->folded[j] = j < folded_len ? data[i + 1 + j] : 0;
    }
    k->first = c->class_code_count;
    k->count = count;
    while (c->class_code_count + count > c->class_code_cap) {
      c->class_code_cap = c->class_code_cap == 0 ? 1024 : c->class_code_cap * 2;
      c->class_codes = test_xrealloc(c->class_codes, c->class_code_cap * sizeof(uint32_t));
    }
    const uint32_t* codes = &data[i + 2 + folded_len];
    memcpy(c->class_codes + c->class_code_count, codes, count * sizeof(uint32_t));
    c->class_code_count += count;
    for (size_t j = 0; j < count; j++) {
      add_fold_entry(c, codes[j], k);
    }
    i += 2 + folded_len + count;
  }
  nk_encoding_cache_free(cache);
  return ok;
}

static int compare_entries(const void* a, const void* b) {
  uint32_t x = ((const fold_entry_t*)a)->code;
  uint32_t y = ((const fold_entry_t*)b)->code;
  return x < y ? -1 : x > y;
}

static bool same_codes(const uint32_t* a, size_t a_len, const uint32_t* b, size_t b_len) {
  return a_len == b_len && (a_len == 0 || memcmp(a, b, a_len * sizeof(uint32_t)) == 0);
}

static const fold_class_t* find_class(const fold_collect_t* c, const uint32_t* folded, size_t len) {
  for (size_t i = 0; i < c->class_count; i++) {
    if (same_codes(c->classes[i].folded, c->classes[i].folded_len, folded, len)) {
      return &c->classes[i];
    }
  }
  return NULL;
}

static size_t unfold_prefixes(
  const charset_unit_t* unit,
  nk_case_fold_t case_fold,
  const uint32_t* codes,
  size_t len,
  nk_unfold_prefix_t* prefixes
) {
  size_t count = nk_encoding_unfold_prefixes(unit->encoding, unit->mode, case_fold, codes, len, prefixes);
  CHECK(count <= NK_MAX_UNFOLD_PREFIXES, "%s: unfold_prefixes of %X: %zu prefixes", unit->name, codes[0], count);
  return count < NK_MAX_UNFOLD_PREFIXES ? count : NK_MAX_UNFOLD_PREFIXES;
}

static size_t unfold_codes(
  const charset_unit_t* unit,
  nk_case_fold_t case_fold,
  const uint32_t* codes,
  size_t len,
  uint32_t* out_codes
) {
  size_t count = nk_encoding_unfold(unit->encoding, unit->mode, case_fold, codes, len, out_codes);
  CHECK(count <= NK_MAX_UNFOLD_LEN, "%s: unfold of %X: %zu codes", unit->name, codes[0], count);
  return count < NK_MAX_UNFOLD_LEN ? count : NK_MAX_UNFOLD_LEN;
}

bool test_check_fold_code(const charset_unit_t* unit, nk_case_fold_t case_fold, uint32_t code) {
  const nk_encoding_t* enc = unit->encoding;
  nk_charset_mode_t m = unit->mode;
  const test_codes_t* valid = test_valid_codes(enc->scheme);
  const char* name = unit->name;
  uint32_t out[NK_MAX_FOLD_LEN];
  size_t n = nk_encoding_fold(enc, m, case_fold, code, out);
  if (!CHECK(n >= 1 && n <= NK_MAX_FOLD_LEN, "%s: fold(%X, %u): %zu codes", name, code, case_fold_id(case_fold), n)) {
    return false;
  }
  for (size_t k = 0; k < n; k++) {
    CHECK(
      test_codes_contain(valid, out[k]),
      "%s: fold(%X, %u) has an invalid code %X",
      name,
      code,
      case_fold_id(case_fold),
      out[k]
    );
  }
  if (case_fold.locale == NK_CASE_FOLD_LOCALE_ASCII) {
    CHECK(n == 1 && out[0] == ascii_lower(code), "%s: ASCII-only fold(%X) is %X", name, code, out[0]);
  }
  bool changed = !(n == 1 && out[0] == code);
  for (size_t k = 0; changed && k < n; k++) {
    uint32_t again[NK_MAX_FOLD_LEN];
    size_t again_n = nk_encoding_fold(enc, m, case_fold, out[k], again);
    CHECK(
      again_n == 1 && again[0] == out[k],
      "%s: fold(%X, %u): %X does not fold to itself",
      name,
      code,
      case_fold_id(case_fold),
      out[k]
    );
  }
  nk_unfold_prefix_t prefixes[NK_MAX_UNFOLD_PREFIXES];
  size_t prefix_n = changed ? unfold_prefixes(unit, case_fold, out, n, prefixes)
                            : nk_encoding_unfold_prefixes(enc, m, case_fold, out, n, prefixes);
  if (prefix_n > NK_MAX_UNFOLD_PREFIXES) {
    prefix_n = NK_MAX_UNFOLD_PREFIXES;
  }
  bool found = !changed;
  for (size_t k = 0; k < prefix_n; k++) {
    found = found || (prefixes[k].code == code && prefixes[k].folded_len == n);
    uint32_t prefix_folded[NK_MAX_FOLD_LEN];
    size_t prefix_folded_n = nk_encoding_fold(enc, m, case_fold, prefixes[k].code, prefix_folded);
    CHECK(
      prefixes[k].folded_len >= 1 && prefixes[k].folded_len <= n && test_codes_contain(valid, prefixes[k].code) &&
        !(prefixes[k].code == out[0] && prefixes[k].folded_len == 1) &&
        same_codes(prefix_folded, prefix_folded_n, out, prefixes[k].folded_len),
      "%s: unfold_prefixes(fold(%X), %u) has %X (of %zu codes), which folds to %zu codes from %X",
      name,
      code,
      case_fold_id(case_fold),
      prefixes[k].code,
      prefixes[k].folded_len,
      prefix_folded_n,
      prefix_folded[0]
    );
  }
  CHECK(found, "%s: unfold_prefixes(fold(%X), %u) does not have it", name, code, case_fold_id(case_fold));
  return changed;
}

static void check_case_fold(const charset_unit_t* unit, nk_case_fold_t case_fold, const code_sample_t* codes) {
  const nk_encoding_t* enc = unit->encoding;
  nk_charset_mode_t m = unit->mode;
  const test_codes_t* valid = test_valid_codes(enc->scheme);
  const char* name = unit->name;
  bool exhaustive = codes->count == valid->count;

  size_t changed = 0;
  for (size_t i = 0; i < codes->count; i++) {
    changed += test_check_fold_code(unit, case_fold, codes->codes[i]);
  }

  fold_collect_t c;
  memset(&c, 0, sizeof(c));
  c.unit = unit;
  c.case_fold = case_fold;
  collect_classes(&c);
  for (size_t i = 0; i < c.class_count; i++) {
    const fold_class_t* k = &c.classes[i];
    const uint32_t* members = c.class_codes + k->first;
    CHECK(
      find_class(&c, k->folded, k->folded_len) == k,
      "%s: fold_classes(%u): a class twice",
      name,
      case_fold_id(case_fold)
    );
    for (size_t j = 0; j < k->count; j++) {
      CHECK(j == 0 || members[j - 1] < members[j], "%s: fold_classes(%u): not sorted", name, case_fold_id(case_fold));
      CHECK(
        !(k->folded_len == 1 && members[j] == k->folded[0]),
        "%s: fold_classes(%u): %X in its own class",
        name,
        case_fold_id(case_fold),
        members[j]
      );
      CHECK(
        test_codes_contain(valid, members[j]),
        "%s: fold_classes(%u) has an invalid code %X",
        name,
        case_fold_id(case_fold),
        members[j]
      );
      uint32_t out[NK_MAX_FOLD_LEN];
      size_t n = nk_encoding_fold(enc, m, case_fold, members[j], out);
      CHECK(
        same_codes(out, n, k->folded, k->folded_len),
        "%s: fold_classes(%u): %X does not fold to its class",
        name,
        case_fold_id(case_fold),
        members[j]
      );
    }
  }
  qsort(c.entries, c.entry_count, sizeof(fold_entry_t), compare_entries);
  for (size_t i = 1; i < c.entry_count; i++) {
    CHECK(
      c.entries[i - 1].code < c.entries[i].code,
      "%s: fold_classes(%u) has %X in two classes",
      name,
      case_fold_id(case_fold),
      c.entries[i].code
    );
  }
  for (size_t i = 0; i < codes->count; i++) {
    uint32_t code = codes->codes[i];
    uint32_t out[NK_MAX_FOLD_LEN];
    size_t n = nk_encoding_fold(enc, m, case_fold, code, out);
    fold_entry_t key = {.code = code};
    bool in_class =
      c.entry_count > 0 && bsearch(&key, c.entries, c.entry_count, sizeof(fold_entry_t), compare_entries) != NULL;
    CHECK(
      in_class == !(n == 1 && out[0] == code),
      "%s: fold_classes(%u) and fold(%X) disagree",
      name,
      case_fold_id(case_fold),
      code
    );
  }
  if (exhaustive) {
    CHECK_EQ(
      c.entry_count,
      changed,
      "%s: fold_classes(%u) and fold disagree on the count",
      name,
      case_fold_id(case_fold)
    );
  }

  for (size_t i = 0; i < c.class_count; i++) {
    const fold_class_t* k = &c.classes[i];
    nk_unfold_prefix_t prefixes[NK_MAX_UNFOLD_PREFIXES];
    size_t prefix_n = unfold_prefixes(unit, case_fold, k->folded, k->folded_len, prefixes);
    CHECK(
      prefix_n <= NK_MAX_UNFOLD_PREFIXES,
      "%s: unfold_prefixes(%u) of the class of %X (length %zu): %zu prefixes, more than NK_MAX_UNFOLD_PREFIXES",
      name,
      case_fold_id(case_fold),
      k->folded[0],
      k->folded_len,
      prefix_n
    );
    for (size_t len = 1; len <= k->folded_len; len++) {
      uint32_t got[NK_MAX_UNFOLD_PREFIXES];
      size_t got_n = 0;
      for (size_t j = 0; j < prefix_n; j++) {
        if (prefixes[j].folded_len == len) {
          got[got_n++] = prefixes[j].code;
        }
      }
      qsort(got, got_n, sizeof(uint32_t), compare_u32);
      const fold_class_t* prefix = find_class(&c, k->folded, len);
      const uint32_t* expected = prefix != NULL ? c.class_codes + prefix->first : NULL;
      size_t expected_n = prefix != NULL ? prefix->count : 0;
      CHECK(
        same_codes(got, got_n, expected, expected_n),
        "%s: unfold_prefixes(%u) of the class of %X (length %zu): the prefixes of length %zu",
        name,
        case_fold_id(case_fold),
        k->folded[0],
        k->folded_len,
        len
      );
    }
    uint32_t exact[NK_MAX_UNFOLD_LEN];
    size_t exact_n = unfold_codes(unit, case_fold, k->folded, k->folded_len, exact);
    size_t expected_exact = 0;
    bool exact_ok = true;
    for (size_t j = 0; exact_ok && j < prefix_n; j++) {
      if (prefixes[j].folded_len == k->folded_len) {
        exact_ok = expected_exact < exact_n && exact[expected_exact] == prefixes[j].code;
        expected_exact++;
      }
    }
    CHECK(
      exact_ok && exact_n == expected_exact,
      "%s: unfold(%u) of the class of %X",
      name,
      case_fold_id(case_fold),
      k->folded[0]
    );

    uint32_t longer[NK_MAX_FOLD_LEN + 1];
    for (size_t j = 0; j < NK_MAX_FOLD_LEN + 1; j++) {
      longer[j] = k->folded[j < k->folded_len ? j : 0];
    }
    CHECK_EQ(
      unfold_prefixes(unit, case_fold, longer, NK_MAX_FOLD_LEN + 1, prefixes),
      0,
      "%s: unfold_prefixes(%u) of the class of %X followed by more codes",
      name,
      case_fold_id(case_fold),
      k->folded[0]
    );
    CHECK_EQ(
      unfold_codes(unit, case_fold, longer, NK_MAX_FOLD_LEN + 1, exact),
      0,
      "%s: unfold(%u) of the class of %X followed by more codes",
      name,
      case_fold_id(case_fold),
      k->folded[0]
    );
  }

  free(c.entries);
  free(c.classes);
  free(c.class_codes);
}

static void test_fold(const void* arg) {
  const charset_unit_t* unit = arg;
  const test_codes_t* valid = test_valid_codes(unit->encoding->scheme);
  code_sample_t codes = sample_codes(valid, coverage_of(unit, true), NULL, 0);
  for (size_t i = 0; i < sizeof(CASE_FOLDS) / sizeof(CASE_FOLDS[0]); i++) {
    check_case_fold(unit, CASE_FOLDS[i], &codes);
  }
  free(codes.codes);

  const nk_case_fold_t invalid[] = {
    {(nk_case_fold_kind_t)2, NK_CASE_FOLD_LOCALE_NONE},
    {NK_CASE_FOLD_SIMPLE, (nk_case_fold_locale_t)4},
    {(nk_case_fold_kind_t)0x100, (nk_case_fold_locale_t)0x100},
  };
  for (size_t i = 0; i < sizeof(invalid) / sizeof(invalid[0]); i++) {
    nk_case_fold_t case_fold = invalid[i];
    const nk_encoding_t* enc = unit->encoding;
    uint32_t out[NK_MAX_FOLD_LEN];
    uint32_t a = 'a';
    nk_unfold_prefix_t prefixes[NK_MAX_UNFOLD_PREFIXES];
    uint32_t unfolded[NK_MAX_UNFOLD_LEN];
    CHECK(!nk_case_fold_valid(case_fold), "case fold %u", case_fold_id(case_fold));
    CHECK_EQ(
      nk_encoding_fold(enc, unit->mode, case_fold, 'A', out),
      0,
      "%s: fold with case_fold %u",
      unit->name,
      case_fold_id(case_fold)
    );
    CHECK_EQ(
      nk_encoding_unfold(enc, unit->mode, case_fold, &a, 1, unfolded),
      0,
      "%s: unfold with case_fold %u",
      unit->name,
      case_fold_id(case_fold)
    );
    CHECK_EQ(
      nk_encoding_unfold_prefixes(enc, unit->mode, case_fold, &a, 1, prefixes),
      0,
      "%s: unfold_prefixes with case_fold %u",
      unit->name,
      case_fold_id(case_fold)
    );
  }
}

// ============================================================================
//
// The classes of case folding in an encoding cache
//
// ============================================================================

static int compare_codes(const void* a, const void* b) {
  uint32_t x = *(const uint32_t*)a;
  uint32_t y = *(const uint32_t*)b;
  return x < y ? -1 : x > y;
}

static void push_code(uint32_t** codes, size_t* len, size_t* cap, uint32_t code) {
  if (*len == *cap) {
    *cap = *cap == 0 ? 1024 : *cap * 2;
    *codes = test_xrealloc(*codes, *cap * sizeof(uint32_t));
  }
  (*codes)[(*len)++] = code;
}

static int compare_members(const void* a, const void* b) {
  const uint32_t* x = a;
  const uint32_t* y = b;
  if (x[0] != y[0]) {
    return x[0] < y[0] ? -1 : 1;
  }
  return x[1] < y[1] ? -1 : x[1] > y[1];
}

// Each code of the classes and the offset of its class, by code and offset.
static void check_fold_members_cached(
  nk_encoding_cache_t* cache,
  const char* name,
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_case_fold_t case_fold,
  const uint32_t* classes,
  size_t len
) {
  uint32_t* expected = NULL;
  size_t expected_len = 0;
  size_t expected_cap = 0;
  for (size_t i = 0; i < len;) {
    size_t folded_len = classes[i];
    size_t count = classes[i + 1 + folded_len];
    if (folded_len == 1) {
      push_code(&expected, &expected_len, &expected_cap, classes[i + 1]);
      push_code(&expected, &expected_len, &expected_cap, (uint32_t)i);
    }
    for (size_t j = 0; j < count; j++) {
      push_code(&expected, &expected_len, &expected_cap, classes[i + 2 + folded_len + j]);
      push_code(&expected, &expected_len, &expected_cap, (uint32_t)i);
    }
    i += 2 + folded_len + count;
  }
  if (expected_len > 0) {
    qsort(expected, expected_len / 2, 2 * sizeof(uint32_t), compare_members);
  }
  const uint32_t* members = NULL;
  size_t members_len = SIZE_MAX;
  nk_error_t err = ink_encoding_fold_members_cached(enc, m, case_fold, cache, &members, &members_len);
  CHECK(
    err == NK_SUCCESS && members != NULL && members_len == expected_len &&
      (expected_len == 0 || memcmp(members, expected, expected_len * sizeof(uint32_t)) == 0),
    "%s/%d: fold_members_cached(%u): %d, %zu elements of %zu",
    name,
    (int)m,
    case_fold_id(case_fold),
    (int)err,
    members_len,
    expected_len
  );
  free(expected);
}

static void check_fold_classes_cache(
  nk_encoding_cache_t* cache,
  const char* name,
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_case_fold_t case_fold
) {
  unsigned id = case_fold_id(case_fold);
  nk_fold_classes_t got;
  nk_error_t err = nk_encoding_fold_classes(enc, m, case_fold, cache, &got);
  if (!CHECK(err == NK_SUCCESS && got.elements != NULL, "%s/%d: fold_classes(%u): %d", name, (int)m, id, (int)err)) {
    return;
  }
  const uint32_t* classes = got.elements;
  size_t len = got.len;
  check_fold_members_cached(cache, name, enc, m, case_fold, classes, len);
  nk_fold_classes_t again;
  err = nk_encoding_fold_classes(enc, m, case_fold, cache, &again);
  CHECK(
    err == NK_SUCCESS && again.elements == classes && again.len == len,
    "%s/%d: fold_classes(%u) again: the same classes",
    name,
    (int)m,
    id
  );

  uint32_t* folded = NULL;
  size_t folded_len = 0;
  size_t folded_cap = 0;
  uint32_t* asked = NULL;
  size_t asked_len = 0;
  size_t asked_cap = 0;
  for (uint32_t code = 0; code <= 0x2FF; code++) {
    push_code(&asked, &asked_len, &asked_cap, code);
  }
  for (size_t i = 0; i < len;) {
    for (int part = 0; part < 2; part++) {
      size_t n = classes[i];
      for (size_t j = 0; j < n; j++) {
        uint32_t code = classes[i + 1 + j];
        if (part == 0) {
          push_code(&folded, &folded_len, &folded_cap, code);
        }
        for (uint32_t d = 0; d < 3; d++) {
          push_code(&asked, &asked_len, &asked_cap, code + d - 1);
        }
      }
      i += 1 + n;
    }
  }
  if (folded_len > 0) {
    qsort(folded, folded_len, sizeof(uint32_t), compare_codes);
  }
  for (size_t i = 0; i < asked_len; i++) {
    uint32_t code = asked[i];
    bool expected_folded =
      folded_len > 0 && bsearch(&code, folded, folded_len, sizeof(uint32_t), compare_codes) != NULL;
    bool got = !expected_folded;
    err = nk_encoding_folded_from_others(enc, m, case_fold, cache, code, &got);
    if (!CHECK(
          err == NK_SUCCESS && got == expected_folded,
          "%s/%d: folded_from_others(%u) of %X: %d, %d",
          name,
          (int)m,
          id,
          code,
          (int)err,
          (int)got
        )) {
      break;
    }
  }
  free(folded);
  free(asked);
}

static void test_fold_classes_cache(const void* arg) {
  (void)arg;
  static const nk_case_fold_t invalid[] = {
    {(nk_case_fold_kind_t)2, NK_CASE_FOLD_LOCALE_NONE},
    {NK_CASE_FOLD_SIMPLE, (nk_case_fold_locale_t)4},
    {(nk_case_fold_kind_t)0x100, (nk_case_fold_locale_t)0x100},
  };
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "encoding_cache_new")) {
    return;
  }
  for (size_t e = 0; e < test_encoding_count; e++) {
    const char* name = test_encodings[e].name;
    const nk_encoding_t* enc = test_encodings[e].encoding;
    for (int mi = 0; mi < 2; mi++) {
      nk_charset_mode_t m = (nk_charset_mode_t)mi;
      for (size_t i = 0; i < sizeof(CASE_FOLDS) / sizeof(CASE_FOLDS[0]); i++) {
        check_fold_classes_cache(cache, name, enc, m, CASE_FOLDS[i]);
      }
      for (size_t i = 0; i < sizeof(invalid) / sizeof(invalid[0]); i++) {
        nk_fold_classes_t fold_classes;
        const uint32_t* classes = NULL;
        size_t len = 0;
        bool folded = false;
        CHECK_EQ(
          nk_encoding_fold_classes(enc, m, invalid[i], cache, &fold_classes),
          NK_ERR_INVALID_CASE_FOLD,
          "%s/%d: fold_classes with case_fold %u",
          name,
          mi,
          case_fold_id(invalid[i])
        );
        CHECK_EQ(
          nk_encoding_folded_from_others(enc, m, invalid[i], cache, 'a', &folded),
          NK_ERR_INVALID_CASE_FOLD,
          "%s/%d: folded_from_others with case_fold %u",
          name,
          mi,
          case_fold_id(invalid[i])
        );
        CHECK_EQ(
          ink_encoding_fold_members_cached(enc, m, invalid[i], cache, &classes, &len),
          NK_ERR_INVALID_CASE_FOLD,
          "%s/%d: fold_members_cached with case_fold %u",
          name,
          mi,
          case_fold_id(invalid[i])
        );
      }
    }
  }
  nk_encoding_cache_free(cache);
}

// ============================================================================
//
// Case mapping of one code
//
// ============================================================================

static const char* const OP_NAMES[] = {"upcase", "downcase", "capitalize", "swapcase", "fold"};
static const char* const LOCALE_NAMES[] = {"none", "turkic", "lithuanian", "ascii"};

static uint32_t ascii_case_map(nk_case_map_op_t op, uint32_t c) {
  switch (op) {
    case NK_CASE_MAP_UPCASE:
    case NK_CASE_MAP_CAPITALIZE:
      return ascii_upper(c);
    case NK_CASE_MAP_DOWNCASE:
    case NK_CASE_MAP_FOLD:
      return ascii_lower(c);
    case NK_CASE_MAP_SWAPCASE:
      return c >= 'a' && c <= 'z' ? ascii_upper(c) : ascii_lower(c);
  }
  return c;
}

void test_check_case_map_code(const charset_unit_t* unit, uint32_t code) {
  const nk_encoding_t* enc = unit->encoding;
  nk_charset_mode_t m = unit->mode;
  nk_scheme_t s = enc->scheme;
  const char* name = unit->name;
  size_t max_len = nk_scheme_info(s)->max_len;
  uint8_t* dst = test_xmalloc(nk_encoding_case_map_bound(enc, NK_CASE_MAP_UPCASE, max_len) + 16);
  uint8_t src_buf[NK_SCHEME_MAX_CHAR_LEN];
  size_t src_len = test_encode(s, code, src_buf, sizeof(src_buf));
  // In an allocation of its exact size.
  uint8_t* src = test_xmalloc(src_len);
  memcpy(src, src_buf, src_len);
  for (int op = 0; op <= NK_CASE_MAP_FOLD; op++) {
    size_t bound = nk_encoding_case_map_bound(enc, (nk_case_map_op_t)op, src_len);
    for (int locale = 0; locale <= NK_CASE_MAP_LOCALE_ASCII; locale++) {
      uint32_t out[NK_MAX_CASE_MAP_LEN];
      size_t n = nk_encoding_case_map_code(enc, m, (nk_case_map_op_t)op, (nk_case_map_locale_t)locale, code, out);
      if (!CHECK(
            n >= 1 && n <= NK_MAX_CASE_MAP_LEN,
            "%s: %s/%s of %X: %zu codes",
            name,
            OP_NAMES[op],
            LOCALE_NAMES[locale],
            code,
            n
          )) {
        continue;
      }
      const ink_charset_t* cs = m == NK_CHARSET_COMPAT ? enc->compat_charset : enc->consistent_charset;
      bool mapped = cs->kind == INK_CHARSET_KIND_MAPPED;
      if (locale == NK_CASE_MAP_LOCALE_ASCII) {
        uint32_t u = mapped ? ink_charset_mapped_case_unicode(cs, code) : code;
        uint32_t expected_u = u < 0x80 ? ascii_case_map((nk_case_map_op_t)op, u) : u;
        bool as_expected =
          n == 1 && (expected_u == u ? out[0] == code
                                     : (mapped ? ink_charset_mapped_to_unicode(cs, out[0]) : out[0]) == expected_u);
        CHECK(as_expected, "%s: %s/ascii of %X is %X", name, OP_NAMES[op], code, out[0]);
      }
      if (mapped && n == 1 && out[0] != code) {
        uint32_t u = ink_charset_mapped_to_unicode(cs, code);
        CHECK(
          u == INK_CHARSET_UNMAPPED || ink_charset_mapped_to_unicode(cs, out[0]) != u,
          "%s: %s/%s of %X gives %X, another code of the same character U+%04X",
          name,
          OP_NAMES[op],
          LOCALE_NAMES[locale],
          code,
          out[0],
          u
        );
      }
      uint8_t expected[NK_MAX_CASE_MAP_LEN * NK_SCHEME_MAX_CHAR_LEN];
      size_t expected_len = 0;
      bool codes_valid = true;
      for (size_t k = 0; k < n; k++) {
        size_t len = test_encode(s, out[k], expected + expected_len, sizeof(expected) - expected_len);
        codes_valid = codes_valid && len > 0;
        expected_len += len;
      }
      if (!CHECK(codes_valid, "%s: %s/%s of %X has an invalid code", name, OP_NAMES[op], LOCALE_NAMES[locale], code)) {
        continue;
      }
      nk_case_map_t r = nk_encoding_case_map(
        enc,
        m,
        (nk_case_map_op_t)op,
        (nk_case_map_locale_t)locale,
        NULL,
        src,
        src_len,
        dst,
        bound
      );
      bool modified = !(n == 1 && out[0] == code);
      CHECK(
        r.error == NK_SUCCESS && r.read == src_len && r.written == expected_len &&
          memcmp(dst, expected, expected_len) == 0 && r.modified == modified,
        "%s: %s/%s of %s: read %zu, written %s, error %d, modified %d; expected %s",
        name,
        OP_NAMES[op],
        LOCALE_NAMES[locale],
        test_hex(src, src_len),
        r.read,
        test_hex(dst, r.written <= bound ? r.written : 0),
        (int)r.error,
        (int)r.modified,
        test_hex(expected, expected_len)
      );
    }
    uint32_t out[NK_MAX_CASE_MAP_LEN];
    CHECK_EQ(
      nk_encoding_case_map_code(enc, m, (nk_case_map_op_t)op, (nk_case_map_locale_t)4, code, out),
      0,
      "%s: an invalid locale",
      name
    );
  }
  free(src);
  free(dst);
}

static void test_case_map_code(const void* arg) {
  const charset_unit_t* unit = arg;
  const test_codes_t* valid = test_valid_codes(unit->encoding->scheme);
  code_sample_t codes = sample_codes(valid, coverage_of(unit, true), NULL, 0);
  for (size_t i = 0; i < codes.count; i++) {
    test_check_case_map_code(unit, codes.codes[i]);
  }
  free(codes.codes);
}

// ============================================================================
//
// Constant names
//
// ============================================================================

// Ruby's rule of a constant name, for a charset other than the Unicode charset.
static bool constant_start_by_rule(const nk_encoding_t* enc, nk_charset_mode_t m, uint32_t code) {
  if (nk_encoding_has(enc, m, code, NK_CHAR_PROP_UPPER)) {
    return true;
  }
  if (nk_encoding_has(enc, m, code, NK_CHAR_PROP_LOWER)) {
    return false;
  }
  uint32_t folded[NK_MAX_FOLD_LEN];
  size_t len = nk_encoding_fold(enc, m, nk_case_fold_default(), code, folded);
  return len != 1 || folded[0] != code;
}

bool test_check_constant_start_code(const charset_unit_t* unit, uint32_t code) {
  const nk_encoding_t* enc = unit->encoding;
  nk_charset_mode_t m = unit->mode;
  const ink_charset_t* cs = charset_of(enc, m);
  bool expected = cs->kind == INK_CHARSET_KIND_UNICODE
                    ? code <= cs->max_code && ink_unicode_is_upper_or_titlecase(code, NK_UNICODE_VERSION)
                    : constant_start_by_rule(enc, m, code);
  return CHECK_EQ(nk_encoding_starts_constant(enc, m, code), expected, "%s: 0x%X", unit->name, code);
}

static void test_constant_start(const void* arg) {
  const charset_unit_t* unit = arg;
  const ink_charset_t* cs = charset_of(unit->encoding, unit->mode);
  const test_codes_t* valid = test_valid_codes(unit->encoding->scheme);
  code_sample_t codes = sample_codes(valid, coverage_of(unit, true), NULL, 0);
  for (size_t i = 0; i < codes.count; i++) {
    if (!test_check_constant_start_code(unit, codes.codes[i])) {
      break;
    }
  }
  free(codes.codes);
  CHECK(
    (cs->constant_start == NULL) == (cs->kind == INK_CHARSET_KIND_UNICODE),
    "%s: the set of the constant names",
    unit->name
  );
  for (size_t i = 0; cs->constant_start != NULL && i < cs->constant_start->range_count; i++) {
    const uint32_t* r = &cs->constant_start->ranges[2 * i];
    CHECK(r[0] > 0xFF && r[0] <= r[1] && (i == 0 || r[-1] + 1 < r[0]), "%s: range %zu", unit->name, i);
  }
}

static bool test_same_constant_start(const ink_constant_start_set_t* a, const ink_constant_start_set_t* b) {
  if (a == NULL || b == NULL) {
    return a == b;
  }
  if (memcmp(a->bytes, b->bytes, sizeof(a->bytes)) != 0 || a->range_count != b->range_count) {
    return false;
  }
  return a->range_count == 0 || memcmp(a->ranges, b->ranges, 2 * a->range_count * sizeof(a->ranges[0])) == 0;
}

static void test_prism_encodings(const void* arg) {
  (void)arg;
  for (size_t i = 0; i < test_prism_pair_count; i++) {
    const test_prism_pair_t* pair = &test_prism_pairs[i];
    CHECK(pair->prism->scheme == pair->encoding->scheme, "%s: scheme", pair->name);
    CHECK(
      test_same_constant_start(pair->prism->constant_start, pair->encoding->compat_charset->constant_start),
      "%s: the set of the constant names",
      pair->name
    );
    const test_codes_t* valid = test_valid_codes(pair->encoding->scheme);
    for (size_t k = 0; k < valid->count; k += valid->count / 8192 + 1) {
      uint32_t code = valid->codes[k];
      bool latest = nk_encoding_starts_constant(pair->encoding, NK_CHARSET_COMPAT, code);
      bool oldest = pair->prism->constant_start == NULL ? ink_unicode_is_upper_or_titlecase(code, 0x0F0000) : latest;
      bool ok = nk_prism_encoding_starts_constant(pair->prism, code, NK_UNICODE_VERSION) == latest &&
                nk_prism_encoding_starts_constant(pair->prism, code, 0x0F0000) == oldest;
      if (!CHECK(ok, "%s: 0x%X", pair->name, code)) {
        break;
      }
    }
  }
}

// ============================================================================
//
// The mapped charsets of the code points as themselves
//
// ============================================================================

// A mapped charset of the code points as themselves (the UTF-8 of the Japanese
// mobile carriers) keeps in its tables only the codes out of its linear ranges,
// and its case folding is checked against one expanded from Unicode.

typedef struct {
  uint32_t to[NK_MAX_FOLD_LEN];
  size_t len;
  uint32_t code;
} expanded_fold_t;

typedef struct {
  expanded_fold_t* entries;
  size_t count;
  size_t cap;
} expanded_folds_t;

static void expanded_folds_add(expanded_folds_t* folds, uint32_t code, const uint32_t* to, size_t len) {
  if (folds->count == folds->cap) {
    folds->cap = folds->cap == 0 ? 1024 : folds->cap * 2;
    folds->entries = test_xrealloc(folds->entries, folds->cap * sizeof(expanded_fold_t));
  }
  expanded_fold_t* e = &folds->entries[folds->count++];
  memset(e, 0, sizeof(*e));
  memcpy(e->to, to, len * sizeof(uint32_t));
  e->len = len;
  e->code = code;
}

static int expanded_key_compare(const expanded_fold_t* e, const uint32_t* codes, size_t len) {
  if (e->len != len) {
    return e->len < len ? -1 : 1;
  }
  for (size_t i = 0; i < len; i++) {
    if (e->to[i] != codes[i]) {
      return e->to[i] < codes[i] ? -1 : 1;
    }
  }
  return 0;
}

static int compare_expanded_folds(const void* a, const void* b) {
  const expanded_fold_t* x = a;
  const expanded_fold_t* y = b;
  int c = expanded_key_compare(x, y->to, y->len);
  return c != 0 ? c : (x->code > y->code) - (x->code < y->code);
}

static size_t unicode_fold_without_locale(nk_case_fold_t case_fold, uint32_t code, uint32_t* out) {
  case_fold.locale = NK_CASE_FOLD_LOCALE_NONE;
  return nk_encoding_fold(&nk_encoding_utf_8, NK_CHARSET_CONSISTENT, case_fold, code, out);
}

static bool own_codes(const ink_charset_t* cs, const uint32_t* to, size_t len) {
  for (size_t i = 0; i < len; i++) {
    if (ink_charset_mapped_to_unicode(cs, to[i]) != to[i] || ink_charset_mapped_sequence_chars(cs, to[i]) != NULL) {
      return false;
    }
  }
  return true;
}

static bool unicode_cased(uint32_t u) {
  static const nk_case_map_op_t ops[] = {NK_CASE_MAP_UPCASE, NK_CASE_MAP_DOWNCASE, NK_CASE_MAP_CAPITALIZE};
  for (size_t i = 0; i < sizeof(ops) / sizeof(ops[0]); i++) {
    uint32_t out[NK_MAX_CASE_MAP_LEN];
    size_t n =
      nk_encoding_case_map_code(&nk_encoding_utf_8, NK_CHARSET_CONSISTENT, ops[i], NK_CASE_MAP_LOCALE_NONE, u, out);
    if (n != 1 || out[0] != u) {
      return true;
    }
  }
  uint32_t folded[NK_MAX_FOLD_LEN];
  size_t n = unicode_fold_without_locale(nk_case_fold_default(), u, folded);
  return n != 1 || folded[0] != u;
}

static size_t expanded_fold(const ink_charset_t* cs, nk_case_fold_t case_fold, uint32_t code, uint32_t* out) {
  out[0] = code;
  uint32_t u = ink_charset_mapped_to_unicode(cs, code);
  if (u == INK_CHARSET_UNMAPPED || ink_charset_mapped_sequence_chars(cs, code) != NULL) {
    return 1;
  }
  if (u == code) {
    return unicode_fold_without_locale(case_fold, code, out);
  }
  // A full folding out of the charset falls back to the simple one.
  nk_case_fold_t tries[2] = {case_fold, case_fold};
  tries[1].kind = NK_CASE_FOLD_SIMPLE;
  for (size_t t = 0; t < 2; t++) {
    uint32_t folded[NK_MAX_FOLD_LEN];
    size_t n = unicode_fold_without_locale(tries[t], u, folded);
    if (n == 1 && folded[0] == u) {
      break;
    }
    if (own_codes(cs, folded, n)) {
      memcpy(out, folded, n * sizeof(uint32_t));
      return n;
    }
  }
  if (unicode_cased(u) && own_codes(cs, &u, 1)) {
    out[0] = u;
  }
  return 1;
}

typedef struct {
  const expanded_folds_t* expected;
  size_t next;
  bool ok;
  const char* name;
} each_fold_check_t;

static nk_error_t check_each_fold_visit(uint32_t code, const uint32_t* folded, size_t len, void* user_data) {
  each_fold_check_t* check = user_data;
  if (!check->ok) {
    return NK_SUCCESS;
  }
  const expanded_folds_t* expected = check->expected;
  const expanded_fold_t* e = check->next < expected->count ? &expected->entries[check->next] : NULL;
  check->ok = CHECK(
    e != NULL && e->code == code && expanded_key_compare(e, folded, len) == 0,
    "%s: each_fold visits 0x%X (expected 0x%X)",
    check->name,
    code,
    e != NULL ? e->code : 0
  );
  check->next++;
  return NK_SUCCESS;
}

static bool check_expanded_unfold(
  const charset_unit_t* unit,
  nk_case_fold_t case_fold,
  const expanded_folds_t* sorted,
  const uint32_t* codes,
  size_t len,
  bool exact
) {
  size_t bound = exact ? NK_MAX_UNFOLD_LEN : NK_MAX_UNFOLD_PREFIXES;
  nk_unfold_prefix_t expected[NK_MAX_UNFOLD_PREFIXES + 1];
  size_t count = 0;
  for (size_t k = exact ? len : 1; k <= len; k++) {
    size_t lo = 0;
    size_t hi = sorted->count;
    while (lo < hi) {
      size_t mid = lo + (hi - lo) / 2;
      if (expanded_key_compare(&sorted->entries[mid], codes, k) < 0) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    for (size_t i = lo; i < sorted->count && expanded_key_compare(&sorted->entries[i], codes, k) == 0; i++) {
      if (!CHECK(count <= bound, "%s: more than %zu for 0x%X", unit->name, bound, codes[0])) {
        return false;
      }
      expected[count++] = (nk_unfold_prefix_t){.folded_len = k, .code = sorted->entries[i].code};
    }
  }
  nk_unfold_prefix_t actual[NK_MAX_UNFOLD_PREFIXES];
  uint32_t actual_codes[NK_MAX_UNFOLD_LEN];
  size_t n = exact ? nk_encoding_unfold(unit->encoding, unit->mode, case_fold, codes, len, actual_codes)
                   : nk_encoding_unfold_prefixes(unit->encoding, unit->mode, case_fold, codes, len, actual);
  bool same = n == count;
  for (size_t i = 0; same && i < n; i++) {
    same = exact ? actual_codes[i] == expected[i].code
                 : actual[i].code == expected[i].code && actual[i].folded_len == expected[i].folded_len;
  }
  return CHECK(
    same,
    "%s: unfold%s of 0x%X (%zu codes; mode %d, locale %d): %zu written, %zu expected",
    unit->name,
    exact ? "" : "_prefixes",
    codes[0],
    len,
    case_fold.kind,
    case_fold.locale,
    n,
    count
  );
}

static void test_unicode_form(const void* arg) {
  const charset_unit_t* unit = arg;
  const ink_charset_t* cs = charset_of(unit->encoding, unit->mode);
  static const nk_case_fold_t case_folds[] = {
    {NK_CASE_FOLD_FULL, NK_CASE_FOLD_LOCALE_NONE},
    {NK_CASE_FOLD_SIMPLE, NK_CASE_FOLD_LOCALE_NONE},
    {NK_CASE_FOLD_FULL, NK_CASE_FOLD_LOCALE_TURKIC},
    {NK_CASE_FOLD_SIMPLE, NK_CASE_FOLD_LOCALE_TURKIC},
    {NK_CASE_FOLD_FULL, NK_CASE_FOLD_LOCALE_LITHUANIAN},
  };
  for (size_t f = 0; f < sizeof(case_folds) / sizeof(case_folds[0]); f++) {
    nk_case_fold_t case_fold = case_folds[f];
    expanded_folds_t folds = {0};
    bool ok = true;
    for (uint32_t code = 0; code <= 0x10FFFF && ok; code++) {
      uint32_t expected[NK_MAX_FOLD_LEN];
      size_t len = expanded_fold(cs, case_fold, code, expected);
      uint32_t actual[NK_MAX_FOLD_LEN];
      size_t n = nk_encoding_fold(unit->encoding, unit->mode, case_fold, code, actual);
      ok = CHECK(
        n == len && memcmp(actual, expected, len * sizeof(uint32_t)) == 0,
        "%s: fold of 0x%X (mode %d, locale %d)",
        unit->name,
        code,
        case_fold.kind,
        case_fold.locale
      );
      if (len != 1 || expected[0] != code) {
        expanded_folds_add(&folds, code, expected, len);
      }
    }

    each_fold_check_t check = {.expected = &folds, .next = 0, .ok = ok, .name = unit->name};
    ink_charset_unicode_form_each_fold(cs, case_fold, check_each_fold_visit, &check);
    if (check.ok) {
      CHECK_EQ(check.next, folds.count, "%s: the codes of each_fold", unit->name);
    }

    qsort(folds.entries, folds.count, sizeof(expanded_fold_t), compare_expanded_folds);
    for (uint32_t code = 0; code <= 0x10FFFF && ok; code++) {
      ok = check_expanded_unfold(unit, case_fold, &folds, &code, 1, false) &&
           check_expanded_unfold(unit, case_fold, &folds, &code, 1, true);
    }
    for (size_t i = 0; i < folds.count && ok; i++) {
      const expanded_fold_t* e = &folds.entries[i];
      ok = e->len == 1 || (check_expanded_unfold(unit, case_fold, &folds, e->to, e->len, false) &&
                           check_expanded_unfold(unit, case_fold, &folds, e->to, e->len, true));
    }
    free(folds.entries);
  }

  for (uint32_t code = 0; code <= 0x10FFFF; code++) {
    if (!test_check_constant_start_code(unit, code)) {
      break;
    }
  }
}

static const nk_encoding_t* const carrier_encodings[] = {
  &nk_encoding_sjis_docomo,
  &nk_encoding_sjis_kddi,
  &nk_encoding_sjis_softbank,
  &nk_encoding_stateless_iso_2022_jp_kddi,
  &nk_encoding_utf8_docomo,
  &nk_encoding_utf8_kddi,
  &nk_encoding_utf8_softbank,
};

static bool carrier_charset(const ink_charset_t* cs) {
  for (size_t i = 0; i < sizeof(carrier_encodings) / sizeof(carrier_encodings[0]); i++) {
    if (charset_of(carrier_encodings[i], NK_CHARSET_CONSISTENT) == cs) {
      return true;
    }
  }
  return false;
}

static void test_sequences_without_case(const void* arg) {
  const charset_unit_t* unit = arg;
  const ink_charset_t* cs = charset_of(unit->encoding, unit->mode);
  CHECK(cs->sequence_count > 0, "%s: no sequences", unit->name);
  for (size_t s = 0; s < cs->sequence_count; s++) {
    uint32_t code = cs->sequence_codes[s];
    const uint32_t* chars = cs->sequence_chars[s];
    for (size_t i = 0; i < INK_CHARSET_SEQUENCE_MAX_CHARS && chars[i] != 0; i++) {
      CHECK(!unicode_cased(chars[i]), "%s: 0x%X maps to U+%04X, which has case", unit->name, code, chars[i]);
    }
    uint32_t folded[NK_MAX_FOLD_LEN];
    size_t n = nk_encoding_fold(unit->encoding, unit->mode, nk_case_fold_default(), code, folded);
    CHECK(n == 1 && folded[0] == code, "%s: fold of 0x%X", unit->name, code);
  }
}

// ============================================================================
//
// Uppercase or titlecase in the versions of Unicode
//
// ============================================================================

// The older versions differ only by the uppercase letters added since; a change of
// the property of an assigned code in a new version of Unicode breaks this.
static void test_upper_or_titlecase(const void* arg) {
  (void)arg;
  static const uint32_t versions[] = {0, 0x0F0000, 0x0F0100, 0x100000, 0x110000, NK_UNICODE_VERSION, 0xFFFFFF};
  for (uint32_t code = 0; code < 0x110000; code++) {
    bool latest =
      nk_encoding_has(&nk_encoding_utf_8, NK_CHARSET_COMPAT, code, NK_CHAR_PROP_UPPER) ||
      nk_encoding_has(&nk_encoding_utf_8, NK_CHARSET_COMPAT, code, NK_CHAR_PROP_GENERAL_CATEGORY_TITLECASE_LETTER);
    if (!CHECK_EQ(ink_unicode_is_upper_or_titlecase(code, NK_UNICODE_VERSION), latest, "U+%04X: latest", code)) {
      return;
    }
    for (size_t i = 0; i < sizeof(versions) / sizeof(versions[0]); i++) {
      bool older = ink_unicode_is_upper_or_titlecase(code, versions[i]);
      if (!CHECK(!older || latest, "U+%04X: true in version 0x%06X but not in the latest", code, versions[i])) {
        return;
      }
    }
  }
}

// ============================================================================
//
// Registration
//
// ============================================================================

static void test_alphabets_cached(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "encoding_cache_new")) {
    return;
  }
  static const uint32_t key[] = {4, 9};
  static const uint32_t classes[] = {2, 0, 0, 0x30, 1, 0x3A, 0};
  static const uint32_t other_classes[] = {1, 0, 0};
  const uint32_t* found = NULL;
  size_t len = 1;
  CHECK_EQ(ink_encoding_cached_alphabet(&nk_encoding_utf_8, cache, key, 2, &found, &len), NK_SUCCESS, "none kept");
  CHECK_EQ(len, 0, "the classes of none");
  CHECK_EQ(ink_encoding_cache_alphabet(&nk_encoding_utf_8, cache, key, 2, classes, 7), NK_SUCCESS, "keep");
  CHECK_EQ(ink_encoding_cache_alphabet(&nk_encoding_utf_8, cache, key, 2, other_classes, 3), NK_SUCCESS, "keep again");
  CHECK_EQ(ink_encoding_cached_alphabet(&nk_encoding_utf_8, cache, key, 2, &found, &len), NK_SUCCESS, "kept");
  if (CHECK_EQ(len, 7, "the classes kept first")) {
    CHECK(memcmp(found, classes, sizeof(classes)) == 0, "a copy of the classes");
  }
  CHECK_EQ(ink_encoding_cached_alphabet(&nk_encoding_utf_8, cache, key, 1, &found, &len), NK_SUCCESS, "a shorter key");
  CHECK_EQ(len, 0, "the classes of a shorter key");
  CHECK_EQ(
    ink_encoding_cached_alphabet(&nk_encoding_euc_jp, cache, key, 2, &found, &len),
    NK_SUCCESS,
    "another encoding"
  );
  CHECK_EQ(len, 0, "the classes of another encoding");
  CHECK_EQ(
    ink_encoding_cache_alphabet(&nk_encoding_utf_8, cache, NULL, 0, other_classes, 3),
    NK_SUCCESS,
    "keep no key"
  );
  CHECK_EQ(ink_encoding_cached_alphabet(&nk_encoding_utf_8, cache, NULL, 0, &found, &len), NK_SUCCESS, "no key");
  CHECK_EQ(len, 3, "the classes of no key");
  nk_encoding_cache_free(cache);
}

static void check_ranges_without_cache(nk_encoding_cache_t* cache, const nk_encoding_t* enc, nk_charset_mode_t m) {
  static const nk_char_prop_t props[] = {NK_CHAR_PROP_ALPHA, NK_CHAR_PROP_WORD, NK_CHAR_PROP_SCRIPT_GREEK};
  for (size_t i = 0; i < sizeof(props) / sizeof(props[0]); i++) {
    nk_code_ranges_t cached;
    nk_code_ranges_t own;
    nk_error_t err = nk_encoding_prop_ranges(enc, m, props[i], cache, &cached);
    CHECK_EQ(nk_encoding_prop_ranges(enc, m, props[i], NULL, &own), err, "prop_ranges %u", props[i]);
    bool derived = nk_encoding_prop_kind(enc, m, props[i]) == NK_PROP_DERIVED;
    CHECK(
      err != NK_SUCCESS ||
        (own.len == cached.len && memcmp(own.ranges, cached.ranges, own.len * sizeof(nk_code_range_t)) == 0 &&
         (own.cap > 0) == derived && cached.cap == 0),
      "prop_ranges %u without a cache",
      props[i]
    );
    nk_code_ranges_free(&own);
    nk_code_ranges_free(&cached);
  }
}

static void
check_fold_classes_without_cache(nk_encoding_cache_t* cache, const nk_encoding_t* enc, nk_charset_mode_t m) {
  for (size_t i = 0; i < sizeof(CASE_FOLDS) / sizeof(CASE_FOLDS[0]); i += 3) {
    nk_fold_classes_t cached;
    nk_fold_classes_t own;
    if (
      !CHECK_EQ(nk_encoding_fold_classes(enc, m, CASE_FOLDS[i], cache, &cached), NK_SUCCESS, "fold_classes") ||
      !CHECK_EQ(nk_encoding_fold_classes(enc, m, CASE_FOLDS[i], NULL, &own), NK_SUCCESS, "fold_classes without a cache")
    ) {
      continue;
    }
    CHECK(
      own.len == cached.len && own.elements != NULL &&
        memcmp(own.elements, cached.elements, own.len * sizeof(uint32_t)) == 0 && (own.cap > 0) == (own.len > 0) &&
        cached.cap == 0,
      "fold_classes(%u) without a cache",
      case_fold_id(CASE_FOLDS[i])
    );
    for (size_t j = 0; j < own.len; j++) {
      for (uint32_t code = own.elements[j]; code <= own.elements[j] + 1; code++) {
        bool expected = false;
        bool got = !expected;
        CHECK_EQ(nk_encoding_folded_from_others(enc, m, CASE_FOLDS[i], cache, code, &expected), NK_SUCCESS, "cached");
        CHECK_EQ(nk_encoding_folded_from_others(enc, m, CASE_FOLDS[i], NULL, code, &got), NK_SUCCESS, "own");
        CHECK(got == expected, "folded_from_others(%u) of %X without a cache", case_fold_id(CASE_FOLDS[i]), code);
      }
    }
    nk_fold_classes_free(&own);
    nk_fold_classes_free(&cached);
  }
}

static void test_without_cache(const void* arg) {
  (void)arg;
  static const struct {
    const nk_encoding_t* enc;
    nk_charset_mode_t m;
  } units[] = {
    {&nk_encoding_utf_8, NK_CHARSET_COMPAT},
    {&nk_encoding_us_ascii, NK_CHARSET_CONSISTENT},
    {&nk_encoding_shift_jis, NK_CHARSET_CONSISTENT},
    {&nk_encoding_euc_jp, NK_CHARSET_COMPAT},
  };
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "encoding_cache_new")) {
    return;
  }
  for (size_t i = 0; i < sizeof(units) / sizeof(units[0]); i++) {
    check_ranges_without_cache(cache, units[i].enc, units[i].m);
    check_fold_classes_without_cache(cache, units[i].enc, units[i].m);
  }
  nk_encoding_cache_free(cache);
}

void charset_invariants_register(test_add_fn_t add) {
  const charset_unit_t* collected;
  test_charset_units(&collected);
  char name[160];
  for (size_t i = 0; i < unit_count; i++) {
    snprintf(name, sizeof(name), "charset/props/%.96s", units[i].name);
    add(name, test_props, &units[i]);
  }
  for (size_t i = 0; i < unit_count; i++) {
    snprintf(name, sizeof(name), "charset/prop_ranges_sorted_and_apart/%.96s", units[i].name);
    add(name, test_prop_ranges_sorted_and_apart, &units[i]);
  }
  add("charset/props_shared_cache", test_props_shared_cache, NULL);
  for (size_t i = 0; i < unit_count; i++) {
    snprintf(name, sizeof(name), "charset/fold/%.96s", units[i].name);
    add(name, test_fold, &units[i]);
  }
  add("charset/fold_classes_cache", test_fold_classes_cache, NULL);
  add("charset/alphabets_cached", test_alphabets_cached, NULL);
  add("charset/without_cache", test_without_cache, NULL);
  for (size_t i = 0; i < unit_count; i++) {
    snprintf(name, sizeof(name), "charset/case_map_code/%.96s", units[i].name);
    add(name, test_case_map_code, &units[i]);
  }
  add("charset/upper_or_titlecase", test_upper_or_titlecase, NULL);
  for (size_t i = 0; i < unit_count; i++) {
    snprintf(name, sizeof(name), "charset/constant_start/%.96s", units[i].name);
    add(name, test_constant_start, &units[i]);
  }
  add("charset/prism_encodings", test_prism_encodings, NULL);
  for (size_t i = 0; i < unit_count; i++) {
    const ink_charset_t* cs = charset_of(units[i].encoding, units[i].mode);
    if (cs->kind == INK_CHARSET_KIND_MAPPED && cs->linear_form == INK_CHARSET_LINEAR_UNICODE) {
      snprintf(name, sizeof(name), "charset/unicode_form/%.96s", units[i].name);
      add(name, test_unicode_form, &units[i]);
    }
  }
  for (size_t i = 0; i < unit_count; i++) {
    if (carrier_charset(charset_of(units[i].encoding, units[i].mode))) {
      snprintf(name, sizeof(name), "charset/sequences_without_case/%.96s", units[i].name);
      add(name, test_sequences_without_case, &units[i]);
    }
  }
}
