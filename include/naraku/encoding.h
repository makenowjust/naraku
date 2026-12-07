/**
 * @file naraku/encoding.h
 *
 * The charset and encoding API.
 *
 * - A charset answers the properties of codes. It is data only, made by
 *   Naraku's generator and verified at build time.
 * - An encoding is a pair of a scheme and its charsets: the compat charset
 *   (the default; it reproduces the current Ruby) and the consistent charset
 *   (under `(*unicode_consistent)`; derived from Unicode).
 *
 * The functions asking about properties take an encoding and a
 * `nk_charset_mode_t`, never a charset directly, so that a charset cannot be
 * used with a wrong scheme.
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

/** A charset (opaque). */
struct ink_charset;

/** The case mapping of strings of a compat charset (opaque), apart from the charset. */
struct ink_case_map_table;

/**
 * An encoding: a scheme and its two charsets. No field is `NULL`, except
 * `case_map_table`.
 */
typedef struct {
  nk_scheme_t scheme;
  /** The compat charset (the default). */
  const struct ink_charset* compat_charset;
  /**
   * The consistent charset, under `(*unicode_consistent)`. The same as
   * `compat_charset` for Unicode encodings but the UTF-8 of the Japanese
   * mobile carriers, whose consistent charsets map their emoji to Unicode.
   * For the other encodings, it maps the codes to Unicode, and its properties
   * are derived. It maps the case of strings through Unicode; a character
   * whose mapping has a character without a code in the charset stays as it
   * is.
   */
  const struct ink_charset* consistent_charset;
  /**
   * The case mapping of strings of the compat charset, for a non-Unicode
   * encoding whose compat charset is a table of Onigmo's behavior; `NULL` for
   * the others, which map through Unicode. It is apart from the charset, so
   * that a build without the case mapping of strings does not compile it.
   */
  const struct ink_case_map_table* case_map_table;
} nk_encoding_t;

/** Which of the two charsets of an encoding to use. */
typedef enum {
  NK_CHARSET_COMPAT = 0,
  NK_CHARSET_CONSISTENT = 1,
} nk_charset_mode_t;

// ============================================================================
//
// Encodings defined by Naraku
//
// ============================================================================

// An encoding with NARAKU_CONST_UNLESS_IMPORTED points to the charsets of the
// common sources, which a host may build into another library.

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

// ---- Korean
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_euc_kr;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_cp949;

// ---- Simplified Chinese
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_gb2312;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_gb12345;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_gbk;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_gb18030;

// ---- Traditional Chinese
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_big5;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_cp950;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_big5_hkscs;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_cp951;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_big5_uao;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_euc_tw;

// ---- Special
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_mac_japanese;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_emacs_mule;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_stateless_iso_2022_jp;
NARAKU_EXPORTED_DATA const nk_encoding_t nk_encoding_stateless_iso_2022_jp_kddi;

// ---- Single-byte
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
 * A character property, one namespace for all charsets: 0..14 are in the same
 * order as Onigmo's `ONIGENC_CTYPE_*`. The functions taking a property of
 * characters answer a number out of `NK_MIN_CHAR_PROP..NK_MAX_CHAR_PROP` as a
 * property that no charset has.
 */
typedef uint32_t nk_char_prop_t;

/**
 * Resolves a property name (as in `\p{...}`) to a property, independently of
 * any charset.
 *
 * The names are matched ignoring ASCII case, `_`, `-` and the ASCII white
 * space, as UAX44-LM3; an initial prefix "is" is not ignored.
 *
 * Returns `NK_ERR_INVALID_CHAR_PROP_NAME` if the name is unknown, also for
 * the name of a property of strings.
 */
NARAKU_EXPORTED_FUNCTION
nk_error_t nk_prop_lookup(const uint8_t* name, size_t n, nk_char_prop_t* out_char_prop);

/**
 * A property of strings (`RGI_Emoji` and its parts), whose members are
 * strings of one or more characters. The numbers are above every property of
 * characters.
 */
typedef uint32_t nk_string_prop_t;

