#include <naraku/internal/allocator.h>
#include <naraku/internal/arena.h>

#include <stddef.h>
#include <stdint.h>
#include <string.h>

#if defined(__SANITIZE_ADDRESS__)
#define ARENA_ASAN 1
#elif defined(__has_feature)
#if __has_feature(address_sanitizer)
#define ARENA_ASAN 1
#endif
#endif

#ifdef ARENA_ASAN
#include <sanitizer/asan_interface.h>
#define ARENA_POISON(ptr, size) ASAN_POISON_MEMORY_REGION((ptr), (size))
#define ARENA_UNPOISON(ptr, size) ASAN_UNPOISON_MEMORY_REGION((ptr), (size))
#else
#define ARENA_POISON(ptr, size) ((void)(ptr), (void)(size))
#define ARENA_UNPOISON(ptr, size) ((void)(ptr), (void)(size))
#endif

#if defined(__GNUC__) || defined(__clang__)
#define ARENA_SLOW_PATH __attribute__((noinline, cold))
#else
#define ARENA_SLOW_PATH
#endif

// In the bytes of the object put back. The numbers go down along a list.
struct ink_arena_free {
  ink_arena_free_t* next;
  size_t size;
  size_t number;
};

// An object put back before the innermost mark and taken after it, which the
// release to the mark puts back. The entry is allocated after the mark.
struct ink_arena_borrowed {
  ink_arena_borrowed_t* next;
  void* ptr;
  size_t size;
  size_t number;
};

typedef struct {
  char c;
  ink_arena_max_align_t u;
} arena_align_probe_t;

#define ARENA_ALIGN ((size_t)offsetof(arena_align_probe_t, u))

typedef char room_margin_check_t[sizeof(ink_arena_borrowed_t) + 2 * ARENA_ALIGN <= INK_ARENA_ROOM_MARGIN ? 1 : -1];

#define ARENA_MIN_CHUNK_SIZE ((size_t)1024)
#define ARENA_MAX_CHUNK_SIZE ((size_t)1 << 20)

static inline size_t align_up(size_t size) {
  return (size + ARENA_ALIGN - 1) & ~(ARENA_ALIGN - 1);
}

#define FREE_MIN_SIZE align_up(sizeof(ink_arena_free_t))

// A smaller object is not worth the entry of a borrowed one.
#define BORROW_MIN_SIZE ((size_t)256)

// The classes of the objects of `BORROW_MIN_SIZE` bytes and more.
#define BORROW_CLASSES (~((1ULL << 8) - 1))

// `size` is not 0.
static inline unsigned free_class(size_t size) {
  unsigned k;
#if defined(__GNUC__) || defined(__clang__)
  k = (unsigned)(sizeof(unsigned long long) * 8 - 1) - (unsigned)__builtin_clzll((unsigned long long)size);
#else
  k = 0;
  while (size > 1) {
    size >>= 1;
    k++;
  }
#endif
  return k < INK_ARENA_FREE_CLASSES ? k : INK_ARENA_FREE_CLASSES - 1;
}

// `bits` is not 0.
static inline unsigned lowest_bit(unsigned long long bits) {
#if defined(__GNUC__) || defined(__clang__)
  return (unsigned)__builtin_ctzll(bits);
#else
  unsigned i = 0;
  while ((bits & 1) == 0) {
    bits >>= 1;
    i++;
  }
  return i;
#endif
}

static void reset_free_lists(ink_arena_t* arena) {
  arena->free_classes = 0;
  arena->fresh_classes = 0;
  arena->free_count = 0;
  arena->free_floor = 0;
  arena->borrowed = NULL;
}

void ink_arena_init(ink_arena_t* arena, size_t size_limit) {
  arena->head = NULL;
  arena->size = 0;
  arena->size_limit = size_limit;
  arena->spare = NULL;
  reset_free_lists(arena);
}

void ink_arena_spare_init(ink_arena_spare_t* spare) {
  spare->head = NULL;
  spare->size = 0;
}

void ink_arena_spare_free(ink_arena_spare_t* spare) {
  ink_arena_chunk_t* chunk = spare->head;
  while (chunk != NULL) {
    ink_arena_chunk_t* next = chunk->next;
    NARAKU_XFREE_SIZED(chunk, sizeof(ink_arena_chunk_t) + chunk->cap);
    chunk = next;
  }
  ink_arena_spare_init(spare);
}

static void give_up_chunk(ink_arena_t* arena, ink_arena_chunk_t* chunk) {
  ink_arena_spare_t* spare = arena->spare;
  if (spare == NULL || chunk->cap > INK_ARENA_SPARE_LIMIT - spare->size) {
    NARAKU_XFREE_SIZED(chunk, sizeof(ink_arena_chunk_t) + chunk->cap);
    return;
  }
  ARENA_POISON(chunk->data, chunk->cap);
  chunk->next = spare->head;
  spare->head = chunk;
  spare->size += chunk->cap;
}

