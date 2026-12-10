#include <naraku/internal/arena.h>
#include <naraku/internal/assertions.h>
#include <naraku/internal/compiler_runtime.h>
#include <naraku/internal/error_messages.h>

#include <stdint.h>
#include <string.h>

#define CHECK_NOT_EXCEPTION(code, message) \
  typedef char code##_check_t[(int)(code) < INK_COMPILER_EXCEPTIONS || (int)(code) >= 200 ? 1 : -1];
INK_PARSER_ERROR_MESSAGES(CHECK_NOT_EXCEPTION)
INK_NON_PARSER_ERROR_MESSAGES(CHECK_NOT_EXCEPTION)
#undef CHECK_NOT_EXCEPTION

#define ALL_ARENAS 6

#define ARENAS_IN(field) (sizeof(((ink_compiler_t*)0)->field) / sizeof(ink_arena_t))
typedef char all_arenas_check_t
  [ARENAS_IN(arenas) == 2 && ARENAS_IN(caller_arenas) == 2 && ARENAS_IN(stage_arenas) == ALL_ARENAS - 4 ? 1 : -1];
#undef ARENAS_IN

static ink_arena_t* arena_at(ink_compiler_t* compiler, size_t i) {
  return i < 2 ? &compiler->arenas[i] : i < 4 ? &compiler->caller_arenas[i - 2] : &compiler->stage_arenas[i - 4];
}

static void limit_arena(ink_compiler_t* compiler, ink_arena_t* arena, size_t size) {
  if (ink_arena_has_room(arena, size)) {
    return;
  }
  size_t others = 0;
  bool found = false;
  for (size_t i = 0; i < ALL_ARENAS; i++) {
    ink_arena_t* other = arena_at(compiler, i);
    if (other == arena) {
      found = true;
    } else {
      others += other->size;
    }
  }
  INK_ASSERT(found);
  arena->size_limit = others < compiler->size_limit ? compiler->size_limit - others : 0;
}

static void init_arena(ink_compiler_t* compiler, ink_arena_t* arena, size_t size_limit) {
  ink_arena_init(arena, size_limit);
  arena->spare = &compiler->spare;
}

static void drop_copies(ink_compiler_t* compiler) {
  compiler->copies = NULL;
  compiler->copies_len = 0;
  compiler->num_copies = 0;
}

void ink_compiler_init(ink_compiler_t* compiler, size_t size_limit) {
  ink_arena_spare_init(&compiler->spare);
  for (size_t i = 0; i < ALL_ARENAS; i++) {
    init_arena(compiler, arena_at(compiler, i), size_limit);
  }
  compiler->stage = INK_COMPILER_NO_STAGE;
  compiler->size_limit = size_limit;
  drop_copies(compiler);
  compiler->rescue = NULL;
  compiler->frames = NULL;
  compiler->thrown = NK_SUCCESS;
  compiler->error_code = NK_SUCCESS;
  compiler->error_offset = 0;
  compiler->error_length = 0;
}

void ink_compiler_free(ink_compiler_t* compiler) {
  for (size_t i = 0; i < ALL_ARENAS; i++) {
    ink_arena_free(arena_at(compiler, i));
  }
  ink_arena_spare_free(&compiler->spare);
  compiler->stage = INK_COMPILER_NO_STAGE;
  drop_copies(compiler);
}

nk_error_t ink_compiler_run(ink_compiler_t* compiler, ink_compiler_body_t body, void* context) {
  ink_compiler_rescue_t rescue = {.prev = compiler->rescue, .frames = compiler->frames};
  compiler->rescue = &rescue;
  if (NARAKU_XSETJMP(rescue.env) == 0) {
    body(compiler, context);
    INK_ASSERT(compiler->rescue == &rescue && compiler->frames == rescue.frames);
    compiler->rescue = rescue.prev;
    return NK_SUCCESS;
  }
  return compiler->thrown;
}

