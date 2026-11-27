// The lookup of the codes that begin a constant name of Ruby in a charset
// other than the Unicode charset: the sets that the generators of the charsets
// make (`constant_start_bytes` and `constant_start_ranges`).

#include <naraku_charset_internal.h>

bool nk_charset_constant_start(const nk_charset_t* cs, uint32_t code) {
  if (code < 0x100) {
    return ((cs->constant_start_bytes[code / 64] >> (code % 64)) & 1) != 0;
  }
  // The ranges are a few in most charsets (the fullwidth, Greek and Cyrillic
  // capitals of the CJK charsets), and none above the last one.
  size_t count = cs->constant_start_range_count;
  const uint32_t* ranges = cs->constant_start_ranges;
  if (count == 0 || code > ranges[2 * count - 1]) {
    return false;
  }
  // The first range that does not end before `code`.
  size_t lo = 0;
  size_t hi = count;
  while (lo < hi) {
    size_t mid = lo + (hi - lo) / 2;
    if (ranges[2 * mid + 1] < code) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  return ranges[2 * lo] <= code;
}
