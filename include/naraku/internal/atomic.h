#ifndef NARAKU_INTERNAL_ATOMIC_H
#define NARAKU_INTERNAL_ATOMIC_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#if defined(_MSC_VER) && !defined(__clang__)
#include <intrin.h>
#endif

#if defined(__GNUC__) || defined(__clang__)
#define INK_ATOMIC 1

static inline void* ink_atomic_load_ptr(void* const* p) {
  return __atomic_load_n(p, __ATOMIC_ACQUIRE);
}

static inline bool ink_atomic_cas_ptr(void** p, void** expected, void* desired) {
  return __atomic_compare_exchange_n(p, expected, desired, false, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE);
}

static inline size_t ink_atomic_load_size(const size_t* p) {
  return __atomic_load_n(p, __ATOMIC_RELAXED);
}

static inline size_t ink_atomic_add_size(size_t* p, size_t n) {
  return __atomic_fetch_add(p, n, __ATOMIC_RELAXED);
}

static inline bool ink_atomic_cas_size(size_t* p, size_t* expected, size_t desired) {
  return __atomic_compare_exchange_n(p, expected, desired, false, __ATOMIC_RELAXED, __ATOMIC_RELAXED);
}

static inline uint32_t ink_atomic_load_u32(const uint32_t* p) {
  return __atomic_load_n(p, __ATOMIC_ACQUIRE);
}

static inline void ink_atomic_store_u32(uint32_t* p, uint32_t v) {
  __atomic_store_n(p, v, __ATOMIC_RELEASE);
}

static inline uintptr_t ink_atomic_load_word_relaxed(const uintptr_t* p) {
  return __atomic_load_n(p, __ATOMIC_RELAXED);
}

static inline uintptr_t ink_atomic_load_word(const uintptr_t* p) {
  return __atomic_load_n(p, __ATOMIC_ACQUIRE);
}

static inline void ink_atomic_store_word_relaxed(uintptr_t* p, uintptr_t v) {
  __atomic_store_n(p, v, __ATOMIC_RELAXED);
}

static inline bool ink_atomic_cas_word(uintptr_t* p, uintptr_t* expected, uintptr_t desired) {
  return __atomic_compare_exchange_n(p, expected, desired, false, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE);
}
#elif defined(_MSC_VER)
#define INK_ATOMIC 1

static inline void* ink_atomic_load_ptr(void* const* p) {
  return _InterlockedCompareExchangePointer((void* volatile*)p, NULL, NULL);
}

static inline bool ink_atomic_cas_ptr(void** p, void** expected, void* desired) {
  void* old = _InterlockedCompareExchangePointer((void* volatile*)p, desired, *expected);
  bool set = old == *expected;
  *expected = old;
  return set;
}

#ifdef _WIN64
static inline size_t ink_atomic_load_size(const size_t* p) {
  return (size_t)_InterlockedCompareExchange64((volatile __int64*)p, 0, 0);
}

static inline size_t ink_atomic_add_size(size_t* p, size_t n) {
  return (size_t)_InterlockedExchangeAdd64((volatile __int64*)p, (__int64)n);
}

static inline bool ink_atomic_cas_size(size_t* p, size_t* expected, size_t desired) {
  size_t old = (size_t)_InterlockedCompareExchange64((volatile __int64*)p, (__int64)desired, (__int64)*expected);
  bool set = old == *expected;
  *expected = old;
  return set;
}
#else
static inline size_t ink_atomic_load_size(const size_t* p) {
  return (size_t)_InterlockedCompareExchange((volatile long*)p, 0, 0);
}

static inline size_t ink_atomic_add_size(size_t* p, size_t n) {
  return (size_t)_InterlockedExchangeAdd((volatile long*)p, (long)n);
}

static inline bool ink_atomic_cas_size(size_t* p, size_t* expected, size_t desired) {
  size_t old = (size_t)_InterlockedCompareExchange((volatile long*)p, (long)desired, (long)*expected);
  bool set = old == *expected;
  *expected = old;
  return set;
}
#endif

static inline uint32_t ink_atomic_load_u32(const uint32_t* p) {
  return (uint32_t)_InterlockedCompareExchange((volatile long*)p, 0, 0);
}

static inline void ink_atomic_store_u32(uint32_t* p, uint32_t v) {
  _InterlockedExchange((volatile long*)p, (long)v);
}

static inline uintptr_t ink_atomic_load_word_relaxed(const uintptr_t* p) {
  return *(const volatile uintptr_t*)p;
}

static inline uintptr_t ink_atomic_load_word(const uintptr_t* p) {
  return (uintptr_t)ink_atomic_load_ptr((void* const*)p);
}

static inline void ink_atomic_store_word_relaxed(uintptr_t* p, uintptr_t v) {
  *(volatile uintptr_t*)p = v;
}

static inline bool ink_atomic_cas_word(uintptr_t* p, uintptr_t* expected, uintptr_t desired) {
  void* old = (void*)*expected;
  bool set = ink_atomic_cas_ptr((void**)p, &old, (void*)desired);
  *expected = (uintptr_t)old;
  return set;
}
#else
#define INK_ATOMIC 0

static inline void* ink_atomic_load_ptr(void* const* p) {
  return *p;
}

static inline bool ink_atomic_cas_ptr(void** p, void** expected, void* desired) {
  bool set = *p == *expected;
  *expected = *p;
  if (set) {
    *p = desired;
  }
  return set;
}

static inline size_t ink_atomic_load_size(const size_t* p) {
  return *p;
}

static inline size_t ink_atomic_add_size(size_t* p, size_t n) {
  size_t old = *p;
  *p += n;
  return old;
}

static inline bool ink_atomic_cas_size(size_t* p, size_t* expected, size_t desired) {
  bool set = *p == *expected;
  *expected = *p;
  if (set) {
    *p = desired;
  }
  return set;
}

static inline uint32_t ink_atomic_load_u32(const uint32_t* p) {
  return *p;
}

static inline void ink_atomic_store_u32(uint32_t* p, uint32_t v) {
  *p = v;
}

static inline uintptr_t ink_atomic_load_word_relaxed(const uintptr_t* p) {
  return *p;
}

static inline uintptr_t ink_atomic_load_word(const uintptr_t* p) {
  return *p;
}

static inline void ink_atomic_store_word_relaxed(uintptr_t* p, uintptr_t v) {
  *p = v;
}

static inline bool ink_atomic_cas_word(uintptr_t* p, uintptr_t* expected, uintptr_t desired) {
  bool set = *p == *expected;
  *expected = *p;
  if (set) {
    *p = desired;
  }
  return set;
}
#endif

#endif
