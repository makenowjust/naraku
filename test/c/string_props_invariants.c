/**
 * Invariants of the properties of strings (`nk_encoding_string_prop_kind`,
 * `nk_encoding_string_prop_strings` and `nk_encoding_string_prop_strings_cached`),
 * for every encoding in both modes:
 *
 * - Availability: an error exactly in the compat mode of an encoding that is
 *   not of Unicode codes, and for a number that is not a property of strings.
 * - Kinds: the strings are built into a cache (`NK_PROP_DERIVED`) exactly in
 *   the mapped charsets of Unicode codes (the consistent charsets of the
 *   carriers' UTF-8), where `nk_encoding_string_prop_strings` refuses them;
 *   the others are static, and the cached function gives the same static
 *   data. A cached call gives the same strings again, and a cache with the
 *   strings of other encodings too gives the same strings.
 * - Ranges: the numbers of the properties of characters and of strings are
 *   apart; the functions of the properties of characters answer a property of
 *   strings as a property that no charset has, and
 *   `nk_encoding_string_prop_strings` refuses a property of characters.
 * - Form: the strings fill `size` elements exactly, as `count` strings of at
 *   least one code each; every code is a valid code of the scheme; each part
 *   is sorted (by the codes, a prefix first) without duplicates; the union
 *   (`NK_STRING_PROP_RGI_EMOJI`) is the parts one after another.
 * - Unicode: an encoding of Unicode codes has the strings of UTF-8.
 * - Mapped charsets: a string of several codes, or of one code with a Unicode
 *   character, maps to a string of the same part in Unicode; a code mapped to
 *   a string (whose table has its first character) is the first character of
 *   a string of the part of at least two characters. Every string of Unicode
 *   is there as many times as the strings of codes that map to it (the
 *   product of the numbers of the codes of its characters, counted over the
 *   valid codes of the scheme).
 */

#include "test_support.h"

#include <naraku/internal/charset.h>

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

// The number of the properties of strings, and the index of each in the arrays.
#define STRING_PROP_COUNT (NK_MAX_STRING_PROP - NK_MIN_STRING_PROP + 1)
#define INDEX(p) ((p) - NK_MIN_STRING_PROP)

static const char* const PART_NAMES[STRING_PROP_COUNT] = {
  "Basic_Emoji",
  "Emoji_Keycap_Sequence",
  "RGI_Emoji_Modifier_Sequence",
  "RGI_Emoji_Flag_Sequence",
  "RGI_Emoji_Tag_Sequence",
  "RGI_Emoji_ZWJ_Sequence",
  "RGI_Emoji",
};

// The offsets of the strings of a list (each at its length), for a binary search.
typedef struct {
  const uint32_t* data;
  size_t count;
  size_t* offsets;
} indexed_strings_t;

static indexed_strings_t index_strings(const nk_strings_t* list) {
  indexed_strings_t ix = {list->data, list->count, test_xmalloc((list->count + 1) * sizeof(size_t))};
  size_t n = 0;
  for (size_t i = 0; i < list->size && n < list->count; i += 1 + list->data[i]) {
    ix.offsets[n++] = i;
  }
  ix.count = n;
  return ix;
}

// Compares two strings of codes (a prefix first).
static int compare_codes(const uint32_t* a, size_t a_len, const uint32_t* b, size_t b_len) {
  size_t len = a_len < b_len ? a_len : b_len;
  for (size_t k = 0; k < len; k++) {
    if (a[k] != b[k]) {
      return a[k] < b[k] ? -1 : 1;
    }
  }
  return (a_len > b_len) - (a_len < b_len);
}

static bool indexed_contains(const indexed_strings_t* ix, const uint32_t* codes, size_t len) {
  size_t lo = 0;
  size_t hi = ix->count;
  while (lo < hi) {
    size_t mid = lo + (hi - lo) / 2;
    const uint32_t* s = ix->data + ix->offsets[mid];
    int c = compare_codes(s + 1, s[0], codes, len);
    if (c < 0) {
      lo = mid + 1;
    } else if (c > 0) {
      hi = mid;
    } else {
      return true;
    }
  }
  return false;
}

static nk_strings_t unicode_strings(nk_string_prop_t p) {
  nk_strings_t list = {0, 0, NULL};
  nk_error_t err = nk_encoding_string_prop_strings(&nk_encoding_utf_8, NK_CHARSET_CONSISTENT, p, &list);
  CHECK(err == NK_SUCCESS, "UTF-8 %s: %d", PART_NAMES[INDEX(p)], (int)err);
  return list;
}

