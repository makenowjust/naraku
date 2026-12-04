/**
 * @file naraku/internal/charset.h
 *
 * The private layout of charsets. A charset is data only, and the host loads
 * it with its encoding. Charsets are made only by Naraku's
 * generators (`tools/gen_compat_charset.rb` and the Unicode generators), and
 * their consistency is verified at build time, not at runtime.
 */

#ifndef NARAKU_INTERNAL_CHARSET_H
#define NARAKU_INTERNAL_CHARSET_H

#include <naraku/encoding.h>

/**
 * The version of the layout below. Increase it on any change of the layout.
 */
#define INK_CHARSET_FORMAT_VERSION 15

/** The largest number of the characters of a code mapped to a sequence (`sequence_chars`). */
#define INK_CHARSET_SEQUENCE_MAX_CHARS 4

/** A charset (`struct ink_charset` below; opaque in `naraku/encoding.h`). */
typedef struct ink_charset ink_charset_t;

/**
 * The case mapping of strings of a compat charset (`struct
 * ink_case_map_table` below; opaque in `naraku/encoding.h`).
 */
typedef struct ink_case_map_table ink_case_map_table_t;

typedef enum {
  /**
   * The Unicode charset: tables generated from the UCD (`src/encoding/charset/unicode.c`),
   * up to `max_code`.
   */
  INK_CHARSET_KIND_UNICODE = 1,
  /** A table charset: sorted tables of properties and case folding (`src/encoding/charset/table.c`). */
  INK_CHARSET_KIND_TABLE = 2,
  /**
   * A mapped charset: the consistent charset of a non-Unicode encoding, with a
   * table from codes to Unicode (the properties are derived from it) and a
   * table of case folding (`src/encoding/charset/mapped.c`). The sets of the
   * properties are derived at run time and cached by the host.
   */
  INK_CHARSET_KIND_MAPPED = 3,
} ink_charset_kind_t;

/** An entry of a sorted table between codes and Unicode characters. */
typedef struct {
  uint32_t code;
  uint32_t unicode;
} ink_charset_mapping_t;

/**
 * A row of the table from codes to Unicode of a mapped charset: the codes
 * `(row << 8) | b` for `b` in `first..first + count - 1` map to
 * `mapping_values[offset + b - first]` (0: no mapping, except the code 0;
 * 0xFFFF: a character out of the BMP, in `mapping_exceptions`).
 */
typedef struct {
  uint32_t row;
  uint16_t first;
  uint16_t count;
  uint32_t offset;
} ink_charset_mapping_row_t;

/**
 * The forms of the linear ranges of a mapped charset: how a code of the area
 * mapped by the linear ranges gives its index (`ink_charset_linear_index`).
 */
typedef enum {
  /** No linear ranges. */
  INK_CHARSET_LINEAR_NONE = 0,
  /**
   * The four-byte codes of GB18030 (b1 b2 b3 b4: 81..FE 30..39 81..FE 30..39),
   * by their index ((((b1 - 0x81) * 10 + b2 - 0x30) * 126 + b3 - 0x81) * 10 + b4
   * - 0x30), the "pointer" of the WHATWG Encoding Standard.
   */
  INK_CHARSET_LINEAR_GB18030_FOUR_BYTE = 1,
  /**
   * The Unicode code points 0..0x10FFFF, by themselves (the codes of a scheme
   * of Unicode codes): a charset that keeps most code points as they are and
   * maps a few others to other characters, which are in the rows (the
   * private use characters of the emoji of the Japanese mobile carriers in
   * UTF8-DoCoMo, UTF8-KDDI and UTF8-SoftBank). The codes of the ranges have
   * the case folding and the constant names of Unicode: `folds`, `unfolds`
   * and `constant_start` have only the codes out of the ranges
   * (`ink_charset_unicode_form_fold` and the others).
   */
  INK_CHARSET_LINEAR_UNICODE = 2,
} ink_charset_linear_form_t;

/**
 * A range of the linear ranges of a mapped charset: the codes of the indexes
 * `first..last` map to the Unicode characters `unicode..unicode + last - first`.
 */
typedef struct {
  uint32_t first;
  uint32_t last;
  uint32_t unicode;
} ink_charset_linear_range_t;

/**
 * A set of properties given directly to codes without a Unicode mapping
 * (characters not in Unicode yet, e.g. the ideographs of CNS 11643 that the
 * open data maps to the supplementary private use area): the char_props of the
 * set, sorted (also the POSIX ones, from 0).
 */
typedef struct {
  size_t char_prop_count;
  const uint16_t* char_props;
} ink_charset_direct_props_t;

/** A code with properties given directly: the index of its set in `direct_props_sets`. */
typedef struct {
  uint32_t code;
  uint32_t set;
} ink_charset_direct_props_code_t;

typedef struct {
  nk_char_prop_t char_prop;
  /** The number of the ranges (`intervals` has `len * 2` codes). */
  size_t len;
  const uint32_t* intervals;
} ink_charset_prop_t;

/**
 * The folding is used only for full case folding (`NK_CASE_FOLD_MODE_FULL`).
 */
#define INK_CHARSET_FOLD_FULL_ONLY (1U << 0)

typedef struct {
  uint32_t code;
  uint8_t flags;
  uint8_t len;
  uint32_t to[NK_MAX_FOLD_LEN];
} ink_charset_fold_t;

/**
 * An entry of the reverse table of case folding: `code` folds to `to[0..len)`.
 * Sorted by `to` (lexicographically, shorter first), then by `code`.
 */
typedef struct {
  uint32_t to[NK_MAX_FOLD_LEN];
  uint8_t flags;
  uint8_t len;
  uint32_t code;
} ink_charset_unfold_t;

