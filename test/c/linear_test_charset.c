/**
 * A mapped charset with linear ranges (as the four-byte codes of GB18030), for
 * the tests of the format (`linear-test` in the case files): ASCII by rows, one
 * double-byte code (0x8140 = U+4E02), the first ranges of
 * index-gb18030-ranges.txt of the WHATWG Encoding Standard (the indexes 0..35 =
 * U+0080.., 36..37 = U+00A5.., 38..44 = U+00A9..) and its range of the
 * supplementary planes (189000..1237575 = U+10000..U+10FFFF), and an exception
 * out of the ranges (the index 50 = U+0130).
 */

#include "test_support.h"

#include <internal/naraku_charset_internal.h>

static const ink_charset_mapping_row_t rows[] = {{0x00, 0x00, 0x80, 0}, {0x81, 0x40, 1, 0x80}};
static uint16_t values[0x81];
static const ink_charset_linear_range_t ranges[] = {
  {0, 35, 0x0080},
  {36, 37, 0x00A5},
  {38, 44, 0x00A9},
  {189000, 1237575, 0x10000},
};
static const ink_charset_mapping_t exceptions[] = {{50, 0x0130}};
static const uint32_t valid[] = {0x00, 0x7F, 0x8140, 0xFEFE, 0x81308130, 0xFE39FE39};
static ink_charset_t charset;
static nk_encoding_t encoding;
static bool ready;

const nk_encoding_t* test_linear_encoding(void) {
  if (ready) {
    return &encoding;
  }
  for (uint16_t i = 0; i < 0x80; i++) {
    values[i] = i;
  }
  values[0x80] = 0x4E02;  // 0x8140 (丂)
  charset = (ink_charset_t){
    .format_version = INK_CHARSET_FORMAT_VERSION,
    .kind = INK_CHARSET_KIND_MAPPED,
    .scheme = NK_SCHEME_GB18030,
    .mapping_row_count = sizeof(rows) / sizeof(rows[0]),
    .mapping_rows = rows,
    .mapping_values = values,
    .ascii_identity = true,
    .linear_form = INK_CHARSET_LINEAR_GB18030_FOUR_BYTE,
    .linear_range_count = sizeof(ranges) / sizeof(ranges[0]),
    .linear_ranges = ranges,
    .linear_exception_count = sizeof(exceptions) / sizeof(exceptions[0]),
    .linear_exceptions = exceptions,
    .valid_count = 3,
    .valid = valid,
  };
  encoding = (nk_encoding_t){.scheme = NK_SCHEME_GB18030, .compat_charset = &charset, .consistent_charset = &charset};
  ready = true;
  return &encoding;
}