void ink_compiler_throw(ink_compiler_t* compiler, nk_error_t code) {
  ink_compiler_rescue_t* rescue = compiler->rescue;
  INK_ASSERT(rescue != NULL && code != NK_SUCCESS);
  // The frames are released before the jump, which leaves the memory that they are in.
  for (ink_compiler_frame_t* frame = compiler->frames; frame != rescue->frames; frame = frame->prev) {
    ink_arena_release(frame->arena, frame->mark);
  }
  compiler->frames = rescue->frames;
  compiler->rescue = rescue->prev;
  compiler->thrown = code;
  NARAKU_XLONGJMP(rescue->env, 1);
  // That of the host may not be declared not to return.
  __builtin_unreachable();
}

void ink_compiler_begin_stage(ink_compiler_t* compiler) {
  INK_ASSERT(compiler->stage == INK_COMPILER_NO_STAGE);
  for (size_t i = 0; i < 2; i++) {
    compiler->caller_arenas[i] = compiler->arenas[i];
    init_arena(compiler, &compiler->arenas[i], 0);
  }
  compiler->stage = INK_COMPILER_RUNNING_STAGE;
}

void ink_compiler_copy_stage(ink_compiler_t* compiler) {
  INK_ASSERT(compiler->stage == INK_COMPILER_RUNNING_STAGE);
  for (size_t i = 0; i < 2; i++) {
    compiler->stage_arenas[i] = compiler->arenas[i];
    init_arena(compiler, &compiler->arenas[i], 0);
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

void ink_compiler_error(ink_compiler_t* compiler, nk_error_t code, size_t offset, size_t length) {
  compiler->error_code = code;
  compiler->error_offset = offset;
  compiler->error_length = length;
  ink_compiler_throw(compiler, code);
}

static void check(ink_compiler_t* compiler, nk_error_t err) {
  if (err != NK_SUCCESS) {
    ink_compiler_throw(compiler, err);
  }
}

void* ink_compiler_alloc_slow(ink_compiler_t* compiler, ink_arena_t* arena, size_t size) {
  if (size < arena->run_size) {
    return ink_arena_take_run(arena, ink_arena_align_up(size == 0 ? 1 : size));
  }
  limit_arena(compiler, arena, size);
  void* ptr;
  check(compiler, ink_arena_alloc(arena, size, &ptr));
  return ptr;
}

// Kept out of `ink_compiler_grow` so that its fast paths have a small frame.
static __attribute__((noinline)) void grow_slow(
  ink_compiler_t* compiler,
  ink_arena_t* arena,
  void** items,
  size_t* cap,
  size_t new_cap,
  size_t old_size,
  size_t new_size
) {
  limit_arena(compiler, arena, new_size);
  // The items of an array that the scratch arena has may grow in the other.
  check(compiler, ink_arena_grow_either(arena, ink_compiler_scratch(compiler, arena), items, old_size, new_size));
  *cap = new_cap;
}

void ink_compiler_grow(
  ink_compiler_t* compiler,
  ink_arena_t* arena,
  void** items,
  size_t* cap,
  size_t min_cap,
  size_t item_size
) {
  if (min_cap <= *cap) {
    return;
  }

  size_t new_cap = *cap < 2 ? 2 : *cap;
  while (new_cap < min_cap) {
    if (new_cap > SIZE_MAX / 2) {
      ink_compiler_throw(compiler, NK_ERR_MEMORY_ALLOCATION_FAILED);
    }
    new_cap *= 2;
  }
  size_t new_size;
  if (__builtin_mul_overflow(new_cap, item_size, &new_size)) {
    ink_compiler_throw(compiler, NK_ERR_MEMORY_ALLOCATION_FAILED);
  }
  size_t old_size = *cap * item_size;
  size_t aligned_size = ink_arena_align_up(new_size);
  ink_arena_chunk_t* chunk = arena->head;
  if (old_size == 0) {
    if (new_size < arena->run_size) {
      *items = ink_arena_take_run(arena, aligned_size);
      *cap = new_cap;
      return;
    }
    if (ink_arena_fits(arena, new_size) && ink_arena_no_free_object(arena, aligned_size)) {
      *items = ink_arena_bump(arena, aligned_size);
      *cap = new_cap;
      return;
    }
  } else if (
    // The last object of the first chunk grows where it is, as in `ink_arena_grow_either`.
    chunk != NULL && (unsigned char*)*items == (unsigned char*)chunk->data + chunk->last &&
    chunk->last + ink_arena_align_up(old_size) == chunk->used && chunk->cap - chunk->last >= aligned_size
  ) {
    size_t used = chunk->last + aligned_size;
    INK_ARENA_UNPOISON((unsigned char*)chunk->data + chunk->used, used - chunk->used);
    chunk->used = used;
    *cap = new_cap;
    return;
  }
  grow_slow(compiler, arena, items, cap, new_cap, old_size, new_size);
}

#define SORT_RUN 16

static inline void copy_item(unsigned char* dst, const unsigned char* src, size_t size) {
  switch (size) {
    case 4:
      memcpy(dst, src, 4);
      break;
    case 8:
      memcpy(dst, src, 8);
      break;
    default:
      memcpy(dst, src, size);
      break;
  }
}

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
    size_t j = i - 1;
    while (j > 0 && compare(items + (j - 1) * size, item, context) > 0) {
      j--;
    }
    memcpy(tmp, item, size);
    memmove(items + (j + 1) * size, items + j * size, (i - j) * size);
    memcpy(items + j * size, tmp, size);
  }
}

