/**
 * The lookup of the names of the characters (`nk_encoding_char_name_lookup`),
 * against the table it uses (src/encoding/generated/char_names_unicode.gen.h;
 * every name of the UCD is checked by test/cases/char_names_ucd.txt):
 *
 * - Every name of the table, written loosely (other cases, `_` and white
 *   space for the spaces, no spaces, white space around it, spaces for the
 *   medial hyphens), is the same character or named sequence; without a
 *   hyphen that is not medial, it is not (`TIBETAN LETTER -A` is not
 *   `TIBETAN LETTER A`). The hyphen of U+1180 is not medial for the lookup.
 * - A name changed by a character (replaced, removed, added) is found
 *   exactly when its key is the key of a name, by a binary search in the
 *   sorted keys of the names of the table and the names derived by rule
 *   (another way than the hash of the lookup), with the key made by the
 *   rule of UAX44-LM2 written here.
 * - Every code of the ranges of the names of a prefix and a code is found by
 *   its name, and the codes around the ranges are not.
 * - The code of a character in a mapped charset: of the codes mapped to it,
 *   the first in the order of the encoder (out of every slot first, then the
 *   slots, then the smaller code), and not a code mapped to a sequence.
 */

#include "test_support.h"

#include <internal/naraku_charset_internal.h>

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "../../src/encoding/generated/char_names_unicode.gen.h"

#define NAME_MAX 160

// ============================================================================
//
// The names of the table
//
// ============================================================================

// The name of `record` as it is written (the words of its phrase separated by
// spaces), into `out` (NAME_MAX bytes); returns its length.
static size_t record_name(uint32_t record, char* out) {
  const uint8_t* phrase = CHAR_NAME_PHRASES + CHAR_NAME_RECORD_BLOCKS[record / CHAR_NAME_RECORD_BLOCK];
  for (uint32_t i = record % CHAR_NAME_RECORD_BLOCK; i > 0; i--) {
    phrase += 1 + phrase[0];
  }
  size_t len = 0;
  for (const uint8_t* p = phrase + 1; p < phrase + 1 + phrase[0];) {
    uint32_t id = *p++;
    if (id >= CHAR_NAME_ONE_BYTE_WORDS) {
      id = CHAR_NAME_ONE_BYTE_WORDS + (((id - CHAR_NAME_ONE_BYTE_WORDS) << 8) | *p++);
    }
    const uint8_t* word = CHAR_NAME_LEXICON + CHAR_NAME_WORD_BLOCKS[id / CHAR_NAME_WORD_BLOCK];
    for (uint32_t i = id % CHAR_NAME_WORD_BLOCK; i > 0; i--) {
      while ((*word++ & 0x80) == 0) {}
    }
    if (len > 0) {
      out[len++] = ' ';
    }
    do {
      out[len++] = (char)(*word & 0x7F);
    } while ((*word++ & 0x80) == 0);
  }
  out[len] = '\0';
  return len;
}

