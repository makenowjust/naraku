/**
 * @file naraku_xallocator.h
 *
 * The allocator of the host for the build with `-DNARAKU_XALLOCATOR` (the
 * Makefile of this directory, `rake test:builds`): the sources of Naraku
 * compiled with it and this directory in the paths of the includes allocate
 * and free by the functions of xallocator.c, which keep the blocks alive and
 * their sizes.
 */

#ifndef NARAKU_XALLOCATOR_H
#define NARAKU_XALLOCATOR_H

#include <stdbool.h>
#include <stddef.h>

void* counting_malloc(size_t size);
void* counting_realloc(void* ptr, size_t new_size, size_t old_size, bool sized);
void counting_free(void* ptr, size_t size, bool sized);

#define NARAKU_XMALLOC(size) counting_malloc(size)
#define NARAKU_XREALLOC(ptr, size) counting_realloc((ptr), (size), 0, false)
#define NARAKU_XFREE(ptr) counting_free((ptr), 0, false)
#define NARAKU_XREALLOC_SIZED(ptr, new_size, old_size) counting_realloc((ptr), (new_size), (old_size), true)
#define NARAKU_XFREE_SIZED(ptr, size) counting_free((ptr), (size), true)

#endif  // NARAKU_XALLOCATOR_H