/** The kind of property a name names. */
typedef enum {
  /** A property of characters (`nk_char_prop_t`). */
  NK_PROP_NAME_CHAR = 0,
  /** A property of strings (`nk_string_prop_t`). */
  NK_PROP_NAME_STRING = 1,
} nk_prop_name_kind_t;

/** The property a name names; the field of the other kind is 0. */
typedef struct {
  nk_prop_name_kind_t kind;
  nk_char_prop_t char_prop;
  nk_string_prop_t string_prop;
} nk_prop_name_t;

/**
 * Resolves a property name to a property of characters or of strings, as
 * `nk_prop_lookup` does.
 *
 * Returns `NK_ERR_INVALID_CHAR_PROP_NAME` if the name is unknown.
 */
NARAKU_EXPORTED_FUNCTION
nk_error_t nk_prop_name_lookup(const uint8_t* name, size_t n, nk_prop_name_t* out_prop);

/** How a charset has a property. */
typedef enum {
  /** The charset does not have the property. */
  NK_PROP_UNSUPPORTED = 0,
  /** The charset has a static table of the property. */
  NK_PROP_STATIC = 1,
  /**
   * The ranges, or the strings of a property of strings, are derived from the
   * table from codes to Unicode, and given only with a cache.
   */
  NK_PROP_DERIVED = 2,
} nk_prop_kind_t;

/**
 * Returns how the charset of mode `m` has `char_prop`.
 *
 * A property may be in a charset only for internal use: the parser decides
 * whether `\p{...}` may name a property.
 */
NARAKU_EXPORTED_FUNCTION
nk_prop_kind_t nk_encoding_prop_kind(const nk_encoding_t* enc, nk_charset_mode_t m, nk_char_prop_t char_prop);

/**
 * Returns whether `code` has `char_prop` in the charset of mode `m`; `false`
 * when the charset does not have the property.
 */
NARAKU_EXPORTED_FUNCTION
bool nk_encoding_has(const nk_encoding_t* enc, nk_charset_mode_t m, uint32_t code, nk_char_prop_t char_prop);

/**
 * Returns whether the code point `code` is uppercase or titlecase in the
 * version `unicode_version` of Unicode. These are the characters that begin a
 * constant name of Ruby in a Unicode encoding.
 *
 * `unicode_version` is `(major << 16) | (minor << 8) | update`. A version
 * out of `NK_UNICODE_OLDEST_VERSION..NK_UNICODE_VERSION` is answered as the
 * nearest of them, and a version between two versions of the data as the
 * older of them.
 */
NARAKU_EXPORTED_FUNCTION
bool nk_unicode_is_upper_or_titlecase(uint32_t code, uint32_t unicode_version);

/**
 * Returns whether the character `code` begins a constant name of Ruby with
 * the charset of mode `m`, as Ruby's `rb_sym_constant_char_p`: with the
 * Unicode charset, `nk_unicode_is_upper_or_titlecase`; with the others, an
 * uppercase code, or a code neither uppercase nor lowercase that the full case
 * folding changes.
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

/** Ranges of codes, sorted, neither overlapping nor adjacent. */
typedef struct {
  size_t len;
  const nk_range_t* ranges;
} nk_ranges_t;

/**
 * Writes the ranges of `char_prop` to `out_ranges` for a `NK_PROP_STATIC` property.
 * The ranges may contain codes that are not valid characters of the scheme.
 *
 * Returns `NK_ERR_UNSUPPORTED_CHAR_PROPERTY` if the property is not
 * `NK_PROP_STATIC`.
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
 * derived ranges of properties, the strings of the properties of strings, and
 * the classes of case folding. Naraku has no global state: the host decides
 * its lifetime and synchronizes it between threads. A cache may be shared by
 * all the encodings and modes.
 */
typedef struct nk_encoding_cache nk_encoding_cache_t;

/** Creates an empty cache, or returns NULL if the allocation fails. */
NARAKU_EXPORTED_FUNCTION
nk_encoding_cache_t* nk_encoding_cache_new(void);

/** Frees a cache; the data given from it become invalid. */
NARAKU_EXPORTED_FUNCTION
void nk_encoding_cache_free(nk_encoding_cache_t* cache);

