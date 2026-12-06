/**
 * The arenas of the stages of the compiler translated to C from the Ruby of
 * lib/naraku/compiler (naraku/internal/compiler_runtime.h): a stage runs in an
 * arena of its own, its result is copied into a new arena, the same object
 * once, and the arenas of a compilation have the limit of the compiler in all.
 */

#include "test_support.h"

#include <naraku/error.h>
#include <naraku/internal/compiler.h>

#include <string.h>

// The copies of the objects of a stage: each copied once, whatever times it is
// copied, with its bytes, through the growth of the table of the copies; and
// the objects of the caller freed after the stage, but the copies.
static void test_copies(const void* arg) {
  (void)arg;
  ink_compiler_t compiler;
  ink_compiler_init(&compiler, 1 << 20);
  enum { COUNT = 1000 };
  uint32_t* objects[COUNT];
  void* copies[COUNT];
  void* input = NULL;
  CHECK(ink_compiler_alloc(&compiler, 64, &input) == NK_SUCCESS, "an object of the caller");
  ink_compiler_begin_stage(&compiler);
  for (size_t i = 0; i < COUNT; i++) {
    void* object = NULL;
    CHECK(ink_compiler_alloc(&compiler, sizeof(uint32_t), &object) == NK_SUCCESS, "an object of the stage");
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
      CHECK(ink_compiler_copy(&compiler, objects[i], sizeof(uint32_t), &copy, &fresh) == NK_SUCCESS, "a copy");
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
  CHECK(ink_compiler_copy(&compiler, NULL, 4, &none, &fresh) == NK_SUCCESS, "a copy of NULL");
  CHECK(none == NULL && !fresh, "the copy of NULL is NULL");
  ink_compiler_end_stage(&compiler);
  for (size_t i = 0; i < COUNT; i++) {
    CHECK(copies[i] != NULL && *(uint32_t*)copies[i] == (uint32_t)i * 7, "the bytes of the copy %zu", i);
  }
  void* after = NULL;
  CHECK(ink_compiler_alloc(&compiler, 64, &after) == NK_SUCCESS, "an object of the arena of the copies");
  ink_compiler_free(&compiler);
}

// A stage that fails gives back the arena of its caller, whose objects stay.
static void test_failed_stage(const void* arg) {
  (void)arg;
  ink_compiler_t compiler;
  ink_compiler_init(&compiler, 1 << 20);
  void* input = NULL;
  if (!CHECK(ink_compiler_alloc(&compiler, sizeof(uint32_t), &input) == NK_SUCCESS, "an object of the caller")) {
    ink_compiler_free(&compiler);
    return;
  }
  *(uint32_t*)input = 42;
  ink_compiler_begin_stage(&compiler);
  void* object = NULL;
  CHECK(ink_compiler_alloc(&compiler, 4096, &object) == NK_SUCCESS, "an object of the stage");
  ink_compiler_fail_stage(&compiler);
  CHECK_EQ(*(uint32_t*)input, 42, "the object of the caller stays");
  void* after = NULL;
  CHECK(ink_compiler_alloc(&compiler, 64, &after) == NK_SUCCESS, "an object of the caller after the stage");
  ink_compiler_free(&compiler);
}

// The arenas of the caller, of the stage and of the copies have the limit of
// the compiler in all, and the arena of the result has all of it after the
// stage.
static void test_limit_of_the_arenas(const void* arg) {
  (void)arg;
  ink_compiler_t compiler;
  ink_compiler_init(&compiler, 64 * 1024);
  void* object = NULL;
  CHECK(ink_compiler_alloc(&compiler, 40 * 1024, &object) == NK_SUCCESS, "40 KiB in the arena of the caller");
  ink_compiler_begin_stage(&compiler);
  CHECK_EQ(
    ink_compiler_alloc(&compiler, 40 * 1024, &object),
    NK_ERR_ARENA_SIZE_LIMIT_EXCEEDED,
    "40 KiB more in the arena of the stage"
  );
  CHECK(ink_compiler_alloc(&compiler, 8 * 1024, &object) == NK_SUCCESS, "8 KiB in the arena of the stage");
  ink_compiler_copy_stage(&compiler);
  CHECK_EQ(
    ink_compiler_alloc(&compiler, 20 * 1024, &object),
    NK_ERR_ARENA_SIZE_LIMIT_EXCEEDED,
    "20 KiB more in the arena of the copies"
  );
  ink_compiler_end_stage(&compiler);
  CHECK(ink_compiler_alloc(&compiler, 48 * 1024, &object) == NK_SUCCESS, "48 KiB in the arena of the result");
  ink_compiler_free(&compiler);
}

void compiler_stages_register(test_add_fn_t add) {
  add("compiler_stages/copies", test_copies, NULL);
  add("compiler_stages/failed_stage", test_failed_stage, NULL);
  add("compiler_stages/limit_of_the_arenas", test_limit_of_the_arenas, NULL);
}