static void reverse_items(unsigned char* data, size_t len, size_t size) {
  for (size_t i = 0, j = len - 1; i < j; i++, j--) {
    unsigned char* left = data + i * size;
    unsigned char* right = data + j * size;
    for (size_t k = 0; k < size; k++) {
      unsigned char byte = left[k];
      left[k] = right[k];
      right[k] = byte;
    }
  }
}

__attribute__((noinline)) static bool reverse_descending(
  unsigned char* data,
  size_t len,
  size_t sorted,
  size_t item_size,
  ink_compiler_compare_t compare,
  void* context
) {
  if (sorted > 1 && compare(data, data + (sorted - 1) * item_size, context) != 0) {
    return false;
  }
  size_t descending = sorted + 1;
  bool ties = sorted > 1;
  while (descending < len) {
    int order = compare(data + (descending - 1) * item_size, data + descending * item_size, context);
    if (order < 0) {
      return false;
    }
    ties |= order == 0;
    descending++;
  }
  reverse_items(data, len, item_size);
  for (size_t lo = 0; ties && lo < len;) {
    size_t hi = lo + 1;
    while (hi < len && compare(data + lo * item_size, data + hi * item_size, context) == 0) {
      hi++;
    }
    reverse_items(data + lo * item_size, hi - lo, item_size);
    lo = hi;
  }
  return true;
}

// Stable: on a tie, the item of the first run goes first.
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
  if (mid == hi || compare(src + mid * size, src + (mid - 1) * size, context) >= 0) {
    memcpy(dst + lo * size, src + lo * size, (hi - lo) * size);
    return;
  }
  size_t i = lo;
  size_t j = mid;
  size_t k = lo;
  while (i < mid && j < hi) {
    if (compare(src + j * size, src + i * size, context) < 0) {
      copy_item(dst + k * size, src + j * size, size);
      j++;
    } else {
      copy_item(dst + k * size, src + i * size, size);
      i++;
    }
    k++;
  }
  memcpy(dst + k * size, src + i * size, (mid - i) * size);
  k += mid - i;
  memcpy(dst + k * size, src + j * size, (hi - j) * size);
}

void ink_compiler_sort(
  ink_compiler_t* compiler,
  ink_arena_t* arena,
  void* items,
  size_t len,
  size_t item_size,
  ink_compiler_compare_t compare,
  void* context
) {
  unsigned char* data = items;
  size_t sorted = 1;
  while (sorted < len && compare(data + (sorted - 1) * item_size, data + sorted * item_size, context) <= 0) {
    sorted++;
  }
  if (sorted >= len) {
    return;
  }
  if (reverse_descending(data, len, sorted, item_size, compare, context)) {
    return;
  }

  // The items are in memory, so that their size does not overflow.
  size_t bytes = len * item_size;
  ink_compiler_frame_t frame;
  ink_compiler_enter(compiler, &frame, arena);
  unsigned char* room = ink_compiler_alloc(compiler, arena, bytes);
  for (size_t lo = 0; lo < len; lo += SORT_RUN) {
    insertion_sort(data + lo * item_size, len - lo < SORT_RUN ? len - lo : SORT_RUN, item_size, compare, context, room);
  }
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
    // The last runs have all the items, so `width` does not overflow.
    width = width > len / 2 ? len : width * 2;
  }
  if (src != data) {
    memcpy(data, src, bytes);
  }
  ink_compiler_leave(compiler, &frame);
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

