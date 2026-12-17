#include "test_support.h"

#include <naraku/error.h>
#include <naraku/internal/compiler/generated.h>

#include <string.h>

static void copies_body(ink_compiler_t* compiler, void* context) {
  (void)context;
  ink_arena_t* arena = &compiler->arenas[0];
  enum { COUNT = 1000 };
  uint32_t* objects[COUNT];
  void* copies[COUNT];
  ink_compiler_alloc(compiler, arena, 64);
  ink_compiler_begin_arena_boundary(compiler);
  for (size_t i = 0; i < COUNT; i++) {
    objects[i] = ink_compiler_alloc(compiler, arena, sizeof(uint32_t));
    *objects[i] = (uint32_t)i * 7;
  }
  ink_compiler_prepare_arena_boundary_copy(compiler);
  for (size_t round = 0; round < 2; round++) {
    for (size_t i = 0; i < COUNT; i++) {
      bool fresh = false;
      void* copy = ink_compiler_copy(compiler, arena, objects[i], sizeof(uint32_t), &fresh);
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
  CHECK(compiler->num_copies <= compiler->copies_len / 2, "the table of the copies is at most half full");
  bool fresh = true;
  CHECK(ink_compiler_copy(compiler, arena, NULL, 4, &fresh) == NULL && !fresh, "the copy of NULL is NULL");
  ink_compiler_end_arena_boundary(compiler);
  for (size_t i = 0; i < COUNT; i++) {
    CHECK(copies[i] != NULL && *(uint32_t*)copies[i] == (uint32_t)i * 7, "the bytes of the copy %zu", i);
  }
  ink_compiler_alloc(compiler, arena, 64);
}

static void few_copies_body(ink_compiler_t* compiler, void* context) {
  (void)context;
  ink_arena_t* arena = &compiler->arenas[0];
  ink_compiler_begin_arena_boundary(compiler);
  void* object = ink_compiler_alloc(compiler, arena, sizeof(uint32_t));
  ink_compiler_prepare_arena_boundary_copy(compiler);
  size_t callee_size = compiler->callee_arenas[0].size;
  bool fresh = false;
  ink_compiler_copy(compiler, arena, object, sizeof(uint32_t), &fresh);
  CHECK(compiler->copies == compiler->first_copies, "the first table of the copies");
  CHECK_EQ(compiler->callee_arenas[0].size, callee_size, "no chunk for the table of the copies");
  ink_compiler_end_arena_boundary(compiler);
}

static void run_body(size_t size_limit, ink_compiler_body_t body, const char* what) {
  ink_compiler_t compiler;
  ink_compiler_init(&compiler, size_limit);
  CHECK_EQ(ink_compiler_run(&compiler, body, NULL), NK_SUCCESS, "%s", what);
  ink_compiler_free(&compiler);
}

static void test_copies(const void* arg) {
  (void)arg;
  run_body(1 << 20, copies_body, "the copies");
}

static void test_few_copies(const void* arg) {
  (void)arg;
  run_body(1 << 20, few_copies_body, "the copies");
}

typedef struct {
  ink_arena_t* arena;
  size_t size;
} alloc_t;

static void alloc_body(ink_compiler_t* compiler, void* context) {
  alloc_t* alloc = context;
  ink_compiler_alloc(compiler, alloc->arena, alloc->size);
}

static nk_error_t alloc_in(ink_compiler_t* compiler, ink_arena_t* arena, size_t size) {
  alloc_t alloc = {arena, size};
  return ink_compiler_run(compiler, alloc_body, &alloc);
}

static void test_limit_of_the_arenas(const void* arg) {
  (void)arg;
  ink_compiler_t compiler;
  ink_compiler_init(&compiler, 64 * 1024);
  ink_arena_t* arena = &compiler.arenas[0];
  CHECK_EQ(alloc_in(&compiler, arena, 40 * 1024), NK_SUCCESS, "40 KiB in the arena of the caller");
  ink_compiler_begin_arena_boundary(&compiler);
  CHECK_EQ(alloc_in(&compiler, arena, 40 * 1024), NK_ERR_ARENA_SIZE_LIMIT_EXCEEDED, "40 KiB more in the callee arena");
  CHECK_EQ(alloc_in(&compiler, arena, 8 * 1024), NK_SUCCESS, "8 KiB in the callee arena");
  ink_compiler_prepare_arena_boundary_copy(&compiler);
  CHECK_EQ(
    alloc_in(&compiler, arena, 20 * 1024),
    NK_ERR_ARENA_SIZE_LIMIT_EXCEEDED,
    "20 KiB more in the arena of the copies"
  );
  ink_compiler_end_arena_boundary(&compiler);
  CHECK_EQ(alloc_in(&compiler, arena, 48 * 1024), NK_SUCCESS, "48 KiB in the arena of the result");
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
  CHECK_EQ(alloc_in(&compiler, arena, 20 * 1024), NK_SUCCESS, "20 KiB in an arena of the caller");
  CHECK_EQ(alloc_in(&compiler, scratch, 20 * 1024), NK_SUCCESS, "20 KiB in the other");
  ink_compiler_begin_arena_boundary(&compiler);
  CHECK_EQ(alloc_in(&compiler, scratch, 40 * 1024), NK_ERR_ARENA_SIZE_LIMIT_EXCEEDED, "40 KiB more in a callee arena");
  CHECK_EQ(alloc_in(&compiler, arena, 8 * 1024), NK_SUCCESS, "8 KiB in a callee arena");
  CHECK_EQ(alloc_in(&compiler, scratch, 8 * 1024), NK_SUCCESS, "8 KiB in the other");
  ink_compiler_prepare_arena_boundary_copy(&compiler);
  CHECK_EQ(
    alloc_in(&compiler, arena, 20 * 1024),
    NK_ERR_ARENA_SIZE_LIMIT_EXCEEDED,
    "20 KiB more in an arena of the copies"
  );
  CHECK_EQ(alloc_in(&compiler, scratch, 4 * 1024), NK_SUCCESS, "4 KiB in the other");
  ink_compiler_end_arena_boundary(&compiler);
  CHECK_EQ(alloc_in(&compiler, arena, 56 * 1024), NK_SUCCESS, "56 KiB in an arena of the result");
  CHECK_EQ(alloc_in(&compiler, scratch, 8 * 1024), NK_ERR_ARENA_SIZE_LIMIT_EXCEEDED, "8 KiB more in the other");
  ink_compiler_free(&compiler);
}

typedef struct {
  ink_compiler_frame_t* frames;
  size_t used;
  nk_error_t inner;
} frames_t;

// Two frames on each arena, the inner ones left by the error.
static void throw_in_frames_body(ink_compiler_t* compiler, void* context) {
  (void)context;
  ink_compiler_frame_t frames[4];
  for (size_t i = 0; i < 4; i++) {
    ink_arena_t* arena = &compiler->arenas[i % 2];
    ink_compiler_enter(compiler, &frames[i], arena);
    for (size_t k = 0; k < 8; k++) {
      ink_compiler_put_back(compiler, ink_compiler_alloc(compiler, arena, 512), 512);
    }
    ink_compiler_alloc(compiler, arena, 4096);
  }
  ink_compiler_throw(compiler, NK_ERR_INTERNAL_ERROR);
}

static void frames_body(ink_compiler_t* compiler, void* context) {
  frames_t* frames = context;
  ink_compiler_frame_t frame;
  ink_compiler_enter(compiler, &frame, &compiler->arenas[0]);
  ink_compiler_alloc(compiler, &compiler->arenas[0], 100);
  frames->used = compiler->arenas[0].head->used;
  frames->inner = ink_compiler_run(compiler, throw_in_frames_body, NULL);
  frames->frames = compiler->frames;
  CHECK_EQ(compiler->arenas[0].head->used, frames->used, "the arena is as it was before the frames left");
  CHECK_EQ(compiler->arenas[1].size, 0, "the other arena has nothing after the frames left");
  ink_compiler_alloc(compiler, &compiler->arenas[0], 100);
  ink_compiler_leave(compiler, &frame);
}

static void test_errors_release_frames(const void* arg) {
  (void)arg;
  ink_compiler_t compiler;
  ink_compiler_init(&compiler, 1 << 20);
  frames_t frames = {NULL, 0, NK_SUCCESS};
  CHECK_EQ(ink_compiler_run(&compiler, frames_body, &frames), NK_SUCCESS, "the outer run");
  CHECK_EQ(frames.inner, NK_ERR_INTERNAL_ERROR, "the inner run gives the error");
  CHECK(frames.frames != NULL, "the frame of the outer run stays");
  CHECK(compiler.frames == NULL && compiler.rescue == NULL, "no frame and no run after the runs");
  ink_compiler_free(&compiler);
}

void compiler_arena_boundaries_register(test_add_fn_t add) {
  add("compiler_arena_boundaries/copies", test_copies, NULL);
  add("compiler_arena_boundaries/few_copies", test_few_copies, NULL);
  add("compiler_arena_boundaries/limit_of_the_arenas", test_limit_of_the_arenas, NULL);
  add("compiler_arena_boundaries/limit_of_the_pairs", test_limit_of_the_pairs, NULL);
  add("compiler_arena_boundaries/errors_release_frames", test_errors_release_frames, NULL);
}
