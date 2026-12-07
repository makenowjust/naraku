#include <naraku/internal/arena.h>
#include <naraku/internal/assertions.h>
#include <naraku/internal/compiler_runtime.h>

#include <stdint.h>  // for SIZE_MAX, UINT64_C, uintptr_t
#include <string.h>  // for memcpy, memmove, memset

// The number of the arenas of a compiler (`arena_at`): those from which the
// translated functions allocate, and those set aside while a stage runs.
#define ALL_ARENAS 6

static nk_arena_t* arena_at(ink_compiler_t* compiler, size_t i) {
  return i < 2 ? &compiler->arenas[i] : i < 4 ? &compiler->caller_arenas[i - 2] : &compiler->stage_arenas[i - 4];
}

// Gives `arena`, one of the arenas of `compiler`, the limit of the compiler
// but for the sizes of the others, before it grows (the arenas grow in turn).
static void limit_arena(ink_compiler_t* compiler, nk_arena_t* arena) {
  size_t others = 0;
  bool found = false;
  for (size_t i = 0; i < ALL_ARENAS; i++) {
    nk_arena_t* other = arena_at(compiler, i);
    if (other == arena) {
      found = true;
    } else {
      others += other->size;
    }
  }
  INK_ASSERT(found);
  arena->size_limit = others < compiler->size_limit ? compiler->size_limit - others : 0;
}

static void drop_copies(ink_compiler_t* compiler) {
  compiler->copies = NULL;
  compiler->copies_len = 0;
  compiler->num_copies = 0;
}

void ink_compiler_init(ink_compiler_t* compiler, size_t size_limit) {
  for (size_t i = 0; i < ALL_ARENAS; i++) {
    ink_arena_init(arena_at(compiler, i), size_limit);
  }
  compiler->stage = INK_COMPILER_NO_STAGE;
  compiler->size_limit = size_limit;
  drop_copies(compiler);
  compiler->error_code = NK_SUCCESS;
  compiler->error_offset = 0;
  compiler->error_length = 0;
}

void ink_compiler_free(ink_compiler_t* compiler) {
  for (size_t i = 0; i < ALL_ARENAS; i++) {
    ink_arena_free(arena_at(compiler, i));
  }
  compiler->stage = INK_COMPILER_NO_STAGE;
  drop_copies(compiler);
}

void ink_compiler_begin_stage(ink_compiler_t* compiler) {
  INK_ASSERT(compiler->stage == INK_COMPILER_NO_STAGE);
  for (size_t i = 0; i < 2; i++) {
    compiler->caller_arenas[i] = compiler->arenas[i];
    ink_arena_init(&compiler->arenas[i], 0);
  }
  compiler->stage = INK_COMPILER_RUNNING_STAGE;
}

void ink_compiler_fail_stage(ink_compiler_t* compiler) {
  INK_ASSERT(compiler->stage == INK_COMPILER_RUNNING_STAGE);
  for (size_t i = 0; i < 2; i++) {
    ink_arena_free(&compiler->arenas[i]);
    compiler->arenas[i] = compiler->caller_arenas[i];
    ink_arena_init(&compiler->caller_arenas[i], 0);
  }
  compiler->stage = INK_COMPILER_NO_STAGE;
}

void ink_compiler_copy_stage(ink_compiler_t* compiler) {
  INK_ASSERT(compiler->stage == INK_COMPILER_RUNNING_STAGE);
  for (size_t i = 0; i < 2; i++) {
    compiler->stage_arenas[i] = compiler->arenas[i];
    ink_arena_init(&compiler->arenas[i], 0);
  }
  compiler->stage = INK_COMPILER_COPYING_STAGE;
  drop_copies(compiler);
}

void ink_compiler_end_stage(ink_compiler_t* compiler) {
  INK_ASSERT(compiler->stage == INK_COMPILER_COPYING_STAGE);
  for (size_t i = 0; i < 2; i++) {
    ink_arena_free(&compiler->stage_arenas[i]);
    ink_arena_free(&compiler->caller_arenas[i]);
  }
  compiler->stage = INK_COMPILER_NO_STAGE;
  drop_copies(compiler);
}

nk_error_t ink_compiler_error(ink_compiler_t* compiler, nk_error_t code, size_t offset, size_t length) {
  compiler->error_code = code;
  compiler->error_offset = offset;
  compiler->error_length = length;
  return code;
}

nk_error_t ink_compiler_alloc(ink_compiler_t* compiler, nk_arena_t* arena, size_t size, void** out_ptr) {
  limit_arena(compiler, arena);
  return ink_arena_alloc(arena, size, out_ptr);
}

nk_error_t ink_compiler_grow(
  ink_compiler_t* compiler,
  nk_arena_t* arena,
  void** items,
  size_t* cap,
  size_t min_cap,
  size_t item_size
) {
  if (min_cap <= *cap) {
    return NK_SUCCESS;
  }

  size_t new_cap = *cap < 2 ? 2 : *cap;
  while (new_cap < min_cap) {
    if (new_cap > SIZE_MAX / 2) {
      return NK_ERR_MEMORY_ALLOCATION_FAILED;
    }
    new_cap *= 2;
  }
  if (new_cap > SIZE_MAX / item_size) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  limit_arena(compiler, arena);
  void* old_items = *items;
  nk_error_t err = ink_arena_grow(arena, items, *cap * item_size, new_cap * item_size);
  if (err != NK_SUCCESS) {
    return err;
  }
  // `ink_arena_grow` puts the old items back into `arena` if they are in it;
  // the items of an array that the scratch arena has may grow in the other.
  if (*items != old_items && old_items != NULL && !ink_arena_owns(arena, old_items)) {
    ink_arena_put_back(ink_compiler_scratch(compiler, arena), old_items, *cap * item_size);
  }
  *cap = new_cap;
  return NK_SUCCESS;
}

