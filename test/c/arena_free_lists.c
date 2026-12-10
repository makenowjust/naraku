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
#define POISONED(ptr) (__asan_address_is_poisoned(ptr) != 0)
#define UNPOISONED(ptr) (__asan_address_is_poisoned(ptr) == 0)
#else
#define POISONED(ptr) ((void)(ptr), true)
#define UNPOISONED(ptr) ((void)(ptr), true)
#endif

static void* alloc(ink_arena_t* arena, size_t size) {
  void* ptr = NULL;
  CHECK(ink_arena_alloc(arena, size, &ptr) == NK_SUCCESS, "an object of %zu bytes", size);
  return ptr;
}

// The run is taken on the slow path.
static void* alloc_slow(ink_arena_t* arena, size_t size) {
  void* ptr = NULL;
  CHECK(ink_arena_alloc_slow(arena, size, &ptr) == NK_SUCCESS, "an object of %zu bytes", size);
  return ptr;
}

static void test_reuse(const void* arg) {
  (void)arg;
  ink_arena_t arena;
  ink_arena_init(&arena, 1 << 24);
  void* a = alloc(&arena, 64);
  void* b = alloc(&arena, 64);
  CHECK(ink_arena_put_back(&arena, a, 64), "the object is of the arena");
  CHECK(POISONED(a), "the object put back is poisoned");
  CHECK(alloc(&arena, 64) == a, "the object of the same size");
  CHECK(UNPOISONED(a), "the object allocated again is not poisoned");
  CHECK(ink_arena_put_back(&arena, b, 64), "the other object is of the arena");
  CHECK(alloc(&arena, 40) == b, "an object of a class below");
  ink_arena_free(&arena);
}

static void test_larger_than_the_objects_put_back(const void* arg) {
  (void)arg;
  ink_arena_t arena;
  ink_arena_init(&arena, 1 << 24);
  void* a = alloc(&arena, 64);
  unsigned char* b = alloc(&arena, 16);
  CHECK(ink_arena_put_back(&arena, a, 64), "the object is of the arena");
  unsigned char* c = alloc(&arena, 200);
  CHECK(c == b + 16, "a larger object after the last one");
  CHECK(alloc(&arena, 64) == a, "the object put back for its size");
  ink_arena_free(&arena);
}

static void test_split(const void* arg) {
  (void)arg;
  ink_arena_t arena;
  ink_arena_init(&arena, 1 << 24);
  unsigned char* a = alloc(&arena, 1024);
  alloc(&arena, 16);
  ink_arena_put_back(&arena, a, 1024);
  unsigned char* first = alloc(&arena, 96);
  unsigned char* second = alloc_slow(&arena, 96);
  CHECK(first == a, "the first object at the start of the object put back");
  CHECK(second == a + 96, "the second object after it");
  ink_arena_free(&arena);
}

static void test_run(const void* arg) {
  (void)arg;
  ink_arena_t arena;
  ink_arena_init(&arena, 1 << 24);
  unsigned char* a = alloc(&arena, 1024);
  alloc(&arena, 16);
  ink_arena_put_back(&arena, a, 1024);
  CHECK(alloc(&arena, 96) == a, "the first object at the start of the object put back");
  CHECK(arena.run == a + 96 && arena.run_size == 1024 - 96, "the rest is the run");
  CHECK_EQ(arena.free_classes, 0ull, "the rest is not in the free lists");

  ink_arena_mark_t mark = ink_arena_mark(&arena);
  unsigned char* taken = alloc_slow(&arena, 200);
  CHECK(taken == a + 96, "an object of the run after the mark");
  CHECK(UNPOISONED(taken), "the object of the run is not poisoned");
  ink_arena_release(&arena, mark);
  CHECK(POISONED(taken), "the object of the run is released");
  CHECK(arena.run == a + 96 && arena.run_size == 1024 - 96, "the run of the mark");
  CHECK(alloc_slow(&arena, 200) == taken, "the object of the run again");
  ink_arena_free(&arena);
}

static void test_run_of_the_larger_rest(const void* arg) {
  (void)arg;
  ink_arena_t arena;
  ink_arena_init(&arena, 1 << 24);
  unsigned char* a = alloc(&arena, 512);
  alloc(&arena, 16);
  unsigned char* b = alloc(&arena, 1024);
  alloc(&arena, 16);
  ink_arena_put_back(&arena, a, 512);
  ink_arena_put_back(&arena, b, 1024);
  CHECK(alloc(&arena, 400) == a, "the smaller object put back");
  CHECK(arena.run == a + 400, "its rest is the run");
  CHECK(alloc(&arena, 300) == b, "the larger object put back");
  CHECK(arena.run == b + 304 && arena.run_size == 1024 - 304, "the larger rest is the run");
  CHECK(arena.free_classes != 0, "the smaller rest is in the free lists");
  ink_arena_free(&arena);
}

