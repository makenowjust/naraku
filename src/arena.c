#include <naraku/internal/allocator.h>
#include <naraku/internal/arena.h>

#include <stddef.h>  // for offsetof
#include <stdint.h>  // for SIZE_MAX
#include <string.h>  // for memcpy, memset

// Under AddressSanitizer, the bytes that `ink_arena_release` releases in the
// chunk that stays, and the objects in the free lists, are poisoned until they
// are allocated again, so that a read or a write of a released object is
// reported (the arena opens the entries of the free lists to read and write
// them). Fresh chunks are not poisoned.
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

// A function of the paths that the allocations at the end of the chunk do not
// take: not inlined into their function, and laid out apart from it.
#if defined(__GNUC__) || defined(__clang__)
#define ARENA_SLOW_PATH __attribute__((noinline, cold))
#else
#define ARENA_SLOW_PATH
#endif

// A type aligned for any object (C99 has no `max_align_t`).
typedef union {
  long double ld;
  long long ll;
  double d;
  void* p;
  void (*f)(void);
} arena_max_align_t;

struct ink_arena_chunk {
  ink_arena_chunk_t* next;  // the chunk allocated before this one
  size_t cap;               // the size of `data` in bytes
  size_t used;              // the bytes of `data` in use
  size_t last;              // the offset of the object allocated last in `data`
  arena_max_align_t data[];
};

// An object put back (`ink_arena_put_back`), in its bytes: the next one of
// its free list (put back before it), its size, and its number (the
// `free_count` of the arena when it was put back), so that the numbers go
// down along a list.
struct ink_arena_free {
  ink_arena_free_t* next;
  size_t size;
  size_t number;
};

// An object of a free list taken out of it after the innermost mark, though
// it was put back before the mark (`free_floor`): the arena puts it back
// again, as it was, when it is released to the mark. The entry is an object
// of the arena allocated after the mark, of the next entry allocated before.
struct ink_arena_borrowed {
  ink_arena_borrowed_t* next;
  void* ptr;
  size_t size;
  size_t number;
};

typedef struct {
  char c;
  arena_max_align_t u;
} arena_align_probe_t;

#define ARENA_ALIGN ((size_t)offsetof(arena_align_probe_t, u))
#define ARENA_MIN_CHUNK_SIZE ((size_t)1024)
#define ARENA_MAX_CHUNK_SIZE ((size_t)1 << 20)

static inline size_t align_up(size_t size) {
  return (size + ARENA_ALIGN - 1) & ~(ARENA_ALIGN - 1);
}

// The size of the smallest object that a free list takes: one with room for
// its entry.
#define FREE_MIN_SIZE align_up(sizeof(ink_arena_free_t))

// The size of the smallest object put back before the innermost mark that is
// taken out of its free list after it (`ink_arena_borrowed_t`): a smaller one
// is not worth the entry that puts it back again.
#define BORROW_MIN_SIZE ((size_t)256)

// The classes of the objects of `BORROW_MIN_SIZE` bytes and more (2^8 is
// 256).
#define BORROW_CLASSES (~((1ULL << 8) - 1))

// The class of the free lists of an object of `size` bytes (1 or more): the
// index of its highest bit set, at most the last class.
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

// The index of the lowest bit set of `bits` (not 0).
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

static void reset_free_lists(nk_arena_t* arena) {
  arena->free_classes = 0;
  arena->fresh_classes = 0;
  arena->free_count = 0;
  arena->free_floor = 0;
  arena->borrowed = NULL;
}

void ink_arena_init(nk_arena_t* arena, size_t size_limit) {
  arena->head = NULL;
  arena->size = 0;
  arena->size_limit = size_limit;
  reset_free_lists(arena);
}