static bool is_alnum(char c) {
  return (c >= '0' && c <= '9') || (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z');
}

static bool is_white_space(char c) {
  return c == ' ' || (c >= '\t' && c <= '\r');
}

// The key of a name by UAX44-LM2, as its rule reads: remove the medial
// hyphens (between two letters or digits, as written), except the hyphen of
// U+1180 (`keep_medial_hyphens` for its name; for a name written as the name
// of U+1180, with a medial hyphen removed at its place), then white space and
// `_`, then lowercase. Returns false for a name with another character.
static bool reference_key(const char* name, size_t n, bool keep_medial_hyphens, char* out, size_t* out_len) {
  char without_hyphens[NAME_MAX * 4];
  size_t hyphen_at[NAME_MAX * 4];
  size_t len = 0;
  size_t hyphens = 0;
  for (size_t i = 0; i < n; i++) {
    char c = name[i];
    if (c == '-' && !keep_medial_hyphens && i > 0 && i + 1 < n && is_alnum(name[i - 1]) && is_alnum(name[i + 1])) {
      hyphen_at[hyphens++] = len;
      continue;
    }
    without_hyphens[len++] = c;
  }
  size_t k = 0;
  size_t kept_at = SIZE_MAX;
  size_t h = 0;
  for (size_t i = 0; i <= len; i++) {
    for (; h < hyphens && hyphen_at[h] == i; h++) {
      kept_at = k == CHAR_NAME_HYPHEN_KEPT_AT ? k : kept_at;
    }
    if (i == len) {
      break;
    }
    char c = without_hyphens[i];
    if (is_white_space(c) || c == '_') {
      continue;
    }
    if (!is_alnum(c) && c != '-') {
      return false;
    }
    out[k++] = (char)(c >= 'A' && c <= 'Z' ? c + ('a' - 'A') : c);
  }
  if (
    kept_at != SIZE_MAX && k == strlen(CHAR_NAME_HYPHEN_KEPT_LOOSE_KEY) &&
    memcmp(out, CHAR_NAME_HYPHEN_KEPT_LOOSE_KEY, k) == 0
  ) {
    memmove(out + kept_at + 1, out + kept_at, k - kept_at);
    out[kept_at] = '-';
    k++;
  }
  out[k] = '\0';
  *out_len = k;
  return true;
}

// ============================================================================
//
// The sorted keys
//
// ============================================================================

// A key and its target: a code, or a named sequence (`sequence`, the index of
// the record).
typedef struct {
  char* key;
  uint32_t code;
  int32_t sequence;
} key_entry_t;

typedef struct {
  key_entry_t* entries;
  size_t count;
} key_table_t;

static int compare_keys(const void* a, const void* b) {
  return strcmp(((const key_entry_t*)a)->key, ((const key_entry_t*)b)->key);
}

static char* dup_text(const char* s) {
  size_t n = strlen(s);
  char* copy = test_xmalloc(n + 1);
  memcpy(copy, s, n + 1);
  return copy;
}

static void add_key(key_table_t* table, size_t* cap, const char* name, bool keep, uint32_t code, int32_t sequence) {
  char key[NAME_MAX * 4];
  size_t len;
  if (!reference_key(name, strlen(name), keep, key, &len)) {
    CHECK(false, "a name of the table with another character: %s", name);
    return;
  }
  if (table->count == *cap) {
    *cap = *cap * 2 + 1024;
    key_entry_t* grown = test_xmalloc(*cap * sizeof(key_entry_t));
    if (table->count > 0) {
      memcpy(grown, table->entries, table->count * sizeof(key_entry_t));
    }
    free(table->entries);
    table->entries = grown;
  }
  table->entries[table->count++] = (key_entry_t){dup_text(key), code, sequence};
}

// The code of a record of a character, by the lookup of its name as written
// (checked against the UCD by the case files).
static bool exact_target(const char* name, nk_char_name_t* out) {
  return nk_encoding_char_name_lookup(&nk_encoding_utf_8, NK_CHARSET_COMPAT, (const uint8_t*)name, strlen(name), out) ==
         NK_SUCCESS;
}

// Whether two results are the same codes (the codes after the number are not set).
static bool same_codes(const nk_char_name_t* a, const nk_char_name_t* b) {
  return a->kind == b->kind && a->string[0] == b->string[0] && a->string[0] <= NK_MAX_CHAR_NAME_CODES &&
         memcmp(a->string + 1, b->string + 1, a->string[0] * sizeof(uint32_t)) == 0;
}

static const char* const HANGUL_PREFIX = "hangulsyllable";

// The keys of all the names: of the table, of the Hangul syllables, and of
// the names of a prefix and a code. Sorted.
static key_table_t all_keys(void) {
  key_table_t table = {NULL, 0};
  size_t cap = 0;
  char name[NAME_MAX];
  for (uint32_t r = 0; r < CHAR_NAME_RECORD_COUNT; r++) {
    record_name(r, name);
    nk_char_name_t target;
    if (!CHECK(exact_target(name, &target), "the name of the record %u is not found: %s", r, name)) {
      continue;
    }
    bool sequence = target.kind == NK_CHAR_NAME_SEQUENCE;
    add_key(
      &table,
      &cap,
      name,
      r == CHAR_NAME_HYPHEN_KEPT_RECORD,
      sequence ? 0 : target.string[1],
      sequence ? (int32_t)r : -1
    );
  }
  static const uint32_t L = 19;
  static const uint32_t V = 21;
  static const uint32_t T = 28;
  for (uint32_t s = 0; s < L * V * T; s++) {
    snprintf(
      name,
      sizeof(name),
      "%s%s%s%s",
      HANGUL_PREFIX,
      CHAR_NAME_JAMO_L[s / (V * T)],
      CHAR_NAME_JAMO_V[(s % (V * T)) / T],
      CHAR_NAME_JAMO_T[s % T]
    );
    add_key(&table, &cap, name, false, 0xAC00 + s, -1);
  }
  for (size_t p = 0; p < CHAR_NAME_PATTERN_COUNT; p++) {
    for (size_t r = CHAR_NAME_PATTERN_RANGE_STARTS[p]; r < CHAR_NAME_PATTERN_RANGE_STARTS[p + 1]; r++) {
      for (uint32_t code = CHAR_NAME_PATTERN_RANGES[2 * r]; code <= CHAR_NAME_PATTERN_RANGES[2 * r + 1]; code++) {
        snprintf(name, sizeof(name), "%s%04x", CHAR_NAME_PATTERN_KEYS[p], code);
        add_key(&table, &cap, name, false, code, -1);
      }
    }
  }
  qsort(table.entries, table.count, sizeof(key_entry_t), compare_keys);
  for (size_t i = 1; i < table.count; i++) {
    CHECK(strcmp(table.entries[i - 1].key, table.entries[i].key) != 0, "two names of the key %s", table.entries[i].key);
  }
  return table;
}

static void free_keys(key_table_t* table) {
  for (size_t i = 0; i < table->count; i++) {
    free(table->entries[i].key);
  }
  free(table->entries);
}

// ============================================================================
//
// The lookups
//
// ============================================================================

// Looks up `name[0..n)` (in its own allocation of its exact size) and checks
// the answer against the sorted keys.
static void check_against_keys(const key_table_t* table, const char* name, size_t n) {
  char* exact = test_xmalloc(n + 1);
  memcpy(exact, name, n);
  nk_char_name_t got;
  nk_error_t err = nk_encoding_char_name_lookup(&nk_encoding_utf_8, NK_CHARSET_COMPAT, (const uint8_t*)exact, n, &got);
  free(exact);

  char key[NAME_MAX * 4];
  size_t len;
  const key_entry_t* found = NULL;
  if (n < NAME_MAX * 2 && reference_key(name, n, false, key, &len) && len > 0) {
    key_entry_t probe = {key, 0, 0};
    found = bsearch(&probe, table->entries, table->count, sizeof(key_entry_t), compare_keys);
  }
  if (found == NULL) {
    CHECK(err == NK_ERR_INVALID_CHAR_NAME, "\"%.*s\" is found: %d", (int)n, name, (int)err);
    return;
  }
  if (!CHECK(err == NK_SUCCESS, "\"%.*s\" is not found: %d (the key %s)", (int)n, name, (int)err, found->key)) {
    return;
  }
  if (found->sequence >= 0) {
    char expected[NAME_MAX];
    nk_char_name_t target;
    record_name((uint32_t)found->sequence, expected);
    exact_target(expected, &target);
    CHECK(
      got.kind == NK_CHAR_NAME_SEQUENCE && same_codes(&got, &target),
      "\"%.*s\" is not the named sequence %s",
      (int)n,
      name,
      expected
    );
  } else {
    CHECK(
      got.kind == NK_CHAR_NAME_CHAR && got.string[0] == 1 && got.string[1] == found->code,
      "\"%.*s\": kind %d, U+%04X (expected U+%04X)",
      (int)n,
      name,
      (int)got.kind,
      got.string[1],
      found->code
    );
  }
}

void test_check_char_name(const char* name, size_t n) {
  static key_table_t table;
  if (table.entries == NULL) {
    table = all_keys();
  }
  check_against_keys(&table, name, n);
}

// The name with each space replaced by `space` (a byte or "" for none).
static size_t replace_spaces(const char* name, const char* space, char* out) {
  size_t len = 0;
  for (const char* p = name; *p != '\0'; p++) {
    if (*p == ' ') {
      size_t k = strlen(space);
      memcpy(out + len, space, k);
      len += k;
    } else {
      out[len++] = *p;
    }
  }
  out[len] = '\0';
  return len;
}

static void test_loose_names(const void* arg) {
  (void)arg;
  key_table_t table = all_keys();
  char name[NAME_MAX];
  char buf[NAME_MAX * 4];
  static const char* const SPACES[] = {"_", "", "\t", " \n ", "\v\f\r", "__"};
  for (uint32_t r = 0; r < CHAR_NAME_RECORD_COUNT; r++) {
    size_t n = record_name(r, name);
    check_against_keys(&table, name, n);
    // In lowercase, with other spaces, and with white space around it.
    for (size_t i = 0; i < n; i++) {
      buf[i] = (char)(name[i] >= 'A' && name[i] <= 'Z' ? name[i] + ('a' - 'A') : name[i]);
    }
    check_against_keys(&table, buf, n);
    check_against_keys(&table, buf, replace_spaces(name, SPACES[r % 6], buf));
    int len = snprintf(buf, sizeof(buf), " \t%s\r\n", name);
    check_against_keys(&table, buf, (size_t)len);
    // A space for each medial hyphen, and without each hyphen that is not.
    memcpy(buf, name, n + 1);
    bool changed = false;
    for (size_t i = 1; i + 1 < n; i++) {
      if (name[i] == '-' && is_alnum(name[i - 1]) && is_alnum(name[i + 1])) {
        buf[i] = ' ';
        changed = true;
      }
    }
    if (changed) {
      check_against_keys(&table, buf, n);
    }
    for (size_t i = 0; i < n; i++) {
      bool medial = i > 0 && i + 1 < n && is_alnum(name[i - 1]) && is_alnum(name[i + 1]);
      if (name[i] == '-' && !medial) {
        memcpy(buf, name, i);
        memcpy(buf + i, name + i + 1, n - i);
        check_against_keys(&table, buf, n - 1);
        // The name without the hyphen is another name or none.
        nk_char_name_t got;
        nk_char_name_t target;
        if (exact_target(buf, &got) && exact_target(name, &target)) {
          CHECK(!same_codes(&got, &target), "%s is %s", buf, name);
        }
      }
    }
  }
  free_keys(&table);
}

static void test_changed_names(const void* arg) {
  (void)arg;
  key_table_t table = all_keys();
  char name[NAME_MAX];
  char buf[NAME_MAX + 2];
  static const char REPLACEMENTS[] = "aE0- _-";
  size_t step = test_by_depth(37, 1, 1);
  for (uint32_t r = 0; r < CHAR_NAME_RECORD_COUNT; r += (uint32_t)step) {
    size_t n = record_name(r, name);
    for (size_t k = 0; k < n; k++) {
      for (const char* c = REPLACEMENTS; *c != '\0'; c++) {
        memcpy(buf, name, n);
        buf[k] = *c;
        check_against_keys(&table, buf, n);
      }
      memcpy(buf, name, k);
      memcpy(buf + k, name + k + 1, n - k - 1);
      check_against_keys(&table, buf, n - 1);
      memcpy(buf, name, k);
      buf[k] = '-';
      memcpy(buf + k + 1, name + k, n - k);
      check_against_keys(&table, buf, n + 1);
    }
    // A byte out of ASCII and a byte of punctuation in the name.
    memcpy(buf, name, n);
    buf[n / 2] = (char)0xC3;
    check_against_keys(&table, buf, n);
    buf[n / 2] = '.';
    check_against_keys(&table, buf, n);
  }
  // The names derived by rule, with a character changed.
  for (size_t i = 0; i < table.count; i += step * 7) {
    const char* key = table.entries[i].key;
    size_t n = strlen(key);
    for (size_t k = 0; k < n; k++) {
      memcpy(buf, key, n);
      buf[k] = buf[k] == 'a' ? 'b' : 'a';
      check_against_keys(&table, buf, n);
    }
    memcpy(buf, key, n);
    buf[n] = '0';
    check_against_keys(&table, buf, n + 1);
    check_against_keys(&table, key, n - 1);
  }
  // Long names, and white space alone.
  char longest[NAME_MAX * 2];
  memset(longest, 'a', sizeof(longest));
  check_against_keys(&table, longest, sizeof(longest));
  memset(longest, ' ', sizeof(longest));
  check_against_keys(&table, longest, sizeof(longest));
  check_against_keys(&table, "", 0);
  free_keys(&table);
}

// Every code of the ranges of the names of a prefix and a code, and the codes
// around the ranges.
static void test_pattern_ranges(const void* arg) {
  (void)arg;
  char name[64];
  for (size_t p = 0; p < CHAR_NAME_PATTERN_COUNT; p++) {
    for (size_t r = CHAR_NAME_PATTERN_RANGE_STARTS[p]; r < CHAR_NAME_PATTERN_RANGE_STARTS[p + 1]; r++) {
      uint32_t first = CHAR_NAME_PATTERN_RANGES[2 * r];
      uint32_t last = CHAR_NAME_PATTERN_RANGES[2 * r + 1];
      for (uint32_t code = first - 1; code <= last + 1; code++) {
        int n = snprintf(name, sizeof(name), "%s%04X", CHAR_NAME_PATTERN_KEYS[p], code);
        nk_char_name_t got;
        nk_error_t err =
          nk_encoding_char_name_lookup(&nk_encoding_utf_8, NK_CHARSET_COMPAT, (const uint8_t*)name, (size_t)n, &got);
        bool in = false;
        for (size_t s = CHAR_NAME_PATTERN_RANGE_STARTS[p]; s < CHAR_NAME_PATTERN_RANGE_STARTS[p + 1]; s++) {
          in = in || (code >= CHAR_NAME_PATTERN_RANGES[2 * s] && code <= CHAR_NAME_PATTERN_RANGES[2 * s + 1]);
        }
        if (in) {
          CHECK(err == NK_SUCCESS && got.string[0] == 1 && got.string[1] == code, "%s: %d", name, (int)err);
        } else {
          CHECK(err == NK_ERR_INVALID_CHAR_NAME, "%s is found: %d", name, (int)err);
        }
      }
    }
  }
}

// ============================================================================
//
// The codes of the characters in the mapped charsets
//
// ============================================================================

static uint32_t slot_of(const ink_charset_t* cs, uint32_t code) {
  for (size_t i = 0; i < cs->slot_range_count; i++) {
    if (cs->slot_ranges[3 * i] <= code && code <= cs->slot_ranges[3 * i + 1]) {
      return cs->slot_ranges[3 * i + 2];
    }
  }
  return UINT32_MAX;
}

// Whether `a` comes before `b` (or is `b`) in the order of the encoder.
static bool not_after(const ink_charset_t* cs, uint32_t a, uint32_t b) {
  uint32_t ra = slot_of(cs, a) + 1;
  uint32_t rb = slot_of(cs, b) + 1;
  return ra != rb ? ra < rb : a <= b;
}

static void check_code(const charset_unit_t* unit, const ink_charset_t* cs, uint32_t code) {
  if (ink_charset_mapped_sequence_chars(cs, code) != NULL) {
    return;
  }
  uint32_t u = ink_charset_mapped_to_unicode(cs, code);
  if (u == INK_CHARSET_UNMAPPED) {
    return;
  }
  uint32_t chosen = ink_charset_mapped_from_unicode(cs, u);
  CHECK(
    chosen != INK_CHARSET_UNMAPPED && ink_charset_mapped_to_unicode(cs, chosen) == u &&
      ink_charset_mapped_sequence_chars(cs, chosen) == NULL && not_after(cs, chosen, code),
    "%s: U+%04X of 0x%X gives 0x%X",
    unit->name,
    u,
    code,
    chosen
  );
}

static void test_mapped_codes(const void* arg) {
  const charset_unit_t* unit = arg;
  const ink_charset_t* cs = unit->encoding->consistent_charset;
  // A sample of the codes (each code with --full): a code out of the reverse
  // table is searched in the whole table.
  size_t step = test_by_depth(13, 1, 1);
  size_t n = 0;
  for (size_t i = 0; i < cs->mapping_row_count; i++) {
    const ink_charset_mapping_row_t* r = &cs->mapping_rows[i];
    for (uint32_t b = 0; b < r->count; b++) {
      if (n++ % step == 0) {
        check_code(unit, cs, (r->row << 8) | (r->first + b));
      }
    }
  }
  for (size_t i = 0; i < cs->mapping_exception_count; i++) {
    check_code(unit, cs, cs->mapping_exceptions[i].code);
  }
  // The reverse table gives the same codes.
  for (size_t i = 0; i < cs->reverse_mapping_count; i++) {
    uint32_t u = cs->reverse_mappings[i].unicode;
    if (i == 0 || cs->reverse_mappings[i - 1].unicode != u) {
      CHECK(
        ink_charset_mapped_from_unicode(cs, u) == ink_charset_mapped_from_unicode_near(cs, u, INK_CHARSET_UNMAPPED),
        "%s: U+%04X",
        unit->name,
        u
      );
    }
  }
}

void char_names_register(test_add_fn_t add) {
  add("char_names/loose_names", test_loose_names, NULL);
  add("char_names/changed_names", test_changed_names, NULL);
  add("char_names/pattern_ranges", test_pattern_ranges, NULL);
  const charset_unit_t* units;
  size_t count = test_charset_units(&units);
  char name[160];
  for (size_t i = 0; i < count; i++) {
    if (
      units[i].mode == NK_CHARSET_CONSISTENT && units[i].first_of_charset &&
      units[i].encoding->consistent_charset->kind == INK_CHARSET_KIND_MAPPED
    ) {
      snprintf(name, sizeof(name), "char_names/mapped_codes/%.96s", units[i].name);
      add(name, test_mapped_codes, &units[i]);
    }
  }
}
