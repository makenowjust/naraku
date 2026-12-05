#include <naraku/internal/arena.h>
#include <naraku/internal/compiler_runtime.h>

#include <stdint.h>  // for SIZE_MAX

void ink_compiler_init(ink_compiler_t* compiler, size_t size_limit) {
  ink_arena_init(&compiler->arena, size_limit);
  compiler->error_offset = 0;
  compiler->error_length = 0;
}

void ink_compiler_free(ink_compiler_t* compiler) {
  ink_arena_free(&compiler->arena);
}

nk_error_t ink_compiler_error(ink_compiler_t* compiler, nk_error_t code, size_t offset, size_t length) {
  compiler->error_offset = offset;
  compiler->error_length = length;
  return code;
}

nk_error_t ink_compiler_alloc(ink_compiler_t* compiler, size_t size, void** out_ptr) {
  return ink_arena_alloc(&compiler->arena, size, out_ptr);
}

nk_error_t ink_compiler_grow(ink_compiler_t* compiler, void** items, size_t* cap, size_t min_cap, size_t item_size) {
  if (min_cap <= *cap) {
    return NK_SUCCESS;
  }

  size_t new_cap = *cap < 2 ? 4 : *cap;
  while (new_cap < min_cap) {
    if (new_cap > SIZE_MAX / 2) {
      return NK_ERR_MEMORY_ALLOCATION_FAILED;
    }
    new_cap *= 2;
  }
  if (new_cap > SIZE_MAX / item_size) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  nk_error_t err = ink_arena_grow(&compiler->arena, items, *cap * item_size, new_cap * item_size);
  if (err != NK_SUCCESS) {
    return err;
  }
  *cap = new_cap;
  return NK_SUCCESS;
}