// A chunk of `cap` exactly, so that the arena grows as without the spare.
static ink_arena_chunk_t* take_spare_chunk(ink_arena_t* arena, size_t cap) {
  ink_arena_spare_t* spare = arena->spare;
  if (spare == NULL) {
    return NULL;
  }
  for (ink_arena_chunk_t** p = &spare->head; *p != NULL; p = &(*p)->next) {
    ink_arena_chunk_t* chunk = *p;
    if (chunk->cap == cap) {
      *p = chunk->next;
      spare->size -= cap;
      return chunk;
    }
  }
  return NULL;
}

// `size` is aligned and `FREE_MIN_SIZE` or more; `number` is at least the
// number of the first one of the list.
static void push_free(ink_arena_t* arena, void* ptr, size_t size, size_t number) {
  unsigned k = free_class(size);
  unsigned long long bit = 1ULL << k;
  ink_arena_free_t* entry = (ink_arena_free_t*)ptr;
  ARENA_UNPOISON(entry, sizeof(ink_arena_free_t));
  entry->next = (arena->free_classes & bit) != 0 ? arena->free_lists[k] : NULL;
  entry->size = size;
  entry->number = number;
  ARENA_POISON(ptr, size);
  arena->free_lists[k] = entry;
  arena->free_classes |= bit;
  if (number >= arena->free_floor) {
    arena->fresh_classes |= bit;
  }
}

static void pop_free(ink_arena_t* arena, unsigned k) {
  ink_arena_free_t* entry = arena->free_lists[k];
  ARENA_UNPOISON(entry, sizeof(ink_arena_free_t));
  ink_arena_free_t* next = entry->next;
  ARENA_POISON(entry, sizeof(ink_arena_free_t));
  arena->free_lists[k] = next;
  if (next == NULL) {
    arena->free_classes &= ~(1ULL << k);
    arena->fresh_classes &= ~(1ULL << k);
  }
}

// Returns a value: a local whose address the caller takes would make the
// stack protector check the caller.
static inline ink_arena_free_t peek_free(const ink_arena_t* arena, unsigned k) {
  ink_arena_free_t* entry = arena->free_lists[k];
  ARENA_UNPOISON(entry, sizeof(ink_arena_free_t));
  ink_arena_free_t first = *entry;
  ARENA_POISON(entry, sizeof(ink_arena_free_t));
  return first;
}

static nk_error_t arena_new_chunk(ink_arena_t* arena, size_t min_cap) {
  size_t cap = arena->head == NULL ? ARENA_MIN_CHUNK_SIZE : arena->head->cap * 2;
  if (cap > ARENA_MAX_CHUNK_SIZE) {
    cap = ARENA_MAX_CHUNK_SIZE;
  }
  if (cap < min_cap) {
    cap = min_cap;
  }

  if (cap > arena->size_limit || arena->size > arena->size_limit - cap) {
    cap = min_cap;
    if (cap > arena->size_limit || arena->size > arena->size_limit - cap) {
      return NK_ERR_ARENA_SIZE_LIMIT_EXCEEDED;
    }
  }

  if (cap > SIZE_MAX - sizeof(ink_arena_chunk_t)) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  ink_arena_chunk_t* chunk = take_spare_chunk(arena, cap);
  if (chunk == NULL) {
    // Freed before a new chunk so that the spare adds nothing to the peak.
    if (arena->spare != NULL) {
      ink_arena_spare_free(arena->spare);
    }
    chunk = (ink_arena_chunk_t*)NARAKU_XMALLOC(sizeof(ink_arena_chunk_t) + cap);
    if (chunk == NULL) {
      return NK_ERR_MEMORY_ALLOCATION_FAILED;
    }
  }

  chunk->next = arena->head;
  chunk->cap = cap;
  chunk->used = 0;
  chunk->last = 0;
  arena->head = chunk;
  arena->size += cap;
  return NK_SUCCESS;
}

static nk_error_t bump_alloc(ink_arena_t* arena, size_t aligned_size, void** out_ptr) {
  ink_arena_chunk_t* chunk = arena->head;
  if (chunk == NULL || chunk->cap - chunk->used < aligned_size) {
    nk_error_t err = arena_new_chunk(arena, aligned_size);
    if (err != NK_SUCCESS) {
      return err;
    }
    chunk = arena->head;
  }

  chunk->last = chunk->used;
  chunk->used += aligned_size;
  *out_ptr = (unsigned char*)chunk->data + chunk->last;
  ARENA_UNPOISON(*out_ptr, aligned_size);
  return NK_SUCCESS;
}