/**
 * The option of an entry of the case mapping table of a table charset.
 */
typedef enum {
  INK_CHARSET_CASE_MAP_OPTION_NONE = 0,
  INK_CHARSET_CASE_MAP_OPTION_ASCII = 1,
  INK_CHARSET_CASE_MAP_OPTION_TURKIC = 2,
} ink_charset_case_map_option_t;

/**
 * An entry of the case mapping table: `op` with `option` maps `code` to
 * `to[0..len)`. Sorted by `code`, `op` and `option`. Only the codes that change
 * are listed. For `NK_CASEMAP_CAPITALIZE`, the charsets give the titlecase of
 * one code.
 */
typedef struct {
  uint32_t code;
  uint8_t op;
  uint8_t option;
  uint8_t len;
  uint32_t to[NK_MAX_CASEMAP_LEN];
} ink_charset_case_map_t;

/**
 * The case mapping of strings of a table charset, apart from the charset: an
 * encoding refers to it (`nk_encoding_t.case_map_table`), so that a host
 * without the case mapping of strings does not link it. Also the case
 * mapping of the codes mapped to a sequence in a mapped charset.
 */
struct ink_case_map_table {
  uint32_t format_version;
  /** Only the codes that change are listed, sorted by `code`, `op` and `option`. */
  size_t count;
  const ink_charset_case_map_t* entries;
  /**
   * For a charset of single-byte codes, the case mapping of each byte by the
   * operation and the option (`INK_CHARSET_CASE_MAP_OPTION_*`): the first byte,
   * and the second byte (or 0) in the high byte. NULL for the others.
   */
  const uint16_t (*bytes)[3][256];
};

/**
 * The codes that begin a constant name of Ruby in a charset other than the
 * Unicode charsets (which answer by the versions of Unicode): an uppercase
 * code, or a code neither uppercase nor lowercase that the full case folding
 * (`NK_CASE_FOLD_MODE_FULL`) changes. The codes 0..0xFF are bits (bit `code % 64` of
 * `bytes[code / 64]`), and the codes above 0xFF are sorted ranges
 * `[from, to]` (2 entries each). The encodings for prism point to the sets of
 * their compat charsets (`naraku_prism.h`), without the charsets.
 */
typedef struct ink_constant_start_set {
  uint64_t bytes[4];
  size_t range_count;
  const uint32_t* ranges;
} ink_constant_start_set_t;

/**
 * The properties of strings whose strings are listed (all but the last one,
 * `NK_MAX_STRING_PROP`, which is the union of them): the parts, from
 * `NK_MIN_STRING_PROP`.
 */
#define INK_STRING_PROP_PART_COUNT (NK_MAX_STRING_PROP - NK_MIN_STRING_PROP)

/**
 * The strings of the properties of strings in the codes of a charset: the
 * strings of the part `p` (the property `NK_MIN_STRING_PROP + p`, `p` less
 * than `INK_STRING_PROP_PART_COUNT`) are the `counts[p]` strings of
 * `data[starts[p]..starts[p + 1])`, each as its
 * length and its codes (as `nk_strings_t`), sorted by the codes (a prefix
 * first) without duplicates. The strings of the union are all of `data`.
 */
typedef struct {
  uint32_t starts[INK_STRING_PROP_PART_COUNT + 1];
  uint32_t counts[INK_STRING_PROP_PART_COUNT];
  const uint32_t* data;
} ink_string_props_t;

struct ink_charset {
  uint32_t format_version;
  ink_charset_kind_t kind;
  /**
   * The space of the codes: `true` for Unicode code points, `false` for the
   * codes of `scheme`.
   */
  bool unicode_codes;
  nk_scheme_t scheme;

  // INK_CHARSET_KIND_UNICODE:

  /**
   * The largest code: 0x10FFFF for the Unicode charset, and a smaller code for
   * a Unicode charset limited to the range `0..max_code`, with the tables of
   * the Unicode charset and no data of its own (`INK_CHARSET_UNICODE_IS_LIMITED`).
   * A limited one is for the schemes of single-byte codes: the codes of the
   * scheme above `max_code` are not Unicode characters (the bytes 0x80..0xFF
   * of ASCII-8BIT are not U+0080..U+00FF), and are Cn as the codes without a
   * mapping of a mapped charset. A case folding or a case mapping that gives
   * a code above `max_code` gives a character out of the charset, so that it
   * falls back as in a mapped charset.
   */
  uint32_t max_code;

  // INK_CHARSET_KIND_TABLE:

  /** A few entries; searched linearly. */
  size_t prop_count;
  const ink_charset_prop_t* props;
  /** Sorted by `code`. */
  size_t fold_count;
  const ink_charset_fold_t* folds;
  size_t unfold_count;
  const ink_charset_unfold_t* unfolds;
  /**
   * The codes that begin a constant name of Ruby; NULL for the Unicode
   * charsets (which answer by the versions of Unicode).
   */
  const ink_constant_start_set_t* constant_start;
  /**
   * The char_props 0..15 (`INK_CTYPE_CHAR_PROP_COUNT`) of the codes 0..0xFF as bits,
   * for a charset of single-byte codes, and for a charset whose valid codes
   * above 0xFF all have the same char_props 0..15 (`wide_ctypes`). NULL for the
   * others.
   */
  const uint16_t* byte_ctypes;
  /**
   * With `byte_ctypes`: the char_props 0..15 of the codes `wide_first..wide_last`
   * (the codes above 0xFF out of them have none; 0 for a charset of
   * single-byte codes). The multibyte characters of the CJK compat charsets
   * are word, graph and print, as Onigmo decides them by the length of the
   * code only.
   */
  uint16_t wide_ctypes;
  uint32_t wide_first;
  uint32_t wide_last;