/**
 * `nk_encoding_prop_ranges` that also derives the ranges of a `NK_PROP_DERIVED`
 * property into `cache`. The ranges are valid until the cache is freed. They
 * contain only the valid codes of the scheme, except in the four-byte codes of
 * GB18030, where a range may cover invalid codes between valid ends.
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
 * strings, and `size` the number of the elements of `data`. `data` is not
 * NULL, also for no strings.
 */
typedef struct {
  size_t count;
  size_t size;
  const uint32_t* data;
} nk_strings_t;

/**
 * Returns how the charset of mode `m` has the property of strings
 * `string_prop`: `NK_PROP_DERIVED` in the consistent mode of the UTF-8 of the
 * Japanese mobile carriers, and `NK_PROP_UNSUPPORTED` in the compat mode of an
 * encoding that is not of Unicode codes.
 */
NARAKU_EXPORTED_FUNCTION
nk_prop_kind_t
nk_encoding_string_prop_kind(const nk_encoding_t* enc, nk_charset_mode_t m, nk_string_prop_t string_prop);

/**
 * Writes the strings of the property of strings `string_prop` in the codes of
 * the encoding with the charset of mode `m` to `out_strings`, for a
 * `NK_PROP_STATIC` property. The strings are static data: no string is listed
 * twice, and no string is empty.
 *
 * In the consistent mode of an encoding not of Unicode codes, they are the
 * strings of Unicode all of whose characters have codes in the charset, as
 * every string of codes that maps to one of them.
 *
 * The strings are in the order of the parts of `NK_STRING_PROP_RGI_EMOJI`,
 * each part sorted by the codes.
 *
 * Returns `NK_ERR_UNSUPPORTED_CHAR_PROPERTY` if the property is not
 * `NK_PROP_STATIC`.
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
 * `NK_PROP_DERIVED` property into `cache`. The strings are valid until the
 * cache is freed.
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

/** What a name of `nk_encoding_char_name_lookup` names. */
typedef enum {
  /** A character: a name of the Name property, or an alias. */
  NK_CHAR_NAME_CHAR = 0,
  /** A named character sequence: two or more characters. */
  NK_CHAR_NAME_SEQUENCE = 1,
} nk_char_name_kind_t;

/** The largest number of the characters a name names. */
#define NK_MAX_CHAR_NAME_CODES 4

/**
 * The characters a name names, as codes of an encoding: `string` is one
 * string of `nk_strings_t`.
 */
typedef struct {
  nk_char_name_kind_t kind;
  uint32_t string[1 + NK_MAX_CHAR_NAME_CODES];
} nk_char_name_t;

/** The codes of `char_name` as a list of one string, pointing into `char_name`. */
NARAKU_INLINE nk_strings_t nk_char_name_strings(const nk_char_name_t* char_name) {
  nk_strings_t strings = {1, 1 + (size_t)char_name->string[0], char_name->string};
  return strings;
}

/**
 * Looks up a character or a named character sequence by its name (as in
 * `\N{...}`), and writes its codes in the encoding with the charset of mode
 * `m` to `out_char_name`.
 *
 * The names are matched by UAX44-LM2. A name derived from a code has the code
 * in 4 to 6 digits, without more zeros.
 *
 * In the consistent mode of an encoding not of Unicode codes, the codes are
 * those of the characters in the charset, or `NK_ERR_CHAR_NAME_NOT_IN_ENCODING`
 * if some character has no code. The compat mode of such an encoding returns
 * `NK_ERR_UNSUPPORTED_ENCODING`.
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

/** The kind of case folding (`(*case_fold=...)` in a pattern). */
typedef enum {
  /** Full case folding, including 1-to-many (the default). */
  NK_CASE_FOLD_FULL = 0,
  /** Simple 1-to-1 case folding. */
  NK_CASE_FOLD_SIMPLE = 1,
} nk_case_fold_kind_t;

