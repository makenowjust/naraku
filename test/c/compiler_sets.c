#include "test_support.h"

#include <naraku/error.h>
#include <naraku/internal/compiler.h>

#define MAX_CODE INK_CODE_RANGES_MAX_CODE

static ink_range_array_t*
make_ranges(ink_compiler_t* compiler, ink_arena_t* arena, const uint32_t* codes, size_t count) {
  ink_range_array_t* ranges = ink_range_array_new(compiler, arena);
  for (size_t i = 0; i < count; i++) {
    nk_range_t range = {codes[2 * i], codes[2 * i + 1]};
    ink_range_array_push(compiler, arena, ranges, range);
  }
  return ranges;
}

static void check_ranges(const ink_range_array_t* ranges, const uint32_t* codes, size_t count, const char* what) {
  if (!CHECK_EQ(ranges->len, count, "%s: the number of ranges", what)) {
    return;
  }
  for (size_t i = 0; i < count; i++) {
    CHECK_EQ(ranges->items[i].first, codes[2 * i], "%s: the first code of the range %zu", what, i);
    CHECK_EQ(ranges->items[i].last, codes[2 * i + 1], "%s: the last code of the range %zu", what, i);
  }
}

// Runs `body` in a new compiler of `size_limit`, and returns its error.
static nk_error_t run_in_compiler(size_t size_limit, ink_compiler_body_t body, void* context) {
  ink_compiler_t compiler;
  ink_compiler_init(&compiler, size_limit);
  nk_error_t err = ink_compiler_run(&compiler, body, context);
  ink_compiler_free(&compiler);
  return err;
}

static void complement_body(ink_compiler_t* compiler, void* context) {
  (void)context;
  ink_arena_t* arena = &compiler->arenas[0];

  static const uint32_t to_the_end[] = {0, 5, 10, MAX_CODE};
  static const uint32_t between[] = {6, 9};
  ink_range_array_t* result = ink_code_ranges_complement(compiler, arena, make_ranges(compiler, arena, to_the_end, 2));
  check_ranges(result, between, 1, "the complement of ranges up to the largest code");

  static const uint32_t all[] = {0, MAX_CODE};
  result = ink_code_ranges_complement(compiler, arena, make_ranges(compiler, arena, all, 1));
  check_ranges(result, NULL, 0, "the complement of all the codes");

  static const uint32_t last_code[] = {MAX_CODE, MAX_CODE};
  static const uint32_t but_last_code[] = {0, MAX_CODE - 1};
  result = ink_code_ranges_complement(compiler, arena, make_ranges(compiler, arena, last_code, 1));
  check_ranges(result, but_last_code, 1, "the complement of the largest code");

  result = ink_code_ranges_complement(compiler, arena, make_ranges(compiler, arena, NULL, 0));
  check_ranges(result, all, 1, "the complement of no code");
}

static void test_complement_at_the_largest_code(const void* arg) {
  (void)arg;
  CHECK_EQ(run_in_compiler(1 << 20, complement_body, NULL), NK_SUCCESS, "the complements");
}

static void operations_body(ink_compiler_t* compiler, void* context) {
  (void)context;
  ink_arena_t* arena = &compiler->arenas[0];

  static const uint32_t written[] = {20, 30, 1, 2, MAX_CODE - 1, MAX_CODE, 3, 3, 25, 40, 0, 0};
  static const uint32_t normalized[] = {0, 3, 20, 40, MAX_CODE - 1, MAX_CODE};
  check_ranges(
    ink_code_ranges_normalize(compiler, arena, make_ranges(compiler, arena, written, 6)),
    normalized,
    3,
    "normalize"
  );

  static const uint32_t a_codes[] = {0, 10, 20, 30};
  static const uint32_t b_codes[] = {5, 19, 31, MAX_CODE};
  ink_range_array_t* a = make_ranges(compiler, arena, a_codes, 2);
  ink_range_array_t* b = make_ranges(compiler, arena, b_codes, 2);

  static const uint32_t union_codes[] = {0, MAX_CODE};
  check_ranges(ink_code_ranges_union(compiler, arena, a, b), union_codes, 1, "union");

  static const uint32_t intersection_codes[] = {5, 10};
  check_ranges(ink_code_ranges_intersection(compiler, arena, a, b), intersection_codes, 1, "intersection");

  static const uint32_t difference_codes[] = {0, 4, 20, 30};
  check_ranges(ink_code_ranges_difference(compiler, arena, a, b), difference_codes, 2, "difference");

  CHECK(ink_code_ranges_include(a, 0), "0 in a");
  CHECK(ink_code_ranges_include(a, 25), "25 in a");
  CHECK(!ink_code_ranges_include(a, 15), "15 not in a");
  CHECK(!ink_code_ranges_include(a, MAX_CODE), "the largest code not in a");
  CHECK(ink_code_ranges_include(b, MAX_CODE), "the largest code in b");
}

