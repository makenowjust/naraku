/**
 * The program of the build with the allocator of the host (the Makefile of
 * this directory, `rake test:builds`): Naraku compiled with
 * `-DNARAKU_XALLOCATOR` and the allocator of naraku_xallocator.h parses a
 * pattern, and derives the ranges of properties and builds the classes of
 * case folding into a cache. The allocator keeps the blocks alive, so the
 * program checks that Naraku allocates through it, gives the sizes of the
 * blocks it frees or reallocates (always by the sized functions), and frees
 * every block, also when an allocation fails at any point.
 */

#include <naraku/encoding.h>
#include <naraku/syntax.h>

#include "naraku_xallocator.h"

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int failures;

static void check(int ok, const char* what) {
  if (!ok) {
    fprintf(stderr, "failed: %s\n", what);
    failures++;
  }
}

// ============================================================================
//
// The allocator: the blocks alive and their sizes
//
// ============================================================================

typedef struct {
  void* ptr;
  size_t size;
} block_t;

static block_t* blocks;
static size_t blocks_len;
static size_t blocks_cap;

static size_t allocations;  // the calls that allocate (with NULL for realloc)
static size_t fail_at;      // the call of `allocations` that fails (SIZE_MAX: none)
static size_t size_mismatches;
static size_t unsized_calls;
static size_t unknown_pointers;

static void add_block(void* ptr, size_t size) {
  if (blocks_len == blocks_cap) {
    blocks_cap = blocks_cap == 0 ? 64 : blocks_cap * 2;
    blocks = realloc(blocks, blocks_cap * sizeof(block_t));
    if (blocks == NULL) {
      abort();
    }
  }
  blocks[blocks_len++] = (block_t){.ptr = ptr, .size = size};
}

// Removes the block of `ptr`, checking its size if `sized`.
static void remove_block(void* ptr, size_t size, bool sized) {
  for (size_t i = blocks_len; i > 0; i--) {
    if (blocks[i - 1].ptr == ptr) {
      if (sized && blocks[i - 1].size != size) {
        size_mismatches++;
      }
      blocks[i - 1] = blocks[--blocks_len];
      return;
    }
  }
  unknown_pointers++;
}

// Whether the allocation of this call fails.
static bool fails(void) {
  return allocations++ == fail_at;
}

void* counting_malloc(size_t size) {
  if (fails()) {
    return NULL;
  }
  void* ptr = malloc(size);
  if (ptr != NULL) {
    add_block(ptr, size);
  }
  return ptr;
}

void* counting_realloc(void* ptr, size_t new_size, size_t old_size, bool sized) {
  if (!sized) {
    unsized_calls++;
  }
  if (fails()) {
    return NULL;  // the block of `ptr` stays
  }
  // The block of `ptr` is taken off before `realloc`, after which `ptr` is not
  // to be used unless it fails.
  if (ptr != NULL) {
    remove_block(ptr, old_size, sized);
  }
  void* grown = realloc(ptr, new_size);
  if (grown == NULL) {
    if (ptr != NULL) {
      add_block(ptr, old_size);  // the block of `ptr` stays
    }
    return NULL;
  }
  add_block(grown, new_size);
  return grown;
}

void counting_free(void* ptr, size_t size, bool sized) {
  if (!sized) {
    unsized_calls++;
  }
  if (ptr == NULL) {
    return;
  }
  remove_block(ptr, size, sized);
  free(ptr);
}

// ============================================================================
//
// The uses of the allocator
//
// ============================================================================

static uint8_t* pattern;
static size_t pattern_len;

// Makes a pattern large enough for several chunks of the arena.
static void make_pattern(void) {
  static const char piece[] = "(a|[b-z\\p{Greek}]+?)";
  const size_t count = 3000;
  pattern_len = (sizeof(piece) - 1) * count + 2;
  pattern = malloc(pattern_len);
  if (pattern == NULL) {
    abort();
  }
  for (size_t i = 0; i < count; i++) {
    memcpy(pattern + i * (sizeof(piece) - 1), piece, sizeof(piece) - 1);
  }
  memcpy(pattern + pattern_len - 2, "\\1", 2);
}

