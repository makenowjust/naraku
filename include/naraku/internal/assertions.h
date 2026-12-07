/**
 * @file naraku/internal/assertions.h
 *
 * Conditions that hold unless Naraku has a bug, checked only with
 * `-DNARAKU_ASSERTIONS`. Without it, an assertion is not evaluated.
 *
 * They do not depend on `NDEBUG`: Ruby builds itself and its extensions
 * without `NDEBUG`, so that `assert` would be checked in the builds that ship,
 * and abort the process of Ruby.
 */

#ifndef NARAKU_INTERNAL_ASSERTIONS_H
#define NARAKU_INTERNAL_ASSERTIONS_H

#ifdef NARAKU_ASSERTIONS

#include <stdio.h>
#include <stdlib.h>

#define INK_ASSERT(cond) \
  ((cond) ? (void)0 : (fprintf(stderr, "%s:%d: assertion failed: %s\n", __FILE__, __LINE__, #cond), abort()))

#else

// The condition is compiled as an operand of `sizeof`, not evaluated, so that
// it stays valid C, and the variables that only it reads are used.
#define INK_ASSERT(cond) ((void)sizeof(!(cond)))

#endif

#endif  // NARAKU_INTERNAL_ASSERTIONS_H