static void test_operations(const void* arg) {
  (void)arg;
  CHECK_EQ(run_in_compiler(1 << 20, operations_body, NULL), NK_SUCCESS, "the operations");
}

typedef struct {
  ink_class_set_node_array_t* nodes;
  ink_class_set_key_array_t* keys;
  ink_u32_array_array_t* fold_classes;
} class_set_parts_t;

static class_set_parts_t new_parts(ink_compiler_t* compiler, ink_arena_t* arena) {
  return (class_set_parts_t){
    .nodes = ink_class_set_node_array_new(compiler, arena),
    .keys = ink_class_set_key_array_new(compiler, arena),
    .fold_classes = ink_u32_array_array_new(compiler, arena),
  };
}

static void add_node(
  ink_compiler_t* compiler,
  ink_arena_t* arena,
  class_set_parts_t* parts,
  ink_class_set_kind_t kind,
  size_t subtree_end,
  ink_range_array_t* ranges,
  size_t key,
  size_t span_offset
) {
  ink_usize_array_t* keys = ink_usize_array_new(compiler, arena);
  if (kind == INK_CLASS_SET_KIND_STRINGS) {
    ink_usize_array_push(compiler, arena, keys, key);
  }
  if (ranges == NULL) {
    ranges = ink_range_array_new(compiler, arena);
  }
  ink_class_set_node_t node = {kind, subtree_end, ranges, keys, span_offset, 3};
  ink_class_set_node_array_push(compiler, arena, parts->nodes, node);
}

static void add_key_ab(ink_compiler_t* compiler, ink_arena_t* arena, class_set_parts_t* parts) {
  ink_class_set_key_t key = {.codes = ink_u32_array_new(compiler, arena), .chars = ink_u32_array_new(compiler, arena)};
  ink_u32_array_push(compiler, arena, key.codes, 'a');
  ink_u32_array_push(compiler, arena, key.codes, 'b');
  ink_class_set_key_array_push(compiler, arena, parts->keys, key);
}

static void class_sets_body(ink_compiler_t* compiler, void* context) {
  (void)context;
  ink_arena_t* arena = &compiler->arenas[0];
  static const uint32_t letters[] = {'a', 'z'};
  static const uint32_t middle[] = {'b', 'y'};
  static const uint32_t ends[] = {'a', 'a', 'z', 'z'};
  class_set_parts_t parts = new_parts(compiler, arena);
  add_key_ab(compiler, arena, &parts);
  ink_range_array_t* letter_ranges = make_ranges(compiler, arena, letters, 1);
  ink_range_array_t* middle_ranges = make_ranges(compiler, arena, middle, 1);
  add_node(compiler, arena, &parts, INK_CLASS_SET_KIND_UNION, 5, NULL, 0, 0);
  add_node(compiler, arena, &parts, INK_CLASS_SET_KIND_DIFFERENCE, 4, NULL, 0, 0);
  add_node(compiler, arena, &parts, INK_CLASS_SET_KIND_RANGES, 3, letter_ranges, 0, 0);
  add_node(compiler, arena, &parts, INK_CLASS_SET_KIND_RANGES, 4, middle_ranges, 0, 0);
  add_node(compiler, arena, &parts, INK_CLASS_SET_KIND_STRINGS, 5, NULL, 0, 0);
  ink_class_set_t set;
  ink_class_set_init(compiler, arena, &set, parts.nodes, parts.keys, parts.fold_classes, false);
  check_ranges(set.singles, ends, 2, "the characters of the class set");
  if (CHECK_EQ(set.sequences->len, 1, "the sequences of the class set")) {
    CHECK_EQ(set.sequences->items[0]->len, 2, "the sequence ab");
  }
}