// Parses the pattern; the error, or NK_SUCCESS.
static nk_error_t parse(void) {
  nk_parser_t parser;
  nk_error_t err =
    nk_parser_init(pattern, pattern + pattern_len, &nk_encoding_utf_8, nk_parser_options_default(), &parser);
  if (err != NK_SUCCESS) {
    return err;
  }
  nk_node_t* node;
  err = nk_parser_parse(&parser, &node);
  if (err == NK_SUCCESS) {
    err = nk_parser_postprocess(&parser, node);
  }
  nk_parser_free(&parser);
  return err;
}

// Derives the ranges of a few properties into a cache: of mapped charsets (with
// the linear ranges of GB18030) and of a limited Unicode charset.
static nk_error_t derive_ranges(void) {
  static const struct {
    const nk_encoding_t* enc;
    const char* name;
  } queries[] = {
    {&nk_encoding_shift_jis, "L"},
    {&nk_encoding_shift_jis, "Cn"},
    {&nk_encoding_gb18030, "L"},
    {&nk_encoding_gb18030, "Cn"},
    {&nk_encoding_euc_jp, "Greek"},
    {&nk_encoding_us_ascii, "Lu"},
    {&nk_encoding_us_ascii, "Ll"},
    {&nk_encoding_shift_jis, "L"},  // from the cache
  };
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (cache == NULL) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  nk_error_t err = NK_SUCCESS;
  for (size_t i = 0; i < sizeof(queries) / sizeof(queries[0]) && err == NK_SUCCESS; i++) {
    nk_char_prop_t char_prop;
    if (nk_prop_lookup((const uint8_t*)queries[i].name, strlen(queries[i].name), &char_prop) != NK_SUCCESS) {
      fprintf(stderr, "unknown property: %s\n", queries[i].name);
      abort();
    }
    nk_ranges_t ranges;
    err = nk_encoding_prop_ranges_cached(queries[i].enc, NK_CHARSET_CONSISTENT, char_prop, cache, &ranges);
    if (err == NK_SUCCESS && ranges.len == 0) {
      fprintf(stderr, "no ranges: %s\n", queries[i].name);
      abort();
    }
  }
  nk_encoding_cache_free(cache);
  return err;
}