static void test_growth(const void* arg) {
  (void)arg;
  ink_arena_t arena;
  ink_arena_init(&arena, 1 << 24);
  void* a = alloc(&arena, 64);
  alloc(&arena, 16);
  void* grown = a;
  CHECK(ink_arena_grow(&arena, &grown, 64, 128) == NK_SUCCESS, "the growth");
  CHECK(grown != a, "the object is copied");
  CHECK(alloc(&arena, 64) == a, "the old object is allocated again");

  unsigned char* last = alloc(&arena, 512);
  ink_arena_put_back(&arena, last, 512);
  void* front = alloc(&arena, 64);
  CHECK(front == last, "the front of the last object");
  void* moved = front;
  CHECK(ink_arena_grow(&arena, &moved, 64, 256) == NK_SUCCESS, "the growth of the front");
  CHECK(moved != front, "the front is copied");
  ink_arena_free(&arena);
}

static void test_other_arena(const void* arg) {
  (void)arg;
  ink_arena_t arena;
  ink_arena_t other;
  ink_arena_init(&arena, 1 << 24);
  ink_arena_init(&other, 1 << 24);
  void* a = alloc(&other, 64);
  CHECK(!ink_arena_owns(&arena, a), "the object is not of the arena");
  CHECK(!ink_arena_put_back(&arena, a, 64), "the object is not put back");
  CHECK_EQ(arena.free_classes, 0ull, "the free lists are empty");
  ink_arena_free(&arena);
  ink_arena_free(&other);
}

static void test_release_drops(const void* arg) {
  (void)arg;
  ink_arena_t arena;
  ink_arena_init(&arena, 1 << 24);
  alloc(&arena, 32);
  ink_arena_mark_t mark = ink_arena_mark(&arena);
  void* a = alloc(&arena, 512);
  for (int i = 0; i < 8; i++) {
    void* b = alloc(&arena, 3000);
    ink_arena_put_back(&arena, b, 3000);
    alloc(&arena, 16);
  }
  ink_arena_put_back(&arena, a, 512);
  CHECK(arena.free_classes != 0, "objects put back after the mark");
  ink_arena_release(&arena, mark);
  CHECK_EQ(arena.free_classes, 0ull, "no object put back after the release");
  ink_arena_free(&arena);
}

static void test_release_borrowed(const void* arg) {
  (void)arg;
  ink_arena_t arena;
  ink_arena_init(&arena, 1 << 24);
  void* large = alloc(&arena, 1024);
  void* small = alloc(&arena, 64);
  alloc(&arena, 16);
  ink_arena_put_back(&arena, large, 1024);
  ink_arena_put_back(&arena, small, 64);

  ink_arena_mark_t outer = ink_arena_mark(&arena);
  void* taken = alloc(&arena, 1024);
  CHECK(taken == large, "the large object is allocated after the mark");
  CHECK(UNPOISONED(taken), "the object allocated again is not poisoned");
  CHECK(alloc(&arena, 64) != small, "the small object is not allocated after the mark");

  void* inner_object = alloc(&arena, 300);
  ink_arena_put_back(&arena, inner_object, 300);
  ink_arena_mark_t inner = ink_arena_mark(&arena);
  CHECK(alloc(&arena, 300) == inner_object, "the object of the outer mark after the inner one");
  ink_arena_release(&arena, inner);
  CHECK(alloc(&arena, 300) == inner_object, "the object put back again at the inner release");

  ink_arena_release(&arena, outer);
  CHECK(POISONED(large), "the object put back again is poisoned");
  CHECK(alloc(&arena, 64) == small, "the small object after the release");
  CHECK(alloc(&arena, 1024) == large, "the large object put back again");
  CHECK_EQ(arena.free_classes, 0ull, "the free lists are empty");
  ink_arena_free(&arena);
}

static void test_entry_of_a_borrowed_object_fails(const void* arg) {
  (void)arg;
  ink_arena_t arena;
  ink_arena_init(&arena, 1024);
  void* borrowed = alloc(&arena, 304);
  void* fresh = alloc(&arena, 512);
  alloc(&arena, 1024 - 304 - 512);
  ink_arena_put_back(&arena, borrowed, 304);
  ink_arena_mark(&arena);
  ink_arena_put_back(&arena, fresh, 512);
  void* ptr = NULL;
  CHECK_EQ(ink_arena_alloc(&arena, 304, &ptr), NK_ERR_ARENA_SIZE_LIMIT_EXCEEDED, "no room for the entry");
  ink_arena_free(&arena);
}

void arena_free_lists_register(test_add_fn_t add) {
  add("arena_free_lists/reuse", test_reuse, NULL);
  add("arena_free_lists/larger_than_the_objects_put_back", test_larger_than_the_objects_put_back, NULL);
  add("arena_free_lists/split", test_split, NULL);
  add("arena_free_lists/run", test_run, NULL);
  add("arena_free_lists/run_of_the_larger_rest", test_run_of_the_larger_rest, NULL);
  add("arena_free_lists/growth", test_growth, NULL);
  add("arena_free_lists/other_arena", test_other_arena, NULL);
  add("arena_free_lists/release_drops", test_release_drops, NULL);
  add("arena_free_lists/release_borrowed", test_release_borrowed, NULL);
  add("arena_free_lists/entry_of_a_borrowed_object_fails", test_entry_of_a_borrowed_object_fails, NULL);
}