static void complement_of_strings_body(ink_compiler_t* compiler, void* context) {
  (void)context;
  ink_arena_t* arena = &compiler->arenas[0];
  static const uint32_t letters[] = {'a', 'z'};
  class_set_parts_t parts = new_parts(compiler, arena);
  add_key_ab(compiler, arena, &parts);
  add_node(compiler, arena, &parts, INK_CLASS_SET_KIND_INTERSECTION, 4, NULL, 0, 0);
  add_node(compiler, arena, &parts, INK_CLASS_SET_KIND_RANGES, 2, make_ranges(compiler, arena, letters, 1), 0, 0);
  add_node(compiler, arena, &parts, INK_CLASS_SET_KIND_COMPLEMENT, 4, NULL, 0, 7);
  add_node(compiler, arena, &parts, INK_CLASS_SET_KIND_STRINGS, 4, NULL, 0, 0);
  ink_class_set_t set;
  ink_class_set_init(compiler, arena, &set, parts.nodes, parts.keys, parts.fold_classes, false);
}

static void test_class_sets(const void* arg) {
  (void)arg;
  CHECK_EQ(run_in_compiler(1 << 20, class_sets_body, NULL), NK_SUCCESS, "the class set");
  ink_compiler_t compiler;
  ink_compiler_init(&compiler, 1 << 20);
  nk_error_t err = ink_compiler_run(&compiler, complement_of_strings_body, NULL);
  CHECK_EQ(err, NK_ERR_COMPLEMENT_OF_STRINGS, "the error of a complement of strings");
  CHECK_EQ(compiler.error_offset, 7, "the offset of the error");
  CHECK_EQ(compiler.error_length, 3, "the length of the error");
  ink_compiler_free(&compiler);
}

typedef struct {
  ink_range_array_t* ranges;
  ink_range_array_t* result;
} ranges_t;

static void spread_ranges_body(ink_compiler_t* compiler, void* context) {
  ranges_t* ranges = context;
  ink_arena_t* arena = &compiler->arenas[0];
  enum { COUNT = 2000 };
  ranges->ranges = ink_range_array_new(compiler, arena);
  for (uint32_t i = COUNT; i > 0; i--) {
    nk_range_t range = {2 * i, 2 * i};
    ink_range_array_push(compiler, arena, ranges->ranges, range);
  }
  ranges->result = ink_code_ranges_normalize(compiler, arena, ranges->ranges);
  if (CHECK_EQ(ranges->result->len, COUNT, "the ranges that do not touch")) {
    CHECK_EQ(ranges->result->items[0].first, 2, "the first range");
  }
}

static void normalize_body(ink_compiler_t* compiler, void* context) {
  ranges_t* ranges = context;
  ink_code_ranges_normalize(compiler, &compiler->arenas[0], ranges->ranges);
}

static void complement_of_ranges_body(ink_compiler_t* compiler, void* context) {
  ranges_t* ranges = context;
  ink_code_ranges_complement(compiler, &compiler->arenas[0], ranges->result);
}

static void test_arena_limit(const void* arg) {
  (void)arg;
  ink_compiler_t compiler;
  ink_compiler_init(&compiler, 1 << 20);
  ranges_t ranges = {NULL, NULL};
  if (CHECK_EQ(ink_compiler_run(&compiler, spread_ranges_body, &ranges), NK_SUCCESS, "normalize in a larger arena")) {
    CHECK_EQ(
      run_in_compiler(4096, normalize_body, &ranges),
      NK_ERR_ARENA_SIZE_LIMIT_EXCEEDED,
      "the limit of the arena of normalize"
    );
    CHECK_EQ(
      run_in_compiler(4096, complement_of_ranges_body, &ranges),
      NK_ERR_ARENA_SIZE_LIMIT_EXCEEDED,
      "the limit of the arena of complement"
    );
  }
  ink_compiler_free(&compiler);
}

typedef struct {
  uint32_t key;
  uint32_t index;
} keyed_t;

static int compare_keys(const void* left, const void* right, void* context) {
  ++*(size_t*)context;
  uint32_t a = ((const keyed_t*)left)->key;
  uint32_t b = ((const keyed_t*)right)->key;
  return (a > b) - (a < b);
}

enum { MAX_SORTED = 1000 };

static keyed_t sorted_items[MAX_SORTED];

static const size_t sorted_lens[] = {0, 1, 2, 3, 15, 16, 17, 31, 32, 33, 48, 64, 65, 100, 257, MAX_SORTED};

