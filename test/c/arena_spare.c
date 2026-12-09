#include "test_support.h"

#include <naraku/error.h>
#include <naraku/internal/arena.h>

#if defined(__SANITIZE_ADDRESS__)
#define TEST_ASAN 1
#elif defined(__has_feature)
#if __has_feature(address_sanitizer)
#define TEST_ASAN 1
#endif
#endif

#ifdef TEST_ASAN
#include <sanitizer/asan_interface.h>
#endif

static void init_with_spare(ink_arena_t* arena, ink_arena_spare_t* spare, size_t size_limit) {
  ink_arena_init(arena, size_limit);
  arena->spare = spare;
}

static void test_takes_the_chunks_given_up(const void* arg) {
  (void)arg;
  ink_arena_spare_t spare;
  ink_arena_spare_init(&spare);
  ink_arena_t first;
  init_with_spare(&first, &spare, 1 << 24);
  void* object = NULL;
  CHECK(ink_arena_alloc(&first, 64, &object) == NK_SUCCESS, "an object of the first arena");
  size_t size = first.size;
  ink_arena_free(&first);
  CHECK_EQ(spare.size, size, "the chunk given up");

  ink_arena_t second;
  init_with_spare(&second, &spare, 1 << 24);
  void* again = NULL;
  CHECK(ink_arena_alloc(&second, 64, &again) == NK_SUCCESS, "an object of the second arena");
  CHECK(again == object, "the chunk taken again");
  CHECK_EQ(spare.size, 0, "no chunk left");
  ink_arena_free(&second);
  ink_arena_spare_free(&spare);
}

static void test_frees_the_chunks_before_a_new_one(const void* arg) {
  (void)arg;
  ink_arena_spare_t spare;
  ink_arena_spare_init(&spare);
  ink_arena_t first;
  init_with_spare(&first, &spare, 1 << 24);
  void* object = NULL;
  CHECK(ink_arena_alloc(&first, 64, &object) == NK_SUCCESS, "an object of the first arena");
  ink_arena_free(&first);
  CHECK(spare.size > 0, "the chunk given up");

  ink_arena_t second;
  init_with_spare(&second, &spare, 1 << 24);
  CHECK(ink_arena_alloc(&second, 5000, &object) == NK_SUCCESS, "an object larger than the chunk kept");
  CHECK_EQ(spare.size, 0, "no chunk kept after a new one");
  ink_arena_free(&second);
  ink_arena_spare_free(&spare);
}

static void test_keeps_chunks_up_to_the_limit(const void* arg) {
  (void)arg;
  ink_arena_spare_t spare;
  ink_arena_spare_init(&spare);
  ink_arena_t arena;
  init_with_spare(&arena, &spare, 1 << 24);
  for (int i = 0; i < 16; i++) {
    void* object = NULL;
    CHECK(ink_arena_alloc(&arena, 3000, &object) == NK_SUCCESS, "the object %d", i);
  }
  CHECK(arena.size > INK_ARENA_SPARE_LIMIT, "chunks of more than the limit");
  ink_arena_free(&arena);
  CHECK(spare.size > 0 && spare.size <= INK_ARENA_SPARE_LIMIT, "the chunks kept: %zu", spare.size);
  ink_arena_spare_free(&spare);
  CHECK_EQ(spare.size, 0, "no chunk after the spare is freed");
}

// An arena with a spare grows and fails as one without it.
static void test_grows_as_without_the_spare(const void* arg) {
  (void)arg;
  ink_arena_spare_t spare;
  ink_arena_spare_init(&spare);
  ink_arena_t filler;
  init_with_spare(&filler, &spare, 1 << 24);
  static const size_t filler_sizes[] = {100, 1500, 3000, 6000, 20};
  for (size_t i = 0; i < sizeof(filler_sizes) / sizeof(filler_sizes[0]); i++) {
    void* object = NULL;
    CHECK(ink_arena_alloc(&filler, filler_sizes[i], &object) == NK_SUCCESS, "the filler %zu", i);
  }
  ink_arena_free(&filler);
  CHECK(spare.size > 0, "chunks in the spare");

  ink_arena_t with;
  ink_arena_t without;
  init_with_spare(&with, &spare, 9000);
  ink_arena_init(&without, 9000);
  static const size_t sizes[] = {700, 700, 1800, 2500, 3000, 500, 4000};
  for (size_t i = 0; i < sizeof(sizes) / sizeof(sizes[0]); i++) {
    void* a = NULL;
    void* b = NULL;
    nk_error_t err_with = ink_arena_alloc(&with, sizes[i], &a);
    nk_error_t err_without = ink_arena_alloc(&without, sizes[i], &b);
    CHECK_EQ(err_with, err_without, "the result of the allocation %zu", i);
    CHECK_EQ(with.size, without.size, "the size after the allocation %zu", i);
  }
  ink_arena_free(&with);
  ink_arena_free(&without);
  ink_arena_spare_free(&spare);
}

#ifdef TEST_ASAN
static void test_poisons_the_chunks_kept(const void* arg) {
  (void)arg;
  ink_arena_spare_t spare;
  ink_arena_spare_init(&spare);
  ink_arena_t arena;
  init_with_spare(&arena, &spare, 1 << 24);
  void* object = NULL;
  CHECK(ink_arena_alloc(&arena, 64, &object) == NK_SUCCESS, "an object");
  ink_arena_free(&arena);
  CHECK(__asan_address_is_poisoned(object) != 0, "the object in the chunk kept is poisoned");
  ink_arena_spare_free(&spare);
}
#endif

void arena_spare_register(test_add_fn_t add) {
  add("arena_spare/takes_the_chunks_given_up", test_takes_the_chunks_given_up, NULL);
  add("arena_spare/frees_the_chunks_before_a_new_one", test_frees_the_chunks_before_a_new_one, NULL);
  add("arena_spare/keeps_chunks_up_to_the_limit", test_keeps_chunks_up_to_the_limit, NULL);
  add("arena_spare/grows_as_without_the_spare", test_grows_as_without_the_spare, NULL);
#ifdef TEST_ASAN
  add("arena_spare/poisons_the_chunks_kept", test_poisons_the_chunks_kept, NULL);
#endif
}