/** The locale of case folding (`(*case_fold_locale=...)` in a pattern). */
typedef enum {
  /** No rules of a locale (the default). */
  NK_CASE_FOLD_LOCALE_NONE = 0,
  /** The Turkic rules. Only for the Unicode charset. */
  NK_CASE_FOLD_LOCALE_TURKIC = 1,
  /**
   * The Lithuanian rules: the same as no rules, as Unicode has the rules of a
   * language only for the Turkic case folding.
   */
  NK_CASE_FOLD_LOCALE_LITHUANIAN = 2,
  /** ASCII: `A`-`Z` fold to `a`-`z`, and no other code folds, in both modes. */
  NK_CASE_FOLD_LOCALE_ASCII = 3,
} nk_case_fold_locale_t;

/**
 * The case folding: its mode and its locale. A value with a mode or a locale
 * out of their enumerations is invalid: the functions returning a number
 * return 0 for it, and the others `NK_ERR_INVALID_CASE_FOLD`.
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

/** Whether `case_fold` is valid. */
static inline bool nk_case_fold_valid(nk_case_fold_t case_fold) {
  return (uint32_t)case_fold.kind <= NK_CASE_FOLD_SIMPLE && (uint32_t)case_fold.locale <= NK_CASE_FOLD_LOCALE_ASCII;
}

/** The maximum number of codes a code folds to. */
#define NK_MAX_FOLD_LEN 3

/**
 * Writes the case folding of `code` to `out_codes` (`NK_MAX_FOLD_LEN` codes)
 * and returns the number of the written codes (at least 1), or 0 for an
 * invalid `case_fold`.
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
 * Writes the items to `out_items` (`NK_MAX_UNFOLD_ITEMS` items) and returns
 * the number of the written items, or 0 for an invalid `case_fold`.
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

/** `nk_encoding_unfold` for the codes that fold to all of `codes[0..len)`. */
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
 * Writes the classes of case folding of the charset of mode `m` to
 * `out_elements`: one class for every folded sequence that other codes fold
 * to. Every code whose case folding is not itself is in exactly one class.
 *
 * A class is two lists of codes, each its length and then its codes: the
 * folded sequence, and the codes that fold to it (sorted), other than the
 * code of the sequence itself when it is one code. The classes are one after
 * another.
 *
 * Writes at most `cap` elements, and returns the number of the elements of
 * all the classes, or 0 for an invalid `case_fold`.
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
 * `nk_encoding_fold_classes` built into `cache`: writes the classes to
 * `out_classes` (not NULL, also for no class) and the number of their elements
 * to `out_len`. The classes are valid until the cache is freed.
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
 * Writes to `out_folded` whether some code whose case folding is not itself
 * folds to a sequence containing `code`, by the classes built into `cache`.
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

/** Operations of case mapping. */
typedef enum {
  /** Ruby's String#upcase. */
  NK_CASE_MAP_UPCASE = 0,
  /** Ruby's String#downcase, with the final sigma. */
  NK_CASE_MAP_DOWNCASE = 1,
  /**
   * Ruby's String#capitalize: titlecase for the first character and downcase
   * for the rest, except that a first character of Georgian Mtavruli is
   * downcased to Mkhedruli, as Ruby does.
   */
  NK_CASE_MAP_CAPITALIZE = 2,
  /**
   * Ruby's String#swapcase, with the final sigma. A titlecase character swaps
   * the case of each of its letters, as Ruby does.
   */
  NK_CASE_MAP_SWAPCASE = 3,
  /** Full case folding (`String#downcase(:fold)`). */
  NK_CASE_MAP_FOLD = 4,
} nk_case_map_op_t;

/** The locale of case mapping. The values are those of `nk_case_fold_locale_t`. */
typedef enum {
  /** No rules of a locale. */
  NK_CASE_MAP_LOCALE_NONE = 0,
  /** The Turkic rules (`:turkic`). */
  NK_CASE_MAP_LOCALE_TURKIC = 1,
  /** The Lithuanian rules (`:lithuanian`). `NK_CASE_MAP_FOLD` is the default case folding with it. */
  NK_CASE_MAP_LOCALE_LITHUANIAN = 2,
  /** Only ASCII characters are changed (`:ascii`). */
  NK_CASE_MAP_LOCALE_ASCII = 3,
} nk_case_map_locale_t;