static void sort_body(ink_compiler_t* compiler, void* context) {
  (void)context;
  ink_arena_t* arena = &compiler->arenas[0];
  keyed_t* items = sorted_items;
  uint32_t seed = 12345;
  for (size_t n = 0; n < sizeof(sorted_lens) / sizeof(sorted_lens[0]); n++) {
    size_t len = sorted_lens[n];
    for (size_t i = 0; i < len; i++) {
      seed = seed * 1103515245 + 12345;
      items[i] = (keyed_t){(seed >> 16) % 23, (uint32_t)i};
    }
    size_t calls = 0;
    ink_compiler_sort(compiler, arena, items, len, sizeof(keyed_t), compare_keys, &calls);
    for (size_t i = 1; i < len; i++) {
      const keyed_t* a = &items[i - 1];
      const keyed_t* b = &items[i];
      bool ordered = a->key < b->key || (a->key == b->key && a->index < b->index);
      if (!CHECK(ordered, "the items %zu and %zu of %zu in order", i - 1, i, len)) {
        break;
      }
    }
  }
  CHECK_EQ(arena->size, 0, "the room of the sorts");

  for (uint32_t step = 1; step <= 3; step += 2) {
    for (size_t n = 0; n < sizeof(sorted_lens) / sizeof(sorted_lens[0]); n++) {
      size_t len = sorted_lens[n];
      if (len < 2) {
        continue;
      }
      for (size_t i = 0; i < len; i++) {
        items[i] = (keyed_t){(uint32_t)(len - 1 - i) / step, (uint32_t)i};
      }
      size_t calls = 0;
      ink_compiler_sort(compiler, arena, items, len, sizeof(keyed_t), compare_keys, &calls);
      CHECK(calls < 2 * len, "the comparisons of %zu descending items by %u", len, step);
      for (size_t i = 1; i < len; i++) {
        const keyed_t* a = &items[i - 1];
        const keyed_t* b = &items[i];
        bool ordered = a->key < b->key || (a->key == b->key && a->index < b->index);
        if (!CHECK(ordered, "the items %zu and %zu of %zu descending by %u in order", i - 1, i, len, step)) {
          break;
        }
      }
    }
  }
}

static void sort_in_small_arena_body(ink_compiler_t* compiler, void* context) {
  (void)context;
  uint32_t seed = 54321;
  for (size_t i = 0; i < MAX_SORTED; i++) {
    seed = seed * 1103515245 + 12345;
    sorted_items[i] = (keyed_t){(seed >> 16) % 23, (uint32_t)i};
  }
  size_t calls = 0;
  ink_compiler_sort(compiler, &compiler->arenas[0], sorted_items, MAX_SORTED, sizeof(keyed_t), compare_keys, &calls);
}

static void test_sort(const void* arg) {
  (void)arg;
  CHECK_EQ(run_in_compiler(1 << 20, sort_body, NULL), NK_SUCCESS, "the sorts");
  CHECK_EQ(
    run_in_compiler(4096, sort_in_small_arena_body, NULL),
    NK_ERR_ARENA_SIZE_LIMIT_EXCEEDED,
    "the limit of the arena of the sort"
  );
}

static bool at_least(const void* item, void* context) {
  return *(const uint32_t*)item >= *(const uint32_t*)context;
}

static void test_bsearch_index(const void* arg) {
  (void)arg;
  static const uint32_t codes[] = {2, 4, 4, 4, 9, 10, 15};
  enum { LEN = sizeof(codes) / sizeof(codes[0]) };
  for (uint32_t code = 0; code <= 16; code++) {
    size_t expected = 0;
    while (expected < LEN && codes[expected] < code) {
      expected++;
    }
    for (size_t len = 0; len <= LEN; len++) {
      size_t index = ink_compiler_bsearch_index(codes, len, sizeof(uint32_t), at_least, &code);
      CHECK_EQ(index, expected < len ? expected : len, "the first code of %zu at least %u", len, (unsigned)code);
    }
  }
}

void compiler_sets_register(test_add_fn_t add) {
  add("compiler_sets/complement_at_the_largest_code", test_complement_at_the_largest_code, NULL);
  add("compiler_sets/operations", test_operations, NULL);
  add("compiler_sets/class_sets", test_class_sets, NULL);
  add("compiler_sets/arena_limit", test_arena_limit, NULL);
  add("compiler_sets/sort", test_sort, NULL);
  add("compiler_sets/bsearch_index", test_bsearch_index, NULL);
}
