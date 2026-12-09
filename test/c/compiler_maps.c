#include "test_support.h"

#include <naraku/error.h>
#include <naraku/internal/compiler.h>

#include <string.h>

// 3 is coprime with the counts of the tests, powers of two.
static uint32_t scrambled(size_t i, size_t count) {
  return (uint32_t)((i * 3 + 1) % count);
}

static void test_set(const void* arg) {
  (void)arg;
  ink_compiler_t compiler;
  ink_compiler_init(&compiler, 1 << 20);
  ink_arena_t* arena = &compiler.arenas[0];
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

static void test_map(const void* arg) {
  (void)arg;
  ink_compiler_t compiler;
  ink_compiler_init(&compiler, 1 << 20);
  ink_arena_t* arena = &compiler.arenas[0];
  enum { COUNT = 64 };
  ink_range_array_t* values[2] = {NULL, NULL};
  ink_usize_to_range_array_map_t* map = NULL;
  bool ok = CHECK(ink_range_array_new(&compiler, arena, &values[0]) == NK_SUCCESS, "a new array") &&
            CHECK(ink_range_array_new(&compiler, arena, &values[1]) == NK_SUCCESS, "a new array") &&
            CHECK(ink_usize_to_range_array_map_new(&compiler, arena, &map) == NK_SUCCESS, "a new map");
  if (!ok) {
    ink_compiler_free(&compiler);
    return;
  }
  for (size_t round = 0; round < 2; round++) {
    for (size_t i = 0; i < COUNT; i++) {
      size_t key = round == 0 ? scrambled(i, COUNT) : COUNT - 1 - i;
      if (round == 1 && key % 2 != 0) {
        continue;
      }
      CHECK(ink_usize_to_range_array_map_put(&compiler, arena, map, key, values[round]) == NK_SUCCESS, "a put");
    }
  }
  CHECK_EQ(map->len, COUNT, "the keys set twice are in the map once");
  for (size_t i = 0; i < COUNT; i++) {
    size_t key = scrambled(i, COUNT);
    CHECK_EQ(map->entries[i].key, key, "the key %zu in the order of the first puts", i);
    CHECK(map->entries[i].value == values[key % 2 == 0 ? 1 : 0], "the last value of the key %u", (unsigned)key);
    CHECK_EQ(ink_usize_to_range_array_map_index(map, key), i, "the index of the key %u", (unsigned)key);
  }
  ink_compiler_free(&compiler);
}

static void test_arena_limit(const void* arg) {
  (void)arg;
  ink_compiler_t compiler;
  ink_compiler_init(&compiler, 4096);
  ink_arena_t* arena = &compiler.arenas[0];
  ink_u32_set_t* set = NULL;
  nk_error_t err = ink_u32_set_new(&compiler, arena, &set);
  for (uint32_t code = 0; err == NK_SUCCESS && code < 4096; code++) {
    err = ink_u32_set_add(&compiler, arena, set, code);
  }
  CHECK_EQ(err, NK_ERR_ARENA_SIZE_LIMIT_EXCEEDED, "the limit of the arena of a set");
  ink_compiler_free(&compiler);
}

static size_t all_arenas_size(const ink_compiler_t* compiler) {
  size_t size = 0;
  for (size_t i = 0; i < 2; i++) {
    size += compiler->arenas[i].size + compiler->caller_arenas[i].size + compiler->stage_arenas[i].size;
  }
  return size;
}

static void fill_arenas(ink_compiler_t* compiler) {
  for (size_t i = 0; i < 2; i++) {
    void* p;
    CHECK_EQ(ink_compiler_alloc(compiler, &compiler->arenas[i], 2048, &p), NK_SUCCESS, "2048 bytes in arena %zu", i);
  }
}

static void test_arena_limit_of_all_arenas(const void* arg) {
  (void)arg;
  enum { LIMIT = 1 << 15 };
  ink_compiler_t compiler;
  ink_compiler_init(&compiler, LIMIT);
  fill_arenas(&compiler);
  ink_compiler_begin_stage(&compiler);
  fill_arenas(&compiler);
  ink_compiler_copy_stage(&compiler);
  fill_arenas(&compiler);
  for (size_t i = 0; i < 2; i++) {
    CHECK(
      compiler.arenas[i].size > 0 && compiler.caller_arenas[i].size > 0 && compiler.stage_arenas[i].size > 0,
      "the arenas %zu in use",
      i
    );
  }
  nk_error_t err = NK_SUCCESS;
  for (size_t i = 0; err == NK_SUCCESS && i < LIMIT; i++) {
    void* p;
    err = ink_compiler_alloc(&compiler, &compiler.arenas[0], 256, &p);
  }
  CHECK_EQ(err, NK_ERR_ARENA_SIZE_LIMIT_EXCEEDED, "the limit of all the arenas");
  CHECK(all_arenas_size(&compiler) <= LIMIT, "%zu bytes in all the arenas", all_arenas_size(&compiler));
  ink_compiler_end_stage(&compiler);
  ink_compiler_free(&compiler);
}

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

static void test_case_folds(const void* arg) {
  (void)arg;
  ink_compiler_t compiler;
  ink_compiler_init(&compiler, 1 << 24);
  ink_arena_t* arena = &compiler.arenas[0];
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

  ink_u32_array_t* fold_classes = NULL;
  ink_u32_array_t* members = NULL;
  CHECK(
    ink_case_folds_fold_classes(&compiler, arena, &folds, full, NK_CHARSET_COMPAT, &fold_classes) == NK_SUCCESS,
    "full"
  );
  CHECK(ink_case_folds_fold_members(&compiler, arena, &folds, full, NK_CHARSET_COMPAT, &members) == NK_SUCCESS, "full");
  if (CHECK(fold_classes != NULL && members != NULL && members->len > 0 && members->len % 2 == 0, "the members")) {
    for (size_t m = 0; m < members->len; m += 2) {
      uint32_t code = members->items[m];
      uint32_t offset = members->items[m + 1];
      if (m > 0) {
        uint32_t before = members->items[m - 2];
        CHECK(before < code || (before == code && members->items[m - 1] < offset), "the members in order");
      }
      uint32_t folded_len = fold_classes->items[offset];
      uint32_t count = fold_classes->items[offset + 1 + folded_len];
      bool found = folded_len == 1 && fold_classes->items[offset + 1] == code;
      for (uint32_t j = 0; j < count; j++) {
        found = found || fold_classes->items[offset + 2 + folded_len + j] == code;
      }
      if (!CHECK(found, "%X is a member of the class at %u", code, offset)) {
        break;
      }
    }
    static const uint32_t ss[] = {0x73, 0x73};
    size_t at = ink_case_folds_first_member(members, 0, 0xDF);
    if (CHECK(at < members->len && members->items[at] == 0xDF, "ß is a member")) {
      uint32_t offset = members->items[at + 1];
      CHECK(
        fold_classes->items[offset] == 2 && memcmp(&fold_classes->items[offset + 1], ss, sizeof(ss)) == 0,
        "ß folds to ss"
      );
    }
    CHECK_EQ(ink_case_folds_first_member(members, at, 0xDF), at, "from ß");
    CHECK_EQ(ink_case_folds_first_member(members, 0, 0), 0, "from 0");
    CHECK_EQ(ink_case_folds_first_member(members, 0, UINT32_MAX), members->len, "after the last");
  }
  ink_u32_array_t* again = NULL;
  CHECK(
    ink_case_folds_simple_members(&compiler, arena, &folds, full, NK_CHARSET_COMPAT, &again) == NK_SUCCESS,
    "simple"
  );
  CHECK(again != NULL && members != NULL && again->items != members->items, "the members of the simple case folding");
  CHECK(
    ink_case_folds_fold_members(&compiler, arena, &folds, simple, NK_CHARSET_COMPAT, &members) == NK_SUCCESS,
    "simple again"
  );
  CHECK(again != NULL && members != NULL && again->items == members->items, "the members are kept in the cache");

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
  add("compiler_maps/arena_limit_of_all_arenas", test_arena_limit_of_all_arenas, NULL);
  add("compiler_maps/case_folds", test_case_folds, NULL);
}