void ink_compiler_put_back(ink_compiler_t* compiler, void* ptr, size_t size) {
  if (!ink_arena_put_back(&compiler->arenas[0], ptr, size)) {
    ink_arena_put_back(&compiler->arenas[1], ptr, size);
  }
}

nk_error_t ink_compiler_alloc_items(
  ink_compiler_t* compiler,
  nk_arena_t* arena,
  void** items,
  size_t* cap,
  size_t len,
  size_t item_size
) {
  INK_ASSERT(*cap == 0 && len > 0);
  if (len > SIZE_MAX / item_size) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  nk_error_t err = ink_compiler_alloc(compiler, arena, len * item_size, items);
  if (err != NK_SUCCESS) {
    return err;
  }
  *cap = len;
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
  nk_arena_t* arena,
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
  ink_arena_mark_t mark = ink_arena_mark(arena);
  void* scratch;
  nk_error_t err = ink_compiler_alloc(compiler, arena, bytes, &scratch);
  if (err != NK_SUCCESS) {
    ink_arena_release(arena, mark);
    return err;
  }

  unsigned char* data = items;
  unsigned char* room = scratch;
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
  ink_arena_release(arena, mark);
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
  nk_arena_t* arena,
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
    nk_error_t err = ink_compiler_alloc(compiler, arena, new_len * sizeof(size_t), &items);
    if (err != NK_SUCCESS) {
      return err;
    }
    memset(items, 0, new_len * sizeof(size_t));
    for (size_t i = 0; i + 1 < len; i++) {
      put_slot(items, new_len - 1, hash(data + i * entry_size), i);
    }
    if (slots->len > 0) {
      ink_compiler_put_back(compiler, slots->items, slots->len * sizeof(size_t));
    }
    slots->items = items;
    slots->len = new_len;
  }
  put_slot(slots->items, slots->len - 1, hash(data + (len - 1) * entry_size), len - 1);
  return NK_SUCCESS;
}

// The entry of the table of the copies for `object`: the one that has it, or
// else the free one where it goes (the table has one, at most half full).
static ink_compiler_copied_t* copied_entry(const ink_compiler_t* compiler, const void* object) {
  size_t mask = compiler->copies_len - 1;
  for (size_t i = first_slot((uint64_t)(uintptr_t)object, mask);; i = (i + 1) & mask) {
    ink_compiler_copied_t* entry = &compiler->copies[i];
    if (entry->object == NULL || entry->object == object) {
      return entry;
    }
  }
}

// Makes the table of the copies twice as large (or of 64 entries at first),
// in an arena of the stage, with the copies of the table before it.
static nk_error_t grow_copies(ink_compiler_t* compiler) {
  size_t new_len = 64;
  if (compiler->copies_len > 0) {
    if (compiler->copies_len > SIZE_MAX / sizeof(ink_compiler_copied_t) / 2) {
      return NK_ERR_MEMORY_ALLOCATION_FAILED;
    }
    new_len = compiler->copies_len * 2;
  }
  nk_arena_t* arena = &compiler->stage_arenas[0];
  limit_arena(compiler, arena);
  void* entries;
  nk_error_t err = ink_arena_calloc(arena, new_len * sizeof(ink_compiler_copied_t), &entries);
  if (err != NK_SUCCESS) {
    return err;
  }
  ink_compiler_copied_t* old = compiler->copies;
  size_t old_len = compiler->copies_len;
  compiler->copies = (ink_compiler_copied_t*)entries;
  compiler->copies_len = new_len;
  for (size_t i = 0; i < old_len; i++) {
    if (old[i].object != NULL) {
      *copied_entry(compiler, old[i].object) = old[i];
    }
  }
  if (old != NULL) {
    ink_arena_put_back(arena, old, old_len * sizeof(ink_compiler_copied_t));
  }
  return NK_SUCCESS;
}

nk_error_t ink_compiler_copy(
  ink_compiler_t* compiler,
  nk_arena_t* arena,
  const void* object,
  size_t size,
  void** out_copy,
  bool* out_fresh
) {
  *out_copy = NULL;
  *out_fresh = false;
  if (object == NULL) {
    return NK_SUCCESS;
  }
  INK_ASSERT(compiler->stage == INK_COMPILER_COPYING_STAGE);
  if (compiler->copies_len > 0) {
    ink_compiler_copied_t* entry = copied_entry(compiler, object);
    if (entry->object != NULL) {
      *out_copy = entry->copy;
      return NK_SUCCESS;
    }
  }
  if (compiler->num_copies + 1 > compiler->copies_len / 2) {
    nk_error_t err = grow_copies(compiler);
    if (err != NK_SUCCESS) {
      return err;
    }
  }
  void* copy;
  limit_arena(compiler, arena);
  nk_error_t err = ink_arena_dup(arena, object, size, &copy);
  if (err != NK_SUCCESS) {
    return err;
  }
  *copied_entry(compiler, object) = (ink_compiler_copied_t){.object = object, .copy = copy};
  compiler->num_copies++;
  *out_copy = copy;
  *out_fresh = true;
  return NK_SUCCESS;
}

nk_error_t
ink_compiler_dup(ink_compiler_t* compiler, nk_arena_t* arena, const void* bytes, size_t size, void** out_copy) {
  limit_arena(compiler, arena);
  return ink_arena_dup(arena, bytes, size, out_copy);
}
