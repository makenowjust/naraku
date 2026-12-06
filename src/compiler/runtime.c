#include <naraku/internal/arena.h>
#include <naraku/internal/compiler_runtime.h>

#include <stdint.h>  // for SIZE_MAX, UINT64_C
#include <string.h>  // for memcpy, memmove, memset

void ink_compiler_init(ink_compiler_t* compiler, size_t size_limit) {
  ink_arena_init(&compiler->arena, size_limit);
  compiler->error_code = NK_SUCCESS;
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
  compiler->error_code = code;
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

// The slot of the hash table of `mask + 1` slots where the search for a key of
// `hash` starts: the hash is mixed (by the finalizer of SplitMix64) so that
// its low bits depend on all of its bits.
static size_t first_slot(uint64_t hash, size_t mask) {
  hash ^= hash >> 30;
  hash *= UINT64_C(0xbf58476d1ce4e5b9);
  hash ^= hash >> 27;
  hash *= UINT64_C(0x94d049bb133111eb);
  hash ^= hash >> 31;
  return (size_t)hash & mask;
}

size_t ink_compiler_table_find(
  const ink_compiler_slots_t* slots,
  const void* entries,
  size_t len,
  size_t entry_size,
  const void* key,
  ink_compiler_hash_t hash,
  ink_compiler_equal_t equal
) {
  if (slots->len == 0) {
    return len;
  }

  // The slots of the keys of the same first slot are after it (the next of the
  // last is the first); one is free, as the table is at most half full.
  const unsigned char* data = entries;
  size_t mask = slots->len - 1;
  for (size_t i = first_slot(hash(key), mask);; i = (i + 1) & mask) {
    size_t slot = slots->items[i];
    if (slot == 0) {
      return len;
    }
    if (equal(data + (slot - 1) * entry_size, key)) {
      return slot - 1;
    }
  }
}

// Puts the index `index` of an entry of `hash` in the first free slot from its
// first one.
static void put_slot(size_t* items, size_t mask, uint64_t hash, size_t index) {
  size_t i = first_slot(hash, mask);
  while (items[i] != 0) {
    i = (i + 1) & mask;
  }
  items[i] = index + 1;
}

nk_error_t ink_compiler_table_add(
  ink_compiler_t* compiler,
  ink_compiler_slots_t* slots,
  const void* entries,
  size_t len,
  size_t entry_size,
  ink_compiler_hash_t hash
) {
  const unsigned char* data = entries;
  if (len > slots->len / 2) {
    size_t new_len = slots->len == 0 ? 8 : slots->len;
    while (len > new_len / 2) {
      if (new_len > SIZE_MAX / sizeof(size_t) / 2) {
        return NK_ERR_MEMORY_ALLOCATION_FAILED;
      }
      new_len *= 2;
    }
    void* items;
    nk_error_t err = ink_compiler_alloc(compiler, new_len * sizeof(size_t), &items);
    if (err != NK_SUCCESS) {
      return err;
    }
    memset(items, 0, new_len * sizeof(size_t));
    for (size_t i = 0; i + 1 < len; i++) {
      put_slot(items, new_len - 1, hash(data + i * entry_size), i);
    }
    slots->items = items;
    slots->len = new_len;
  }
  put_slot(slots->items, slots->len - 1, hash(data + (len - 1) * entry_size), len - 1);
  return NK_SUCCESS;
}
