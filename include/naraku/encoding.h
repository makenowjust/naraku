/**
 * @file naraku/encoding.h
 *
 * The charset and encoding API.
 *
 * - A charset answers the properties of codes: character properties, case
 *   folding. It is a data-only descriptor without function pointers, made by
 *   Naraku's generator. Its layout is private (`naraku/internal/charset.h`).
 * - An encoding is a pair of a scheme (`naraku/scheme.h`) and its charsets: the
 *   compat charset (the default; it reproduces the current Ruby) and the
 *   consistent charset (under `(*unicode_consistent)`; derived from Unicode).
 *
 * The functions asking about properties take an encoding and a
 * `nk_charset_mode_t`, never a charset directly, so that a charset cannot be
 * used with a wrong scheme.
 *
 * Naraku has no registry and no runtime validation of charsets: charsets and
 * encodings are made only by Naraku's generator and verified at build time;
 * the host loads them.
 */

#ifndef NARAKU_ENCODING_H
#define NARAKU_ENCODING_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include <naraku/common.h>
#include <naraku/error.h>
#include <naraku/scheme.h>

#include <naraku/prop_names.h>
#include <naraku/unfold_limit.h>
#include <naraku/unicode_versions.h>

#ifdef __cplusplus
extern "C" {
#endif

/**
 * A charset (opaque: its layout is internal to Naraku).
 */
struct ink_charset;

/**
 * The case mapping of strings of a compat charset (opaque: its layout is
 * internal to Naraku), apart from the charset.
 */
struct ink_case_map_table;

/**
 * An encoding: a scheme and its two charsets. An encoding always has both
 * charsets (and, with a table charset as the compat charset, its case
 * mapping of strings): no field below is `NULL`, except `case_map_table` for
 * the encodings whose compat charset maps through Unicode.
 */
typedef struct {
  nk_scheme_t scheme;
  /** The compat charset (the default). */
  const struct ink_charset* compat_charset;
  /**
   * The consistent charset: the charset consistent with the mapping to
   * Unicode (under `(*unicode_consistent)`). The same as `compat_charset` for
   * Unicode encodings, but the UTF-8 of the Japanese mobile carriers
   * (UTF8-DoCoMo, UTF8-KDDI, UTF8-SoftBank), whose consistent charsets map
   * the private use characters of their emoji to Unicode. For US-ASCII and ASCII-8BIT, the Unicode charset
   * limited to 0x00..0x7F (the bytes 0x80..0xFF of ASCII-8BIT are Cn), whose
   * properties are derived. For the other encodings, it
   * maps the codes to Unicode, and its properties are derived
   * (`NK_PROP_DERIVED`, `nk_encoding_prop_ranges_cached`). It has its case
   * folding, and maps the case of strings through Unicode: the codes to
   * Unicode, the case mapping of Unicode, and back to the codes; a character
   * whose mapping has a character without a code in the charset stays as it
   * is (`nk_encoding_case_map`). (A code mapped to a sequence of characters
   * maps by its sequence.)
   */
  const struct ink_charset* consistent_charset;
  /**
   * The case mapping of strings of the compat charset, for a non-Unicode
   * encoding whose compat charset is a table of Onigmo's behavior (`NULL` for
   * the others, which map through Unicode). Only the compat mode has a table,
   * since the case mapping of Onigmo is per encoding; the consistent mode maps
   * through Unicode (`consistent_charset`). It is apart from the charset, so
   * that a build without the case mapping of strings (e.g. the sources for
   * prism) does not compile it.
   */
  const struct ink_case_map_table* case_map_table;
} nk_encoding_t;

/**
 * Which of the two charsets of an encoding to use.
 */
typedef enum {
  NK_CHARSET_COMPAT = 0,
  NK_CHARSET_CONSISTENT = 1,
} nk_charset_mode_t;

// ============================================================================
//
// Encodings defined by Naraku
//
// ============================================================================

// The encodings and their charsets are in tools/lib/encodings.rb. Each
// encoding is defined in a source of its own, apart from its charsets: a
// static link takes only the encodings it refers to, and sources.mk lists the
// sources of each encoding for a host that builds the encodings apart. An
// encoding with NARAKU_CONST_UNLESS_IMPORTED points to the charsets of the
// common sources (the Unicode charsets, or the compat charset of ASCII), which
// such a host may build into another library (`NARAKU_SHARED_DATA_IMPORTED`,
// naraku/internal/charset.h).

NARAKU_EXPORTED_DATA NARAKU_CONST_UNLESS_IMPORTED nk_encoding_t nk_encoding_ascii_8bit;
NARAKU_EXPORTED_DATA NARAKU_CONST_UNLESS_IMPORTED nk_encoding_t nk_encoding_us_ascii;
NARAKU_EXPORTED_DATA NARAKU_CONST_UNLESS_IMPORTED nk_encoding_t nk_encoding_utf_8;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_iso_8859_1;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_shift_jis;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_euc_jp;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_windows_31j;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_sjis_docomo;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_sjis_kddi;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_sjis_softbank;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_cp51932;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_eucjp_ms;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_euc_jis_2004;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_shift_jis_2004;
NARAKU_EXPORTED_DATA NARAKU_CONST_UNLESS_IMPORTED nk_encoding_t nk_encoding_utf_16le;
NARAKU_EXPORTED_DATA NARAKU_CONST_UNLESS_IMPORTED nk_encoding_t nk_encoding_utf_16be;
NARAKU_EXPORTED_DATA NARAKU_CONST_UNLESS_IMPORTED nk_encoding_t nk_encoding_utf_32le;
NARAKU_EXPORTED_DATA NARAKU_CONST_UNLESS_IMPORTED nk_encoding_t nk_encoding_utf_32be;
NARAKU_EXPORTED_DATA NARAKU_CONST_UNLESS_IMPORTED nk_encoding_t nk_encoding_cesu_8;
NARAKU_EXPORTED_DATA NARAKU_CONST_UNLESS_IMPORTED nk_encoding_t nk_encoding_wtf_8;
NARAKU_EXPORTED_DATA NARAKU_CONST_UNLESS_IMPORTED nk_encoding_t nk_encoding_wtf_16le;
NARAKU_EXPORTED_DATA NARAKU_CONST_UNLESS_IMPORTED nk_encoding_t nk_encoding_wtf_16be;
NARAKU_EXPORTED_DATA NARAKU_CONST_UNLESS_IMPORTED nk_encoding_t nk_encoding_utf8_mac;
NARAKU_EXPORTED_DATA NARAKU_CONST_UNLESS_IMPORTED nk_encoding_t nk_encoding_utf8_docomo;
NARAKU_EXPORTED_DATA NARAKU_CONST_UNLESS_IMPORTED nk_encoding_t nk_encoding_utf8_kddi;
NARAKU_EXPORTED_DATA NARAKU_CONST_UNLESS_IMPORTED nk_encoding_t nk_encoding_utf8_softbank;

// ---- Korean (EUC-KR, CP949)
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_euc_kr;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_cp949;

// ---- Simplified Chinese (GB2312, GB12345, GBK, GB18030)
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_gb2312;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_gb12345;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_gbk;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_gb18030;

// ---- Traditional Chinese (Big5, CP950, Big5-HKSCS, CP951, Big5-UAO, EUC-TW)
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_big5;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_cp950;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_big5_hkscs;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_cp951;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_big5_uao;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_euc_tw;

// ---- Special (MacJapanese, Emacs-Mule)
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_mac_japanese;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_emacs_mule;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_stateless_iso_2022_jp;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_stateless_iso_2022_jp_kddi;

// ---- Single-byte (the remaining single-byte encodings)
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_iso_8859_2;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_iso_8859_3;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_iso_8859_4;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_iso_8859_5;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_iso_8859_6;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_iso_8859_7;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_iso_8859_8;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_iso_8859_9;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_iso_8859_10;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_iso_8859_11;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_iso_8859_13;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_iso_8859_14;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_iso_8859_15;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_iso_8859_16;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_windows_1250;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_windows_1251;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_windows_1252;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_windows_1253;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_windows_1254;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_windows_1255;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_windows_1256;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_windows_1257;
NARAKU_EXPORTED_DATA NARAKU_CONST_UNLESS_IMPORTED nk_encoding_t nk_encoding_windows_1258;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_windows_874;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_koi8_r;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_koi8_u;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_tis_620;
NARAKU_EXPORTED_DATA NARAKU_CONST_UNLESS_IMPORTED nk_encoding_t nk_encoding_ibm437;
NARAKU_EXPORTED_DATA NARAKU_CONST_UNLESS_IMPORTED nk_encoding_t nk_encoding_ibm720;
NARAKU_EXPORTED_DATA NARAKU_CONST_UNLESS_IMPORTED nk_encoding_t nk_encoding_ibm737;
NARAKU_EXPORTED_DATA NARAKU_CONST_UNLESS_IMPORTED nk_encoding_t nk_encoding_ibm775;
NARAKU_EXPORTED_DATA NARAKU_CONST_UNLESS_IMPORTED nk_encoding_t nk_encoding_cp850;
NARAKU_EXPORTED_DATA NARAKU_CONST_UNLESS_IMPORTED nk_encoding_t nk_encoding_ibm852;
NARAKU_EXPORTED_DATA NARAKU_CONST_UNLESS_IMPORTED nk_encoding_t nk_encoding_cp852;
NARAKU_EXPORTED_DATA NARAKU_CONST_UNLESS_IMPORTED nk_encoding_t nk_encoding_ibm855;
NARAKU_EXPORTED_DATA NARAKU_CONST_UNLESS_IMPORTED nk_encoding_t nk_encoding_cp855;
NARAKU_EXPORTED_DATA NARAKU_CONST_UNLESS_IMPORTED nk_encoding_t nk_encoding_ibm857;
NARAKU_EXPORTED_DATA NARAKU_CONST_UNLESS_IMPORTED nk_encoding_t nk_encoding_ibm860;
NARAKU_EXPORTED_DATA NARAKU_CONST_UNLESS_IMPORTED nk_encoding_t nk_encoding_ibm861;
NARAKU_EXPORTED_DATA NARAKU_CONST_UNLESS_IMPORTED nk_encoding_t nk_encoding_ibm862;
NARAKU_EXPORTED_DATA NARAKU_CONST_UNLESS_IMPORTED nk_encoding_t nk_encoding_ibm863;
NARAKU_EXPORTED_DATA NARAKU_CONST_UNLESS_IMPORTED nk_encoding_t nk_encoding_ibm864;
NARAKU_EXPORTED_DATA NARAKU_CONST_UNLESS_IMPORTED nk_encoding_t nk_encoding_ibm865;
NARAKU_EXPORTED_DATA NARAKU_CONST_UNLESS_IMPORTED nk_encoding_t nk_encoding_ibm866;
NARAKU_EXPORTED_DATA NARAKU_CONST_UNLESS_IMPORTED nk_encoding_t nk_encoding_ibm869;
NARAKU_EXPORTED_DATA NARAKU_CONST_UNLESS_IMPORTED nk_encoding_t nk_encoding_mac_cent_euro;
NARAKU_EXPORTED_DATA NARAKU_CONST_UNLESS_IMPORTED nk_encoding_t nk_encoding_mac_croatian;
NARAKU_EXPORTED_DATA NARAKU_CONST_UNLESS_IMPORTED nk_encoding_t nk_encoding_mac_cyrillic;
NARAKU_EXPORTED_DATA NARAKU_CONST_UNLESS_IMPORTED nk_encoding_t nk_encoding_mac_greek;
NARAKU_EXPORTED_DATA NARAKU_CONST_UNLESS_IMPORTED nk_encoding_t nk_encoding_mac_iceland;
NARAKU_EXPORTED_DATA NARAKU_CONST_UNLESS_IMPORTED nk_encoding_t nk_encoding_mac_roman;
NARAKU_EXPORTED_DATA NARAKU_CONST_UNLESS_IMPORTED nk_encoding_t nk_encoding_mac_romania;
NARAKU_EXPORTED_DATA NARAKU_CONST_UNLESS_IMPORTED nk_encoding_t nk_encoding_mac_thai;
NARAKU_EXPORTED_DATA NARAKU_CONST_UNLESS_IMPORTED nk_encoding_t nk_encoding_mac_turkish;
NARAKU_EXPORTED_DATA NARAKU_CONST_UNLESS_IMPORTED nk_encoding_t nk_encoding_mac_ukraine;
NARAKU_EXPORTED_DATA NARAKU_CONST_UNLESS_IMPORTED nk_encoding_t nk_encoding_gb1988;

// ============================================================================
//
// Character properties
//
// ============================================================================

/**
 * A character property. One namespace for all charsets (`naraku/prop_names.h`):
 * 0..14 are in the same order as Onigmo's `ONIGENC_CTYPE_*`. The numbers are
 * `NK_MIN_CHAR_PROP..NK_MAX_CHAR_PROP`, apart from the numbers of the
 * properties of strings (`nk_string_prop_t`): the functions taking a property
 * of characters answer a number out of the range as a property that no
 * charset has.
 */
typedef uint32_t nk_char_prop_t;

/**
 * Resolves a property name (as in `\p{...}`) to a property.
 *
 * `name` is ASCII bytes. The resolution does not depend on any charset:
 * whether `\p{...}` may name the property is decided by the parser.
 *
 * The names are matched ignoring ASCII case, `_`, `-` and white space (the
 * characters of ASCII with White_Space: U+0009..U+000D and U+0020, as the
 * loose matching of UAX #44, UAX44-LM3); an initial prefix "is" is not
 * ignored (`IsL` is not `L`).
 *
 * Returns `NK_ERR_INVALID_CHAR_PROP_NAME` if the name is unknown, also for
 * the name of a property of strings (`nk_prop_name_lookup` finds both).
 */
NARAKU_EXPORTED_FUNCTION
nk_error_t nk_prop_lookup(const uint8_t* name, size_t n, nk_char_prop_t* out_char_prop);

/**
 * A property of strings (`NK_STRING_PROP_*` of `naraku/prop_names.h`): the
 * properties of strings of emoji (`RGI_Emoji` and its parts), whose members
 * are strings of one or more characters. The numbers are
 * `NK_MIN_STRING_PROP..NK_MAX_STRING_PROP`, above every property of
 * characters (`NK_MAX_CHAR_PROP < NK_MIN_STRING_PROP`).
 */
typedef uint32_t nk_string_prop_t;

/**
 * The kind of property a name (as in `\p{...}`) names.
 */
typedef enum {
  /** A property of characters (`nk_char_prop_t`). */
  NK_PROP_NAME_CHAR = 0,
  /** A property of strings (`nk_string_prop_t`). */
  NK_PROP_NAME_STRING = 1,
} nk_prop_name_kind_t;

/**
 * The property a name names: `char_prop` for `NK_PROP_NAME_CHAR`, and
 * `string_prop` for `NK_PROP_NAME_STRING` (the other field is 0).
 */
typedef struct {
  nk_prop_name_kind_t kind;
  nk_char_prop_t char_prop;
  nk_string_prop_t string_prop;
} nk_prop_name_t;

/**
 * Resolves a property name (as in `\p{...}`) to a property of characters or
 * of strings, with one lookup of the same table as `nk_prop_lookup` (the names
 * are matched in the same way).
 *
 * `name` is ASCII bytes. The resolution does not depend on any charset:
 * whether `\p{...}` may name the property is decided by the parser (and
 * `nk_encoding_string_prop_kind` answers for the properties of strings).
 *
 * Returns `NK_ERR_INVALID_CHAR_PROP_NAME` if the name is unknown.
 */
NARAKU_EXPORTED_FUNCTION
nk_error_t nk_prop_name_lookup(const uint8_t* name, size_t n, nk_prop_name_t* out_prop);

/**
 * How a charset has a property.
 */
typedef enum {
  /** The charset does not have the property. */
  NK_PROP_UNSUPPORTED = 0,
  /** The charset has a static table of the property. */
  NK_PROP_STATIC = 1,
  /**
   * The ranges are derived from the table from codes to Unicode (the
   * consistent charset of a non-Unicode encoding): `nk_encoding_has` answers
   * directly, and `nk_encoding_prop_ranges_cached` gives the ranges. For a
   * property of strings (`nk_encoding_string_prop_kind`): the strings are
   * built from the strings of Unicode, and
   * `nk_encoding_string_prop_strings_cached` gives them.
   */
  NK_PROP_DERIVED = 2,
} nk_prop_kind_t;

/**
 * Returns how the charset of mode `m` has `char_prop` (`NK_PROP_UNSUPPORTED`
 * for a number that is not a property of characters).
 *
 * A property may be in a charset only for internal use: e.g. compat charsets
 * of non-Unicode encodings have `XPosixPunct` for `[[:punct:]]`, but Ruby does
 * not accept `\p{XPosixPunct}` for them: the parser decides whether
 * `\p{...}` may name a property, by the mode and the scheme.
 */
NARAKU_EXPORTED_FUNCTION
nk_prop_kind_t nk_encoding_prop_kind(const nk_encoding_t* enc, nk_charset_mode_t m, nk_char_prop_t char_prop);

/**
 * Returns whether `code` has `char_prop` in the charset of mode `m`.
 *
 * `false` also when the charset does not have the property (also for a number
 * that is not a property of characters).
 */
NARAKU_EXPORTED_FUNCTION
bool nk_encoding_has(const nk_encoding_t* enc, nk_charset_mode_t m, uint32_t code, nk_char_prop_t char_prop);

/**
 * Returns whether the code point `code` is uppercase or titlecase (it has the
 * Uppercase property, or the general category Lt) in the version
 * `unicode_version` of Unicode. These are the characters that begin a
 * constant name of Ruby in a Unicode encoding, and a parser for an older
 * version of Ruby asks for the version of Unicode of that version.
 *
 * `unicode_version` is `(major << 16) | (minor << 8) | update`, e.g.
 * `NK_UNICODE_VERSION` (`naraku/unicode_versions.h`). Only this question is
 * answered for the versions older than `NK_UNICODE_VERSION`, from
 * `NK_UNICODE_OLDEST_VERSION`: a version older than it is answered as it, a
 * version newer than `NK_UNICODE_VERSION` as `NK_UNICODE_VERSION`, and a
 * version between two versions of the data as the older of them.
 */
NARAKU_EXPORTED_FUNCTION
bool nk_unicode_is_upper_or_titlecase(uint32_t code, uint32_t unicode_version);

/**
 * Returns whether the character `code` begins a constant name of Ruby with
 * the charset of mode `m` (as Ruby's `rb_sym_constant_char_p`): with the
 * Unicode charset, an uppercase or titlecase letter in the version
 * `unicode_version` of Unicode (`nk_unicode_is_upper_or_titlecase`); with the
 * others, an uppercase code, or a code neither uppercase nor lowercase that
 * the full case folding (`NK_CASE_FOLD_FULL`) changes (`unicode_version` is not
 * used).
 * The charsets other than the Unicode charset answer by a set made at build
 * time, with one lookup; the consistent charsets of the UTF-8 of the Japanese
 * mobile carriers, by a set of their emoji and by the same rule on the data
 * of Unicode for the other codes.
 */
NARAKU_EXPORTED_FUNCTION
bool nk_encoding_starts_constant(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  uint32_t code,
  uint32_t unicode_version
);

/** An inclusive range of codes, `first..last`. */
typedef struct {
  uint32_t first;
  uint32_t last;
} nk_range_t;

/**
 * Ranges of codes, sorted, neither overlapping nor adjacent: each range begins
 * after the `last + 1` of the one before it.
 */
typedef struct {
  size_t len;
  const nk_range_t* ranges;
} nk_ranges_t;

/**
 * Writes the ranges of `char_prop` to `out_ranges` for a `NK_PROP_STATIC` property.
 *
 * The ranges may contain codes that are not valid characters of the scheme.
 *
 * Returns `NK_ERR_UNSUPPORTED_CHAR_PROPERTY` if the property is not
 * `NK_PROP_STATIC` (also for a number that is not a property of characters).
 */
NARAKU_EXPORTED_FUNCTION
nk_error_t nk_encoding_prop_ranges(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_char_prop_t char_prop,
  nk_ranges_t* out_ranges
);

/**
 * The cache of an encoding's data built on demand, owned by the host: the
 * derived ranges of properties (the consistent charsets have only the table
 * from codes to Unicode, and the ranges of a property are derived from it
 * once), the built strings of the properties of strings
 * (`nk_encoding_string_prop_strings_cached`), and the classes of case folding
 * (`nk_encoding_fold_classes_cached`). Naraku has no global state: the host
 * decides its lifetime and synchronizes it between threads. A cache keeps
 * each (charset, scheme, property) once, the strings of each (charset,
 * scheme) once, and the classes of each (charset, case folding) once, and may
 * be shared by all the encodings and modes.
 */
typedef struct nk_encoding_cache nk_encoding_cache_t;

/** Creates an empty cache, or returns NULL if the allocation fails. */
NARAKU_EXPORTED_FUNCTION
nk_encoding_cache_t* nk_encoding_cache_new(void);

/**
 * Frees a cache and the ranges, the strings and the classes in it (the
 * ones given from it become invalid).
 */
NARAKU_EXPORTED_FUNCTION
void nk_encoding_cache_free(nk_encoding_cache_t* cache);

/**
 * `nk_encoding_prop_ranges` that also derives the ranges of a `NK_PROP_DERIVED`
 * property into `cache` (once per charset, scheme and property). The ranges
 * are valid until the cache is freed. They contain only the valid codes of
 * the scheme, except in the area mapped by linear ranges (the four-byte codes
 * of GB18030), where the codes of consecutive indexes are one interval, which
 * also covers the invalid codes between them (e.g. 0x8130813A..0x8130822F
 * between 0x81308139 and 0x81308230): their ends are valid codes.
 *
 * Returns `NK_ERR_MEMORY_ALLOCATION_FAILED` if the allocation fails, and
 * `NK_ERR_UNSUPPORTED_CHAR_PROPERTY` for a number that is not a property of
 * characters.
 */
NARAKU_EXPORTED_FUNCTION
nk_error_t nk_encoding_prop_ranges_cached(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_char_prop_t char_prop,
  nk_encoding_cache_t* cache,
  nk_ranges_t* out_ranges
);

// ============================================================================
//
// Properties of strings
//
// ============================================================================

/**
 * A list of strings of codes, one after another in `data`: each string is its
 * length `n` (at least 1) and then its `n` codes. `count` is the number of the
 * strings, and `size` the number of the elements of `data` (the lengths and
 * the codes). The strings are walked as:
 *
 *     for (size_t i = 0; i < list.size; i += 1 + list.data[i]) {
 *       const uint32_t* codes = &list.data[i + 1];  // list.data[i] codes
 *     }
 *
 * `data` is not NULL, also for no strings.
 */
typedef struct {
  size_t count;
  size_t size;
  const uint32_t* data;
} nk_strings_t;

/**
 * Returns how the charset of mode `m` has the property of strings
 * `string_prop`:
 *
 * - `NK_PROP_STATIC`: its strings are static data of Naraku
 *   (`nk_encoding_string_prop_strings`), also when there is no string.
 * - `NK_PROP_DERIVED`: its strings are built into a cache
 *   (`nk_encoding_string_prop_strings_cached`): the consistent mode of the
 *   UTF-8 of the Japanese mobile carriers (UTF8-DoCoMo, UTF8-KDDI,
 *   UTF8-SoftBank), whose strings are those of Unicode with the codes of
 *   their emoji in every combination.
 * - `NK_PROP_UNSUPPORTED`: in the compat mode of an encoding that is not of
 *   Unicode codes (`NK_SCHEME_FLAG_UNICODE_CODES`; the properties of strings
 *   are not available there), and for a number that is not a property of
 *   strings (out of `NK_MIN_STRING_PROP..NK_MAX_STRING_PROP`, e.g. a property
 *   of characters).
 */
NARAKU_EXPORTED_FUNCTION
nk_prop_kind_t
nk_encoding_string_prop_kind(const nk_encoding_t* enc, nk_charset_mode_t m, nk_string_prop_t string_prop);

/**
 * Writes the strings of the property of strings `string_prop` in the codes of
 * the encoding with the charset of mode `m` to `out_strings`, for a
 * `NK_PROP_STATIC` property (`nk_encoding_string_prop_kind`). The strings are
 * static data of Naraku (nothing is allocated): no string is listed twice, and
 * no string is empty.
 *
 * - An encoding of Unicode codes (`NK_SCHEME_FLAG_UNICODE_CODES`), in both
 *   modes: the strings of the data of Unicode (but the consistent mode of the
 *   UTF-8 of the Japanese mobile carriers, `NK_PROP_DERIVED`).
 * - The consistent mode of another encoding: the strings of Unicode all of
 *   whose characters have codes in the charset, as every string of codes that
 *   maps to one of them (a character may have several codes), and a code that
 *   maps to one of them as a string of one code (e.g. a flag of the emoji of
 *   a Japanese mobile carrier).
 *
 * The strings are in the order of the parts (`NK_STRING_PROP_BASIC_EMOJI` to
 * `NK_STRING_PROP_RGI_EMOJI_ZWJ_SEQUENCE`; `NK_STRING_PROP_RGI_EMOJI` is all
 * of them), each part sorted by the codes (a prefix first).
 *
 * Returns `NK_ERR_UNSUPPORTED_CHAR_PROPERTY` if the property is not
 * `NK_PROP_STATIC`: also for a `NK_PROP_DERIVED` property, whose strings
 * `nk_encoding_string_prop_strings_cached` gives.
 */
NARAKU_EXPORTED_FUNCTION
nk_error_t nk_encoding_string_prop_strings(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_string_prop_t string_prop,
  nk_strings_t* out_strings
);

/**
 * `nk_encoding_string_prop_strings` that also builds the strings of a
 * `NK_PROP_DERIVED` property into `cache`, as a static list would have them
 * (the consistent mode of the UTF-8 of the Japanese mobile carriers: the
 * strings of Unicode all of whose characters have codes, as every string of
 * codes that maps to one of them, and a code that maps to one of them as a
 * string of one code). The strings of every property of the charset are built
 * at once, on the first call for the charset and the scheme; the next calls
 * only look them up. The strings are valid until the cache is freed.
 *
 * Returns `NK_ERR_MEMORY_ALLOCATION_FAILED` if the allocation fails, and
 * `NK_ERR_UNSUPPORTED_CHAR_PROPERTY` for a `NK_PROP_UNSUPPORTED` property.
 */
NARAKU_EXPORTED_FUNCTION
nk_error_t nk_encoding_string_prop_strings_cached(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_string_prop_t string_prop,
  nk_encoding_cache_t* cache,
  nk_strings_t* out_strings
);

// ============================================================================
//
// Names of characters
//
// ============================================================================

/**
 * What a name of `nk_encoding_char_name_lookup` names.
 */
typedef enum {
  /**
   * A character: a name of the Name property (UnicodeData.txt, and the names
   * derived by rule such as `CJK UNIFIED IDEOGRAPH-4E00` and the names of the
   * Hangul syllables), or an alias (NameAliases.txt).
   */
  NK_CHAR_NAME_CHAR = 0,
  /** A named character sequence (NamedSequences.txt): two or more characters. */
  NK_CHAR_NAME_SEQUENCE = 1,
} nk_char_name_kind_t;

/**
 * The largest number of the characters a name names (the longest named
 * character sequence).
 */
#define NK_MAX_CHAR_NAME_CODES 4

/**
 * The characters a name names, as codes of an encoding: `string` is one
 * string of `nk_strings_t` (`string[0]` is the number of the codes, 1 for
 * `NK_CHAR_NAME_CHAR`, and `string[1..string[0]]` the codes), so that
 * `nk_char_name_strings` gives it as a list of one string, as
 * `nk_encoding_string_prop_strings` gives the strings of a property of
 * strings.
 */
typedef struct {
  nk_char_name_kind_t kind;
  uint32_t string[1 + NK_MAX_CHAR_NAME_CODES];
} nk_char_name_t;

/**
 * The codes of `char_name` as a list of one string (`data` points into
 * `char_name`).
 */
NARAKU_INLINE nk_strings_t nk_char_name_strings(const nk_char_name_t* char_name) {
  nk_strings_t strings = {1, 1 + (size_t)char_name->string[0], char_name->string};
  return strings;
}

/**
 * Looks up a character or a named character sequence by its name (as in
 * `\N{...}`), and writes its codes in the encoding with the charset of mode
 * `m` to `out_char_name`.
 *
 * `name` is ASCII bytes. The names of the characters, their aliases and the
 * named character sequences of the version of Unicode of Naraku are matched
 * by the loose matching of UAX #44 for the names of characters (UAX44-LM2):
 * case, white space (the characters of ASCII with White_Space:
 * U+0009..U+000D and U+0020), `_` and the medial hyphens (a hyphen between
 * two letters or digits) are ignored, except the hyphen of U+1180 HANGUL
 * JUNGSEONG O-E (`HANGUL JUNGSEONG OE` is U+116C). Another hyphen is not
 * ignored: `TIBETAN LETTER -A` is U+0F60, and `TIBETAN LETTER A` U+0F68. A
 * name derived from a code (e.g. `CJK UNIFIED IDEOGRAPH-4E00`) has the code
 * in 4 to 6 digits, without more zeros.
 *
 * The codes, by the encoding and the mode:
 *
 * - An encoding of Unicode codes (`NK_SCHEME_FLAG_UNICODE_CODES`), in both
 *   modes: the code points.
 * - The consistent mode of another encoding: the code of each character in
 *   the charset (by its mapping to Unicode; the code that a case mapping
 *   gives when a character has several codes).
 *   `NK_ERR_CHAR_NAME_NOT_IN_ENCODING` if some character has no code.
 * - The compat mode of another encoding: `NK_ERR_UNSUPPORTED_ENCODING` (a
 *   compat charset has no mapping to Unicode).
 *
 * Returns `NK_ERR_INVALID_CHAR_NAME` if the name is unknown.
 */
NARAKU_EXPORTED_FUNCTION
nk_error_t nk_encoding_char_name_lookup(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  const uint8_t* name,
  size_t n,
  nk_char_name_t* out_char_name
);

// ============================================================================
//
// Case folding
//
// ============================================================================

/**
 * The kind of case folding (`(*case_fold=...)` in a pattern).
 */
typedef enum {
  /** Full case folding (including 1-to-many, such as `ß` to `ss`; the default). */
  NK_CASE_FOLD_FULL = 0,
  /** Simple 1-to-1 case folding. */
  NK_CASE_FOLD_SIMPLE = 1,
} nk_case_fold_kind_t;

/**
 * The locale of case folding (`(*case_fold_locale=...)` in a pattern): the
 * rules of a language on the case folding of Unicode, or the case folding of
 * ASCII alone.
 */
typedef enum {
  /** No rules of a locale (the default). */
  NK_CASE_FOLD_LOCALE_NONE = 0,
  /** The Turkic rules (Turkish and Azeri: `I` to `ı`, `İ` to `i`). Only for the Unicode charset. */
  NK_CASE_FOLD_LOCALE_TURKIC = 1,
  /**
   * The Lithuanian rules: the same as no rules (Unicode has the rules of a
   * language only for the Turkic case folding).
   */
  NK_CASE_FOLD_LOCALE_LITHUANIAN = 2,
  /**
   * ASCII: `A`-`Z` fold to `a`-`z`, and no other code folds (e.g. `Σ` does not
   * fold to `σ`), in both modes.
   */
  NK_CASE_FOLD_LOCALE_ASCII = 3,
} nk_case_fold_locale_t;

/**
 * The case folding: its mode and its locale. A value with a mode or a locale
 * out of their enumerations is invalid, and every function taking it reports
 * it in the same way:
 *
 * - `nk_encoding_fold`, `nk_encoding_unfold`, `nk_encoding_unfold_exact` and
 *   `nk_encoding_fold_classes` return 0 (a valid call of `nk_encoding_fold`
 *   returns at least 1; for the others, check the value with
 *   `nk_case_fold_valid` to tell no items from an invalid value).
 * - `nk_parser_init`, `nk_encoding_fold_classes_cached` and
 *   `nk_encoding_folded_from_others_cached` return `NK_ERR_INVALID_CASE_FOLD`.
 */
typedef struct {
  nk_case_fold_kind_t kind;
  nk_case_fold_locale_t locale;
} nk_case_fold_t;

/** The default case folding: full, without the rules of a locale. */
static inline nk_case_fold_t nk_case_fold_default(void) {
  nk_case_fold_t case_fold = {NK_CASE_FOLD_FULL, NK_CASE_FOLD_LOCALE_NONE};
  return case_fold;
}

/** Whether `case_fold` is valid: its mode and its locale are of their enumerations. */
static inline bool nk_case_fold_valid(nk_case_fold_t case_fold) {
  return (uint32_t)case_fold.kind <= NK_CASE_FOLD_SIMPLE && (uint32_t)case_fold.locale <= NK_CASE_FOLD_LOCALE_ASCII;
}

/**
 * The maximum number of codes a code folds to.
 */
#define NK_MAX_FOLD_LEN 3

// NK_MAX_UNFOLD_ITEMS, the maximum number of the items of `nk_encoding_unfold`
// for any charset, is generated from the charsets (`naraku/unfold_limit.h`).

/**
 * Writes the case folding of `code` to `out_codes` (`NK_MAX_FOLD_LEN` codes)
 * and returns the number of the written codes (at least 1; a code without
 * case folding folds to itself), or 0 for an invalid `case_fold`.
 *
 * The equivalence classes are limited to the codes of the charset, and a
 * multi-code folding is used only when all of its codes are in the charset.
 */
NARAKU_EXPORTED_FUNCTION
size_t nk_encoding_fold(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_case_fold_t case_fold,
  uint32_t code,
  uint32_t* out_codes
);

/**
 * An item of `nk_encoding_unfold`: `code` folds to the first `folded_len`
 * codes of the given sequence.
 */
typedef struct {
  size_t folded_len;
  uint32_t code;
} nk_unfold_item_t;

/**
 * Lists the codes, other than `codes[0]` itself, that fold to a prefix of
 * `codes[0..len)`. `len` is 1..`NK_MAX_FOLD_LEN`, and the codes must be folded
 * ones.
 *
 * Writes the items to `out_items` (`NK_MAX_UNFOLD_ITEMS` items, which no
 * charset exceeds) and returns the number of the written items, or 0 for an
 * invalid `case_fold`.
 */
NARAKU_EXPORTED_FUNCTION
size_t nk_encoding_unfold(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_case_fold_t case_fold,
  const uint32_t* codes,
  size_t len,
  nk_unfold_item_t* out_items
);

/**
 * `nk_encoding_unfold` for the codes that fold to all of `codes[0..len)` (not
 * to a shorter prefix): the items with `folded_len == len`. For an engine that
 * looks up the sequences of each length separately (as Onigmo's engine does).
 */
NARAKU_EXPORTED_FUNCTION
size_t nk_encoding_unfold_exact(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_case_fold_t case_fold,
  const uint32_t* codes,
  size_t len,
  nk_unfold_item_t* out_items
);

/**
 * Writes the classes of case folding of the charset of mode `m` to `out_elements`:
 * one class for every folded sequence that other codes fold to. With the full case folding,
 * the classes of the folds to several codes are included. Every code whose
 * case folding is not itself is in exactly one class, so the classes give all
 * the case folding of the charset (e.g. the codes that fold to several codes
 * are those of the classes of a longer sequence).
 *
 * A class is two lists of codes, each its length and then its codes: the
 * folded sequence (1..`NK_MAX_FOLD_LEN` codes), and the codes that fold to it
 * (at least 1, sorted), other than the code of the sequence itself when it is
 * one code. The classes are one after another, and are walked as:
 *
 *     for (size_t i = 0; i < size;) {
 *       const uint32_t* folded = &out_elements[i + 1];  // out_elements[i] codes
 *       i += 1 + out_elements[i];
 *       const uint32_t* codes = &out_elements[i + 1];  // out_elements[i] codes
 *       i += 1 + out_elements[i];
 *     }
 *
 * Writes at most `cap` elements (the first ones), and returns the number of
 * the elements of all the classes (which may be larger than `cap`: a call with
 * that capacity writes them all), or 0 for an invalid `case_fold`.
 */
NARAKU_EXPORTED_FUNCTION
size_t nk_encoding_fold_classes(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_case_fold_t case_fold,
  uint32_t* out_elements,
  size_t cap
);

/**
 * `nk_encoding_fold_classes` built into `cache` (once per charset and case
 * folding): writes the classes to `out_classes` (not NULL, also for no class)
 * and the number of their elements to `out_len`, without copying them. The
 * classes are valid until the cache is freed.
 *
 * Returns `NK_ERR_INVALID_CASE_FOLD` for an invalid `case_fold`, and
 * `NK_ERR_MEMORY_ALLOCATION_FAILED` if the allocation fails.
 */
NARAKU_EXPORTED_FUNCTION
nk_error_t nk_encoding_fold_classes_cached(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_case_fold_t case_fold,
  nk_encoding_cache_t* cache,
  const uint32_t** out_classes,
  size_t* out_len
);

/**
 * Writes to `out_folded` whether `code` is in the folded sequence of a class
 * of `nk_encoding_fold_classes_cached`: whether some code whose case folding
 * is not itself folds to a sequence containing `code`. Builds the classes
 * into `cache` as `nk_encoding_fold_classes_cached` does, and answers by a
 * binary search.
 *
 * Returns `NK_ERR_INVALID_CASE_FOLD` for an invalid `case_fold`, and
 * `NK_ERR_MEMORY_ALLOCATION_FAILED` if the allocation fails.
 */
NARAKU_EXPORTED_FUNCTION
nk_error_t nk_encoding_folded_from_others_cached(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_case_fold_t case_fold,
  nk_encoding_cache_t* cache,
  uint32_t code,
  bool* out_folded
);

// ============================================================================
//
// Case mapping (String#upcase and so on)
//
// ============================================================================

/**
 * Operations of case mapping.
 */
typedef enum {
  /** Ruby's String#upcase: the full uppercase of each character (U+00DF to SS). */
  NK_CASE_MAP_UPCASE = 0,
  /**
   * Ruby's String#downcase: the full lowercase of each character, with the
   * final sigma (U+03A3 at the end of a word to U+03C2).
   */
  NK_CASE_MAP_DOWNCASE = 1,
  /**
   * Ruby's String#capitalize (as onigenc_unicode_case_map of Ruby's
   * enc/unicode.c does it): titlecase
   * for the first character and downcase for the rest, except that a first
   * character of Georgian Mtavruli (U+1C90..U+1CBF) is downcased to Mkhedruli
   * (the rule capitalize-georgian-mtavruli-to-mkhedruli).
   */
  NK_CASE_MAP_CAPITALIZE = 2,
  /**
   * Ruby's String#swapcase: the full lowercase of an uppercase character and
   * the full uppercase of a lowercase one, with the final sigma. A titlecase
   * character swaps the case of each of its letters, as Ruby does: U+01C5
   * (Dz with caron) to d and U+017D, and a Greek letter with prosgegrammeni
   * (U+1F88) to its lowercase letter (U+1F00) and U+0399.
   */
  NK_CASE_MAP_SWAPCASE = 3,
  /** Full case folding (`String#downcase(:fold)`). */
  NK_CASE_MAP_FOLD = 4,
} nk_case_map_op_t;

/**
 * The locale of case mapping: the rules of a language, or of ASCII, on the
 * case mapping of Unicode. The values are those of `nk_case_fold_locale_t`.
 */
typedef enum {
  /** No rules of a locale (the default case mapping). */
  NK_CASE_MAP_LOCALE_NONE = 0,
  /** The Turkic and Azeri rules for dotted and dotless I (`:turkic`). */
  NK_CASE_MAP_LOCALE_TURKIC = 1,
  /** The Lithuanian rules (`:lithuanian`). `NK_CASE_MAP_FOLD` is the default case folding with it. */
  NK_CASE_MAP_LOCALE_LITHUANIAN = 2,
  /** Only ASCII characters are changed (`:ascii`). */
  NK_CASE_MAP_LOCALE_ASCII = 3,
} nk_case_map_locale_t;

/**
 * The maximum number of codes one code maps to.
 */
#define NK_MAX_CASE_MAP_LEN 3

/**
 * The result of `nk_encoding_case_map`.
 */
typedef struct {
  /** The number of the read bytes (whole characters). */
  size_t read;
  /** The number of the written bytes. */
  size_t written;
  /**
   * `NK_SUCCESS` if all the input was read, the output was full, or
   * `no_room`. `NK_ERR_INVALID_BYTE_SEQUENCE` if the input has an invalid or
   * incomplete character at `read`.
   */
  nk_error_t error;
  /**
   * Whether the mapping of the first character does not fit in the output
   * (nothing is read or written; `nk_encoding_case_map_bound` of the
   * character's length is enough). It is not an error: the caller grows the
   * output and calls again.
   */
  bool no_room;
  /**
   * Whether some character of the read bytes was changed (a character that
   * is not read, as its mapping does not fit, is not counted).
   */
  bool modified;
} nk_case_map_t;

/**
 * What precedes the next character of a case mapping that continues over
 * calls of `nk_encoding_case_map`: the contexts of the conditional mappings
 * (Final_Sigma, After_Soft_Dotted and After_I), and whether the first character
 * has been mapped (for `NK_CASE_MAP_CAPITALIZE`). Start with
 * `NK_CASE_MAP_STATE_INIT` at the start of the text.
 */
typedef struct {
  uint32_t bits;
} nk_case_map_state_t;

#define NK_CASE_MAP_STATE_INIT {0}

/**
 * Maps the case of `src[0..n)` into `dst[0..cap)` with the charset of mode `m`
 * (the buffer takes its capacity).
 *
 * A consistent charset of a non-Unicode encoding maps the case through
 * Unicode: the code to its Unicode character, the case mapping of Unicode,
 * and back to the codes. When some character of a mapping has no code in the
 * charset, it falls back in order: (a) the mapping with the conditions and the
 * locale, (b) the full mapping without them, (c) the simple mapping
 * (UnicodeData.txt). The first whose characters all have codes is used; with
 * none, or for a code without a Unicode character, the character stays as it
 * is. For example, Shift_JIS has no final sigma ς, so a final Σ becomes σ.
 *
 * The Unicode charset follows the default case conversion of the Unicode
 * Standard (3.13), with the conditional mappings of SpecialCasing.txt and the
 * Turkic and Lithuanian rules. Their conditions look
 * at the characters before (kept in `*state`) and after (in `src`), so `src`
 * must extend to the end of the text.
 *
 * It writes whole characters only: when the mapping of the next character does
 * not fit in the rest of `dst`, it stops before the character (with
 * `no_room` if it is the first one). Call it again with the rest of the
 * input and the same `state` to continue (the same `op`, also for
 * `NK_CASE_MAP_CAPITALIZE`). `state` may be NULL for a text mapped in one call.
 *
 * Returns `NK_ERR_INVALID_CASE_MAP_LOCALE` in `error` for a value out of
 * `nk_case_map_locale_t`. `NK_CASE_MAP_FOLD` with `NK_CASE_MAP_LOCALE_TURKIC`
 * is the Turkic case folding, with `NK_CASE_MAP_LOCALE_ASCII` the case
 * folding of ASCII, and with `NK_CASE_MAP_LOCALE_LITHUANIAN` the default
 * case folding (Unicode has the rules of a language only for the Turkic case
 * folding).
 */
NARAKU_EXPORTED_FUNCTION
nk_case_map_t nk_encoding_case_map(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_case_map_op_t op,
  nk_case_map_locale_t locale,
  nk_case_map_state_t* state,
  const uint8_t* src,
  size_t n,
  uint8_t* dst,
  size_t cap
);

/**
 * Returns an upper bound of the number of the bytes `nk_encoding_case_map`
 * writes for `n` bytes of input.
 */
NARAKU_EXPORTED_FUNCTION
size_t nk_encoding_case_map_bound(const nk_encoding_t* enc, nk_case_map_op_t op, size_t n);

/**
 * Maps the case of one code: writes the codes to `out_codes`
 * (`NK_MAX_CASE_MAP_LEN` codes) and returns their number (at least 1; a code
 * without the mapping maps to itself), as a text of the code alone (for the
 * conditions of the mappings). `NK_CASE_MAP_CAPITALIZE` capitalizes the code as
 * the first character (its titlecase, or the downcase for Georgian Mtavruli).
 * Returns 0 for an invalid locale (see `nk_encoding_case_map`).
 */
NARAKU_EXPORTED_FUNCTION
size_t nk_encoding_case_map_code(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_case_map_op_t op,
  nk_case_map_locale_t locale,
  uint32_t code,
  uint32_t* out_codes
);

// ============================================================================
//
// Unicode normalization (String#unicode_normalize and so on)
//
// ============================================================================

/**
 * The normalization forms of Unicode (UAX #15).
 */
typedef enum {
  /** Canonical decomposition, then canonical composition. */
  NK_NORMALIZATION_NFC = 0,
  /** Canonical decomposition. */
  NK_NORMALIZATION_NFD = 1,
  /** Compatibility decomposition, then canonical composition. */
  NK_NORMALIZATION_NFKC = 2,
  /** Compatibility decomposition. */
  NK_NORMALIZATION_NFKD = 3,
} nk_normalization_form_t;

/**
 * The result of `nk_encoding_normalize`.
 */
typedef struct {
  /** The number of the read bytes (up to a boundary of the normalization). */
  size_t read;
  /** The number of the written bytes. */
  size_t written;
  /**
   * `NK_SUCCESS` if all the input was read, the output was full, or
   * `no_room`.
   * `NK_ERR_INVALID_BYTE_SEQUENCE` if the input has an invalid or incomplete
   * character at `read`. `NK_ERR_UNSUPPORTED_ENCODING` if the encoding has
   * no normalization in the mode, and `NK_ERR_INVALID_NORMALIZATION_FORM`
   * for a value out of `nk_normalization_form_t` (nothing is read or
   * written).
   */
  nk_error_t error;
  /**
   * Whether the normalization of the first piece of the input does not fit
   * in the output (nothing is read or written; `nk_encoding_normalize_bound`
   * of the input is enough). It is not an error: the caller grows the output
   * and calls again.
   */
  bool no_room;
  /**
   * Whether some character of the read bytes was changed (a piece that is
   * not read, as its normalization does not fit, is not counted).
   */
  bool modified;
} nk_normalize_t;

/**
 * Normalizes `src[0..n)` to the normalization form `form` into
 * `dst[0..cap)`.
 *
 * Which encodings have the normalization, by the mode:
 *
 * - An encoding of Unicode codes (`NK_SCHEME_FLAG_UNICODE_CODES`) and
 *   GB18030, in both modes: the normalization of Unicode (GB18030 through its
 *   mapping to Unicode, which has every character).
 * - US-ASCII in the compat mode: the text as it is (as Ruby, which does not
 *   look at the bytes).
 * - The other encodings in the compat mode: none (`NK_ERR_UNSUPPORTED_ENCODING`,
 *   as Ruby's `Encoding::CompatibilityError`).
 * - The other encodings in the consistent mode: through Unicode. The codes are
 *   mapped to their characters of Unicode (by the consistent charset),
 *   normalized, and mapped back to codes. A piece whose result has a
 *   character without a code in the charset (a base character and the
 *   combining characters after it, as the normalization joins them) stays as
 *   it is: e.g. the NFD of Shift_JIS `が` is `が`, since Shift_JIS has no
 *   U+3099. A character of several codes is mapped back to the code in the
 *   area (e.g. the NEC or the IBM extensions of Windows-31J) of the code it
 *   comes from, or else to the code that the encoding (from Unicode) gives.
 *   A code without a character of Unicode stays as it is, and the
 *   normalization does not join the characters before and after it.
 *
 * Already normalized text is copied after a scan by the quick check
 * properties of the UCD: only the pieces around a character that may change
 * are normalized.
 *
 * Nothing is allocated: a piece is normalized in a buffer on the stack, and a
 * longer one (a character followed by many combining characters) as a stream
 * read again from `src`, written to `dst` only when its whole result fits.
 *
 * It writes whole pieces only: when the normalization of the next piece does
 * not fit in the rest of `dst`, it stops before the piece (with
 * `no_room` if it is the first one; the caller grows `dst` and calls it
 * again). The text is cut into pieces at
 * the boundaries where the normalization of the text after does not depend on
 * the text before, so call it again with the rest of the input (from `read`)
 * to continue; no state is kept between the calls. `src` must extend to the
 * end of the text (the normalization of a character depends on the
 * characters after it).
 */
NARAKU_EXPORTED_FUNCTION
nk_normalize_t nk_encoding_normalize(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_normalization_form_t form,
  const uint8_t* src,
  size_t n,
  uint8_t* dst,
  size_t cap
);

/**
 * Returns an upper bound of the number of the bytes `nk_encoding_normalize`
 * writes for `n` bytes of input (`SIZE_MAX` when it does not fit in `size_t`).
 * The compatibility forms expand more (in UTF-8, a character of 3 bytes may
 * normalize to 33 bytes), so a host may also start with a smaller buffer and
 * grow it as `nk_encoding_normalize` reads less than the whole input.
 */
NARAKU_EXPORTED_FUNCTION
size_t nk_encoding_normalize_bound(const nk_encoding_t* enc, nk_normalization_form_t form, size_t n);

/**
 * Sets `*out_normalized` to whether `src[0..n)` is in the normalization form
 * `form` (whether `nk_encoding_normalize` leaves it as it is), by a scan with
 * the quick check properties, normalizing only the pieces where they cannot
 * tell.
 *
 * Returns the errors of `nk_encoding_normalize`;
 * `*out_normalized` is then not set. An invalid character is an error, also
 * after a piece that is not normalized.
 */
NARAKU_EXPORTED_FUNCTION
nk_error_t nk_encoding_is_normalized(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_normalization_form_t form,
  const uint8_t* src,
  size_t n,
  bool* out_normalized
);

/**
 * Sets `*out_span` to the length of the text before the first piece of
 * `src[0..n)` that the normalization to `form` changes, or to `n` when it
 * changes none (the text is in the form), by the scan of
 * `nk_encoding_is_normalized`. `nk_encoding_normalize` leaves the text before
 * the piece as it is, and the piece begins at a boundary.
 *
 * It reads `src` only up to the end of that piece: an invalid character
 * after it is not an error, unlike `nk_encoding_is_normalized`. A host that
 * already knows whether the text is valid (as Ruby keeps it in the string)
 * tells whether a long text is normalized without a scan of the rest.
 *
 * Returns the errors of `nk_encoding_normalize`; `*out_span` is then not
 * set.
 */
NARAKU_EXPORTED_FUNCTION
nk_error_t nk_encoding_normalized_span(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_normalization_form_t form,
  const uint8_t* src,
  size_t n,
  size_t* out_span
);

// ============================================================================
//
// Grapheme clusters
//
// ============================================================================

/**
 * The state of a forward scan of the grapheme clusters at a boundary: what the
 * rules need of the text before it (opaque). The state at the start of the
 * text is `NK_GRAPHEME_STATE_INIT`.
 */
typedef struct {
  uint32_t value;
} nk_grapheme_state_t;

/** The state at the start of the text. */
#define NK_GRAPHEME_STATE_INIT {0}

/**
 * Returns the length of the grapheme cluster at `p` (0 when `n` is 0): the
 * offset of the next boundary. `p[0..n)` is the text from a boundary to the end
 * of the text, and `*state` is the state at the boundary (from the previous
 * call, or `NK_GRAPHEME_STATE_INIT` at the start of the text); it is updated to
 * the state at the next boundary. `state` may be NULL for `p` at the start of
 * the text.
 *
 * The clusters of a text are found by calling it from the start with the same
 * `state`:
 *
 *     nk_grapheme_state_t state = NK_GRAPHEME_STATE_INIT;
 *     for (size_t i = 0; i < n;) {
 *       size_t len = nk_encoding_grapheme_next(enc, m, &state, p + i, n - i);
 *       // the cluster p[i..i + len)
 *       i += len;
 *     }
 *
 * The boundaries of the grapheme clusters (here and in the functions below),
 * by the charset of the mode:
 *
 * - An encoding of Unicode codes (`NK_SCHEME_FLAG_UNICODE_CODES`), in both
 *   modes: the extended grapheme clusters of UAX #29 (Unicode Text
 *   Segmentation) of the version of Unicode of Naraku.
 * - The compat mode of another encoding: CR LF, or one character (as Ruby's
 *   `(?>\r\n|(?m:.))`).
 * - The consistent mode of another encoding: the codes are mapped to their
 *   characters of Unicode (a code may map to several, e.g. a flag of the
 *   emoji of a Japanese mobile carrier to two regional indicators), the
 *   boundaries of UAX #29 are found in the characters, and the ones in the
 *   middle of a code are dropped. A code without a character of Unicode is a
 *   cluster by itself.
 *
 * In every mode, an invalid unit (a step of `nk_scheme_next` that is not a
 * valid character) is a cluster by itself. The start and the end of the text
 * are boundaries, and a boundary is always the head of a character.
 *
 * The functions take the whole text `p[0..n)` (or the rest of it from a
 * boundary): the boundary at a position depends on the characters before and
 * after it.
 */
NARAKU_EXPORTED_FUNCTION
size_t nk_encoding_grapheme_next(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_grapheme_state_t* state,
  const uint8_t* p,
  size_t n
);

/**
 * Returns the number of the grapheme clusters of the text `p[0..n)` (as many
 * as the calls of `nk_encoding_grapheme_next` from the start). In the compat
 * mode of an encoding that is not of Unicode codes, it counts the units of
 * the scheme and the pairs CR LF, without a scan of the clusters.
 */
NARAKU_EXPORTED_FUNCTION
size_t nk_encoding_grapheme_count(const nk_encoding_t* enc, nk_charset_mode_t m, const uint8_t* p, size_t n);

/**
 * The grapheme cluster at `p` when the scheme decides it without the tables of
 * the charset, or 0 (then `nk_encoding_grapheme_next` finds it): CR LF or one
 * unit of `nk_scheme_next` in the compat mode of an encoding that is not of
 * Unicode codes, and a printable ASCII character followed by an ASCII byte (or
 * the end) in UTF-8, WTF-8 and CESU-8. The arguments and the result are as
 * `nk_encoding_grapheme_next`. Inline, for the loops of a host (with
 * `nk_encoding_grapheme_next_inline`); `enc->scheme` folds to a constant when
 * `enc` is one.
 */
NARAKU_INLINE size_t nk_encoding_grapheme_next_simple(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_grapheme_state_t* state,
  const uint8_t* p,
  size_t n
) {
  nk_scheme_t s = enc->scheme;
  bool ascii_unicode = s == NK_SCHEME_UTF_8 || s == NK_SCHEME_WTF_8 || s == NK_SCHEME_CESU_8;
  bool unicode_codes = ascii_unicode || s == NK_SCHEME_UTF_16LE || s == NK_SCHEME_UTF_16BE || s == NK_SCHEME_WTF_16LE ||
                       s == NK_SCHEME_WTF_16BE || s == NK_SCHEME_UTF_32LE || s == NK_SCHEME_UTF_32BE;
  if (n == 0) {
    return 0;
  }
  // The state at every boundary of these clusters is the state at the start
  // of the text: in the compat mode of a non-Unicode encoding, no cluster
  // depends on the text before its boundary (only CR LF is joined, never
  // across a boundary), and after a printable ASCII character it is the state
  // after Other, which is the state at the start of the text.
  if (m == NK_CHARSET_COMPAT && !unicode_codes) {
    // A non-Unicode scheme is ASCII-compatible: an invalid or incomplete
    // unit is one byte, and the bytes 0x0D and 0x0A are CR and LF.
    int len = nk_scheme_length_inline(s, p, n);
    if (state != NULL) {
      state->value = 0;
    }
    if (p[0] == 0x0D && n >= 2 && p[1] == 0x0A) {
      return 2;
    }
    return len > 0 ? (size_t)len : 1;
  }
  if (ascii_unicode && p[0] >= 0x20 && p[0] < 0x7F && (n == 1 || p[1] < 0x80)) {
    if (state != NULL) {
      state->value = 0;
    }
    return 1;
  }
  return 0;
}

/**
 * `nk_encoding_grapheme_next`, inline for the loops of a host: the clusters of
 * `nk_encoding_grapheme_next_simple` without a call, and the others by
 * `nk_encoding_grapheme_next`. It agrees with `nk_encoding_grapheme_next`.
 */
NARAKU_INLINE size_t nk_encoding_grapheme_next_inline(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_grapheme_state_t* state,
  const uint8_t* p,
  size_t n
) {
  size_t len = nk_encoding_grapheme_next_simple(enc, m, state, p, n);
  return len != 0 ? len : nk_encoding_grapheme_next(enc, m, state, p, n);
}

/**
 * A cache of the boundaries of the grapheme clusters of a text for
 * `nk_encoding_grapheme_is_boundary` and the functions after it (for a match:
 * an engine asks whether positions are boundaries).
 *
 * The caller owns the storage of `bits` (`bits_cap` words) and initializes
 * the cache with `nk_grapheme_cache_init`. A cache is valid only for the same
 * `(enc, m, p, n)`. The first question sets `origin`: the question goes back
 * once, to a boundary before the position that does not depend on the text
 * before it. The cache then records the boundaries from `origin`, extending
 * them forward as the questions need: bit `i % 64` of `bits[i / 64]` is the
 * position `origin + i`, for `i` less than `bits_cap * 64`. A question about a
 * position that the cache does not cover (before `origin`, or beyond the
 * storage when the scan has gone past it) is answered without the cache.
 *
 * The fields are read and written by the functions only.
 */
typedef struct {
  uint64_t* bits;
  size_t bits_cap;
  /** The position of `bits[0]` (SIZE_MAX before the first question). */
  size_t origin;
  /** The last boundary found: the boundaries from `origin` to it are recorded (within the storage). */
  size_t scanned_to;
  /** The state at `scanned_to`. */
  nk_grapheme_state_t state;
} nk_grapheme_cache_t;

/**
 * Initializes `cache` with the storage `bits` of `bits_cap` words (`bits` may
 * be NULL with no words: the cache then keeps only the last boundary found).
 * The storage need not be initialized.
 */
NARAKU_EXPORTED_FUNCTION
void nk_grapheme_cache_init(nk_grapheme_cache_t* cache, uint64_t* bits, size_t bits_cap);

/**
 * Returns whether the position `pos` (at most `n`) of the text `p[0..n)` is a
 * boundary of the grapheme clusters. `cache` may be NULL (each question then
 * goes back to a boundary that does not depend on the text before it, which
 * may be far for a long run of regional indicators).
 */
NARAKU_EXPORTED_FUNCTION
bool nk_encoding_grapheme_is_boundary(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  const uint8_t* p,
  size_t n,
  size_t pos,
  nk_grapheme_cache_t* cache
);

/**
 * Returns the first boundary after the position `pos` (`n` when `pos` is `n`
 * or more): the end of the grapheme cluster at `pos` when `pos` is a boundary.
 * `cache` may be NULL.
 */
NARAKU_EXPORTED_FUNCTION
size_t nk_encoding_grapheme_next_boundary(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  const uint8_t* p,
  size_t n,
  size_t pos,
  nk_grapheme_cache_t* cache
);

/**
 * Returns the last boundary before the position `pos` (0 when `pos` is 0): the
 * head of the grapheme cluster that has the character before `pos`. `pos` is
 * at most `n`. `cache` may be NULL.
 */
NARAKU_EXPORTED_FUNCTION
size_t nk_encoding_grapheme_prev_boundary(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  const uint8_t* p,
  size_t n,
  size_t pos,
  nk_grapheme_cache_t* cache
);

#ifdef __cplusplus
}
#endif

#endif  // NARAKU_ENCODING_H