  // INK_CHARSET_KIND_MAPPED (and `folds` and `unfolds` above):

  /**
   * The case mapping of the codes mapped to a sequence, by sequence (the
   * others map through Unicode), or NULL.
   */
  const ink_case_map_table_t* sequence_case_maps;

  /** The table from codes to Unicode, by rows (sorted by `row`). */
  size_t mapping_row_count;
  const ink_charset_mapping_row_t* mapping_rows;
  const uint16_t* mapping_values;
  /** The codes mapped out of the BMP, sorted by the code. */
  size_t mapping_exception_count;
  const ink_charset_mapping_t* mapping_exceptions;
  /**
   * The reverse table for the case mapping and the Unicode normalization,
   * sorted by the Unicode character: the characters of the charset that a
   * case mapping or the normalization can give. A character
   * of several codes has an entry per slot (`slot_ranges`): the first one is
   * its code in encoding, and the case mapping takes the one in the slot of
   * the original code.
   */
  size_t reverse_mapping_count;
  const ink_charset_mapping_t* reverse_mappings;
  /** Whether every ASCII code maps to the same Unicode character. */
  bool ascii_identity;
  /**
   * The codes mapped to a sequence of characters (JIS X 0213), sorted: the
   * table above has their base character (for the properties), and they have
   * no case of their own (the case maps above are by sequence).
   */
  size_t sequence_count;
  const uint32_t* sequence_codes;
  /**
   * The characters of the codes mapped to a sequence, for the grapheme
   * clusters: `sequence_chars[i]` are the characters of `sequence_codes[i]`
   * (ended by 0 when fewer than `INK_CHARSET_SEQUENCE_MAX_CHARS`), without the
   * transcoding hints of Apple's tables (U+F860..U+F87F), which are not
   * characters of the text. NULL when `sequence_count` is 0.
   */
  const uint32_t (*sequence_chars)[INK_CHARSET_SEQUENCE_MAX_CHARS];
  /**
   * The area mapped by a formula per range (GB18030: its four-byte codes, as
   * index-gb18030-ranges.txt of the WHATWG Encoding Standard): `linear_form`
   * tells the codes of the area and their indexes; `linear_ranges` are sorted
   * by `first`, and by `unicode` too (the ranges increase in both). The codes
   * of the area are not in the rows above, except with
   * `INK_CHARSET_LINEAR_UNICODE`, whose codes out of the ranges are in the
   * rows; a code of the area out of the ranges and the rows has no mapping,
   * unless it is one of `linear_exceptions`.
   */
  ink_charset_linear_form_t linear_form;
  size_t linear_range_count;
  const ink_charset_linear_range_t* linear_ranges;
  /**
   * The indexes of the area out of the ranges that map to a character which
   * does not fit the ranges (GB18030: 0x8135F437 = U+E7C7), as `{index,
   * unicode}`, sorted by the index. A few entries.
   */
  size_t linear_exception_count;
  const ink_charset_mapping_t* linear_exceptions;
  /** The valid codes of the scheme, as ranges `[from, to]` (2 entries each). */
  size_t valid_count;
  const uint32_t* valid;
  /**
   * The user-defined area (Co), as ranges. The
   * other valid codes without a mapping are unassigned (Cn).
   */
  size_t private_use_count;
  const uint32_t* private_use;
  /**
   * The codes without a Unicode mapping whose properties are given directly
   * (sorted by `code`), and the sets of properties. Looked up only for the
   * codes without a mapping.
   */
  size_t direct_props_code_count;
  const ink_charset_direct_props_code_t* direct_props_codes;
  const ink_charset_direct_props_t* direct_props_sets;
  /**
   * The slots (the areas of the charset components or of a vendor's table),
   * as `{first, last, index of the slot}` (3 entries each) sorted by `first`.
   * The codes out of them are one more slot.
   */
  size_t slot_range_count;
  const uint32_t* slot_ranges;
  /**
   * The strings of the properties of strings in the codes of the charset, or
   * NULL if it has none of them. (The Unicode charset has the table of
   * Unicode, apart from the charset; a mapped charset of the code points as
   * themselves builds its strings at run time,
   * `ink_charset_builds_string_props`.)
   */
  const ink_string_props_t* string_props;
};

/** The char_props 0..15 (from `NK_CHAR_PROP_NEWLINE` to `NK_CHAR_PROP_PUNCT`) have the tables of bits. */
#define INK_CTYPE_CHAR_PROP_COUNT 16

// ============================================================================
//
// Charsets defined by Naraku
//
// ============================================================================

extern const ink_charset_t ink_charset_unicode;
/**
 * The Unicode charset limited to 0x00..0x7F: the consistent charset of
 * US-ASCII and ASCII-8BIT.
 */
extern const ink_charset_t ink_charset_unicode_ascii;

/** Whether the Unicode charset `cs` is limited to a range below 0x10FFFF. */
#define INK_CHARSET_UNICODE_IS_LIMITED(cs) ((cs)->max_code < 0x10FFFF)

