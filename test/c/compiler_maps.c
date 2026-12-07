/**
 * The Hashes and the Sets of the compiler translated to C from the Ruby of
 * lib/naraku/compiler (naraku/internal/compiler.h): their entries in the order
 * in which they were added, through the growth of their hash tables, and the
 * error of the arena; and the case folding of an encoding (`CaseFolds`), whose
 * tables they keep.
 */

#include "test_support.h"

#include <naraku/error.h>
#include <naraku/internal/compiler.h>

// The `i`-th of `count` codes in a scrambled order (3 is coprime with the
// counts of the tests, a power of two).
static uint32_t scrambled(size_t i, size_t count) {
  return (uint32_t)((i * 3 + 1) % count);
}

// A Set keeps each code once, in the order of their first adds, and finds
// them through the growth of its hash table, which stays at most half full.
static void test_set(const void* arg) {
  (void)arg;
  ink_compiler_t compiler;
  ink_compiler_init(&compiler, 1 << 20);
  nk_arena_t* arena = &compiler.arenas[0];
  enum { COUNT = 1024 };
  ink_u32_set_t* set = NULL;
  if (!CHECK(ink_u32_set_new(&compiler, arena, &set) == NK_SUCCESS, "a new set")) {
    ink_compiler_free(&compiler);
    return;
  }
  CHECK_EQ(ink_u32_set_index(set, 0), 0, "the index of a code in an empty set");
  for (size_t round = 0; round < 2; round++) {
    for (size_t i = 0; i < COUNT; i++) {
      CHECK(ink_u32_set_add(&compiler, arena, set, scrambled(i, COUNT) * 7) == NK_SUCCESS, "an add");
    }
  }
  CHECK_EQ(set->len, COUNT, "the codes added twice are in the set once");
  CHECK(set->slots.len >= 2 * set->len, "the hash table is at most half full");
  CHECK_EQ(set->slots.len & (set->slots.len - 1), 0, "the slots are a power of two");
  for (size_t i = 0; i < COUNT; i++) {
    CHECK_EQ(set->entries[i], scrambled(i, COUNT) * 7, "the code %zu in the order of the adds", i);
    CHECK_EQ(ink_u32_set_index(set, scrambled(i, COUNT) * 7), i, "the index of the code %zu", i);
    CHECK_EQ(ink_u32_set_index(set, scrambled(i, COUNT) * 7 + 1), COUNT, "a code not in the set");
  }
  ink_compiler_free(&compiler);
}

// A Hash keeps the key of a value set again where it was, with the new value.
static void test_map(const void* arg) {
  (void)arg;
  ink_compiler_t compiler;
  ink_compiler_init(&compiler, 1 << 20);
  nk_arena_t* arena = &compiler.arenas[0];
  enum { COUNT = 64 };
  ink_u32_array_t* values[2] = {NULL, NULL};
  ink_u32_to_u32_array_map_t* map = NULL;
  bool ok = CHECK(ink_u32_array_new(&compiler, arena, &values[0]) == NK_SUCCESS, "a new array") &&
            CHECK(ink_u32_array_new(&compiler, arena, &values[1]) == NK_SUCCESS, "a new array") &&
            CHECK(ink_u32_to_u32_array_map_new(&compiler, arena, &map) == NK_SUCCESS, "a new map");
  if (!ok) {
    ink_compiler_free(&compiler);
    return;
  }
  for (size_t round = 0; round < 2; round++) {
    for (size_t i = 0; i < COUNT; i++) {
      // The keys of the second round in another order, the even ones only.
      size_t key = round == 0 ? scrambled(i, COUNT) : COUNT - 1 - i;
      if (round == 1 && key % 2 != 0) {
        continue;
      }
      CHECK(ink_u32_to_u32_array_map_put(&compiler, arena, map, (uint32_t)key, values[round]) == NK_SUCCESS, "a put");
    }
  }
  CHECK_EQ(map->len, COUNT, "the keys set twice are in the map once");
  for (size_t i = 0; i < COUNT; i++) {
    uint32_t key = scrambled(i, COUNT);
    CHECK_EQ(map->entries[i].key, key, "the key %zu in the order of the first puts", i);
    CHECK(map->entries[i].value == values[key % 2 == 0 ? 1 : 0], "the last value of the key %u", (unsigned)key);
    CHECK_EQ(ink_u32_to_u32_array_map_index(map, key), i, "the index of the key %u", (unsigned)key);
  }
  ink_compiler_free(&compiler);
}

// A table that grows past the limit of the arena gives its error.
static void test_arena_limit(const void* arg) {
  (void)arg;
  ink_compiler_t compiler;
  ink_compiler_init(&compiler, 4096);
  nk_arena_t* arena = &compiler.arenas[0];
  ink_u32_set_t* set = NULL;
  nk_error_t err = ink_u32_set_new(&compiler, arena, &set);
  for (uint32_t code = 0; err == NK_SUCCESS && code < 4096; code++) {
    err = ink_u32_set_add(&compiler, arena, set, code);
  }
  CHECK_EQ(err, NK_ERR_ARENA_SIZE_LIMIT_EXCEEDED, "the limit of the arena of a set");
  ink_compiler_free(&compiler);
}

// Whether `codes` are the `len` codes of `expected`.
static bool same_codes(const ink_u32_array_t* codes, const uint32_t* expected, size_t len) {
  if (codes == NULL || codes->len != len) {
    return false;
  }
  for (size_t i = 0; i < len; i++) {
    if (codes->items[i] != expected[i]) {
      return false;
    }
  }
  return true;
}

