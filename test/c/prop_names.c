/**
 * The lookup of the names of the properties (`nk_prop_lookup` and
 * `nk_prop_name_lookup`), against the table they use
 * (src/encoding/generated/name2prop.gen.h):
 *
 * - Every name of the table is found, with its property, also written with
 *   other cases and with `_`, `-` and white space (U+0009..U+000D, U+0020)
 *   between its characters:
 *   `nk_prop_name_lookup` finds the properties of characters and of strings,
 *   and `nk_prop_lookup` only the properties of characters.
 * - A name that is not in the table is not found: the names changed by a
 *   character (replaced, removed, added, doubled), their prefixes, names
 *   longer than the longest one, the empty name, and names with a byte out of
 *   ASCII. Whether a changed name is in the table is decided by a binary
 *   search in the sorted names (another way than the hash of the lookup).
 */

#include "test_support.h"

#include <naraku_encoding.h>

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "../../src/encoding/generated/name2prop.gen.h"

typedef struct {
  const char* name;
  size_t len;
  uint16_t value;  // a property of strings from NK_MIN_STRING_PROP
} name_entry_t;

static int compare_names(const void* a, const void* b) {
  const name_entry_t* x = a;
  const name_entry_t* y = b;
  size_t len = x->len < y->len ? x->len : y->len;
  int c = memcmp(x->name, y->name, len);
  return c != 0 ? c : (x->len > y->len) - (x->len < y->len);
}

// The names of the table, sorted.
static name_entry_t* sorted_names(void) {
  name_entry_t* names = test_xmalloc(PROP_NAME_SLOT_COUNT * sizeof(name_entry_t));
  for (size_t i = 0; i < PROP_NAME_SLOT_COUNT; i++) {
    names[i].name = PROP_NAME_POOL + (PROP_NAME_SLOTS[i] >> 6);
    names[i].len = PROP_NAME_SLOTS[i] & 63;
    names[i].value = PROP_NAME_PROPS[i];
  }
  qsort(names, PROP_NAME_SLOT_COUNT, sizeof(name_entry_t), compare_names);
  return names;
}

// The property of the normalized name `name`, by a binary search; false when
// it is not a name.
static bool find_sorted(const name_entry_t* names, const uint8_t* name, size_t len, uint16_t* out) {
  name_entry_t key = {(const char*)name, len, 0};
  const name_entry_t* found = bsearch(&key, names, PROP_NAME_SLOT_COUNT, sizeof(name_entry_t), compare_names);
  if (found == NULL) {
    return false;
  }
  *out = found->value;
  return true;
}

// Looks up `name` (in its own allocation of its exact size) and checks the
// answer against the binary search of its normalized form `normalized`.
static void check_lookup(
  const name_entry_t* names,
  const uint8_t* name,
  size_t len,
  const uint8_t* normalized,
  size_t normalized_len
) {
  uint8_t* exact = test_xmalloc(len);
  if (len > 0) {
    memcpy(exact, name, len);
  }
  uint16_t expected = 0;
  bool known = find_sorted(names, normalized, normalized_len, &expected);
  bool string = expected >= NK_MIN_STRING_PROP;
  uint32_t expected_id = expected;
  nk_char_prop_t char_prop = 0;
  nk_error_t err = nk_prop_lookup(exact, len, &char_prop);
  nk_prop_name_t prop = {NK_PROP_NAME_CHAR, 0, 0};
  nk_error_t name_err = nk_prop_name_lookup(exact, len, &prop);
  if (known && !string) {
    CHECK(
      err == NK_SUCCESS && char_prop == expected_id,
      "\"%.*s\": %d, char_prop %u (expected %u)",
      (int)len,
      (const char*)name,
      (int)err,
      char_prop,
      expected_id
    );
  } else {
    CHECK(
      err == NK_ERR_INVALID_CHAR_PROP_NAME,
      "\"%.*s\" is found as a property of characters: %d, char_prop %u",
      (int)len,
      (const char*)name,
      (int)err,
      char_prop
    );
  }
  if (known) {
    nk_prop_name_kind_t kind = string ? NK_PROP_NAME_STRING : NK_PROP_NAME_CHAR;
    CHECK(
      name_err == NK_SUCCESS && prop.kind == kind && prop.char_prop == (string ? 0 : expected_id) &&
        prop.string_prop == (string ? expected_id : 0),
      "\"%.*s\": %d, kind %d, char_prop %u, string prop %u (expected kind %d, %u)",
      (int)len,
      (const char*)name,
      (int)name_err,
      (int)prop.kind,
      prop.char_prop,
      prop.string_prop,
      (int)kind,
      expected_id
    );
  } else {
    CHECK(
      name_err == NK_ERR_INVALID_CHAR_PROP_NAME,
      "\"%.*s\" is found: %d, kind %d",
      (int)len,
      (const char*)name,
      (int)name_err,
      (int)prop.kind
    );
  }
  free(exact);
}