// The compat charsets (src/encoding/charset/compat.c) and their case mapping of strings
// (src/encoding/charset/case_maps_compat.c).
// The sets of the codes that begin a constant name of the compat charsets
// (src/prism/prism.c and src/prism/others.c, with the encodings for prism that point
// to them).
extern const ink_constant_start_set_t ink_charset_ascii_constant_start;
extern const ink_constant_start_set_t ink_charset_iso_8859_1_compat_constant_start;
extern const ink_constant_start_set_t ink_charset_shift_jis_compat_constant_start;
extern const ink_constant_start_set_t ink_charset_euc_jp_compat_constant_start;
extern const ink_constant_start_set_t ink_charset_windows_31j_compat_constant_start;
extern const ink_constant_start_set_t ink_charset_euc_kr_compat_constant_start;
extern const ink_constant_start_set_t ink_charset_cp949_compat_constant_start;
extern const ink_constant_start_set_t ink_charset_gb2312_compat_constant_start;
extern const ink_constant_start_set_t ink_charset_gb12345_compat_constant_start;
extern const ink_constant_start_set_t ink_charset_gbk_compat_constant_start;
extern const ink_constant_start_set_t ink_charset_gb18030_compat_constant_start;
extern const ink_constant_start_set_t ink_charset_iso_8859_2_compat_constant_start;
extern const ink_constant_start_set_t ink_charset_iso_8859_3_compat_constant_start;
extern const ink_constant_start_set_t ink_charset_iso_8859_4_compat_constant_start;
extern const ink_constant_start_set_t ink_charset_iso_8859_5_compat_constant_start;
extern const ink_constant_start_set_t ink_charset_iso_8859_6_compat_constant_start;
extern const ink_constant_start_set_t ink_charset_iso_8859_7_compat_constant_start;
extern const ink_constant_start_set_t ink_charset_iso_8859_8_compat_constant_start;
extern const ink_constant_start_set_t ink_charset_iso_8859_9_compat_constant_start;
extern const ink_constant_start_set_t ink_charset_iso_8859_10_compat_constant_start;
extern const ink_constant_start_set_t ink_charset_iso_8859_11_compat_constant_start;
extern const ink_constant_start_set_t ink_charset_iso_8859_13_compat_constant_start;
extern const ink_constant_start_set_t ink_charset_iso_8859_14_compat_constant_start;
extern const ink_constant_start_set_t ink_charset_iso_8859_15_compat_constant_start;
extern const ink_constant_start_set_t ink_charset_iso_8859_16_compat_constant_start;
extern const ink_constant_start_set_t ink_charset_windows_1250_compat_constant_start;
extern const ink_constant_start_set_t ink_charset_windows_1251_compat_constant_start;
extern const ink_constant_start_set_t ink_charset_windows_1252_compat_constant_start;
extern const ink_constant_start_set_t ink_charset_windows_1253_compat_constant_start;
extern const ink_constant_start_set_t ink_charset_windows_1254_compat_constant_start;
extern const ink_constant_start_set_t ink_charset_windows_1255_compat_constant_start;
extern const ink_constant_start_set_t ink_charset_windows_1256_compat_constant_start;
extern const ink_constant_start_set_t ink_charset_windows_1257_compat_constant_start;
extern const ink_constant_start_set_t ink_charset_windows_874_compat_constant_start;
extern const ink_constant_start_set_t ink_charset_koi8_r_compat_constant_start;
extern const ink_constant_start_set_t ink_charset_koi8_u_compat_constant_start;
extern const ink_constant_start_set_t ink_charset_emacs_mule_compat_constant_start;
extern const ink_constant_start_set_t ink_charset_big5_compat_constant_start;
extern const ink_constant_start_set_t ink_charset_big5_hkscs_compat_constant_start;
extern const ink_constant_start_set_t ink_charset_big5_uao_compat_constant_start;
extern const ink_constant_start_set_t ink_charset_euc_tw_compat_constant_start;