// The form of a list: the strings fill `size` exactly, every code is valid,
// and (for a part) the strings are sorted without duplicates.
static void check_form(const char* name, nk_string_prop_t p, const nk_strings_t* list, const test_codes_t* valid) {
  if (!CHECK(list->data != NULL, "%s %s: no data", name, PART_NAMES[INDEX(p)])) {
    return;
  }
  size_t count = 0;
  size_t i = 0;
  const uint32_t* previous = NULL;
  while (i < list->size) {
    size_t len = list->data[i];
    if (!CHECK(
          len >= 1 && i + 1 + len <= list->size,
          "%s %s: a string of %zu codes at %zu",
          name,
          PART_NAMES[INDEX(p)],
          len,
          i
        )) {
      return;
    }
    const uint32_t* codes = &list->data[i + 1];
    for (size_t k = 0; k < len; k++) {
      CHECK(test_codes_contain(valid, codes[k]), "%s %s: an invalid code %X", name, PART_NAMES[INDEX(p)], codes[k]);
    }
    if (p != NK_STRING_PROP_RGI_EMOJI && previous != NULL) {
      CHECK(
        compare_codes(previous + 1, previous[0], codes, len) < 0,
        "%s %s: the string at %zu is not after the one before it",
        name,
        PART_NAMES[INDEX(p)],
        i
      );
    }
    previous = &list->data[i];
    count++;
    i += 1 + len;
  }
  CHECK(count == list->count, "%s %s: %zu strings, count %zu", name, PART_NAMES[INDEX(p)], count, list->count);
}

// The union is the parts one after another.
static void check_union(const char* name, const nk_strings_t lists[STRING_PROP_COUNT]) {
  const nk_strings_t* all = &lists[INDEX(NK_STRING_PROP_RGI_EMOJI)];
  size_t count = 0;
  size_t size = 0;
  for (nk_string_prop_t p = NK_MIN_STRING_PROP; p < NK_STRING_PROP_RGI_EMOJI; p++) {
    if (lists[INDEX(p)].size > 0) {
      CHECK(
        all->data + size == lists[INDEX(p)].data ||
          (size + lists[INDEX(p)].size <= all->size &&
           memcmp(all->data + size, lists[INDEX(p)].data, lists[INDEX(p)].size * sizeof(uint32_t)) == 0),
        "%s: %s is not in the union at %zu",
        name,
        PART_NAMES[INDEX(p)],
        size
      );
    }
    count += lists[INDEX(p)].count;
    size += lists[INDEX(p)].size;
  }
  CHECK(
    count == all->count && size == all->size,
    "%s: the union has %zu strings (%zu of the parts)",
    name,
    all->count,
    count
  );
}

