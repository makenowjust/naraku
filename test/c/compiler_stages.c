#include "test_support.h"

#include <naraku/error.h>
#include <naraku/internal/compiler.h>

#include <string.h>

static void test_copies(const void* arg) {
  (void)arg;
  ink_compiler_t compiler;
  ink_compiler_init(&compiler, 1 << 20);
  ink_arena_t* arena = &compiler.arenas[0];
  enum { COUNT = 1000 };
  uint32_t* objects[COUNT];
  void* copies[COUNT];
  void* input = NULL;
  CHECK(ink_compiler_alloc(&compiler, arena, 64, &input) == NK_SUCCESS, "an object of the caller");
  ink_compiler_begin_stage(&compiler);
  for (size_t i = 0; i < COUNT; i++) {
    void* object = NULL;
    CHECK(ink_compiler_alloc(&compiler, arena, sizeof(uint32_t), &object) == NK_SUCCESS, "an object of the stage");
    objects[i] = (uint32_t*)object;
    if (objects[i] != NULL) {
      *objects[i] = (uint32_t)i * 7;
    }
  }
  ink_compiler_copy_stage(&compiler);
  for (size_t round = 0; round < 2; round++) {
    for (size_t i = 0; i < COUNT; i++) {
      void* copy = NULL;
      bool fresh = false;
      CHECK(ink_compiler_copy(&compiler, arena, objects[i], sizeof(uint32_t), &copy, &fresh) == NK_SUCCESS, "a copy");
      if (round == 0) {
        copies[i] = copy;
        CHECK(fresh, "the first copy of the object %zu is new", i);
        CHECK(copy != NULL && copy != objects[i], "a new object");
      } else {
        CHECK(!fresh, "the object %zu is copied once", i);
        CHECK(copy == copies[i], "the copy of the object %zu made before", i);
      }
    }
  }
  CHECK(compiler.num_copies <= compiler.copies_len / 2, "the table of the copies is at most half full");
  void* none = &none;
  bool fresh = true;
  CHECK(ink_compiler_copy(&compiler, arena, NULL, 4, &none, &fresh) == NK_SUCCESS, "a copy of NULL");
  CHECK(none == NULL && !fresh, "the copy of NULL is NULL");
  ink_compiler_end_stage(&compiler);
  for (size_t i = 0; i < COUNT; i++) {
    CHECK(copies[i] != NULL && *(uint32_t*)copies[i] == (uint32_t)i * 7, "the bytes of the copy %zu", i);
  }
  void* after = NULL;
  CHECK(ink_compiler_alloc(&compiler, arena, 64, &after) == NK_SUCCESS, "an object of the arena of the copies");
  ink_compiler_free(&compiler);
}

static void test_few_copies(const void* arg) {
  (void)arg;
  ink_compiler_t compiler;
  ink_compiler_init(&compiler, 1 << 20);
  ink_arena_t* arena = &compiler.arenas[0];
  ink_compiler_begin_stage(&compiler);
  void* object = NULL;
  CHECK(ink_compiler_alloc(&compiler, arena, sizeof(uint32_t), &object) == NK_SUCCESS, "an object of the stage");
  ink_compiler_copy_stage(&compiler);
  size_t stage_size = compiler.stage_arenas[0].size;
  void* copy = NULL;
  bool fresh = false;
  CHECK(ink_compiler_copy(&compiler, arena, object, sizeof(uint32_t), &copy, &fresh) == NK_SUCCESS, "a copy");
  CHECK(compiler.copies == compiler.first_copies, "the first table of the copies");
  CHECK_EQ(compiler.stage_arenas[0].size, stage_size, "no chunk for the table of the copies");
  ink_compiler_end_stage(&compiler);
  ink_compiler_free(&compiler);
}

static void test_failed_stage(const void* arg) {
  (void)arg;
  ink_compiler_t compiler;
  ink_compiler_init(&compiler, 1 << 20);
  ink_arena_t* arena = &compiler.arenas[0];
  void* input = NULL;
  if (!CHECK(ink_compiler_alloc(&compiler, arena, sizeof(uint32_t), &input) == NK_SUCCESS, "an object of the caller")) {
    ink_compiler_free(&compiler);
    return;
  }
  *(uint32_t*)input = 42;
  ink_compiler_begin_stage(&compiler);
  void* object = NULL;
  CHECK(ink_compiler_alloc(&compiler, arena, 4096, &object) == NK_SUCCESS, "an object of the stage");
  ink_compiler_fail_stage(&compiler);
  CHECK_EQ(*(uint32_t*)input, 42, "the object of the caller stays");
  void* after = NULL;
  CHECK(ink_compiler_alloc(&compiler, arena, 64, &after) == NK_SUCCESS, "an object of the caller after the stage");
  ink_compiler_free(&compiler);
}