/** The maximum number of codes one code maps to. */
#define NK_MAX_CASE_MAP_LEN 3

/** The result of `nk_encoding_case_map`. */
typedef struct {
  /** The number of the read bytes (whole characters). */
  size_t read;
  /** The number of the written bytes. */
  size_t written;
  /**
   * `NK_SUCCESS`, or `NK_ERR_INVALID_BYTE_SEQUENCE` if the input has an
   * invalid or incomplete character at `read`.
   */
  nk_error_t error;
  /**
   * Whether the mapping of the first character does not fit in the output.
   * It is not an error: the caller grows the output and calls again.
   */
  bool no_room;
  /** Whether some character of the read bytes was changed. */
  bool modified;
} nk_case_map_t;

/**
 * What precedes the next character of a case mapping that continues over
 * calls of `nk_encoding_case_map`. Start with `NK_CASE_MAP_STATE_INIT`.
 */
typedef struct {
  uint32_t bits;
} nk_case_map_state_t;

#define NK_CASE_MAP_STATE_INIT {0}

/**
 * Maps the case of `src[0..n)` into `dst[0..cap)` with the charset of mode `m`.
 *
 * A consistent charset of a non-Unicode encoding maps the case through
 * Unicode. When some character of a mapping has no code in the charset, it
 * falls back in order to the mapping with the conditions and the locale, the
 * full mapping without them, and the simple mapping; with none, the character
 * stays as it is.
 *
 * The Unicode charset follows the default case conversion of the Unicode
 * Standard (3.13), with SpecialCasing.txt. Its conditions look at the
 * characters before (kept in `*state`) and after (in `src`), so `src` must
 * extend to the end of the text.
 *
 * It writes whole characters only: when the mapping of the next character does
 * not fit in the rest of `dst`, it stops before the character. Call it again
 * with the rest of the input and the same `state` and `op` to continue.
 * `state` may be NULL for a text mapped in one call.
 *
 * Returns `NK_ERR_INVALID_CASE_MAP_LOCALE` in `error` for a value out of
 * `nk_case_map_locale_t`.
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
 * Maps the case of one code, as a text of the code alone: writes the codes to
 * `out_codes` (`NK_MAX_CASE_MAP_LEN` codes) and returns their number (at least
 * 1), or 0 for an invalid locale.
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

/** The normalization forms of Unicode (UAX #15). */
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

/** The result of `nk_encoding_normalize`. */
typedef struct {
  /** The number of the read bytes (up to a boundary of the normalization). */
  size_t read;
  /** The number of the written bytes. */
  size_t written;
  /**
   * `NK_SUCCESS`, or `NK_ERR_INVALID_BYTE_SEQUENCE` if the input has an
   * invalid or incomplete character at `read`. `NK_ERR_UNSUPPORTED_ENCODING`
   * and `NK_ERR_INVALID_NORMALIZATION_FORM` read and write nothing.
   */
  nk_error_t error;
  /**
   * Whether the normalization of the first piece of the input does not fit
   * in the output. It is not an error: the caller grows the output and calls
   * again.
   */
  bool no_room;
  /** Whether some character of the read bytes was changed. */
  bool modified;
} nk_normalize_t;

/**
 * Normalizes `src[0..n)` to the normalization form `form` into
 * `dst[0..cap)`.
 *
 * US-ASCII in the compat mode leaves the text as it is, as Ruby does; the
 * other encodings not of Unicode codes but GB18030 have no normalization in
 * the compat mode, and normalize through Unicode in the consistent mode. Then
 * a piece whose result has a character without a code in the charset stays
 * as it is, and a character of several codes is mapped back to the code in
 * the area of the code it comes from.
 *
 * Nothing is allocated.
 *
 * It writes whole pieces only: when the normalization of the next piece does
 * not fit in the rest of `dst`, it stops before the piece. The pieces are cut
 * where the normalization of the text after does not depend on the text
 * before, so call it again with the rest of the input to continue. `src` must
 * extend to the end of the text.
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
 * The compatibility forms expand much, so a host may also start with a
 * smaller buffer and grow it.
 */