// The checks of a mapped charset against the strings of Unicode.
static void check_mapped(
  const char* name,
  const ink_charset_t* cs,
  const test_codes_t* valid,
  const nk_strings_t lists[STRING_PROP_COUNT]
) {
  // The number of the codes of each character (a code mapped to a string has none).
  uint16_t* codes_of = test_xcalloc(0x110000, sizeof(uint16_t));
  for (size_t i = 0; i < valid->count; i++) {
    uint32_t u = ink_charset_mapped_case_unicode(cs, valid->codes[i]);
    if (u != INK_CHARSET_UNMAPPED && u < 0x110000 && codes_of[u] < UINT16_MAX) {
      codes_of[u]++;
    }
  }

  for (nk_string_prop_t p = NK_MIN_STRING_PROP; p < NK_STRING_PROP_RGI_EMOJI; p++) {
    nk_strings_t uni = unicode_strings(p);
    indexed_strings_t ix = index_strings(&uni);
    // The strings of codes of Unicode strings, expected.
    uint64_t expected = 0;
    for (size_t k = 0; k < ix.count; k++) {
      const uint32_t* s = uni.data + ix.offsets[k];
      uint64_t product = 1;
      for (size_t c = 0; c < s[0]; c++) {
        product *= codes_of[s[1 + c]];
      }
      expected += product;
    }

    uint64_t mapped = 0;
    const nk_strings_t* list = &lists[INDEX(p)];
    uint32_t image[16];
    for (size_t i = 0; i < list->size; i += 1 + list->data[i]) {
      size_t len = list->data[i];
      const uint32_t* codes = &list->data[i + 1];
      if (len == 1 && ink_charset_mapped_case_unicode(cs, codes[0]) == INK_CHARSET_UNMAPPED) {
        // A code mapped to a string: its base character begins a longer string of the part.
        uint32_t base = ink_charset_mapped_to_unicode(cs, codes[0]);
        bool found = false;
        for (size_t k = 0; k < ix.count && !found; k++) {
          const uint32_t* s = uni.data + ix.offsets[k];
          found = s[0] >= 2 && s[1] == base;
        }
        CHECK(found, "%s %s: the code %X maps to no string of the part", name, PART_NAMES[INDEX(p)], codes[0]);
        continue;
      }
      if (!CHECK(len <= 16, "%s %s: a string of %zu codes", name, PART_NAMES[INDEX(p)], len)) {
        continue;
      }
      bool all_mapped = true;
      for (size_t k = 0; k < len; k++) {
        image[k] = ink_charset_mapped_case_unicode(cs, codes[k]);
        all_mapped = all_mapped && image[k] != INK_CHARSET_UNMAPPED;
      }
      CHECK(
        all_mapped && indexed_contains(&ix, image, len),
        "%s %s: the string at %zu does not map to a string of the part",
        name,
        PART_NAMES[INDEX(p)],
        i
      );
      mapped++;
    }
    CHECK(
      mapped == expected,
      "%s %s: %llu strings of characters with codes, %llu expected",
      name,
      PART_NAMES[INDEX(p)],
      (unsigned long long)mapped,
      (unsigned long long)expected
    );
    free(ix.offsets);
  }
  free(codes_of);
}

// A code of a character other than its code point, found over the valid codes.
typedef struct {
  uint32_t unicode;
  uint32_t code;
} other_code_t;

static int compare_list_strings(const void* a, const void* b) {
  const uint32_t* x = *(const uint32_t* const*)a;
  const uint32_t* y = *(const uint32_t* const*)b;
  return compare_codes(x + 1, x[0], y + 1, y[0]);
}

