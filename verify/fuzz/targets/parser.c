/**
 * The parser on any pattern, with the checks of the random patterns of the
 * tests (`test_check_parser` and `test_check_light_parser` of
 * test/c/parser_invariants.c): parsing and the stage after it end with
 * success or with an error of the pattern or of a limit, at a place within
 * the pattern, with the warnings within the pattern; in an encoding for
 * prism, the light parser (`nk_prism_parse_regexp`) gives the same error at
 * the same place, the same warnings and the same table of the captures, and,
 * reading on after the errors, the same first error and the others within
 * the pattern.
 *
 * The input:
 *
 * - byte 0: the encoding (`test_encodings`, modulo their number);
 * - bytes 1 and 2: the options (`test_parser_options`, the low bits of a
 *   number of 16 bits, big endian);
 * - the rest: the pattern, at most 1024 bytes.
 */

#include "../fuzz_support.h"

#define MAX_PATTERN 1024

int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size) {
  fuzz_input_t in = fuzz_input(data, size);
  const test_encoding_t* te = fuzz_encoding(&in);
  uint32_t bits = (uint32_t)fuzz_byte(&in) << 8;
  bits |= fuzz_byte(&in);
  nk_parser_options_t options = test_parser_options(bits);
  size_t n;
  const uint8_t* rest = fuzz_rest(&in, MAX_PATTERN, &n);

  fuzz_begin();
  // The pattern in an allocation of its size, so that a read beyond its end
  // is caught.
  uint8_t* pattern = fuzz_copy(rest, n, 0);
  test_check_parser(te->encoding, pattern, n, options);
  test_check_light_parser(te->encoding, pattern, n, options);
  fuzz_free_copy(pattern, 0);
  fuzz_end(te->name);
  return 0;
}