// Puts the object `ptr` of `size` bytes (aligned, `FREE_MIN_SIZE` or more)
// first in its free list, numbered `number`, which is at least the number of
// the first one there.
static void push_free(nk_arena_t* arena, void* ptr, size_t size, size_t number) {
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

// Takes the first object out of the free list `k`.
static void pop_free(nk_arena_t* arena, unsigned k) {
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

// The entry of the first object of the free list `k` (its size and its
// number), as a value: a local that the caller takes the address of would make
// the caller one that the stack protector checks.
static inline ink_arena_free_t peek_free(const nk_arena_t* arena, unsigned k) {
  ink_arena_free_t* entry = arena->free_lists[k];
  ARENA_UNPOISON(entry, sizeof(ink_arena_free_t));
  ink_arena_free_t first = *entry;
  ARENA_POISON(entry, sizeof(ink_arena_free_t));
  return first;
}

static nk_error_t arena_new_chunk(nk_arena_t* arena, size_t min_cap) {
  // Chunks grow twice as large up to `ARENA_MAX_CHUNK_SIZE`, so a small
  // pattern uses one chunk and a large one does not waste much.
  size_t cap = arena->head == NULL ? ARENA_MIN_CHUNK_SIZE : arena->head->cap * 2;
  if (cap > ARENA_MAX_CHUNK_SIZE) {
    cap = ARENA_MAX_CHUNK_SIZE;
  }
  if (cap < min_cap) {
    cap = min_cap;
  }

  if (cap > arena->size_limit || arena->size > arena->size_limit - cap) {
    // Try the smallest chunk that fits, before giving up.
    cap = min_cap;
    if (cap > arena->size_limit || arena->size > arena->size_limit - cap) {
      return NK_ERR_ARENA_SIZE_LIMIT_EXCEEDED;
    }
  }

  if (cap > SIZE_MAX - sizeof(ink_arena_chunk_t)) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  ink_arena_chunk_t* chunk = (ink_arena_chunk_t*)NARAKU_XMALLOC(sizeof(ink_arena_chunk_t) + cap);
  if (chunk == NULL) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }

  chunk->next = arena->head;
  chunk->cap = cap;
  chunk->used = 0;
  chunk->last = 0;
  arena->head = chunk;
  arena->size += cap;
  return NK_SUCCESS;
}

// Allocates `aligned_size` bytes at the end of the bytes in use of the chunk
// allocated last (or of a new one).
static nk_error_t bump_alloc(nk_arena_t* arena, size_t aligned_size, void** out_ptr) {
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

// Takes the first object out of the free list `k`, of `size` bytes and the
// number `number`, after the innermost mark, if it can: one put back after the
// mark, or one put back before it that is put back again when the arena is
// released to the mark (with an entry of `borrowed`), if it is large enough
// for it. Returns the object, or `NULL`.
static void* take_first(nk_arena_t* arena, unsigned k, size_t size, size_t number) {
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

// An object of `aligned_size` bytes taken out of the free lists, or `NULL`:
// the first of the class of the size if it is large enough, or else the first
// of the next class that has one. The bytes after the object, if they are
// enough for an entry, are put back. Only the classes whose first objects may
// be taken after the innermost mark are looked at: those whose first objects
// may have been put back after it, and those of the objects large enough to be
// borrowed.
static void* take_free(nk_arena_t* arena, size_t aligned_size) {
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

// `ink_arena_alloc` with the free lists, or in a new chunk: out of the
// function of the allocations at the end of the chunk, which are kept with no
// frame for this one.
static ARENA_SLOW_PATH nk_error_t alloc_slow(nk_arena_t* arena, size_t size, void** out_ptr) {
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

nk_error_t ink_arena_alloc(nk_arena_t* arena, size_t size, void** out_ptr) {
  // With no free list, an object that the chunk allocated last has room for
  // is allocated at its end. The room is a multiple of `ARENA_ALIGN` (as are
  // the sizes of the chunks and the bytes in use), so an object of fewer
  // bytes than it fits it aligned.
  ink_arena_chunk_t* chunk = arena->head;
  if (arena->free_classes == 0 && chunk != NULL && size < chunk->cap - chunk->used) {
    size_t aligned_size = align_up(size == 0 ? 1 : size);
    chunk->last = chunk->used;
    chunk->used += aligned_size;
    *out_ptr = (unsigned char*)chunk->data + chunk->last;
    ARENA_UNPOISON(*out_ptr, aligned_size);
    return NK_SUCCESS;
  }
  return alloc_slow(arena, size, out_ptr);
}

nk_error_t ink_arena_calloc(nk_arena_t* arena, size_t size, void** out_ptr) {
  nk_error_t err = ink_arena_alloc(arena, size, out_ptr);
  if (err != NK_SUCCESS) {
    return err;
  }
  memset(*out_ptr, 0, size);
  return NK_SUCCESS;
}

nk_error_t ink_arena_grow(nk_arena_t* arena, void** ptr, size_t old_size, size_t new_size) {
  return ink_arena_grow_either(arena, NULL, ptr, old_size, new_size);
}

nk_error_t ink_arena_grow_either(nk_arena_t* arena, nk_arena_t* other, void** ptr, size_t old_size, size_t new_size) {
  if (new_size <= old_size) {
    return NK_SUCCESS;
  }
  if (new_size > SIZE_MAX - ARENA_ALIGN) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }

  // The object allocated last grows in place if the chunk has room. An object
  // of a free list is not the object allocated last unless it is all the
  // bytes from it to the end of the bytes in use.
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

bool ink_arena_owns(const nk_arena_t* arena, const void* ptr) {
  uintptr_t p = (uintptr_t)ptr;
  for (const ink_arena_chunk_t* chunk = arena->head; chunk != NULL; chunk = chunk->next) {
    uintptr_t data = (uintptr_t)chunk->data;
    if (p >= data && p - data < chunk->used) {
      return true;
    }
  }
  return false;
}

bool ink_arena_put_back(nk_arena_t* arena, void* ptr, size_t size) {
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

nk_error_t ink_arena_dup(nk_arena_t* arena, const void* src, size_t size, void** out_ptr) {
  nk_error_t err = ink_arena_alloc(arena, size, out_ptr);
  if (err != NK_SUCCESS) {
    return err;
  }
  if (size > 0) {
    memcpy(*out_ptr, src, size);
  }
  return NK_SUCCESS;
}

void ink_arena_free(nk_arena_t* arena) {
  ink_arena_chunk_t* chunk = arena->head;
  while (chunk != NULL) {
    ink_arena_chunk_t* next = chunk->next;
    NARAKU_XFREE_SIZED(chunk, sizeof(ink_arena_chunk_t) + chunk->cap);
    chunk = next;
  }
  arena->head = NULL;
  arena->size = 0;
  reset_free_lists(arena);
}

ink_arena_mark_t ink_arena_mark(nk_arena_t* arena) {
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

void ink_arena_release(nk_arena_t* arena, ink_arena_mark_t mark) {
  // The objects put back after the mark leave the free lists, first in them
  // (their entries are in the bytes released, or else in objects allocated
  // before the mark and put back after it, which are not allocated again).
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
  // Those put back before it and taken out after it go back, the last taken
  // out first, so that each list is as it was at the mark.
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
    NARAKU_XFREE_SIZED(chunk, sizeof(ink_arena_chunk_t) + chunk->cap);
    chunk = next;
  }
  arena->head = chunk;
  if (chunk != NULL) {
    ARENA_POISON((unsigned char*)chunk->data + mark.used, chunk->used - mark.used);
    chunk->used = mark.used;
    chunk->last = mark.last;
  }
}