// `NULL` if the object was put back before the innermost mark and is too small
// to be borrowed.
static void* take_first(ink_arena_t* arena, unsigned k, size_t size, size_t number) {
  void* ptr = arena->free_lists[k];
  if (number < arena->free_floor) {
    void* room;
    if (size < BORROW_MIN_SIZE || bump_alloc(arena, align_up(sizeof(ink_arena_borrowed_t)), &room) != NK_SUCCESS) {
      return NULL;
    }
    ink_arena_borrowed_t* borrowed = (ink_arena_borrowed_t*)room;
    borrowed->next = arena->borrowed;
    borrowed->ptr = ptr;
    borrowed->size = size;
    borrowed->number = number;
    arena->borrowed = borrowed;
  }
  pop_free(arena, k);
  return ptr;
}

static void* take_free(ink_arena_t* arena, size_t aligned_size) {
  unsigned k = free_class(aligned_size);
  unsigned long long classes = (arena->free_classes & (arena->fresh_classes | BORROW_CLASSES)) >> k;
  while (classes != 0) {
    unsigned shift = lowest_bit(classes);
    k += shift;
    classes >>= shift;
    ink_arena_free_t first = peek_free(arena, k);
    size_t size = first.size;
    size_t number = first.number;
    // The numbers go down along a list: if its first object cannot be taken
    // after the mark, none can.
    void* ptr = size >= aligned_size ? take_first(arena, k, size, number) : NULL;
    if (number < arena->free_floor) {
      arena->fresh_classes &= ~(1ULL << k);
    }
    if (ptr != NULL) {
      if (size - aligned_size >= FREE_MIN_SIZE) {
        push_free(arena, (unsigned char*)ptr + aligned_size, size - aligned_size, arena->free_count++);
      }
      ARENA_UNPOISON(ptr, aligned_size);
      return ptr;
    }
    classes >>= 1;
    k++;
  }
  return NULL;
}

// Kept out of `ink_arena_alloc` so that its fast path has no frame.
static ARENA_SLOW_PATH nk_error_t alloc_slow(ink_arena_t* arena, size_t size, void** out_ptr) {
  *out_ptr = NULL;
  if (size > SIZE_MAX - ARENA_ALIGN) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  size_t aligned_size = align_up(size == 0 ? 1 : size);
  if (arena->free_classes != 0) {
    void* ptr = take_free(arena, aligned_size);
    if (ptr != NULL) {
      *out_ptr = ptr;
      return NK_SUCCESS;
    }
  }
  return bump_alloc(arena, aligned_size, out_ptr);
}

// Whether `take_free` would find no object for the size.
static inline bool no_free_object(const ink_arena_t* arena, size_t aligned_size) {
  return ((arena->free_classes & (arena->fresh_classes | BORROW_CLASSES)) >> free_class(aligned_size)) == 0;
}

nk_error_t ink_arena_alloc(ink_arena_t* arena, size_t size, void** out_ptr) {
  // The room is a multiple of `ARENA_ALIGN`, so an object of fewer bytes than
  // it fits it aligned.
  ink_arena_chunk_t* chunk = arena->head;
  size_t aligned_size = align_up(size == 0 ? 1 : size);
  if (
    chunk != NULL && size < chunk->cap - chunk->used &&
    (arena->free_classes == 0 || no_free_object(arena, aligned_size))
  ) {
    chunk->last = chunk->used;
    chunk->used += aligned_size;
    *out_ptr = (unsigned char*)chunk->data + chunk->last;
    ARENA_UNPOISON(*out_ptr, aligned_size);
    return NK_SUCCESS;
  }
  return alloc_slow(arena, size, out_ptr);
}

nk_error_t ink_arena_calloc(ink_arena_t* arena, size_t size, void** out_ptr) {
  nk_error_t err = ink_arena_alloc(arena, size, out_ptr);
  if (err != NK_SUCCESS) {
    return err;
  }
  memset(*out_ptr, 0, size);
  return NK_SUCCESS;
}

nk_error_t ink_arena_grow(ink_arena_t* arena, void** ptr, size_t old_size, size_t new_size) {
  return ink_arena_grow_either(arena, NULL, ptr, old_size, new_size);
}

