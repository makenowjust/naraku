/**
 * @file naraku_allocator_internal.h
 *
 * The functions by which Naraku allocates and frees memory, chosen when it is
 * compiled. By default they are those of the C library. Compiled with
 * `-DNARAKU_XALLOCATOR`, Naraku includes `naraku_xallocator.h` (found in the
 * paths of the includes), which the host writes to define them:
 *
 * ```c
 * #ifndef NARAKU_XALLOCATOR_H
 * #define NARAKU_XALLOCATOR_H
 * #define NARAKU_XMALLOC(size)                         my_malloc(size)
 * #define NARAKU_XREALLOC(ptr, size)                   my_realloc(ptr, size)
 * #define NARAKU_XFREE(ptr)                            my_free(ptr)
 * #define NARAKU_XREALLOC_SIZED(ptr, new_size, old_size) my_realloc_sized(ptr, new_size, old_size) // optional
 * #define NARAKU_XFREE_SIZED(ptr, size)                my_free_sized(ptr, size)                    // optional
 * #endif
 * ```
 *
 * They behave as `malloc`, `realloc` and `free`: `NARAKU_XREALLOC` with NULL
 * allocates, and `NARAKU_XFREE` with NULL does nothing. On failure, the
 * allocating ones return NULL, and Naraku returns
 * `NK_ERR_MEMORY_ALLOCATION_FAILED`. They may also not return (e.g. raise by
 * `longjmp`); then the blocks that the call of Naraku holds only in its local
 * variables are left unfreed. The sized ones are also given the size of the
 * block (as it was allocated or last reallocated); without them, the size is
 * ignored.
 */

#ifndef NARAKU_ALLOCATOR_INTERNAL_H
#define NARAKU_ALLOCATOR_INTERNAL_H

#ifdef NARAKU_XALLOCATOR
#include "naraku_xallocator.h"
#if !defined(NARAKU_XMALLOC) || !defined(NARAKU_XREALLOC) || !defined(NARAKU_XFREE)
#error "naraku_xallocator.h must define NARAKU_XMALLOC, NARAKU_XREALLOC and NARAKU_XFREE"
#endif
#else
#include <stdlib.h>  // for malloc, realloc, free
#define NARAKU_XMALLOC(size) malloc(size)
#define NARAKU_XREALLOC(ptr, size) realloc((ptr), (size))
#define NARAKU_XFREE(ptr) free(ptr)
#endif

#ifndef NARAKU_XREALLOC_SIZED
#define NARAKU_XREALLOC_SIZED(ptr, new_size, old_size) NARAKU_XREALLOC((ptr), ((void)(old_size), (new_size)))
#endif

#ifndef NARAKU_XFREE_SIZED
#define NARAKU_XFREE_SIZED(ptr, size) NARAKU_XFREE(((void)(size), (ptr)))
#endif

#endif  // NARAKU_ALLOCATOR_INTERNAL_H
