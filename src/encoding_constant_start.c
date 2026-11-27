// Whether a character begins a constant name of Ruby (nk_encoding_starts_constant):
// the Unicode charset answers by the versions of Unicode
// (src/charset_unicode_ctype.c), the others by the sets that their generators
// make. In a file of its own, so that a build of only the compat charsets
// (e.g. for a parser of Ruby) compiles it without the other operations of
// the encodings.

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

static inline const nk_charset_t* charset_of(const nk_encoding_t* enc, nk_charset_mode_t m) {
  return m == NK_CHARSET_COMPAT ? enc->charset : enc->charset_v;
}

bool nk_encoding_starts_constant(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  uint32_t code,
  uint32_t unicode_version
) {
  const nk_charset_t* cs = charset_of(enc, m);
  if (cs == NULL) {
    return false;
  }
  if (cs->kind == NK_CHARSET_KIND_UNICODE) {
    return nk_unicode_is_upper_or_titlecase(code, unicode_version);
  }
  return nk_charset_constant_start(cs, code);
}
