/**
 * @file naraku/internal/attributes.h
 */

#ifndef NARAKU_INTERNAL_ATTRIBUTES_H
#define NARAKU_INTERNAL_ATTRIBUTES_H

#if defined(__GNUC__) || defined(__clang__)
#define INK_NOINLINE __attribute__((noinline))
#define INK_NOINLINE_COLD __attribute__((noinline, cold))
#define INK_NORETURN __attribute__((noreturn))
#define INK_FALLTHROUGH __attribute__((fallthrough))
#elif defined(_MSC_VER)
#define INK_NOINLINE __declspec(noinline)
#define INK_NOINLINE_COLD __declspec(noinline)
#define INK_NORETURN __declspec(noreturn)
#define INK_FALLTHROUGH
#else
#define INK_NOINLINE
#define INK_NOINLINE_COLD
#define INK_NORETURN
#define INK_FALLTHROUGH
#endif

/** Defined in the builds with the bounds sanitizer of Clang, whose checks read the count. */
#ifdef NARAKU_COUNTED_BY
#define INK_COUNTED_BY(count) __attribute__((counted_by(count)))
#else
#define INK_COUNTED_BY(count)
#endif

#endif  // NARAKU_INTERNAL_ATTRIBUTES_H
