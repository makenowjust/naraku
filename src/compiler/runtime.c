#include <naraku/internal/arena.h>
#include <naraku/internal/compiler_runtime.h>

#include <stdint.h>  // for SIZE_MAX
#include <string.h>  // for memcpy, memmove

void ink_compiler_init(ink_compiler_t* compiler, size_t size_limit) {
  ink_arena_init(&compiler->arena, size_limit);
  compiler->error_offset = 0;
  compiler->error_length = 0;
  compiler->scratch = NULL;
  compiler->scratch_size = 0;
}

void ink_compiler_free(ink_compiler_t* compiler) {
  ink_arena_free(&compiler->arena);
  compiler->scratch = NULL;
  compiler->scratch_size = 0;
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

// The runs of this many items that `ink_compiler_sort` sorts by insertion
// before it merges them.
#define SORT_RUN 16

// Sorts the `len` items of `size` bytes at `items` by insertion, stably, with
// `tmp` for an item.
static void insertion_sort(
  unsigned char* items,
  size_t len,
  size_t size,
  ink_compiler_compare_t compare,
  void* context,
  unsigned char* tmp
) {
  for (size_t i = 1; i < len; i++) {
    unsigned char* item = items + i * size;
    if (compare(item - size, item, context) <= 0) {
      continue;
    }
    // The item goes before the items from `j` to `i - 1`, which all go after
    // it; the one before them does not.
    size_t j = i - 1;
    while (j > 0 && compare(items + (j - 1) * size, item, context) > 0) {
      j--;
    }
    memcpy(tmp, item, size);
    memmove(items + (j + 1) * size, items + j * size, (i - j) * size);
    memcpy(items + j * size, tmp, size);
  }
}

// Merges the sorted runs `src[lo..mid)` and `src[mid..hi)` of items of `size`
// bytes into `dst[lo..hi)`, the item of the first run first of two that
// compare equal.
static void merge(
  const unsigned char* src,
  unsigned char* dst,
  size_t lo,
  size_t mid,
  size_t hi,
  size_t size,
  ink_compiler_compare_t compare,
  void* context
) {
  size_t i = lo;
  size_t j = mid;
  size_t k = lo;
  while (i < mid && j < hi) {
    if (compare(src + j * size, src + i * size, context) < 0) {
      memcpy(dst + k * size, src + j * size, size);
      j++;
    } else {
      memcpy(dst + k * size, src + i * size, size);
      i++;
    }
    k++;
  }
  memcpy(dst + k * size, src + i * size, (mid - i) * size);
  k += mid - i;
  memcpy(dst + k * size, src + j * size, (hi - j) * size);
}

nk_error_t ink_compiler_sort(
  ink_compiler_t* compiler,
  void* items,
  size_t len,
  size_t item_size,
  ink_compiler_compare_t compare,
  void* context
) {
  if (len < 2) {
    return NK_SUCCESS;
  }

  // The items are in memory, so that their size does not overflow.
  size_t bytes = len * item_size;
  if (bytes > compiler->scratch_size) {
    // The room grows twice as large at least, so that the rooms it leaves in
    // the arena are no larger than it in all.
    size_t new_size = bytes;
    if (compiler->scratch_size <= SIZE_MAX / 2 && compiler->scratch_size * 2 > bytes) {
      new_size = compiler->scratch_size * 2;
    }
    void* scratch;
    nk_error_t err = ink_arena_alloc(&compiler->arena, new_size, &scratch);
    if (err != NK_SUCCESS) {
      return err;
    }
    compiler->scratch = scratch;
    compiler->scratch_size = new_size;
  }

  unsigned char* data = items;
  unsigned char* room = compiler->scratch;
  for (size_t lo = 0; lo < len; lo += SORT_RUN) {
    insertion_sort(data + lo * item_size, len - lo < SORT_RUN ? len - lo : SORT_RUN, item_size, compare, context, room);
  }
  // The runs of `width` items are merged in pairs from `src` into `dst`, and
  // then from `dst` back, until one run has all the items.
  unsigned char* src = data;
  unsigned char* dst = room;
  size_t width = SORT_RUN;
  while (width < len) {
    for (size_t lo = 0; lo < len;) {
      size_t mid = len - lo <= width ? len : lo + width;
      size_t hi = len - mid <= width ? len : mid + width;
      merge(src, dst, lo, mid, hi, item_size, compare, context);
      lo = hi;
    }
    unsigned char* merged = dst;
    dst = src;
    src = merged;
    // Twice as wide, without an overflow (the last runs have all the items).
    width = width > len / 2 ? len : width * 2;
  }
  if (src != data) {
    memcpy(data, src, bytes);
  }
  return NK_SUCCESS;
}

size_t ink_compiler_bsearch_index(
  const void* items,
  size_t len,
  size_t item_size,
  ink_compiler_predicate_t predicate,
  void* context
) {
  const unsigned char* data = items;
  size_t low = 0;
  size_t high = len;
  while (low < high) {
    size_t middle = low + (high - low) / 2;
    if (predicate(data + middle * item_size, context)) {
      high = middle;
    } else {
      low = middle + 1;
    }
  }
  return low;
}
