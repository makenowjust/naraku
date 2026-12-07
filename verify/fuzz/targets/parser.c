/**
 * The parser and the light parser on any pattern.
 *
 * The input:
 *
 * - byte 0: the encoding;
 * - bytes 1 and 2: the options (`test_parser_options`);
 * - the rest: the pattern.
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
  uint8_t* pattern = fuzz_copy(rest, n, 0);
  test_check_parser(te->encoding, pattern, n, options);
  test_check_light_parser(te->encoding, pattern, n, options);
  fuzz_free_copy(pattern, 0);
  fuzz_end(te->name);
  return 0;
}
