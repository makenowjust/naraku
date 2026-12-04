/**
 * @file fuzz_support.h
 *
 * The support of the fuzz targets (the files of `targets`): reading the values of an
 * input, the encodings, and the checks.
 *
 * A target is a function `LLVMFuzzerTestOneInput` of libFuzzer. It reads the
 * values that choose what it checks (the encoding, the mode, the options)
 * from the first bytes of the input, one after another, and takes the rest
 * as the data (a text, a name). An input shorter than its values reads 0 for
 * the missing ones. The layout of the values of each target is in the comment
 * at the top of the target, and is part of its corpus: a change of the layout
 * makes the inputs of the corpus check other things, so the corpus is grown
 * and minimized again after it.
 *
 * The targets check with the oracles of the tests in C (`test/c`): the
 * functions there report a failure with CHECK and continue, and `fuzz_end`
 * aborts when some check failed, so that libFuzzer keeps the input. A target
 * that finds a disagreement itself calls `fuzz_fail`.
 */

#ifndef NARAKU_FUZZ_SUPPORT_H
#define NARAKU_FUZZ_SUPPORT_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "../../test/c/test_support.h"

/** The entry point of a target (libFuzzer's). */
int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size);

// ============================================================================
//
// Reading an input
//
// ============================================================================

/** The bytes of an input not read yet. */
typedef struct {
  const uint8_t* p;
  size_t n;
} fuzz_input_t;

static inline fuzz_input_t fuzz_input(const uint8_t* data, size_t size) {
  fuzz_input_t in = {data, size};
  return in;
}

/** The next byte (0 when no byte is left). */
static inline uint8_t fuzz_byte(fuzz_input_t* in) {
  if (in->n == 0) {
    return 0;
  }
  in->n--;
  return *in->p++;
}

/** A number in `0..bound - 1` (`bound` >= 1) from one byte, or two when `bound` is above 256. */
static inline uint32_t fuzz_below(fuzz_input_t* in, uint32_t bound) {
  uint32_t value = fuzz_byte(in);
  if (bound > 256) {
    value = value << 8 | fuzz_byte(in);
  }
  return value % bound;
}

/** A number of 32 bits from four bytes (big endian). */
static inline uint32_t fuzz_u32(fuzz_input_t* in) {
  uint32_t value = 0;
  for (int i = 0; i < 4; i++) {
    value = value << 8 | fuzz_byte(in);
  }
  return value;
}

/** A number of 64 bits from eight bytes (big endian), e.g. a seed. */
static inline uint64_t fuzz_u64(fuzz_input_t* in) {
  uint64_t value = fuzz_u32(in);
  return value << 32 | fuzz_u32(in);
}

/** An encoding of Naraku (`test_encodings`), by one byte. */
static inline const test_encoding_t* fuzz_encoding(fuzz_input_t* in) {
  return &test_encodings[fuzz_below(in, (uint32_t)test_encoding_count)];
}

/** A scheme, by one byte. */
static inline nk_scheme_t fuzz_scheme(fuzz_input_t* in) {
  return (nk_scheme_t)fuzz_below(in, NK_SCHEME_COUNT);
}

/** The rest of the input, at most `max` bytes, as the data. */
static inline const uint8_t* fuzz_rest(fuzz_input_t* in, size_t max, size_t* out_n) {
  *out_n = in->n < max ? in->n : max;
  const uint8_t* p = in->p;
  in->p += in->n;
  in->n = 0;
  return p;
}

/**
 * A copy of `p[0..n)` at the end of an allocation of `offset + n` bytes (free
 * it with `fuzz_free_copy(copy, offset)`): a read beyond the end is caught by
 * AddressSanitizer, and `offset` moves the bytes off the alignment of words.
 */
uint8_t* fuzz_copy(const uint8_t* p, size_t n, size_t offset);
void fuzz_free_copy(uint8_t* copy, size_t offset);

/** A charset unit of the checks of the charsets (`test_support.h`) for an encoding and a mode. */
charset_unit_t fuzz_charset_unit(const test_encoding_t* te, nk_charset_mode_t m);

// ============================================================================
//
// Checks
//
// ============================================================================

/** Names the input in the reports of the failures (for the replay; NULL for none). */
void fuzz_set_input_name(const char* name);

/** Starts the checks of an input. */
void fuzz_begin(void);

/** Reports a disagreement found by the target (a printf format) and aborts. */
void fuzz_fail(const char* fmt, ...)
#if defined(__GNUC__) || defined(__clang__)
  __attribute__((format(printf, 1, 2), noreturn))
#endif
  ;

/** Aborts if a check of the input failed; `what` names the checks (e.g. the encoding). */
void fuzz_end(const char* what);

#endif  // NARAKU_FUZZ_SUPPORT_H