// The built strings of a mapped charset of Unicode codes against a brute-force
// expansion of the strings of Unicode: every combination of the codes of
// their characters, and the codes mapped to a whole string, sorted.
static void check_built(
  const char* name,
  const ink_charset_t* cs,
  const test_codes_t* valid,
  const nk_strings_t lists[STRING_PROP_COUNT]
) {
  other_code_t* others = test_xmalloc(valid->count * sizeof(other_code_t));
  size_t other_count = 0;
  uint32_t* sequence_codes = test_xmalloc(valid->count * sizeof(uint32_t));
  size_t sequence_count = 0;
  for (size_t i = 0; i < valid->count; i++) {
    uint32_t code = valid->codes[i];
    if (ink_charset_mapped_sequence_chars(cs, code) != NULL) {
      sequence_codes[sequence_count++] = code;
      continue;
    }
    uint32_t u = ink_charset_mapped_to_unicode(cs, code);
    if (u != INK_CHARSET_UNMAPPED && u != code) {
      others[other_count++] = (other_code_t){u, code};
    }
  }

  for (nk_string_prop_t p = NK_MIN_STRING_PROP; p < NK_STRING_PROP_RGI_EMOJI; p++) {
    nk_strings_t uni = unicode_strings(p);
    // The expanded strings, one after another, and pointers to them.
    size_t cap = 1024;
    size_t size = 0;
    uint32_t* data = test_xmalloc(cap * sizeof(uint32_t));
    size_t count = 0;
    for (size_t i = 0; i < uni.size; i += 1 + uni.data[i]) {
      uint32_t len = uni.data[i];
      const uint32_t* chars = &uni.data[i + 1];
      // The codes of each character.
      uint32_t codes[16][8];
      uint32_t counts[16];
      size_t combinations = 1;
      if (!CHECK(len <= 16, "%s %s: a string of %u characters", name, PART_NAMES[INDEX(p)], len)) {
        continue;
      }
      for (uint32_t k = 0; k < len; k++) {
        counts[k] = 0;
        if (
          ink_charset_mapped_to_unicode(cs, chars[k]) == chars[k] &&
          ink_charset_mapped_sequence_chars(cs, chars[k]) == NULL
        ) {
          codes[k][counts[k]++] = chars[k];
        }
        for (size_t o = 0; o < other_count && counts[k] < 8; o++) {
          if (others[o].unicode == chars[k]) {
            codes[k][counts[k]++] = others[o].code;
          }
        }
        combinations *= counts[k];
      }
      size_t extra = 0;
      for (size_t s = 0; s < sequence_count; s++) {
        const uint32_t* seq = ink_charset_mapped_sequence_chars(cs, sequence_codes[s]);
        uint32_t n = 0;
        while (n < INK_CHARSET_SEQUENCE_MAX_CHARS && seq[n] != 0) {
          n++;
        }
        extra += n == len && memcmp(seq, chars, len * sizeof(uint32_t)) == 0;
      }
      while (size + combinations * (1 + len) + 2 * extra > cap) {
        cap *= 2;
        data = test_xrealloc(data, cap * sizeof(uint32_t));
      }
      uint32_t choice[16] = {0};
      for (size_t c = 0; c < combinations; c++) {
        data[size++] = len;
        for (uint32_t k = 0; k < len; k++) {
          data[size++] = codes[k][choice[k]];
        }
        for (uint32_t k = len; k-- > 0;) {
          if (++choice[k] < counts[k]) {
            break;
          }
          choice[k] = 0;
        }
      }
      for (size_t s = 0; s < sequence_count; s++) {
        const uint32_t* seq = ink_charset_mapped_sequence_chars(cs, sequence_codes[s]);
        uint32_t n = 0;
        while (n < INK_CHARSET_SEQUENCE_MAX_CHARS && seq[n] != 0) {
          n++;
        }
        if (n == len && memcmp(seq, chars, len * sizeof(uint32_t)) == 0) {
          data[size++] = 1;
          data[size++] = sequence_codes[s];
        }
      }
    }
    for (size_t i = 0; i < size; i += 1 + data[i]) {
      count++;
    }
    const uint32_t** strings = test_xmalloc((count + 1) * sizeof(const uint32_t*));
    count = 0;
    for (size_t i = 0; i < size; i += 1 + data[i]) {
      strings[count++] = &data[i];
    }
    qsort(strings, count, sizeof(const uint32_t*), compare_list_strings);

    // The list has them in this order, each once.
    const nk_strings_t* list = &lists[INDEX(p)];
    size_t at = 0;
    size_t listed = 0;
    bool same = true;
    for (size_t k = 0; k < count && same; k++) {
      if (k > 0 && compare_list_strings(&strings[k - 1], &strings[k]) == 0) {
        continue;
      }
      const uint32_t* s = strings[k];
      same = at + 1 + s[0] <= list->size && memcmp(&list->data[at], s, (1 + s[0]) * sizeof(uint32_t)) == 0;
      at += 1 + s[0];
      listed++;
    }
    CHECK(
      same && at == list->size && listed == list->count,
      "%s %s: not the strings of Unicode with the codes of their characters (%zu of %zu strings)",
      name,
      PART_NAMES[INDEX(p)],
      listed,
      list->count
    );
    free(strings);
    free(data);
  }
  free(others);
  free(sequence_codes);
}

