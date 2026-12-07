/**
 * @file naraku/internal/allocator.h
 *
 * The functions by which Naraku allocates and frees memory: those of the C
 * library, or, with `-DNARAKU_XALLOCATOR`, those that the host defines in
 * `naraku_xallocator.h`. The optional sized ones are also given the size of
 * the block as it was allocated or last reallocated.
 *
 * They behave as `malloc`, `realloc` and `free`. On failure, the allocating
 * ones return NULL, and Naraku returns `NK_ERR_MEMORY_ALLOCATION_FAILED`. They
 * may also not return, as by `longjmp`; then the blocks that the call of
 * Naraku holds only in its local variables are left unfreed.
 */

#ifndef NARAKU_INTERNAL_ALLOCATOR_H
#define NARAKU_INTERNAL_ALLOCATOR_H

#ifdef NARAKU_XALLOCATOR
#include "naraku_xallocator.h"
#if !defined(NARAKU_XMALLOC) || !defined(NARAKU_XREALLOC) || !defined(NARAKU_XFREE)
#error "naraku_xallocator.h must define NARAKU_XMALLOC, NARAKU_XREALLOC and NARAKU_XFREE"
#endif
#else
#include <stdlib.h>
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

#endif  // NARAKU_INTERNAL_ALLOCATOR_H
