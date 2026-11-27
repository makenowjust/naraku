/**
 * Invariants of the properties of strings (`nk_encoding_string_prop_strings`),
 * for every encoding in both modes:
 *
 * - Availability: an error exactly in the compat mode of an encoding that is
 *   not of Unicode codes, and for a number that is not a property of strings.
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

#include <internal/naraku_charset_internal.h>

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static const char* const PART_NAMES[NK_MAX_STRING_PROP + 1] = {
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
  CHECK(err == NK_SUCCESS, "UTF-8 %s: %d", PART_NAMES[p], (int)err);
  return list;
}

// The form of a list: the strings fill `size` exactly, every code is valid,
// and (for a part) the strings are sorted without duplicates.
static void check_form(const char* name, nk_string_prop_t p, const nk_strings_t* list, const test_codes_t* valid) {
  if (!CHECK(list->data != NULL, "%s %s: no data", name, PART_NAMES[p])) {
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
          PART_NAMES[p],
          len,
          i
        )) {
      return;
    }
    const uint32_t* codes = &list->data[i + 1];
    for (size_t k = 0; k < len; k++) {
      CHECK(test_codes_contain(valid, codes[k]), "%s %s: an invalid code %X", name, PART_NAMES[p], codes[k]);
    }
    if (p != NK_STRING_PROP_RGI_EMOJI && previous != NULL) {
      CHECK(
        compare_codes(previous + 1, previous[0], codes, len) < 0,
        "%s %s: the string at %zu is not after the one before it",
        name,
        PART_NAMES[p],
        i
      );
    }
    previous = &list->data[i];
    count++;
    i += 1 + len;
  }
  CHECK(count == list->count, "%s %s: %zu strings, count %zu", name, PART_NAMES[p], count, list->count);
}

// The union is the parts one after another.
static void check_union(const char* name, const nk_strings_t lists[NK_MAX_STRING_PROP + 1]) {
  const nk_strings_t* all = &lists[NK_STRING_PROP_RGI_EMOJI];
  size_t count = 0;
  size_t size = 0;
  for (nk_string_prop_t p = 0; p < NK_STRING_PROP_RGI_EMOJI; p++) {
    if (lists[p].size > 0) {
      CHECK(
        all->data + size == lists[p].data ||
          (size + lists[p].size <= all->size &&
           memcmp(all->data + size, lists[p].data, lists[p].size * sizeof(uint32_t)) == 0),
        "%s: %s is not in the union at %zu",
        name,
        PART_NAMES[p],
        size
      );
    }
    count += lists[p].count;
    size += lists[p].size;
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
  const nk_strings_t lists[NK_MAX_STRING_PROP + 1]
) {
  // The number of the codes of each character (a code mapped to a string has none).
  uint16_t* codes_of = test_xcalloc(0x110000, sizeof(uint16_t));
  for (size_t i = 0; i < valid->count; i++) {
    uint32_t u = ink_charset_mapped_case_unicode(cs, valid->codes[i]);
    if (u != INK_CHARSET_UNMAPPED && u < 0x110000 && codes_of[u] < UINT16_MAX) {
      codes_of[u]++;
    }
  }

  for (nk_string_prop_t p = 0; p < NK_STRING_PROP_RGI_EMOJI; p++) {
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
    const nk_strings_t* list = &lists[p];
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
        CHECK(found, "%s %s: the code %X maps to no string of the part", name, PART_NAMES[p], codes[0]);
        continue;
      }
      if (!CHECK(len <= 16, "%s %s: a string of %zu codes", name, PART_NAMES[p], len)) {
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
        PART_NAMES[p],
        i
      );
      mapped++;
    }
    CHECK(
      mapped == expected,
      "%s %s: %llu strings of characters with codes, %llu expected",
      name,
      PART_NAMES[p],
      (unsigned long long)mapped,
      (unsigned long long)expected
    );
    free(ix.offsets);
  }
  free(codes_of);
}

static void test_strings(const void* arg) {
  const test_encoding_t* te = arg;
  const nk_encoding_t* enc = te->encoding;
  bool unicode_codes = (nk_scheme_info(enc->scheme)->flags & NK_SCHEME_FLAG_UNICODE_CODES) != 0;
  const test_codes_t* valid = test_valid_codes(enc->scheme);
  for (int mi = 0; mi < 2; mi++) {
    nk_charset_mode_t m = (nk_charset_mode_t)mi;
    char name[128];
    snprintf(name, sizeof(name), "%s (%s)", te->name, m == NK_CHARSET_COMPAT ? "compat" : "consistent");

    nk_strings_t lists[NK_MAX_STRING_PROP + 1];
    bool available = unicode_codes || m == NK_CHARSET_CONSISTENT;
    bool ok = true;
    for (nk_string_prop_t p = 0; p <= NK_MAX_STRING_PROP; p++) {
      nk_error_t err = nk_encoding_string_prop_strings(enc, m, p, &lists[p]);
      if (available) {
        ok = CHECK(err == NK_SUCCESS, "%s %s: %d", name, PART_NAMES[p], (int)err) && ok;
      } else {
        CHECK(
          err == NK_ERR_UNSUPPORTED_CHAR_PROPERTY,
          "%s %s: %d (unsupported expected)",
          name,
          PART_NAMES[p],
          (int)err
        );
        ok = false;
      }
    }
    nk_strings_t dummy;
    CHECK(
      nk_encoding_string_prop_strings(enc, m, NK_MAX_STRING_PROP + 1, &dummy) == NK_ERR_UNSUPPORTED_CHAR_PROPERTY,
      "%s: a number that is not a property of strings",
      name
    );
    if (!ok) {
      continue;
    }

    for (nk_string_prop_t p = 0; p <= NK_MAX_STRING_PROP; p++) {
      check_form(name, p, &lists[p], valid);
    }
    check_union(name, lists);

    const ink_charset_t* cs = m == NK_CHARSET_COMPAT ? enc->compat_charset : enc->consistent_charset;
    if (unicode_codes) {
      for (nk_string_prop_t p = 0; p <= NK_MAX_STRING_PROP; p++) {
        nk_strings_t uni = unicode_strings(p);
        CHECK(
          lists[p].count == uni.count && lists[p].size == uni.size &&
            memcmp(lists[p].data, uni.data, uni.size * sizeof(uint32_t)) == 0,
          "%s %s: not the strings of UTF-8",
          name,
          PART_NAMES[p]
        );
      }
    } else if (cs->kind == INK_CHARSET_KIND_MAPPED) {
      check_mapped(name, cs, valid, lists);
    } else {
      // The Unicode charset limited to ASCII: no string of emoji fits.
      CHECK(lists[NK_STRING_PROP_RGI_EMOJI].count == 0, "%s: strings in a charset of ASCII", name);
    }
  }
}

void string_props_invariants_register(test_add_fn_t add) {
  char name[160];
  for (size_t i = 0; i < test_encoding_count; i++) {
    snprintf(name, sizeof(name), "string_props/%.96s", test_encodings[i].name);
    add(name, test_strings, &test_encodings[i]);
  }
}