extern const ink_charset_t ink_charset_ascii;
extern const ink_charset_t ink_charset_iso_8859_1_compat;
extern const ink_charset_t ink_charset_shift_jis_compat;
extern const ink_charset_t ink_charset_euc_jp_compat;
extern const ink_charset_t ink_charset_windows_31j_compat;
extern const ink_charset_t ink_charset_euc_kr_compat;
extern const ink_charset_t ink_charset_cp949_compat;
extern const ink_charset_t ink_charset_gb2312_compat;
extern const ink_charset_t ink_charset_gb12345_compat;
extern const ink_charset_t ink_charset_gbk_compat;
extern const ink_charset_t ink_charset_gb18030_compat;
extern const ink_charset_t ink_charset_big5_compat;
extern const ink_charset_t ink_charset_big5_hkscs_compat;
extern const ink_charset_t ink_charset_big5_uao_compat;
extern const ink_charset_t ink_charset_euc_tw_compat;
extern const ink_charset_t ink_charset_emacs_mule_compat;
extern const ink_charset_t ink_charset_iso_8859_2_compat;
extern const ink_charset_t ink_charset_iso_8859_3_compat;
extern const ink_charset_t ink_charset_iso_8859_4_compat;
extern const ink_charset_t ink_charset_iso_8859_5_compat;
extern const ink_charset_t ink_charset_iso_8859_6_compat;
extern const ink_charset_t ink_charset_iso_8859_7_compat;
extern const ink_charset_t ink_charset_iso_8859_8_compat;
extern const ink_charset_t ink_charset_iso_8859_9_compat;
extern const ink_charset_t ink_charset_iso_8859_10_compat;
extern const ink_charset_t ink_charset_iso_8859_11_compat;
extern const ink_charset_t ink_charset_iso_8859_13_compat;
extern const ink_charset_t ink_charset_iso_8859_14_compat;
extern const ink_charset_t ink_charset_iso_8859_15_compat;
extern const ink_charset_t ink_charset_iso_8859_16_compat;
extern const ink_charset_t ink_charset_koi8_r_compat;
extern const ink_charset_t ink_charset_koi8_u_compat;
extern const ink_charset_t ink_charset_windows_1250_compat;
extern const ink_charset_t ink_charset_windows_1251_compat;
extern const ink_charset_t ink_charset_windows_1252_compat;
extern const ink_charset_t ink_charset_windows_1253_compat;
extern const ink_charset_t ink_charset_windows_1254_compat;
extern const ink_charset_t ink_charset_windows_1255_compat;
extern const ink_charset_t ink_charset_windows_1256_compat;
extern const ink_charset_t ink_charset_windows_1257_compat;
extern const ink_charset_t ink_charset_windows_874_compat;
extern const ink_case_map_table_t ink_charset_ascii_case_maps;
extern const ink_case_map_table_t ink_charset_iso_8859_1_compat_case_maps;
extern const ink_case_map_table_t ink_charset_shift_jis_compat_case_maps;
extern const ink_case_map_table_t ink_charset_euc_jp_compat_case_maps;
extern const ink_case_map_table_t ink_charset_windows_31j_compat_case_maps;
extern const ink_case_map_table_t ink_charset_euc_kr_compat_case_maps;
extern const ink_case_map_table_t ink_charset_cp949_compat_case_maps;
extern const ink_case_map_table_t ink_charset_gb2312_compat_case_maps;
extern const ink_case_map_table_t ink_charset_gb12345_compat_case_maps;
extern const ink_case_map_table_t ink_charset_gbk_compat_case_maps;
extern const ink_case_map_table_t ink_charset_gb18030_compat_case_maps;
extern const ink_case_map_table_t ink_charset_big5_compat_case_maps;
extern const ink_case_map_table_t ink_charset_big5_hkscs_compat_case_maps;
extern const ink_case_map_table_t ink_charset_big5_uao_compat_case_maps;
extern const ink_case_map_table_t ink_charset_euc_tw_compat_case_maps;
extern const ink_case_map_table_t ink_charset_emacs_mule_compat_case_maps;
extern const ink_case_map_table_t ink_charset_iso_8859_2_compat_case_maps;
extern const ink_case_map_table_t ink_charset_iso_8859_3_compat_case_maps;
extern const ink_case_map_table_t ink_charset_iso_8859_4_compat_case_maps;
extern const ink_case_map_table_t ink_charset_iso_8859_5_compat_case_maps;
extern const ink_case_map_table_t ink_charset_iso_8859_6_compat_case_maps;
extern const ink_case_map_table_t ink_charset_iso_8859_7_compat_case_maps;
extern const ink_case_map_table_t ink_charset_iso_8859_8_compat_case_maps;
extern const ink_case_map_table_t ink_charset_iso_8859_9_compat_case_maps;
extern const ink_case_map_table_t ink_charset_iso_8859_10_compat_case_maps;
extern const ink_case_map_table_t ink_charset_iso_8859_11_compat_case_maps;
extern const ink_case_map_table_t ink_charset_iso_8859_13_compat_case_maps;
extern const ink_case_map_table_t ink_charset_iso_8859_14_compat_case_maps;
extern const ink_case_map_table_t ink_charset_iso_8859_15_compat_case_maps;
extern const ink_case_map_table_t ink_charset_iso_8859_16_compat_case_maps;
extern const ink_case_map_table_t ink_charset_koi8_r_compat_case_maps;
extern const ink_case_map_table_t ink_charset_koi8_u_compat_case_maps;
extern const ink_case_map_table_t ink_charset_windows_1250_compat_case_maps;
extern const ink_case_map_table_t ink_charset_windows_1251_compat_case_maps;
extern const ink_case_map_table_t ink_charset_windows_1252_compat_case_maps;
extern const ink_case_map_table_t ink_charset_windows_1253_compat_case_maps;
extern const ink_case_map_table_t ink_charset_windows_1254_compat_case_maps;
extern const ink_case_map_table_t ink_charset_windows_1255_compat_case_maps;
extern const ink_case_map_table_t ink_charset_windows_1256_compat_case_maps;
extern const ink_case_map_table_t ink_charset_windows_1257_compat_case_maps;
extern const ink_case_map_table_t ink_charset_windows_874_compat_case_maps;

// The consistent charsets of the Japanese encodings of src/encoding/encoding.c (src/encoding/charset/consistent.c).
extern const ink_charset_t ink_charset_iso_8859_1_consistent;
extern const ink_charset_t ink_charset_shift_jis_consistent;
extern const ink_charset_t ink_charset_euc_jp_consistent;
extern const ink_charset_t ink_charset_windows_31j_consistent;
extern const ink_charset_t ink_charset_sjis_docomo_consistent;
extern const ink_charset_t ink_charset_sjis_kddi_consistent;
extern const ink_charset_t ink_charset_sjis_softbank_consistent;
extern const ink_charset_t ink_charset_utf8_docomo_consistent;
extern const ink_charset_t ink_charset_utf8_kddi_consistent;
extern const ink_charset_t ink_charset_utf8_softbank_consistent;
extern const ink_charset_t ink_charset_cp51932_consistent;
extern const ink_charset_t ink_charset_eucjp_ms_consistent;
extern const ink_charset_t ink_charset_euc_jis_2004_consistent;
extern const ink_charset_t ink_charset_shift_jis_2004_consistent;

// ============================================================================
//
// Operations per kind
//
// ============================================================================

/**
 * Returns whether `code` is in the ranges.
 */
bool ink_ranges_contain(const uint32_t* intervals, size_t len, uint32_t code);

nk_prop_kind_t ink_charset_unicode_prop_kind(nk_char_prop_t char_prop);
nk_error_t ink_charset_unicode_prop_ranges(nk_char_prop_t char_prop, nk_ranges_t* out_ranges);
size_t ink_charset_unicode_fold(nk_case_fold_t case_fold, uint32_t code, uint32_t* out_codes);
size_t ink_charset_unicode_unfold(
  nk_case_fold_t case_fold,
  const uint32_t* codes,
  size_t len,
  nk_unfold_item_t* out_items,
  size_t cap,
  bool exact
);
/**
 * The classes of a code for the conditions of the case mapping (the Unicode
 * Standard, 3.13, Table 3-17): `INK_CASE_CONTEXT_*` (bitwise OR).
 */