nk_error_t ink_arena_grow_either(ink_arena_t* arena, ink_arena_t* other, void** ptr, size_t old_size, size_t new_size) {
  if (new_size <= old_size) {
    return NK_SUCCESS;
  }
  if (new_size > SIZE_MAX - ARENA_ALIGN) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }

  // An object of a free list may be at `last` without ending at `used`.
  ink_arena_chunk_t* chunk = arena->head;
  if (
    *ptr != NULL && chunk != NULL && (unsigned char*)*ptr == (unsigned char*)chunk->data + chunk->last &&
    chunk->last + align_up(old_size) == chunk->used
  ) {
    size_t aligned_size = align_up(new_size);
    if (chunk->cap - chunk->last >= aligned_size) {
      size_t used = chunk->last + aligned_size;
      if (used > chunk->used) {
        ARENA_UNPOISON((unsigned char*)chunk->data + chunk->used, used - chunk->used);
      }
      chunk->used = used;
      return NK_SUCCESS;
    }
  }

  void* new_ptr;
  nk_error_t err = ink_arena_alloc(arena, new_size, &new_ptr);
  if (err != NK_SUCCESS) {
    return err;
  }
  if (old_size > 0) {
    memcpy(new_ptr, *ptr, old_size);
    if (!ink_arena_put_back(arena, *ptr, old_size) && other != NULL) {
      ink_arena_put_back(other, *ptr, old_size);
    }
  }
  *ptr = new_ptr;
  return NK_SUCCESS;
}

bool ink_arena_owns(const ink_arena_t* arena, const void* ptr) {
  uintptr_t p = (uintptr_t)ptr;
  for (const ink_arena_chunk_t* chunk = arena->head; chunk != NULL; chunk = chunk->next) {
    uintptr_t data = (uintptr_t)chunk->data;
    if (p >= data && p - data < chunk->used) {
      return true;
    }
  }
  return false;
}

bool ink_arena_put_back(ink_arena_t* arena, void* ptr, size_t size) {
  if (ptr == NULL || !ink_arena_owns(arena, ptr)) {
    return false;
  }
  size_t aligned_size = align_up(size == 0 ? 1 : size);
  if (aligned_size >= FREE_MIN_SIZE) {
    push_free(arena, ptr, aligned_size, arena->free_count++);
  } else {
    ARENA_POISON(ptr, aligned_size);
  }
  return true;
}

nk_error_t ink_arena_dup(ink_arena_t* arena, const void* src, size_t size, void** out_ptr) {
  nk_error_t err = ink_arena_alloc(arena, size, out_ptr);
  if (err != NK_SUCCESS) {
    return err;
  }
  if (size > 0) {
    memcpy(*out_ptr, src, size);
  }
  return NK_SUCCESS;
}

void ink_arena_free(ink_arena_t* arena) {
  ink_arena_chunk_t* chunk = arena->head;
  while (chunk != NULL) {
    ink_arena_chunk_t* next = chunk->next;
    give_up_chunk(arena, chunk);
    chunk = next;
  }
  arena->head = NULL;
  arena->size = 0;
  reset_free_lists(arena);
}

ink_arena_mark_t ink_arena_mark(ink_arena_t* arena) {
  ink_arena_chunk_t* chunk = arena->head;
  ink_arena_mark_t mark = {
    .head = chunk,
    .used = chunk == NULL ? 0 : chunk->used,
    .last = chunk == NULL ? 0 : chunk->last,
    .free_count = arena->free_count,
    .free_floor = arena->free_floor,
    .borrowed = arena->borrowed,
    .fresh_classes = arena->fresh_classes,
  };
  arena->free_floor = arena->free_count;
  arena->fresh_classes = 0;
  return mark;
}

void ink_arena_release(ink_arena_t* arena, ink_arena_mark_t mark) {
  // The objects put back after the mark leave the free lists: their entries
  // may be in the bytes released.
  if (arena->free_count != mark.free_count) {
    unsigned long long classes = arena->free_classes & arena->fresh_classes;
    while (classes != 0) {
      unsigned k = lowest_bit(classes);
      classes &= classes - 1;
      while ((arena->free_classes & (1ULL << k)) != 0 && peek_free(arena, k).number >= mark.free_count) {
        pop_free(arena, k);
      }
    }
  }
  // The borrowed objects go back, the last first, so that each list is as it
  // was at the mark.
  for (ink_arena_borrowed_t* borrowed = arena->borrowed; borrowed != mark.borrowed; borrowed = borrowed->next) {
    push_free(arena, borrowed->ptr, borrowed->size, borrowed->number);
  }
  arena->borrowed = mark.borrowed;
  arena->free_floor = mark.free_floor;
  arena->fresh_classes = mark.fresh_classes;

  ink_arena_chunk_t* chunk = arena->head;
  while (chunk != mark.head) {
    ink_arena_chunk_t* next = chunk->next;
    arena->size -= chunk->cap;
    give_up_chunk(arena, chunk);
    chunk = next;
  }
  arena->head = chunk;
  if (chunk != NULL) {
    ARENA_POISON((unsigned char*)chunk->data + mark.used, chunk->used - mark.used);
    chunk->used = mark.used;
    chunk->last = mark.last;
  }
}
