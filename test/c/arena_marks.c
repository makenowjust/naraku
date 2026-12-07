/**
 * The marks of an arena (naraku/internal/arena.h): a release frees the objects
 * allocated after a mark, across chunks, gives back the size of the arena at
 * the mark, and the object allocated last before it can again grow in place.
 */

#include "test_support.h"

#include <naraku/error.h>
#include <naraku/internal/arena.h>

// Objects after the mark in the chunk of the mark and in new chunks.
static void test_release_across_chunks(const void* arg) {
  (void)arg;
  nk_arena_t arena;
  ink_arena_init(&arena, 1 << 24);
  void* before = NULL;
  if (!CHECK(ink_arena_alloc(&arena, 64, &before) == NK_SUCCESS, "an object before the mark")) {
    ink_arena_free(&arena);
    return;
  }
  ink_arena_mark_t mark = ink_arena_mark(&arena);
  size_t size = arena.size;
  void* after = NULL;
  CHECK(ink_arena_alloc(&arena, 32, &after) == NK_SUCCESS, "an object after the mark");
  for (int i = 0; i < 8; i++) {
    void* object = NULL;
    CHECK(ink_arena_alloc(&arena, 3000, &object) == NK_SUCCESS, "the object %d after the mark", i);
  }
  CHECK(arena.size > size, "new chunks after the mark");
  ink_arena_release(&arena, mark);
  CHECK_EQ(arena.size, size, "the size at the mark");

  void* grown = before;
  CHECK(ink_arena_grow(&arena, &grown, 64, 128) == NK_SUCCESS, "a growth of the object before the mark");
  CHECK(grown == before, "the object before the mark grows in place");

  void* again = NULL;
  CHECK(ink_arena_alloc(&arena, 32, &again) == NK_SUCCESS, "an object after the release");
  CHECK(again != NULL && again != after, "the room of the growth is not allocated again");
  CHECK_EQ(arena.size, size, "the size after the release");
  ink_arena_free(&arena);
}

// The objects released in the chunk of the mark are allocated again.
static void test_release_in_the_chunk(const void* arg) {
  (void)arg;
  nk_arena_t arena;
  ink_arena_init(&arena, 1 << 24);
  void* before = NULL;
  CHECK(ink_arena_alloc(&arena, 16, &before) == NK_SUCCESS, "an object before the mark");
  ink_arena_mark_t mark = ink_arena_mark(&arena);
  void* after = NULL;
  CHECK(ink_arena_alloc(&arena, 100, &after) == NK_SUCCESS, "an object after the mark");
  ink_arena_release(&arena, mark);
  void* again = NULL;
  CHECK(ink_arena_alloc(&arena, 100, &again) == NK_SUCCESS, "an object after the release");
  CHECK(again == after, "the room of the released object");
  ink_arena_free(&arena);
}

// A mark of an empty arena releases all its objects.
static void test_release_to_an_empty_arena(const void* arg) {
  (void)arg;
  nk_arena_t arena;
  ink_arena_init(&arena, 1 << 24);
  ink_arena_mark_t mark = ink_arena_mark(&arena);
  for (int i = 0; i < 4; i++) {
    void* object = NULL;
    CHECK(ink_arena_alloc(&arena, 5000, &object) == NK_SUCCESS, "the object %d after the mark", i);
  }
  ink_arena_release(&arena, mark);
  CHECK_EQ(arena.size, 0u, "the size of the empty arena");
  CHECK(arena.head == NULL, "no chunk");
  void* object = NULL;
  CHECK(ink_arena_alloc(&arena, 64, &object) == NK_SUCCESS, "an object after the release");
  ink_arena_free(&arena);
}

void arena_marks_register(test_add_fn_t add) {
  add("arena_marks/release_across_chunks", test_release_across_chunks, NULL);
  add("arena_marks/release_in_the_chunk", test_release_in_the_chunk, NULL);
  add("arena_marks/release_to_an_empty_arena", test_release_to_an_empty_arena, NULL);
}
