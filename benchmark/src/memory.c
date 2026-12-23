#include <naraku_xallocator.h>

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

static size_t live;
static size_t baseline;
static size_t peak;
static size_t allocations;

static void resize(size_t from, size_t to) {
  if (from > live || to > SIZE_MAX - (live - from)) abort();
  live = live - from + to;
  if (peak < live) peak = live;
}

void* counting_malloc(size_t size) {
  void* ptr = malloc(size);
  if (ptr != NULL) {
    resize(0, size);
    allocations++;
  }
  return ptr;
}

void* counting_realloc(void* ptr, size_t new_size, size_t old_size, bool sized) {
  if (!sized) abort();
  size_t from = ptr == NULL ? 0 : old_size;
  void* grown = realloc(ptr, new_size);
  if (grown != NULL) {
    resize(from, new_size);
    allocations++;
  }
  return grown;
}

void counting_free(void* ptr, size_t size, bool sized) {
  if (!sized) abort();
  if (ptr != NULL) resize(size, 0);
  free(ptr);
}

void memory_begin(void) {
  baseline = peak = live;
  allocations = 0;
}

void memory_report(void) {
  printf("%zu %zu %zu\n", peak - baseline, allocations, baseline);
}

void memory_check(void) {
  if (live != 0) {
    fprintf(stderr, "%zu bytes still allocated after cleanup\n", live);
    exit(EXIT_FAILURE);
  }
}