NARAKU_EXPORTED_FUNCTION
size_t nk_encoding_normalize_bound(const nk_encoding_t* enc, nk_normalization_form_t form, size_t n);

/**
 * Sets `*out_normalized` to whether `src[0..n)` is in the normalization form
 * `form`, by a scan with the quick check properties.
 *
 * Returns the errors of `nk_encoding_normalize`; `*out_normalized` is then not
 * set. An invalid character is an error, also after a piece that is not
 * normalized.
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
 * changes none.
 *
 * It reads `src` only up to the end of that piece: an invalid character
 * after it is not an error, unlike `nk_encoding_is_normalized`.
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
 * rules need of the text before it (opaque).
 */
typedef struct {
  uint32_t value;
} nk_grapheme_state_t;

/** The state at the start of the text. */
#define NK_GRAPHEME_STATE_INIT {0}

/**
 * Returns the length of the grapheme cluster at `p` (0 when `n` is 0).
 * `p[0..n)` is the text from a boundary to the end of the text, and `*state`
 * is the state at the boundary; it is updated to the state at the next
 * boundary. `state` may be NULL for `p` at the start of the text.
 *
 * The boundaries of the grapheme clusters, here and in the functions below,
 * are those of the extended grapheme clusters of UAX #29 for an encoding of
 * Unicode codes. In the compat mode of another encoding, a cluster is CR LF or
 * one character, as Ruby's `(?>\r\n|(?m:.))`; in its consistent mode, the
 * boundaries of UAX #29 are found in the characters of Unicode of the codes,
 * and the ones in the middle of a code are dropped. An invalid unit is a
 * cluster by itself.
 */
NARAKU_EXPORTED_FUNCTION
size_t nk_encoding_grapheme_next(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_grapheme_state_t* state,
  const uint8_t* p,
  size_t n
);

/** Returns the number of the grapheme clusters of the text `p[0..n)`. */
NARAKU_EXPORTED_FUNCTION
size_t nk_encoding_grapheme_count(const nk_encoding_t* enc, nk_charset_mode_t m, const uint8_t* p, size_t n);

/**
 * `nk_encoding_grapheme_next` when the scheme decides the cluster without the
 * tables of the charset, or 0 otherwise.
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
  // of the text.
  if (m == NK_CHARSET_COMPAT && !unicode_codes) {
    // A non-Unicode scheme is ASCII-compatible.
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

/** `nk_encoding_grapheme_next`, inline for the loops of a host. */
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
 * `nk_encoding_grapheme_is_boundary` and the functions after it.
 *
 * The caller owns the storage of `bits` (`bits_cap` words) and initializes
 * the cache with `nk_grapheme_cache_init`. A cache is valid only for the same
 * `(enc, m, p, n)`. It records the boundaries from the position of the first
 * question, extending them forward as the questions need; a question about a
 * position that the cache does not cover is answered without the cache.
 *
 * The fields are read and written by the functions only.
 */
typedef struct {
  uint64_t* bits;
  size_t bits_cap;
  /** The position of `bits[0]` (SIZE_MAX before the first question). */
  size_t origin;
  /** The last boundary found. */
  size_t scanned_to;
  /** The state at `scanned_to`. */
  nk_grapheme_state_t state;
} nk_grapheme_cache_t;

/**
 * Initializes `cache` with the storage `bits` of `bits_cap` words, which may
 * be NULL with no words. The storage need not be initialized.
 */
NARAKU_EXPORTED_FUNCTION
void nk_grapheme_cache_init(nk_grapheme_cache_t* cache, uint64_t* bits, size_t bits_cap);

/**
 * Returns whether the position `pos` (at most `n`) of the text `p[0..n)` is a
 * boundary of the grapheme clusters. `cache` may be NULL.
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
 * or more). `cache` may be NULL.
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
 * Returns the last boundary before the position `pos` (0 when `pos` is 0).
 * `pos` is at most `n`. `cache` may be NULL.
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