enum {
  INK_CASE_CONTEXT_CASED = 1U << 0,
  INK_CASE_CONTEXT_CASE_IGNORABLE = 1U << 1,
  INK_CASE_CONTEXT_SOFT_DOTTED = 1U << 2,
  INK_CASE_CONTEXT_CCC_ZERO = 1U << 3,  /**< Canonical_Combining_Class 0 */
  INK_CASE_CONTEXT_CCC_ABOVE = 1U << 4, /**< Canonical_Combining_Class 230 (Above) */
  /** Not a context: the first code of a 2-code folding (e.g. `s` of "ss"). */
  INK_CASE_INFO_UNFOLD2_HEAD = 1U << 5,
  /** Not a context: the first code of a 3-code folding. */
  INK_CASE_INFO_UNFOLD3_HEAD = 1U << 6,
  /** Not a context: a code with conditional mappings (`ink_charset_unicode_case_conditions`). */
  INK_CASE_INFO_CONDITIONAL = 1U << 7,
};
uint8_t ink_charset_unicode_case_context_classes(uint32_t code);

/**
 * The information of a code for the case mapping of the Unicode charset: its
 * item (0 for none, a fold item i as i + 1, or a case map item j as
 * `INK_UNICODE_CASE_INFO_CASE_MAP_ITEM | (j + 1)`), its classes
 * (`INK_CASE_CONTEXT_*`) and its simple mapping (`simple`: 0 for none; see
 * `ink_unicode_case_simple_map`). `ink_unicode_case_info(code)`
 * (src/encoding/generated/case_info_unicode.gen.h) is the information of
 * `code`, an entry of `INK_UNICODE_CASE_INFOS` (the third stage of its table).
 */
struct ink_unicode_case_info {
  uint16_t item;
  uint8_t classes;
  uint8_t simple;
};
#define INK_UNICODE_CASE_INFO_CASE_MAP_ITEM 0x8000
extern const struct ink_unicode_case_info INK_UNICODE_CASE_INFOS[];

/**
 * The distances of the simple mappings, by the field `simple` of
 * `ink_unicode_case_info`: 1..127 for a lowercase code (to its uppercase),
 * `INK_UNICODE_CASE_SIMPLE_TO_LOWER` | 1..127 for an uppercase code (to its
 * lowercase).
 */
extern const int32_t INK_UNICODE_CASE_SIMPLE_DELTAS[256];
#define INK_UNICODE_CASE_SIMPLE_TO_LOWER 0x80

/**
 * The case mapping of `code` by `op` (not `NK_CASEMAP_CAPITALIZE`) with every
 * tailoring but `NK_CASEMAP_TAILORING_ASCII_ONLY`, when its information `info`
 * has a simple mapping (`info->simple != 0`): a code other than ASCII without
 * conditional mappings, whose mappings are itself or the other code of its
 * pair (its uppercase, or its lowercase, which is also its case folding), at
 * a distance in `INK_UNICODE_CASE_SIMPLE_DELTAS`. The same as
 * `ink_charset_unicode_case_map` without its lookups.
 */
static inline uint32_t
ink_unicode_case_simple_map(const struct ink_unicode_case_info* info, nk_casemap_op_t op, uint32_t code) {
  bool to_lower = (info->simple & INK_UNICODE_CASE_SIMPLE_TO_LOWER) != 0;
  bool maps = op == NK_CASEMAP_SWAPCASE ||
              (to_lower ? op == NK_CASEMAP_DOWNCASE || op == NK_CASEMAP_FOLD : op == NK_CASEMAP_UPCASE);
  return maps ? (uint32_t)((int32_t)code + INK_UNICODE_CASE_SIMPLE_DELTAS[info->simple]) : code;
}

/**
 * The conditions of SpecialCasing.txt, as bits of a `satisfied` set
 * (`INK_CASE_CONDITION_BIT(INK_CASE_CONDITION_*)`).
 */
enum {
  INK_CASE_CONDITION_NONE = 0, /**< always satisfied */
  INK_CASE_CONDITION_FINAL_SIGMA = 1,
  INK_CASE_CONDITION_AFTER_SOFT_DOTTED = 2,
  INK_CASE_CONDITION_MORE_ABOVE = 3,
  INK_CASE_CONDITION_BEFORE_DOT = 4,
  INK_CASE_CONDITION_NOT_BEFORE_DOT = 5,
  INK_CASE_CONDITION_AFTER_I = 6,
};
#define INK_CASE_CONDITION_BIT(condition) (1U << (condition))
/** The conditions that hold for a code without context (alone in the text). */
#define INK_CASE_CONDITIONS_ISOLATED \
  (INK_CASE_CONDITION_BIT(INK_CASE_CONDITION_NONE) | INK_CASE_CONDITION_BIT(INK_CASE_CONDITION_NOT_BEFORE_DOT))

/**
 * Returns the conditions the conditional mappings of `code` use with `op` and
 * `tailoring` (0 if `code` has none).
 */
uint32_t ink_charset_unicode_case_conditions(nk_casemap_op_t op, nk_casemap_tailoring_t tailoring, uint32_t code);

/**
 * Maps the case of `code`, where `satisfied` is the set of the conditions that
 * hold at the code. `NK_CASEMAP_CAPITALIZE` is the titlecase of the code.
 * Returns the number of the codes (may be 0).
 */
/**
 * The simple case mapping (UnicodeData.txt; the simple case folding for
 * `NK_CASEMAP_FOLD`) of `code`: always one code. `NK_CASEMAP_CAPITALIZE` is the
 * titlecase.
 */
