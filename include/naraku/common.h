#ifndef NARAKU_COMMON_H
#define NARAKU_COMMON_H

#if !defined(NARAKU_EXPORTED_FUNCTION) && !defined(NARAKU_EXPORTED_DATA)
#ifdef NARAKU_EXPORT_SYMBOLS
#ifdef _WIN32
#define NARAKU_EXPORTED_FUNCTION __declspec(dllexport) extern
#define NARAKU_EXPORTED_DATA __declspec(dllexport) extern
#else
#define NARAKU_EXPORTED_FUNCTION __attribute__((__visibility__("default"))) extern
#define NARAKU_EXPORTED_DATA __attribute__((__visibility__("default"))) extern
#endif
#else
#define NARAKU_EXPORTED_FUNCTION
#define NARAKU_EXPORTED_DATA extern
#endif
#endif

/*
 * The qualifier of the data that point to the data of another library under
 * NARAKU_SHARED_DATA_IMPORTED (naraku/internal/charset.h, for a host that
 * builds the encodings into several libraries with MSVC): `const` by default,
 * and none with NARAKU_SHARED_DATA_IMPORTED, where the host fills their
 * pointers when it loads the library.
 */
#if defined(NARAKU_SHARED_DATA_IMPORTED)
#define NARAKU_CONST_UNLESS_IMPORTED
#else
#define NARAKU_CONST_UNLESS_IMPORTED const
#endif

#if !defined(NARAKU_ARG_UNUSED)
#if defined(__GNUC__) || defined(__clang__)
#define NARAKU_ARG_UNUSED __attribute__((unused))
#else
#define NARAKU_ARG_UNUSED
#endif
#endif

#if !defined(NARAKU_FALLTHROUGH)
#if defined(__GNUC__) || defined(__clang__)
#define NARAKU_FALLTHROUGH __attribute__((fallthrough))
#else
#define NARAKU_FALLTHROUGH
#endif
#endif

// For the small functions of the headers in hot loops: always inlined, so that
// a constant argument (e.g. the scheme) specializes them.
#if !defined(NARAKU_INLINE)
#if defined(__GNUC__) || defined(__clang__)
#define NARAKU_INLINE static inline __attribute__((always_inline))
#else
#define NARAKU_INLINE static inline
#endif
#endif

// NARAKU_LIKELY(cond): `cond` is expected to hold. In the inline decoders,
// it keeps a branch where the compiler would select between two constants:
// the length of a valid character then does not depend on the loaded bytes,
// so a caller that advances by it is not serialized on the loads.
#if !defined(NARAKU_LIKELY)
#if defined(__GNUC__) || defined(__clang__)
#define NARAKU_LIKELY(cond) __builtin_expect(!!(cond), 1)
#else
#define NARAKU_LIKELY(cond) (cond)
#endif
#endif

// NARAKU_PROBABLY(cond): `cond` holds more often than not, and the other
// branch is common too. In the inline decoders, it puts the path of `cond`
// first, falling through to its own return, and keeps a return on each of the
// other paths: with NARAKU_LIKELY, GCC makes them jump to the return of
// `cond` instead, one more taken branch for each of them.
#if !defined(NARAKU_PROBABLY) && defined(__has_builtin)
#if __has_builtin(__builtin_expect_with_probability)
#define NARAKU_PROBABLY(cond) __builtin_expect_with_probability(!!(cond), 1, 0.6)
#endif
#endif
#if !defined(NARAKU_PROBABLY)
#define NARAKU_PROBABLY(cond) (cond)
#endif

#endif  // NARAKU_COMMON_H
