#include "test_support.h"

#include <naraku/error.h>
#include <naraku/internal/compiler/generated.h>

#include <string.h>

// 3 is coprime with the counts of the tests, powers of two.
static uint32_t scrambled(size_t i, size_t count) {
  return (uint32_t)((i * 3 + 1) % count);
}

// Runs `body` in a new compiler of `size_limit`, and returns its error.
static nk_error_t run_in_compiler(size_t size_limit, ink_compiler_body_t body, void* context) {
  ink_compiler_t compiler;
  ink_compiler_init(&compiler, size_limit);
  nk_error_t err = ink_compiler_run(&compiler, body, context);
  ink_compiler_free(&compiler);
  return err;
}

static void set_body(ink_compiler_t* compiler, void* context) {
  (void)context;
  ink_arena_t* arena = &compiler->arenas[0];
  enum { COUNT = 1024 };
  ink_u32_set_t* set = ink_u32_set_new(compiler, arena);
  CHECK_EQ(ink_u32_set_index(set, 0), 0, "the index of a code in an empty set");
  for (size_t round = 0; round < 2; round++) {
    for (size_t i = 0; i < COUNT; i++) {
      ink_u32_set_add(compiler, arena, set, scrambled(i, COUNT) * 7);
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
}

static void test_set(const void* arg) {
  (void)arg;
  CHECK_EQ(run_in_compiler(1 << 20, set_body, NULL), NK_SUCCESS, "the set");
}

static void map_body(ink_compiler_t* compiler, void* context) {
  (void)context;
  ink_arena_t* arena = &compiler->arenas[0];
  enum { COUNT = 64 };
  ink_code_range_array_t* values[2] = {
    ink_code_range_array_new(compiler, arena),
    ink_code_range_array_new(compiler, arena)
  };
  ink_usize_to_code_range_array_map_t* map = ink_usize_to_code_range_array_map_new(compiler, arena);
  for (size_t round = 0; round < 2; round++) {
    for (size_t i = 0; i < COUNT; i++) {
      size_t key = round == 0 ? scrambled(i, COUNT) : COUNT - 1 - i;
      if (round == 1 && key % 2 != 0) {
        continue;
      }
      ink_usize_to_code_range_array_map_put(compiler, arena, map, key, values[round]);
    }
  }
  CHECK_EQ(map->len, COUNT, "the keys set twice are in the map once");
  for (size_t i = 0; i < COUNT; i++) {
    size_t key = scrambled(i, COUNT);
    CHECK_EQ(map->entries[i].key, key, "the key %zu in the order of the first puts", i);
    CHECK(map->entries[i].value == values[key % 2 == 0 ? 1 : 0], "the last value of the key %u", (unsigned)key);
    CHECK_EQ(ink_usize_to_code_range_array_map_index(map, key), i, "the index of the key %u", (unsigned)key);
  }
}

static void test_map(const void* arg) {
  (void)arg;
  CHECK_EQ(run_in_compiler(1 << 20, map_body, NULL), NK_SUCCESS, "the map");
}

static void arena_limit_body(ink_compiler_t* compiler, void* context) {
  (void)context;
  ink_arena_t* arena = &compiler->arenas[0];
  ink_u32_set_t* set = ink_u32_set_new(compiler, arena);
  for (uint32_t code = 0; code < 4096; code++) {
    ink_u32_set_add(compiler, arena, set, code);
  }
}

static void test_arena_limit(const void* arg) {
  (void)arg;
  CHECK_EQ(
    run_in_compiler(4096, arena_limit_body, NULL),
    NK_ERR_ARENA_SIZE_LIMIT_EXCEEDED,
    "the limit of the arena of a set"
  );
}

static size_t all_arenas_size(const ink_compiler_t* compiler) {
  size_t size = 0;
  for (size_t i = 0; i < 2; i++) {
    size += compiler->arenas[i].size + compiler->caller_arenas[i].size + compiler->callee_arenas[i].size;
  }
  return size;
}

static void fill_arenas(ink_compiler_t* compiler) {
  for (size_t i = 0; i < 2; i++) {
    ink_compiler_alloc(compiler, &compiler->arenas[i], 2048);
  }
}

enum { LIMIT_OF_ALL_ARENAS = 1 << 15 };

static void arenas_limit_body(ink_compiler_t* compiler, void* context) {
  (void)context;
  fill_arenas(compiler);
  ink_compiler_begin_arena_boundary(compiler);
  fill_arenas(compiler);
  ink_compiler_prepare_arena_boundary_copy(compiler);
  fill_arenas(compiler);
  for (size_t i = 0; i < 2; i++) {
    CHECK(
      compiler->arenas[i].size > 0 && compiler->caller_arenas[i].size > 0 && compiler->callee_arenas[i].size > 0,
      "the arenas %zu in use",
      i
    );
  }
  for (size_t i = 0; i < LIMIT_OF_ALL_ARENAS; i++) {
    ink_compiler_alloc(compiler, &compiler->arenas[0], 256);
  }
}

static void test_arena_limit_of_all_arenas(const void* arg) {
  (void)arg;
  enum { LIMIT = LIMIT_OF_ALL_ARENAS };
  ink_compiler_t compiler;
  ink_compiler_init(&compiler, LIMIT);
  nk_error_t err = ink_compiler_run(&compiler, arenas_limit_body, NULL);
  CHECK_EQ(err, NK_ERR_ARENA_SIZE_LIMIT_EXCEEDED, "the limit of all the arenas");
  CHECK(all_arenas_size(&compiler) <= LIMIT, "%zu bytes in all the arenas", all_arenas_size(&compiler));
  ink_compiler_end_arena_boundary(&compiler);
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

typedef struct {
  nk_encoding_cache_t* cache;
  ink_case_folds_t folds;
} case_folds_t;

static void case_folds_init_body(ink_compiler_t* compiler, void* context) {
  case_folds_t* folds = context;
  ink_case_folds_init(compiler, &compiler->arenas[0], &folds->folds, &nk_encoding_utf_8, folds->cache);
}

static void case_folds_body(ink_compiler_t* compiler, void* context) {
  ink_arena_t* arena = &compiler->arenas[0];
  ink_case_folds_t* folds = &((case_folds_t*)context)->folds;
  nk_case_fold_t full = nk_case_fold_default();
  nk_case_fold_t simple = {.kind = NK_CASE_FOLD_SIMPLE, .locale = NK_CASE_FOLD_LOCALE_NONE};

  ink_u32_array_t* fold_classes = ink_case_folds_fold_classes(compiler, arena, folds, &full, NK_CHARSET_COMPAT);
  ink_u32_array_t* members = ink_case_folds_fold_members(compiler, arena, folds, &full, NK_CHARSET_COMPAT);
  if (CHECK(members->len > 0 && members->len % 2 == 0, "the members")) {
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
  ink_u32_array_t* again = ink_case_folds_simple_members(compiler, arena, folds, &full, NK_CHARSET_COMPAT);
  CHECK(again->items != members->items, "the members of the simple case folding");
  members = ink_case_folds_fold_members(compiler, arena, folds, &simple, NK_CHARSET_COMPAT);
  CHECK(again->items == members->items, "the members are kept in the cache");

  ink_u32_array_t* sequence = ink_u32_array_new(compiler, arena);
  ink_u32_array_push(compiler, arena, sequence, 0x73);
  ink_u32_array_push(compiler, arena, sequence, 0x73);
  ink_u32_array_t* codes = ink_case_folds_folding_to(compiler, arena, folds, sequence, &full, NK_CHARSET_COMPAT);
  if (CHECK(codes->len >= 2, "the codes that fold to ss")) {
    CHECK_EQ(codes->items[0], 0xDF, "ß folds to ss");
    CHECK_EQ(codes->items[1], 0x1E9E, "ẞ folds to ss");
  }
  sequence->len = 1;
  sequence->items[0] = 0x61;
  codes = ink_case_folds_folding_to(compiler, arena, folds, sequence, &full, NK_CHARSET_COMPAT);
  static const uint32_t to_a[] = {0x41, 0x61};
  CHECK(same_codes(codes, to_a, 2), "the codes that fold to a");

  static const struct {
    uint32_t code;
    bool other;
  } others[] = {{0x73, true}, {0x307, true}, {0x41, false}, {0x41, false}};
  for (size_t i = 0; i < sizeof(others) / sizeof(others[0]); i++) {
    bool other = ink_case_folds_folded_from_others(compiler, arena, folds, others[i].code, &full, NK_CHARSET_COMPAT);
    CHECK_EQ(other, others[i].other, "in the case folding of others");
  }
}

static void invalid_case_fold_body(ink_compiler_t* compiler, void* context) {
  ink_case_folds_t* folds = &((case_folds_t*)context)->folds;
  nk_case_fold_t invalid = {.kind = NK_CASE_FOLD_FULL, .locale = (nk_case_fold_locale_t)99};
  ink_case_folds_multi_folds(compiler, &compiler->arenas[0], folds, &invalid, NK_CHARSET_COMPAT);
}

static void test_case_folds(const void* arg) {
  (void)arg;
  ink_compiler_t compiler;
  ink_compiler_init(&compiler, 1 << 24);
  case_folds_t folds = {.cache = nk_encoding_cache_new()};
  if (
    CHECK(folds.cache != NULL, "a cache") &&
    CHECK_EQ(ink_compiler_run(&compiler, case_folds_init_body, &folds), NK_SUCCESS, "init")
  ) {
    CHECK_EQ(ink_compiler_run(&compiler, case_folds_body, &folds), NK_SUCCESS, "the case foldings");
    CHECK_EQ(
      ink_compiler_run(&compiler, invalid_case_fold_body, &folds),
      NK_ERR_INVALID_CASE_FOLD,
      "the foldings to two codes or more of an invalid case folding"
    );
  }
  nk_encoding_cache_free(folds.cache);
  ink_compiler_free(&compiler);
}

void compiler_maps_register(test_add_fn_t add) {
  add("compiler_maps/set", test_set, NULL);
  add("compiler_maps/map", test_map, NULL);
  add("compiler_maps/arena_limit", test_arena_limit, NULL);
  add("compiler_maps/arena_limit_of_all_arenas", test_arena_limit_of_all_arenas, NULL);
  add("compiler_maps/case_folds", test_case_folds, NULL);
}