size_t ink_charset_unicode_case_map_simple(nk_casemap_op_t op, uint32_t code, uint32_t* out_codes);

/** Whether `code` has `char_prop` (less than `INK_CTYPE_CHAR_PROP_COUNT`), with one lookup. */
bool ink_charset_unicode_has_ctype(uint32_t code, nk_char_prop_t char_prop);

size_t ink_charset_unicode_case_map(
  nk_casemap_op_t op,
  nk_casemap_tailoring_t tailoring,
  uint32_t code,
  uint32_t satisfied,
  uint32_t* out_codes
);
/**
 * `ink_charset_unicode_case_map` with the information of `code` (`info`) and
 * the conditions of its conditional mappings
 * (`ink_charset_unicode_case_conditions`), which the caller has.
 */
size_t ink_charset_unicode_case_map_info(
  nk_casemap_op_t op,
  nk_casemap_tailoring_t tailoring,
  uint32_t code,
  const struct ink_unicode_case_info* info,
  uint32_t conditions,
  uint32_t satisfied,
  uint32_t* out_codes
);
nk_error_t ink_charset_unicode_each_fold(nk_case_fold_t case_fold, nk_fold_callback_t callback, void* user_data);

#define INK_CHARSET_UNMAPPED UINT32_MAX
/** The Unicode character of `code` in a mapped charset, or `INK_CHARSET_UNMAPPED`. */
uint32_t ink_charset_mapped_to_unicode(const ink_charset_t* cs, uint32_t code);
/** The Unicode character of `code` for the case, or `INK_CHARSET_UNMAPPED` (also for a sequence). */
uint32_t ink_charset_mapped_case_unicode(const ink_charset_t* cs, uint32_t code);
/**
 * The characters of the code `code` mapped to a sequence in a mapped charset
 * (`sequence_chars`: ended by 0 when fewer than
 * `INK_CHARSET_SEQUENCE_MAX_CHARS`), or NULL for a code not mapped to a
 * sequence.
 */
const uint32_t* ink_charset_mapped_sequence_chars(const ink_charset_t* cs, uint32_t code);
/**
 * The index of `code` in the area of the linear ranges of `form`, or
 * `INK_CHARSET_UNMAPPED` if `code` is not in the area.
 */
uint32_t ink_charset_linear_index(ink_charset_linear_form_t form, uint32_t code);
/**
 * The code of the Unicode character `u` in a mapped charset for the case
 * mapping of `original`: the one in the slot of `original` if any, or its
 * code in encoding (also when `original` is `INK_CHARSET_UNMAPPED`), or
 * `INK_CHARSET_UNMAPPED` if it has none.
 */
uint32_t ink_charset_mapped_from_unicode_near(const ink_charset_t* cs, uint32_t u, uint32_t original);
/**
 * The code of the Unicode character `u` in a mapped charset, or
 * `INK_CHARSET_UNMAPPED` if it has none: of the codes mapped to `u` (not a
 * code mapped to a sequence), the one that encoding gives (the case mapping
 * takes it too): a code out of every slot first, then the slots in their
 * order, and the smallest code in a slot. For any character, not only those
 * of the reverse table: the others are searched in the table from codes to
 * Unicode (for the names of characters, out of the matching).
 */
uint32_t ink_charset_mapped_from_unicode(const ink_charset_t* cs, uint32_t u);
/**
 * Whether `code` begins a constant name by the rule of the sets of the
 * charsets other than the Unicode charset (`ink_constant_start_set_t`: an
 * uppercase code, or a code neither uppercase nor lowercase that the full
 * case folding changes), on the properties and the case folding of Unicode.
 */
bool ink_charset_unicode_starts_constant_by_rule(uint32_t code);

/**
 * The case folding of Unicode for the codes of the linear ranges of a mapped
 * charset of the code points as themselves: without the locales, as the
 * tables of the mapped charsets.
 */
static inline nk_case_fold_t ink_charset_unicode_form_case_fold(nk_case_fold_t case_fold) {
  case_fold.locale = NK_CASE_FOLD_LOCALE_NONE;
  return case_fold;
}

/**
 * Whether `code` may have an entry in the tables of the case folding of a
 * mapped charset of the code points as themselves (they are sorted by the
 * code): the other codes fold as Unicode
 * (`ink_charset_unicode_form_case_fold`).
 */
static inline bool ink_charset_unicode_form_may_fold(const ink_charset_t* cs, uint32_t code) {
  return cs->fold_count > 0 && code >= cs->folds[0].code && code <= cs->folds[cs->fold_count - 1].code;
}

/**
 * The case folding of a mapped charset of the code points as themselves
 * (`INK_CHARSET_LINEAR_UNICODE`): the tables of the charset for the codes out
 * of the linear ranges, and the case folding of Unicode without the locales
 * for the others. As `ink_charset_table_fold` and the others for the other
 * mapped charsets (the order of the items of the unfolding too).
 */
size_t
ink_charset_unicode_form_fold(const ink_charset_t* cs, nk_case_fold_t case_fold, uint32_t code, uint32_t* out_codes);
size_t ink_charset_unicode_form_unfold(
  const ink_charset_t* cs,
  nk_case_fold_t case_fold,
  const uint32_t* codes,
  size_t len,
  nk_unfold_item_t* out_items,
  size_t cap,
  bool exact
);
nk_error_t ink_charset_unicode_form_each_fold(
  const ink_charset_t* cs,
  nk_case_fold_t case_fold,
  nk_fold_callback_t callback,
  void* user_data
);
/**
 * Whether `code` begins a constant name in a mapped charset of the code points
 * as themselves: by its set (`constant_start`, of the codes out of the linear
 * ranges), or by the same rule as the sets on the properties and the case
 * folding of Unicode.
 */