// The numbers of the properties of characters and of strings are apart, and
// each function refuses a number of the other kind: a property of strings is
// a property of characters that no charset has, and a property of characters
// (or a number between the ranges or above them) is not a property of strings.
static void check_out_of_range(const nk_encoding_t* enc, nk_charset_mode_t m, const char* name) {
  CHECK(NK_MAX_CHAR_PROP < NK_MIN_STRING_PROP, "the ranges of the numbers overlap");
  static const uint32_t codes[] = {0x00, 0x30, 0x41, 0x61, 0x7F, 0xA9, 0x1F600};
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  for (nk_string_prop_t p = NK_MIN_STRING_PROP; p <= NK_MAX_STRING_PROP; p++) {
    CHECK(
      nk_encoding_prop_kind(enc, m, p) == NK_PROP_UNSUPPORTED,
      "%s: the kind of the property of characters %u",
      name,
      p
    );
    nk_ranges_t ranges;
    CHECK(
      nk_encoding_prop_ranges(enc, m, p, &ranges) == NK_ERR_UNSUPPORTED_CHAR_PROPERTY,
      "%s: the ranges of the property of characters %u",
      name,
      p
    );
    CHECK(
      cache != NULL && nk_encoding_prop_ranges_cached(enc, m, p, cache, &ranges) == NK_ERR_UNSUPPORTED_CHAR_PROPERTY,
      "%s: the derived ranges of the property of characters %u",
      name,
      p
    );
    for (size_t i = 0; i < sizeof(codes) / sizeof(codes[0]); i++) {
      CHECK(!nk_encoding_has(enc, m, codes[i], p), "%s: %X has the property of characters %u", name, codes[i], p);
    }
  }
  nk_encoding_cache_free(cache);

  nk_strings_t list;
  cache = nk_encoding_cache_new();
  for (nk_char_prop_t c = NK_MIN_CHAR_PROP; c <= NK_MAX_CHAR_PROP; c++) {
    CHECK(
      nk_encoding_string_prop_kind(enc, m, c) == NK_PROP_UNSUPPORTED &&
        nk_encoding_string_prop_strings(enc, m, c, &list) == NK_ERR_UNSUPPORTED_CHAR_PROPERTY && cache != NULL &&
        nk_encoding_string_prop_strings_cached(enc, m, c, cache, &list) == NK_ERR_UNSUPPORTED_CHAR_PROPERTY,
      "%s: the strings of the property of strings %u",
      name,
      c
    );
  }
  static const uint32_t others[] = {NK_MAX_CHAR_PROP + 1, NK_MIN_STRING_PROP - 1, NK_MAX_STRING_PROP + 1, UINT32_MAX};
  for (size_t i = 0; i < sizeof(others) / sizeof(others[0]); i++) {
    CHECK(
      nk_encoding_string_prop_kind(enc, m, others[i]) == NK_PROP_UNSUPPORTED &&
        nk_encoding_string_prop_strings(enc, m, others[i], &list) == NK_ERR_UNSUPPORTED_CHAR_PROPERTY &&
        cache != NULL &&
        nk_encoding_string_prop_strings_cached(enc, m, others[i], cache, &list) == NK_ERR_UNSUPPORTED_CHAR_PROPERTY,
      "%s: the strings of the property of strings %u",
      name,
      others[i]
    );
  }
  nk_encoding_cache_free(cache);
}

