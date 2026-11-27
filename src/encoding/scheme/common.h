// The private declarations of the sources of the schemes (src/encoding/scheme):
// the tables and the small functions that several of them use.

#ifndef NARAKU_SCHEME_COMMON_H
#define NARAKU_SCHEME_COMMON_H

#include <naraku_scheme.h>

#define UTF_8_TRANS_ACCEPT NK_UTF_8_TRANS_ACCEPT
#define UTF_8_TRANS_FAILURE NK_UTF_8_TRANS_FAILURE

// The information of each scheme (info.c).
extern const nk_scheme_info_t ink_scheme_info_table[NK_SCHEME_COUNT];

// The kinds of the bytes of Shift_JIS (next.c): 2 for a first byte of a
// double-byte character (in the first table) or a second byte (in the second
// table), 1 for a single-byte character, 0 for neither.
extern const int8_t ink_scheme_shift_jis_first_bytes[256];
extern const int8_t ink_scheme_shift_jis_second_bytes[256];

// Whether the bytes 0x00..0x7F of the scheme are the ASCII characters (as
// NK_SCHEME_FLAG_ASCII_COMPATIBLE of ink_scheme_info_table): all the schemes but
// UTF-16, WTF-16 and UTF-32. Without the table, so that reading a character
// does not need it.
static inline bool scheme_is_ascii_compatible(nk_scheme_t s) {
  return s != NK_SCHEME_UTF_16LE && s != NK_SCHEME_UTF_16BE && s != NK_SCHEME_WTF_16LE && s != NK_SCHEME_WTF_16BE &&
         s != NK_SCHEME_UTF_32LE && s != NK_SCHEME_UTF_32BE;
}

// A trail byte of the EUC schemes (and a first byte of their double-byte characters).
static inline bool is_euc_trail(uint8_t b) {
  return b >= 0xA1 && b <= 0xFE;
}

// The double-byte schemes of the Chinese and Korean encodings (as Onigmo's):
// a single byte (ASCII, and 0x80 in GBK and CP949), or a first byte and a
// second byte.
//
// | Scheme | First bytes | Second bytes |
// |---|---|---|
// | EUC-KR (also GB2312 and so on) | A1..FE | A1..FE |
// | Big5 | A1..FE | 40..7E, A1..FE |
// | Big5-HKSCS | 87..FE (as HKSCS; Onigmo: A1..FE) | 40..7E, A1..FE |
// | Big5-UAO | 81..FE (as Big5-UAO; Onigmo: A1..FE) | 40..7E, A1..FE |
// | GBK | 81..FE | 40..7E, 80..FE |
// | CP949 | 81..FE | 41..5A, 61..7A, 81..FE |
// | GB18030 | 81..FE | 40..7E, 80..FE (and the four-byte characters) |
static inline bool dbcs_single(nk_scheme_t s, uint8_t b) {
  return b < 0x80 || (b == 0x80 && (s == NK_SCHEME_GBK || s == NK_SCHEME_CP949));
}

static inline bool dbcs_first(nk_scheme_t s, uint8_t b) {
  switch (s) {
    case NK_SCHEME_EUC_KR:
    case NK_SCHEME_BIG5:
      return b >= 0xA1 && b <= 0xFE;
    case NK_SCHEME_BIG5_HKSCS:
      return b >= 0x87 && b <= 0xFE;
    default:
      return b >= 0x81 && b <= 0xFE;
  }
}

static inline bool dbcs_second(nk_scheme_t s, uint8_t b) {
  switch (s) {
    case NK_SCHEME_EUC_KR:
      return b >= 0xA1 && b <= 0xFE;
    case NK_SCHEME_BIG5:
    case NK_SCHEME_BIG5_HKSCS:
    case NK_SCHEME_BIG5_UAO:
      return (b >= 0x40 && b <= 0x7E) || (b >= 0xA1 && b <= 0xFE);
    case NK_SCHEME_CP949:
      return (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A) || (b >= 0x81 && b <= 0xFE);
    default:  // GBK, GB18030
      return (b >= 0x40 && b <= 0x7E) || (b >= 0x80 && b <= 0xFE);
  }
}

// Emacs-Mule: a leading code and the bytes of a character set (A0..FF), as
// Emacs reads it (emacs_mule_char in src/coding.c of Emacs 30.2). The leading
// code decides the length and the second byte:
//
// | Leading code | Length | Second byte |
// |---|---|---|
// | 81..8F (official, one dimension) | 2 | A0..FF |
// | 90..99 (official, two dimensions) | 3 | A0..FF |
// | 9A..9B (private, one dimension) | 3 | A0..EF (the character set) |
// | 9C..9D (private, two dimensions) | 4 | F0..FE (the character set) |
//
// The ids of the private character sets are A0..EF (one dimension) and F0..FE
// (two dimensions): Emacs writes them after 9A (A0..DF), 9B (E0..EF), 9C
// (F0..F4) and 9D (F5..FE) (EMACS_MULE_LEADING_CODES), and reads either
// leading code of the dimension before any of them. Onigmo took only E0..EF
// after 9A and 9B, and only F0..F4 after 9C and F5..FE after 9D; Naraku reads
// them as Emacs's decoder does (emacs_mule_char in src/coding.c of Emacs).
static inline bool is_emacs_mule_trail(uint8_t b) {
  return b >= 0xA0;
}

// The length that the leading code `b` declares (1 for a byte that is not a
// leading code), and the range of its second byte.
static inline size_t emacs_mule_declared(uint8_t b, uint8_t* lo, uint8_t* hi) {
  *lo = 0xA0;
  *hi = 0xFF;
  if (b >= 0x81 && b <= 0x8F) {
    return 2;
  }
  if (b >= 0x90 && b <= 0x99) {
    return 3;
  }
  if (b == 0x9A || b == 0x9B) {
    *hi = 0xEF;
    return 3;
  }
  if (b == 0x9C || b == 0x9D) {
    *lo = 0xF0;
    *hi = 0xFE;
    return 4;
  }
  return 1;
}

static inline bool is_gb18030_digit(uint8_t b) {
  return b >= 0x30 && b <= 0x39;
}

// EUC-TW: a byte of the planes after SS2 (8E A1..B0).
static inline bool is_euc_tw_plane(uint8_t b) {
  return b >= 0xA1 && b <= 0xB0;
}

// UTF-16: a code unit in little or big endian.
static inline uint32_t unit16(const uint8_t* p, bool big) {
  return big ? ((uint32_t)p[0] << 8) | p[1] : ((uint32_t)p[1] << 8) | p[0];
}

#define IS_HIGH_SURROGATE(u) ((u) >= 0xD800 && (u) <= 0xDBFF)
#define IS_LOW_SURROGATE(u) ((u) >= 0xDC00 && (u) <= 0xDFFF)

// A continuation byte of UTF-8.
static inline bool is_cont(uint8_t b) {
  return (b & 0xC0) == 0x80;
}

#endif  // NARAKU_SCHEME_COMMON_H