static void test_limit_of_the_arenas(const void* arg) {
  (void)arg;
  ink_compiler_t compiler;
  ink_compiler_init(&compiler, 64 * 1024);
  ink_arena_t* arena = &compiler.arenas[0];
  void* object = NULL;
  CHECK(ink_compiler_alloc(&compiler, arena, 40 * 1024, &object) == NK_SUCCESS, "40 KiB in the arena of the caller");
  ink_compiler_begin_stage(&compiler);
  CHECK_EQ(
    ink_compiler_alloc(&compiler, arena, 40 * 1024, &object),
    NK_ERR_ARENA_SIZE_LIMIT_EXCEEDED,
    "40 KiB more in the arena of the stage"
  );
  CHECK(ink_compiler_alloc(&compiler, arena, 8 * 1024, &object) == NK_SUCCESS, "8 KiB in the arena of the stage");
  ink_compiler_copy_stage(&compiler);
  CHECK_EQ(
    ink_compiler_alloc(&compiler, arena, 20 * 1024, &object),
    NK_ERR_ARENA_SIZE_LIMIT_EXCEEDED,
    "20 KiB more in the arena of the copies"
  );
  ink_compiler_end_stage(&compiler);
  CHECK(ink_compiler_alloc(&compiler, arena, 48 * 1024, &object) == NK_SUCCESS, "48 KiB in the arena of the result");
  ink_compiler_free(&compiler);
}

static void test_limit_of_the_pairs(const void* arg) {
  (void)arg;
  ink_compiler_t compiler;
  ink_compiler_init(&compiler, 64 * 1024);
  ink_arena_t* arena = &compiler.arenas[0];
  ink_arena_t* scratch = ink_compiler_scratch(&compiler, arena);
  CHECK(scratch == &compiler.arenas[1], "the other arena");
  CHECK(ink_compiler_scratch(&compiler, scratch) == arena, "the other arena of the other");
  void* object = NULL;
  CHECK(ink_compiler_alloc(&compiler, arena, 20 * 1024, &object) == NK_SUCCESS, "20 KiB in an arena of the caller");
  CHECK(ink_compiler_alloc(&compiler, scratch, 20 * 1024, &object) == NK_SUCCESS, "20 KiB in the other");
  ink_compiler_begin_stage(&compiler);
  CHECK_EQ(
    ink_compiler_alloc(&compiler, scratch, 40 * 1024, &object),
    NK_ERR_ARENA_SIZE_LIMIT_EXCEEDED,
    "40 KiB more in an arena of the stage"
  );
  CHECK(ink_compiler_alloc(&compiler, arena, 8 * 1024, &object) == NK_SUCCESS, "8 KiB in an arena of the stage");
  CHECK(ink_compiler_alloc(&compiler, scratch, 8 * 1024, &object) == NK_SUCCESS, "8 KiB in the other");
  ink_compiler_copy_stage(&compiler);
  CHECK_EQ(
    ink_compiler_alloc(&compiler, arena, 20 * 1024, &object),
    NK_ERR_ARENA_SIZE_LIMIT_EXCEEDED,
    "20 KiB more in an arena of the copies"
  );
  CHECK(ink_compiler_alloc(&compiler, scratch, 4 * 1024, &object) == NK_SUCCESS, "4 KiB in the other");
  ink_compiler_end_stage(&compiler);
  CHECK(ink_compiler_alloc(&compiler, arena, 56 * 1024, &object) == NK_SUCCESS, "56 KiB in an arena of the result");
  CHECK_EQ(
    ink_compiler_alloc(&compiler, scratch, 8 * 1024, &object),
    NK_ERR_ARENA_SIZE_LIMIT_EXCEEDED,
    "8 KiB more in the other"
  );
  ink_compiler_free(&compiler);
}

void compiler_stages_register(test_add_fn_t add) {
  add("compiler_stages/copies", test_copies, NULL);
  add("compiler_stages/few_copies", test_few_copies, NULL);
  add("compiler_stages/failed_stage", test_failed_stage, NULL);
  add("compiler_stages/limit_of_the_arenas", test_limit_of_the_arenas, NULL);
  add("compiler_stages/limit_of_the_pairs", test_limit_of_the_pairs, NULL);
}
