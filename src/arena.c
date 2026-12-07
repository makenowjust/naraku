#include <naraku/internal/allocator.h>
#include <naraku/internal/arena.h>

#include <stddef.h>  // for offsetof
#include <stdint.h>  // for SIZE_MAX
#include <string.h>  // for memcpy, memset

// Under AddressSanitizer, the bytes that `ink_arena_release` releases in the
// chunk that stays are poisoned until they are allocated again, so that a read
// or a write of a released object is reported. Fresh chunks are not poisoned.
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

typedef struct {
  char c;
  arena_max_align_t u;
} arena_align_probe_t;

#define ARENA_ALIGN ((size_t)offsetof(arena_align_probe_t, u))
#define ARENA_MIN_CHUNK_SIZE ((size_t)4096)
#define ARENA_MAX_CHUNK_SIZE ((size_t)1 << 20)

static inline size_t align_up(size_t size) {
  return (size + ARENA_ALIGN - 1) & ~(ARENA_ALIGN - 1);
}

void ink_arena_init(nk_arena_t* arena, size_t size_limit) {
  arena->head = NULL;
  arena->size = 0;
  arena->size_limit = size_limit;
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

nk_error_t ink_arena_alloc(nk_arena_t* arena, size_t size, void** out_ptr) {
  *out_ptr = NULL;
  if (size > SIZE_MAX - ARENA_ALIGN) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  size_t aligned_size = align_up(size == 0 ? 1 : size);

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

nk_error_t ink_arena_calloc(nk_arena_t* arena, size_t size, void** out_ptr) {
  nk_error_t err = ink_arena_alloc(arena, size, out_ptr);
  if (err != NK_SUCCESS) {
    return err;
  }
  memset(*out_ptr, 0, size);
  return NK_SUCCESS;
}

nk_error_t ink_arena_grow(nk_arena_t* arena, void** ptr, size_t old_size, size_t new_size) {
  if (new_size <= old_size) {
    return NK_SUCCESS;
  }
  if (new_size > SIZE_MAX - ARENA_ALIGN) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }

  // The object allocated last grows in place if the chunk has room.
  ink_arena_chunk_t* chunk = arena->head;
  if (*ptr != NULL && chunk != NULL && (unsigned char*)*ptr == (unsigned char*)chunk->data + chunk->last) {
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
  }
  *ptr = new_ptr;
  return NK_SUCCESS;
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
}

ink_arena_mark_t ink_arena_mark(const nk_arena_t* arena) {
  ink_arena_chunk_t* chunk = arena->head;
  return (ink_arena_mark_t){
    .head = chunk,
    .used = chunk == NULL ? 0 : chunk->used,
    .last = chunk == NULL ? 0 : chunk->last,
  };
}

void ink_arena_release(nk_arena_t* arena, ink_arena_mark_t mark) {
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