bool ink_charset_unicode_form_starts_constant(const ink_charset_t* cs, uint32_t code);

/**
 * Whether the strings of the properties of strings of the charset `cs` are
 * built at run time into the host's cache (`NK_PROP_DERIVED`): a mapped
 * charset of the code points as themselves (the consistent charsets of the
 * carriers' UTF-8), whose strings are those of Unicode with the other codes
 * of their characters in every combination, too many to list.
 */
static inline bool ink_charset_builds_string_props(const ink_charset_t* cs) {
  return cs->kind == INK_CHARSET_KIND_MAPPED && cs->linear_form == INK_CHARSET_LINEAR_UNICODE;
}
/**
 * Builds the strings of the properties of strings in the codes of `cs`
 * (`ink_charset_builds_string_props`), as a static table would list them,
 * into `out_props` and a newly allocated array (`*out_data`, of `*out_cap`
 * elements, at least 1; `out_props->data` is it; free it with
 * `NARAKU_XFREE_SIZED` and `*out_cap * sizeof(uint32_t)`). Returns
 * `NK_ERR_MEMORY_ALLOCATION_FAILED` on failure (nothing is left allocated).
 */
nk_error_t
ink_string_props_build(const ink_charset_t* cs, ink_string_props_t* out_props, uint32_t** out_data, size_t* out_cap);
/**
 * Writes the strings of the properties of strings of `cs` with `scheme` in
 * `cache` to `out_props` (whose `data` is valid until the cache is freed),
 * built (`ink_string_props_build`) on the first call for them.
 */
nk_error_t ink_prop_cache_string_props(
  nk_prop_cache_t* cache,
  const ink_charset_t* cs,
  nk_scheme_t scheme,
  ink_string_props_t* out_props
);

nk_prop_kind_t ink_charset_mapped_prop_kind(nk_char_prop_t char_prop);
bool ink_charset_mapped_has(const ink_charset_t* cs, uint32_t code, nk_char_prop_t char_prop);
/**
 * Derives the ranges of `char_prop` in the code space of a mapped charset, into a
 * newly allocated array (`*out_intervals`, 2 entries per range, with room for
 * `*out_cap` ranges; free it with `NARAKU_XFREE_SIZED` and its size,
 * `*out_cap * 2 * sizeof(uint32_t)`). Returns
 * `NK_ERR_MEMORY_ALLOCATION_FAILED` on failure.
 */
nk_error_t ink_charset_mapped_prop_ranges(
  const ink_charset_t* cs,
  nk_char_prop_t char_prop,
  uint32_t** out_intervals,
  size_t* out_len,
  size_t* out_cap
);
/**
 * Whether `code` of the scheme `scheme` has `char_prop` in the limited Unicode
 * charset `cs` (`INK_CHARSET_UNICODE_IS_LIMITED`): a code up to `max_code` has
 * the properties of its Unicode character, and a code of the scheme above it
 * is Cn.
 */
bool ink_charset_unicode_limited_has(
  const ink_charset_t* cs,
  nk_scheme_t scheme,
  uint32_t code,
  nk_char_prop_t char_prop
);
/**
 * Derives the ranges of `char_prop` in the limited Unicode charset `cs` with the
 * scheme `scheme`, as `ink_charset_mapped_prop_ranges`.
 */
nk_error_t ink_charset_unicode_limited_prop_ranges(
  const ink_charset_t* cs,
  nk_scheme_t scheme,
  nk_char_prop_t char_prop,
  uint32_t** out_intervals,
  size_t* out_len,
  size_t* out_cap
);

const ink_charset_prop_t* ink_charset_table_find_prop(const ink_charset_t* cs, nk_char_prop_t char_prop);
size_t ink_charset_table_fold(const ink_charset_t* cs, nk_case_fold_t case_fold, uint32_t code, uint32_t* out_codes);
size_t ink_charset_table_unfold(
  const ink_charset_t* cs,
  nk_case_fold_t case_fold,
  const uint32_t* codes,
  size_t len,
  nk_unfold_item_t* out_items,
  size_t cap,
  bool exact
);
/**
 * Maps the case of `code` by the case map table `table` (NULL: no mapping).
 */
size_t ink_charset_table_case_map(
  const ink_case_map_table_t* table,
  nk_casemap_op_t op,
  nk_casemap_tailoring_t tailoring,
  uint32_t code,
  uint32_t* out_codes
);
/** Whether `code` is in the set of the codes that begin a constant name `set`. */
bool ink_constant_start_set_contains(const ink_constant_start_set_t* set, uint32_t code);

nk_error_t ink_charset_table_each_fold(
  const ink_charset_t* cs,
  nk_case_fold_t case_fold,
  nk_fold_callback_t callback,
  void* user_data
);

/** For the tests: normalize every piece of the text, without the scan by the quick check. */
#define INK_NORMALIZE_WITHOUT_QUICK_CHECK (1U << 0)
/** For the tests: normalize every piece as a long one (as a stream, without the buffer on the stack). */
#define INK_NORMALIZE_STREAM_PIECES (1U << 1)

/**
 * `nk_encoding_normalize` with the options `INK_NORMALIZE_*` (for the tests,
 * which check that the ways agree). With `dst` NULL, it only tells whether
 * the text changes (`modified`), as `nk_encoding_is_normalized`.
 */
nk_normalize_t ink_encoding_normalize_for_test(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_normalization_form_t form,
  unsigned options,
  const uint8_t* src,
  size_t n,
  uint8_t* dst,
  size_t cap
);

#endif  // NARAKU_INTERNAL_CHARSET_H