static void test_strings(const void* arg) {
  const test_encoding_t* te = arg;
  const nk_encoding_t* enc = te->encoding;
  bool unicode_codes = (nk_scheme_info(enc->scheme)->flags & NK_SCHEME_FLAG_UNICODE_CODES) != 0;
  const test_codes_t* valid = test_valid_codes(enc->scheme);
  // A cache with the strings of the other encodings too.
  nk_encoding_cache_t* shared_cache = nk_encoding_cache_new();
  if (!CHECK(shared_cache != NULL, "encoding_cache_new")) {
    return;
  }
  static const nk_encoding_t* const others[] = {
    &nk_encoding_utf_8,
    &nk_encoding_utf8_docomo,
    &nk_encoding_utf8_kddi,
    &nk_encoding_utf8_softbank,
  };
  for (size_t i = 0; i < sizeof(others) / sizeof(others[0]); i++) {
    nk_strings_t list;
    if (others[i] != enc) {
      CHECK(
        nk_encoding_string_prop_strings_cached(
          others[i],
          NK_CHARSET_CONSISTENT,
          NK_STRING_PROP_RGI_EMOJI,
          shared_cache,
          &list
        ) == NK_SUCCESS,
        "the strings of another encoding"
      );
    }
  }
  for (int mi = 0; mi < 2; mi++) {
    nk_charset_mode_t m = (nk_charset_mode_t)mi;
    char name[128];
    snprintf(name, sizeof(name), "%s (%s)", te->name, m == NK_CHARSET_COMPAT ? "compat" : "consistent");

    const ink_charset_t* cs = m == NK_CHARSET_COMPAT ? enc->compat_charset : enc->consistent_charset;
    nk_strings_t lists[STRING_PROP_COUNT];
    bool available = unicode_codes || m == NK_CHARSET_CONSISTENT;
    bool built = available && cs->kind == INK_CHARSET_KIND_MAPPED && cs->unicode_codes;
    nk_prop_kind_t expected_kind = !available ? NK_PROP_UNSUPPORTED : built ? NK_PROP_DERIVED : NK_PROP_STATIC;
    bool ok = true;
    nk_encoding_cache_t* cache = nk_encoding_cache_new();
    if (!CHECK(cache != NULL, "encoding_cache_new")) {
      break;
    }
    for (nk_string_prop_t p = NK_MIN_STRING_PROP; p <= NK_MAX_STRING_PROP; p++) {
      nk_prop_kind_t kind = nk_encoding_string_prop_kind(enc, m, p);
      CHECK(
        kind == expected_kind,
        "%s %s: kind %d (%d expected)",
        name,
        PART_NAMES[INDEX(p)],
        (int)kind,
        (int)expected_kind
      );
      nk_strings_t plain = {0, 0, NULL};
      nk_error_t plain_err = nk_encoding_string_prop_strings(enc, m, p, &plain);
      nk_error_t err = nk_encoding_string_prop_strings_cached(enc, m, p, cache, &lists[INDEX(p)]);
      CHECK(
        plain_err == (expected_kind == NK_PROP_STATIC ? NK_SUCCESS : NK_ERR_UNSUPPORTED_CHAR_PROPERTY),
        "%s %s: %d without a cache",
        name,
        PART_NAMES[INDEX(p)],
        (int)plain_err
      );
      if (!available) {
        CHECK(
          err == NK_ERR_UNSUPPORTED_CHAR_PROPERTY,
          "%s %s: %d (unsupported expected)",
          name,
          PART_NAMES[INDEX(p)],
          (int)err
        );
        ok = false;
        continue;
      }
      if (!CHECK(err == NK_SUCCESS, "%s %s: %d", name, PART_NAMES[INDEX(p)], (int)err)) {
        ok = false;
        continue;
      }
      const nk_strings_t* got = &lists[INDEX(p)];
      // The static strings are the same with the cache.
      if (plain_err == NK_SUCCESS) {
        CHECK(
          plain.data == got->data && plain.count == got->count && plain.size == got->size,
          "%s %s: other strings with a cache",
          name,
          PART_NAMES[INDEX(p)]
        );
      }
      // A cached call gives the same strings again.
      nk_strings_t again = {0, 0, NULL};
      CHECK(
        nk_encoding_string_prop_strings_cached(enc, m, p, cache, &again) == NK_SUCCESS && again.data == got->data &&
          again.count == got->count && again.size == got->size,
        "%s %s: other strings from the cache",
        name,
        PART_NAMES[INDEX(p)]
      );
      // A cache with the strings of other encodings has the same strings.
      nk_strings_t shared = {0, 0, NULL};
      CHECK(
        nk_encoding_string_prop_strings_cached(enc, m, p, shared_cache, &shared) == NK_SUCCESS &&
          shared.count == got->count && shared.size == got->size &&
          memcmp(shared.data, got->data, got->size * sizeof(uint32_t)) == 0,
        "%s %s: other strings from the shared cache",
        name,
        PART_NAMES[INDEX(p)]
      );
    }
    check_out_of_range(enc, m, name);
    if (!ok) {
      nk_encoding_cache_free(cache);
      continue;
    }

    for (nk_string_prop_t p = NK_MIN_STRING_PROP; p <= NK_MAX_STRING_PROP; p++) {
      check_form(name, p, &lists[INDEX(p)], valid);
    }
    check_union(name, lists);

    if (cs->kind == INK_CHARSET_KIND_MAPPED) {
      // With Unicode codes too (the carriers' UTF-8): their emoji are more codes of the characters.
      check_mapped(name, cs, valid, lists);
      if (built) {
        check_built(name, cs, valid, lists);
      }
    } else if (unicode_codes) {
      for (nk_string_prop_t p = NK_MIN_STRING_PROP; p <= NK_MAX_STRING_PROP; p++) {
        nk_strings_t uni = unicode_strings(p);
        CHECK(
          lists[INDEX(p)].count == uni.count && lists[INDEX(p)].size == uni.size &&
            memcmp(lists[INDEX(p)].data, uni.data, uni.size * sizeof(uint32_t)) == 0,
          "%s %s: not the strings of UTF-8",
          name,
          PART_NAMES[INDEX(p)]
        );
      }
    } else {
      // The Unicode charset limited to ASCII: no string of emoji fits.
      CHECK(lists[INDEX(NK_STRING_PROP_RGI_EMOJI)].count == 0, "%s: strings in a charset of ASCII", name);
    }
    nk_encoding_cache_free(cache);
  }
  nk_encoding_cache_free(shared_cache);
}

void string_props_invariants_register(test_add_fn_t add) {
  char name[160];
  for (size_t i = 0; i < test_encoding_count; i++) {
    snprintf(name, sizeof(name), "string_props/%.96s", test_encodings[i].name);
    add(name, test_strings, &test_encodings[i]);
  }
}