// The hash is mixed by the finalizer of SplitMix64 so that its low bits depend
// on all of its bits.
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

  // One slot is free, as the table is at most half full.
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

static void put_slot(size_t* items, size_t mask, uint64_t hash, size_t index) {
  size_t i = first_slot(hash, mask);
  while (items[i] != 0) {
    i = (i + 1) & mask;
  }
  items[i] = index + 1;
}

void ink_compiler_table_add(
  ink_compiler_t* compiler,
  ink_arena_t* arena,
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
        ink_compiler_throw(compiler, NK_ERR_MEMORY_ALLOCATION_FAILED);
      }
      new_len *= 2;
    }
    size_t* items = ink_compiler_alloc(compiler, arena, new_len * sizeof(size_t));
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
}

// The table has a free entry, as it is at most half full.
static ink_compiler_copied_t* copied_entry(const ink_compiler_t* compiler, const void* object) {
  size_t mask = compiler->copies_len - 1;
  for (size_t i = first_slot((uint64_t)(uintptr_t)object, mask);; i = (i + 1) & mask) {
    ink_compiler_copied_t* entry = &compiler->copies[i];
    if (entry->object == NULL || entry->object == object) {
      return entry;
    }
  }
}

static void grow_copies(ink_compiler_t* compiler) {
  if (compiler->copies_len == 0) {
    memset(compiler->first_copies, 0, sizeof(compiler->first_copies));
    compiler->copies = compiler->first_copies;
    compiler->copies_len = INK_COMPILER_FIRST_COPIES;
    return;
  }
  if (compiler->copies_len > SIZE_MAX / sizeof(ink_compiler_copied_t) / 2) {
    ink_compiler_throw(compiler, NK_ERR_MEMORY_ALLOCATION_FAILED);
  }
  size_t new_len = compiler->copies_len * 2;
  ink_arena_t* arena = &compiler->stage_arenas[0];
  limit_arena(compiler, arena, new_len * sizeof(ink_compiler_copied_t));
  void* entries;
  check(compiler, ink_arena_calloc(arena, new_len * sizeof(ink_compiler_copied_t), &entries));
  ink_compiler_copied_t* old = compiler->copies;
  size_t old_len = compiler->copies_len;
  compiler->copies = (ink_compiler_copied_t*)entries;
  compiler->copies_len = new_len;
  for (size_t i = 0; i < old_len; i++) {
    if (old[i].object != NULL) {
      *copied_entry(compiler, old[i].object) = old[i];
    }
  }
  if (old != compiler->first_copies) {
    ink_arena_put_back(arena, old, old_len * sizeof(ink_compiler_copied_t));
  }
}

void* ink_compiler_copy(
  ink_compiler_t* compiler,
  ink_arena_t* arena,
  const void* object,
  size_t size,
  bool* out_fresh
) {
  *out_fresh = false;
  if (object == NULL) {
    return NULL;
  }
  INK_ASSERT(compiler->stage == INK_COMPILER_COPYING_STAGE);
  ink_compiler_copied_t* entry = NULL;
  if (compiler->copies_len > 0) {
    entry = copied_entry(compiler, object);
    if (entry->object != NULL) {
      return entry->copy;
    }
  }
  if (compiler->num_copies + 1 > compiler->copies_len / 2) {
    grow_copies(compiler);
    entry = copied_entry(compiler, object);
  }
  void* copy = ink_compiler_alloc(compiler, arena, size);
  if (size > 0) {
    memcpy(copy, object, size);
  }
  *entry = (ink_compiler_copied_t){.object = object, .copy = copy};
  compiler->num_copies++;
  *out_fresh = true;
  return copy;
}

void* ink_compiler_dup(ink_compiler_t* compiler, ink_arena_t* arena, const void* bytes, size_t size) {
  void* copy = ink_compiler_alloc(compiler, arena, size);
  memcpy(copy, bytes, size);
  return copy;
}
