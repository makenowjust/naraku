/**
 * @file naraku_charset_internal.h
 *
 * The private layout of charsets (charset-data-only-host-loads). Charsets are made only by Naraku's
 * generators (`tools/gen_compat_charset.rb` and the Unicode generators), and
 * their consistency is verified at build time, not at runtime.
 */

#ifndef NARAKU_CHARSET_INTERNAL_H
#define NARAKU_CHARSET_INTERNAL_H

#include <naraku_encoding.h>

/**
 * The version of the layout below. Increase it on any change of the layout.
 */
#define NK_CHARSET_FORMAT_VERSION 2

typedef enum {
  /** The Unicode charset: tables generated from the UCD (`src/charset_unicode.c`). */
  NK_CHARSET_KIND_UNICODE = 1,
  /** A table charset: sorted tables of properties and case folding (`src/charset_table.c`). */
  NK_CHARSET_KIND_TABLE = 2,
} nk_charset_kind_t;

/**
 * The property is accepted by `\p{...}`. Otherwise it is only for internal
 * use (e.g. `XPosixPunct` for `[[:punct:]]`).
 */
#define NK_CHARSET_PROP_NAMED (1U << 0)

typedef struct {
  nk_cprop_t cprop;
  uint32_t flags;
  /** The number of the ranges (`intervals` has `len * 2` codes). */
  size_t len;
  const uint32_t* intervals;
} nk_charset_prop_t;

/**
 * The folding is used only for full case folding (`NK_FOLD_FULL`).
 */
#define NK_CHARSET_FOLD_FULL_ONLY (1U << 0)

typedef struct {
  uint32_t code;
  uint8_t flags;
  uint8_t len;
  uint32_t to[NK_MAX_FOLD_LEN];
} nk_charset_fold_t;

/**
 * An entry of the reverse table of case folding: `code` folds to `to[0..len)`.
 * Sorted by `to` (lexicographically, shorter first), then by `code`.
 */
typedef struct {
  uint32_t to[NK_MAX_FOLD_LEN];
  uint8_t flags;
  uint8_t len;
  uint32_t code;
} nk_charset_unfold_t;

/**
 * The option of an entry of the case mapping table of a table charset.
 */
typedef enum {
  NK_CHARSET_CASE_MAP_OPTION_NONE = 0,
  NK_CHARSET_CASE_MAP_OPTION_ASCII = 1,
  NK_CHARSET_CASE_MAP_OPTION_TURKIC = 2,
} nk_charset_case_map_option_t;

/**
 * An entry of the case mapping table: `op` with `option` maps `code` to
 * `to[0..len)`. Sorted by `code`, `op` and `option`. Only the codes that change
 * are listed. For `NK_CASEMAP_CAPITALIZE`, the charsets give the titlecase of
 * one code; `nk_encoding_case_map` composes it with the downcase.
 */
typedef struct {
  uint32_t code;
  uint8_t op;
  uint8_t option;
  uint8_t len;
  uint32_t to[NK_MAX_CASEMAP_LEN];
} nk_charset_case_map_t;

struct nk_charset {
  uint32_t format_version;
  nk_charset_kind_t kind;
  /**
   * The space of the codes: `true` for Unicode code points, `false` for the
   * codes of `scheme`.
   */
  bool unicode_codes;
  nk_scheme_t scheme;

  // NK_CHARSET_KIND_TABLE:

  /** A few entries; searched linearly. */
  size_t prop_count;
  const nk_charset_prop_t* props;
  /** Sorted by `code`. */
  size_t fold_count;
  const nk_charset_fold_t* folds;
  size_t unfold_count;
  const nk_charset_unfold_t* unfolds;
  /** The case mapping of strings, separate from the case folding above. */
  size_t case_map_count;
  const nk_charset_case_map_t* case_maps;
};

// ============================================================================
//
// Charsets defined by Naraku
//
// ============================================================================

extern const nk_charset_t nk_charset_unicode;
extern const nk_charset_t nk_charset_ascii;
extern const nk_charset_t nk_charset_iso_8859_1_compat;
extern const nk_charset_t nk_charset_shift_jis_compat;

// ============================================================================
//
// Operations per kind
//
// ============================================================================

/**
 * Returns whether `code` is in the ranges.
 */
bool nk_ranges_contain(const uint32_t* intervals, size_t len, uint32_t code);

nk_prop_kind_t nk_charset_unicode_prop_kind(nk_cprop_t cprop);
bool nk_charset_unicode_prop_named(nk_cprop_t cprop);
nk_error_t nk_charset_unicode_prop_ranges(nk_cprop_t cprop, nk_ranges_t* out_ranges);
size_t nk_charset_unicode_fold(nk_fold_flag_t flags, uint32_t code, uint32_t* out_codes);
size_t nk_charset_unicode_unfold(
  nk_fold_flag_t flags,
  const uint32_t* codes,
  size_t len,
  nk_unfold_item_t* out_items,
  size_t cap
);
size_t nk_charset_unicode_case_map(nk_casemap_op_t op, uint32_t options, uint32_t code, uint32_t* out_codes);
nk_error_t nk_charset_unicode_each_fold(nk_fold_flag_t flags, nk_fold_callback_t callback, void* user_data);

const nk_charset_prop_t* nk_charset_table_find_prop(const nk_charset_t* cs, nk_cprop_t cprop);
size_t nk_charset_table_fold(const nk_charset_t* cs, nk_fold_flag_t flags, uint32_t code, uint32_t* out_codes);
size_t nk_charset_table_unfold(
  const nk_charset_t* cs,
  nk_fold_flag_t flags,
  const uint32_t* codes,
  size_t len,
  nk_unfold_item_t* out_items,
  size_t cap
);
size_t nk_charset_table_case_map(
  const nk_charset_t* cs,
  nk_casemap_op_t op,
  uint32_t options,
  uint32_t code,
  uint32_t* out_codes
);
nk_error_t
nk_charset_table_each_fold(const nk_charset_t* cs, nk_fold_flag_t flags, nk_fold_callback_t callback, void* user_data);

#endif  // NARAKU_CHARSET_INTERNAL_H