// The tables of the case folding of UTF-8, kept for the next calls, and the
// codes whose case folding is a sequence.
static void test_case_folds(const void* arg) {
  (void)arg;
  ink_compiler_t compiler;
  ink_compiler_init(&compiler, 1 << 24);
  nk_arena_t* arena = &compiler.arenas[0];
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  ink_case_folds_t folds;
  if (
    !CHECK(cache != NULL, "a cache") ||
    !CHECK(ink_case_folds_init(&compiler, arena, &folds, &nk_encoding_utf_8, cache) == NK_SUCCESS, "init")
  ) {
    nk_encoding_cache_free(cache);
    ink_compiler_free(&compiler);
    return;
  }
  nk_case_fold_t full = nk_case_fold_default();
  nk_case_fold_t simple = {.kind = NK_CASE_FOLD_SIMPLE, .locale = NK_CASE_FOLD_LOCALE_NONE};

  // `ß` folds to `ss` by the full case folding, and to itself by the simple.
  ink_u32_to_u32_array_map_t* multi_folds = NULL;
  CHECK(
    ink_case_folds_multi_folds(&compiler, arena, &folds, full, NK_CHARSET_COMPAT, &multi_folds) == NK_SUCCESS,
    "full"
  );
  static const uint32_t ss[] = {0x73, 0x73};
  size_t index = multi_folds ? ink_u32_to_u32_array_map_index(multi_folds, 0xDF) : 0;
  if (CHECK(multi_folds && index < multi_folds->len, "ß folds to two codes")) {
    CHECK(same_codes(multi_folds->entries[index].value, ss, 2), "ß folds to ss");
    for (size_t i = 1; i < multi_folds->len; i++) {
      CHECK(multi_folds->entries[i - 1].key < multi_folds->entries[i].key, "the codes in order");
    }
  }
  ink_u32_to_u32_array_map_t* again = NULL;
  CHECK(
    ink_case_folds_multi_folds(&compiler, arena, &folds, simple, NK_CHARSET_COMPAT, &again) == NK_SUCCESS,
    "simple"
  );
  CHECK(again != NULL && again->len == 0, "no code folds to two codes by the simple case folding");
  CHECK(ink_case_folds_multi_folds(&compiler, arena, &folds, full, NK_CHARSET_COMPAT, &again) == NK_SUCCESS, "again");
  CHECK(again == multi_folds, "the table of the full case folding is kept");

  // `ß` and `ẞ` (and others) fold to `ss`; `a` is itself the case folding of
  // `A`.
  ink_u32_array_t* sequence = NULL;
  ink_u32_array_t* codes = NULL;
  CHECK(ink_u32_array_new(&compiler, arena, &sequence) == NK_SUCCESS, "a new array");
  CHECK(ink_u32_array_push(&compiler, arena, sequence, 0x73) == NK_SUCCESS, "a push");
  CHECK(ink_u32_array_push(&compiler, arena, sequence, 0x73) == NK_SUCCESS, "a push");
  CHECK(
    ink_case_folds_folding_to(&compiler, arena, &folds, sequence, full, NK_CHARSET_COMPAT, &codes) == NK_SUCCESS,
    "ok"
  );
  if (CHECK(codes != NULL && codes->len >= 2, "the codes that fold to ss")) {
    CHECK_EQ(codes->items[0], 0xDF, "ß folds to ss");
    CHECK_EQ(codes->items[1], 0x1E9E, "ẞ folds to ss");
  }
  sequence->len = 1;
  sequence->items[0] = 0x61;
  CHECK(
    ink_case_folds_folding_to(&compiler, arena, &folds, sequence, full, NK_CHARSET_COMPAT, &codes) == NK_SUCCESS,
    "ok"
  );
  static const uint32_t to_a[] = {0x41, 0x61};
  CHECK(same_codes(codes, to_a, 2), "the codes that fold to a");

  // The codes in the case folding of others: `s` (of `S`, `ſ` and `ß`), and
  // U+0307 only in that of `İ` (`i` and U+0307); `A` is not, also when it is
  // asked again.
  static const struct {
    uint32_t code;
    bool other;
  } others[] = {{0x73, true}, {0x307, true}, {0x41, false}, {0x41, false}};
  for (size_t i = 0; i < sizeof(others) / sizeof(others[0]); i++) {
    bool other = !others[i].other;
    CHECK(
      ink_case_folds_folded_from_others(&compiler, arena, &folds, others[i].code, full, NK_CHARSET_COMPAT, &other) ==
        NK_SUCCESS,
      "ok"
    );
    CHECK_EQ(other, others[i].other, "in the case folding of others");
  }

  // An invalid case folding is an error of the encoding.
  ink_u32_array_array_t* classes = NULL;
  nk_case_fold_t invalid = {.kind = NK_CASE_FOLD_FULL, .locale = (nk_case_fold_locale_t)99};
  nk_error_t err = ink_case_folds_classes(&compiler, arena, &folds, invalid, NK_CHARSET_COMPAT, &classes);
  CHECK_EQ(err, NK_ERR_INVALID_CASE_FOLD, "the classes of an invalid case folding");
  nk_encoding_cache_free(cache);
  ink_compiler_free(&compiler);
}

void compiler_maps_register(test_add_fn_t add) {
  add("compiler_maps/set", test_set, NULL);
  add("compiler_maps/map", test_map, NULL);
  add("compiler_maps/arena_limit", test_arena_limit, NULL);
  add("compiler_maps/case_folds", test_case_folds, NULL);
}