void test_check_prop_name(const uint8_t* name, size_t len) {
  static name_entry_t* names;
  if (names == NULL) {
    names = sorted_names();
  }
  // The normalized name: ASCII letters in lowercase, without `_`, `-` and white
  // space. A name with a byte out of ASCII is no name.
  uint8_t* normalized = test_xmalloc(len + 1);
  size_t normalized_len = 0;
  bool ascii = true;
  for (size_t i = 0; i < len; i++) {
    uint8_t c = name[i];
    ascii = ascii && c < 0x80;
    if (c == '_' || c == '-' || c == ' ' || (c >= '\t' && c <= '\r')) {
      continue;
    }
    normalized[normalized_len++] = (uint8_t)(c >= 'A' && c <= 'Z' ? c + ('a' - 'A') : c);
  }
  if (ascii) {
    check_lookup(names, name, len, normalized, normalized_len);
  } else {
    check_lookup(names, name, len, (const uint8_t*)"\x80", 1);
  }
  free(normalized);
}

#define BUF_MAX (PROP_NAME_MAX_BYTES * 4 + 8)

static void test_found(const void* arg) {
  (void)arg;
  name_entry_t* names = sorted_names();
  for (size_t i = 0; i < PROP_NAME_SLOT_COUNT; i++) {
    const uint8_t* name = (const uint8_t*)names[i].name;
    size_t len = names[i].len;
    check_lookup(names, name, len, name, len);
    // In upper case, and with a separator after each character (by turns).
    static const char SEPARATORS[] = {'_', '-', ' ', '\t', '\n', '\v', '\f', '\r'};
    size_t separator_count = sizeof(SEPARATORS);
    uint8_t buf[BUF_MAX];
    size_t n = 0;
    for (size_t k = 0; k < len; k++) {
      uint8_t c = name[k];
      buf[n++] = (uint8_t)(c >= 'a' && c <= 'z' ? c - ('a' - 'A') : c);
      buf[n++] = (uint8_t)SEPARATORS[(i + k) % separator_count];
    }
    check_lookup(names, buf, n, name, len);
  }
  free(names);
}

static void test_not_found(const void* arg) {
  (void)arg;
  name_entry_t* names = sorted_names();
  static const char REPLACEMENTS[] = "aez0=.";
  uint8_t buf[BUF_MAX];
  for (size_t i = 0; i < PROP_NAME_SLOT_COUNT; i++) {
    const uint8_t* name = (const uint8_t*)names[i].name;
    size_t len = names[i].len;
    // Replaced, removed, doubled and added characters at each position.
    for (size_t k = 0; k < len; k++) {
      for (const char* r = REPLACEMENTS; *r != '\0'; r++) {
        if ((uint8_t)*r == name[k]) {
          continue;
        }
        memcpy(buf, name, len);
        buf[k] = (uint8_t)*r;
        check_lookup(names, buf, len, buf, len);
      }
      memcpy(buf, name, k);
      memcpy(buf + k, name + k + 1, len - k - 1);
      check_lookup(names, buf, len - 1, buf, len - 1);
      memcpy(buf, name, k + 1);
      memcpy(buf + k + 1, name + k, len - k);
      check_lookup(names, buf, len + 1, buf, len + 1);
    }
    memcpy(buf, name, len);
    buf[len] = 'x';
    check_lookup(names, buf, len + 1, buf, len + 1);
    // A byte out of ASCII in place of a character, and after the name.
    memcpy(buf, name, len);
    buf[len / 2] = 0xC3;
    check_lookup(names, buf, len, (const uint8_t*)"\x80", 1);
    memcpy(buf, name, len);
    buf[len] = 0x80;
    check_lookup(names, buf, len + 1, (const uint8_t*)"\x80", 1);
  }
  // The longest names with one more character, and a long run of separators
  // around a name (not counted in its length).
  for (size_t i = 0; i < PROP_NAME_SLOT_COUNT; i++) {
    size_t len = names[i].len;
    if (len == PROP_NAME_MAX_BYTES) {
      memcpy(buf, names[i].name, len);
      buf[len] = 'a';
      check_lookup(names, buf, len + 1, buf, len + 1);
    }
  }
  memset(buf, 'a', BUF_MAX);
  check_lookup(names, buf, BUF_MAX, buf, BUF_MAX);
  memset(buf, '_', BUF_MAX);
  memcpy(buf + BUF_MAX - 5, "alpha", 5);
  check_lookup(names, buf, BUF_MAX, (const uint8_t*)"alpha", 5);
  // The empty name, and separators alone.
  check_lookup(names, buf, 0, buf, 0);
  check_lookup(names, (const uint8_t*)"_- \t\n\v\f\r", 8, buf, 0);
  // The other control characters are not white space, and an initial "is"
  // is not ignored.
  for (uint8_t c = 0; c < 0x20; c++) {
    if (c < '\t' || c > '\r') {
      uint8_t alpha[] = {'a', 'l', c, 'p', 'h', 'a'};
      check_lookup(names, alpha, sizeof(alpha), alpha, sizeof(alpha));
    }
  }
  check_lookup(names, (const uint8_t*)"IsL", 3, (const uint8_t*)"isl", 3);
  free(names);
}

void prop_names_register(test_add_fn_t add) {
  add("prop_names/found", test_found, NULL);
  add("prop_names/not_found", test_not_found, NULL);
}