// Builds the classes of case folding of a few charsets and case foldings
// into a cache (more than the first room for them), and asks whether a code
// is folded from others. After a failing allocation, the next calls go on
// with the cache: the classes that they give are still those of
// `nk_encoding_fold_classes`. Returns the first error.
static nk_error_t build_fold_classes(void) {
  static const struct {
    const nk_encoding_t* enc;
    nk_charset_mode_t mode;
    nk_case_fold_t case_fold;
  } queries[] = {
    {&nk_encoding_utf_8, NK_CHARSET_COMPAT, {NK_CASE_FOLD_FULL, NK_CASE_FOLD_LOCALE_NONE}},
    {&nk_encoding_utf_8, NK_CHARSET_COMPAT, {NK_CASE_FOLD_SIMPLE, NK_CASE_FOLD_LOCALE_TURKIC}},
    {&nk_encoding_shift_jis, NK_CHARSET_CONSISTENT, {NK_CASE_FOLD_FULL, NK_CASE_FOLD_LOCALE_NONE}},
    {&nk_encoding_shift_jis, NK_CHARSET_COMPAT, {NK_CASE_FOLD_FULL, NK_CASE_FOLD_LOCALE_NONE}},
    {&nk_encoding_us_ascii, NK_CHARSET_CONSISTENT, {NK_CASE_FOLD_SIMPLE, NK_CASE_FOLD_LOCALE_NONE}},
    {&nk_encoding_euc_jp, NK_CHARSET_COMPAT, {NK_CASE_FOLD_FULL, NK_CASE_FOLD_LOCALE_ASCII}},
    {&nk_encoding_utf_8, NK_CHARSET_COMPAT, {NK_CASE_FOLD_FULL, NK_CASE_FOLD_LOCALE_NONE}},  // from the cache
  };
  static uint32_t expected[8192];
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (cache == NULL) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  nk_error_t first = NK_SUCCESS;
  for (size_t i = 0; i < sizeof(queries) / sizeof(queries[0]); i++) {
    const nk_encoding_t* enc = queries[i].enc;
    nk_charset_mode_t m = queries[i].mode;
    nk_case_fold_t case_fold = queries[i].case_fold;
    const uint32_t* classes;
    size_t len;
    nk_error_t err = nk_encoding_fold_classes_cached(enc, m, case_fold, cache, &classes, &len);
    if (err == NK_SUCCESS) {
      size_t size = nk_encoding_fold_classes(enc, m, case_fold, expected, sizeof(expected) / sizeof(expected[0]));
      if (size == 0 || size > sizeof(expected) / sizeof(expected[0])) {
        fprintf(stderr, "classes of case folding: %zu elements\n", size);
        abort();
      }
      check(len == size && memcmp(classes, expected, size * sizeof(uint32_t)) == 0, "the classes of the cache");
    } else if (first == NK_SUCCESS) {
      first = err;
    }
    bool folded = false;
    err = nk_encoding_folded_from_others_cached(enc, m, case_fold, cache, 'a', &folded);
    if (err == NK_SUCCESS) {
      check(folded, "a is folded from A");
    } else if (first == NK_SUCCESS) {
      first = err;
    }
  }
  nk_encoding_cache_free(cache);
  return first;
}

// Runs `use` without failures, then with the failure of each allocation in
// turn: it succeeds or fails by the allocation, and leaves no block.
static void check_use(nk_error_t (*use)(void), const char* name) {
  char what[256];
  fail_at = SIZE_MAX;
  allocations = 0;
  nk_error_t err = use();
  size_t total = allocations;
  snprintf(what, sizeof(what), "%s: succeeds (%d)", name, (int)err);
  check(err == NK_SUCCESS, what);
  snprintf(what, sizeof(what), "%s: allocates through the allocator of the host", name);
  check(total > 1, what);
  snprintf(what, sizeof(what), "%s: frees every block (%zu left)", name, blocks_len);
  check(blocks_len == 0, what);

  for (size_t n = 0; n < total; n++) {
    fail_at = n;
    allocations = 0;
    err = use();
    snprintf(what, sizeof(what), "%s, allocation %zu of %zu failing: fails by it (%d)", name, n, total, (int)err);
    check(err == NK_ERR_MEMORY_ALLOCATION_FAILED, what);
    snprintf(
      what,
      sizeof(what),
      "%s, allocation %zu of %zu failing: frees every block (%zu left)",
      name,
      n,
      total,
      blocks_len
    );
    check(blocks_len == 0, what);
  }
  printf("%s: %zu allocations\n", name, total);
}

int main(void) {
  make_pattern();
  check_use(parse, "parse");
  check_use(derive_ranges, "derive_ranges");
  check_use(build_fold_classes, "build_fold_classes");
  check(size_mismatches == 0, "the sizes given to the sized functions are those of the blocks");
  check(unsized_calls == 0, "Naraku gives the sizes (no call of NARAKU_XREALLOC or NARAKU_XFREE)");
  check(unknown_pointers == 0, "Naraku frees only the blocks of the allocator");
  free(pattern);
  free(blocks);
  if (failures == 0) {
    printf("Naraku allocates and frees through NARAKU_XALLOCATOR\n");
  }
  return failures == 0 ? 0 : 1;
}
