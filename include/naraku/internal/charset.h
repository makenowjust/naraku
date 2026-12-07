/**
 * @file naraku/internal/charset.h
 *
 * The private layout of charsets. Charsets are made only by Naraku's
 * generators, and their consistency is verified at build time, not at runtime.
 */

#ifndef NARAKU_INTERNAL_CHARSET_H
#define NARAKU_INTERNAL_CHARSET_H

#include <naraku/encoding.h>

/** Increase it on any change of the layout. */
#define INK_CHARSET_FORMAT_VERSION 16

/** The largest number of the characters of a code mapped to a sequence. */
#define INK_CHARSET_SEQUENCE_MAX_CHARS 4

typedef struct ink_charset ink_charset_t;

typedef struct ink_case_map_table ink_case_map_table_t;

typedef enum {
  /** Tables generated from the UCD, up to `max_code`. */
  INK_CHARSET_KIND_UNICODE = 1,
  /** Sorted tables of properties and case folding. */
  INK_CHARSET_KIND_TABLE = 2,
  /**
   * The consistent charset of a non-Unicode encoding: a table from codes to
   * Unicode, from which the properties are derived at run time and cached by
   * the host, and a table of case folding.
   */
  INK_CHARSET_KIND_MAPPED = 3,
} ink_charset_kind_t;

typedef struct {
  uint32_t code;
  uint32_t unicode;
} ink_charset_mapping_t;

/**
 * The codes `(row << 8) | b` for `b` in `first..first + count - 1` map to
 * `mapping_values[offset + b - first]` (0: no mapping, except for the code 0;
 * 0xFFFF: out of the BMP, in `mapping_exceptions`).
 */
typedef struct {
  uint32_t row;
  uint16_t first;
  uint16_t count;
  uint32_t offset;
} ink_charset_mapping_row_t;

/** How a code in the area of the linear ranges gives its index. */
typedef enum {
  INK_CHARSET_LINEAR_NONE = 0,
  /** The four-byte codes of GB18030, by their pointer in the WHATWG Encoding Standard. */
  INK_CHARSET_LINEAR_GB18030_FOUR_BYTE = 1,
  /**
   * The code points 0..0x10FFFF as themselves, for a charset that remaps only
   * a few of them (the carriers' emoji of UTF8-DoCoMo, UTF8-KDDI and
   * UTF8-SoftBank). `folds`, `unfolds` and `constant_start` have only the
   * codes out of the ranges; the codes in them follow Unicode.
   */
  INK_CHARSET_LINEAR_UNICODE = 2,
} ink_charset_linear_form_t;

/** The codes of the indexes `first..last` map to `unicode..unicode + last - first`. */
typedef struct {
  uint32_t first;
  uint32_t last;
  uint32_t unicode;
} ink_charset_linear_range_t;

/**
 * Properties given directly to codes without a Unicode mapping (characters
 * not in Unicode yet): sorted char_props, the POSIX ones included.
 */
typedef struct {
  size_t char_prop_count;
  const uint16_t* char_props;
} ink_charset_direct_props_t;

/** `set` indexes `direct_props_sets`. */
typedef struct {
  uint32_t code;
  uint32_t set;
} ink_charset_direct_props_code_t;

typedef struct {
  nk_char_prop_t char_prop;
  nk_ranges_t ranges;
} ink_charset_prop_t;

/** Used only for full case folding. */
#define INK_CHARSET_FOLD_FULL_ONLY (1U << 0)

typedef struct {
  uint32_t code;
  uint8_t flags;
  uint8_t len;
  uint32_t to[NK_MAX_FOLD_LEN];
} ink_charset_fold_t;

/**
 * `code` folds to `to[0..len)`. Sorted by `to` (lexicographically, shorter
 * first), then by `code`.
 */
typedef struct {
  uint32_t to[NK_MAX_FOLD_LEN];
  uint8_t flags;
  uint8_t len;
  uint32_t code;
} ink_charset_unfold_t;

typedef enum {
  INK_CHARSET_CASE_MAP_OPTION_NONE = 0,
  INK_CHARSET_CASE_MAP_OPTION_ASCII = 1,
  INK_CHARSET_CASE_MAP_OPTION_TURKIC = 2,
} ink_charset_case_map_option_t;

/**
 * `op` with `option` maps `code` to `to[0..len)`. Sorted by `code`, `op` and
 * `option`; only the codes that change are listed. For
 * `NK_CASE_MAP_CAPITALIZE`, the titlecase of one code.
 */
typedef struct {
  uint32_t code;
  uint8_t op;
  uint8_t option;
  uint8_t len;
  uint32_t to[NK_MAX_CASE_MAP_LEN];
} ink_charset_case_map_t;

/**
 * The case mapping of strings of a table charset, apart from the charset so
 * that a host without the case mapping of strings does not link it. Also the
 * case mapping of the codes mapped to a sequence in a mapped charset.
 */
struct ink_case_map_table {
  uint32_t format_version;
  size_t count;
  const ink_charset_case_map_t* entries;
  /**
   * For a charset of single-byte codes, the mapping of each byte by the
   * operation and the option: the first byte, and the second byte (or 0) in
   * the high byte. NULL for the others.
   */
  const uint16_t (*bytes)[3][256];
};

/**
 * The codes that begin a Ruby constant name in a non-Unicode charset: an
 * uppercase code, or a code neither uppercase nor lowercase that the full
 * case folding changes. The codes 0..0xFF are bits of `bytes`, and the codes
 * above are sorted ranges `[from, to]`.
 */
typedef struct ink_constant_start_set {
  uint64_t bytes[4];
  size_t range_count;
  const uint32_t* ranges;
} ink_constant_start_set_t;

/** The parts: all the properties of strings but `NK_MAX_STRING_PROP`, the union of them. */
#define INK_STRING_PROP_PART_COUNT (NK_MAX_STRING_PROP - NK_MIN_STRING_PROP)

/**
 * The strings of the part `p` (the property `NK_MIN_STRING_PROP + p`) are the
 * `counts[p]` strings of `data[starts[p]..starts[p + 1])`, each as its length
 * and its codes, sorted by the codes (a prefix first) without duplicates.
 */
typedef struct {
  uint32_t starts[INK_STRING_PROP_PART_COUNT + 1];
  uint32_t counts[INK_STRING_PROP_PART_COUNT];
  const uint32_t* data;
} ink_string_props_t;

struct ink_charset {
  uint32_t format_version;
  ink_charset_kind_t kind;
  /** `true` for Unicode code points, `false` for the codes of `scheme`. */
  bool unicode_codes;
  nk_scheme_t scheme;

  // INK_CHARSET_KIND_UNICODE:

  /**
   * 0x10FFFF, or smaller for a Unicode charset limited to `0..max_code` for a
   * scheme of single-byte codes. The codes above `max_code` are Cn, and a
   * case folding or a case mapping that gives one falls back as in a mapped
   * charset.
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
  /** NULL for the Unicode charsets. */
  const ink_constant_start_set_t* constant_start;
  /**
   * The char_props below `INK_CTYPE_CHAR_PROP_COUNT` of the codes 0..0xFF as
   * bits, for a charset of single-byte codes, or one whose valid codes above
   * 0xFF all have `wide_ctypes`. NULL for the others.
   */
  const uint16_t* byte_ctypes;
  /**
   * The char_props of the codes `wide_first..wide_last` above 0xFF; the
   * others have none. The multibyte characters of the CJK compat charsets are
   * word, graph and print, as Onigmo decides them by the length of the code.
   */
  uint16_t wide_ctypes;
  uint32_t wide_first;
  uint32_t wide_last;

  // INK_CHARSET_KIND_MAPPED (and `folds` and `unfolds` above):

  /** The case mapping of the codes mapped to a sequence, by sequence, or NULL. */
  const ink_case_map_table_t* sequence_case_maps;

  /** Sorted by `row`. */
  size_t mapping_row_count;
  const ink_charset_mapping_row_t* mapping_rows;
  const uint16_t* mapping_values;
  /** The codes mapped out of the BMP, sorted by the code. */
  size_t mapping_exception_count;
  const ink_charset_mapping_t* mapping_exceptions;
  /**
   * The characters that a case mapping or the normalization can give, sorted
   * by the Unicode character. A character of several codes has an entry per
   * slot: the first one is its code in encoding, and the case mapping takes
   * the one in the slot of the original code.
   */
  size_t reverse_mapping_count;
  const ink_charset_mapping_t* reverse_mappings;
  /** Whether every ASCII code maps to the same Unicode character. */
  bool ascii_identity;
  /**
   * The codes mapped to a sequence of characters (JIS X 0213), sorted. The
   * mapping table has their base character for the properties.
   */
  size_t sequence_count;
  const uint32_t* sequence_codes;
  /**
   * For the grapheme clusters, ended by 0 when fewer than
   * `INK_CHARSET_SEQUENCE_MAX_CHARS`, without the transcoding hints of
   * Apple's tables (U+F860..U+F87F). NULL when `sequence_count` is 0.
   */
  const uint32_t (*sequence_chars)[INK_CHARSET_SEQUENCE_MAX_CHARS];
  /**
   * The area mapped by a formula per range (GB18030: its four-byte codes).
   * `linear_ranges` are sorted by both `first` and `unicode`. The codes of the
   * area are not in the rows, except with `INK_CHARSET_LINEAR_UNICODE`; a code
   * of the area out of the ranges and the rows has no mapping unless it is in
   * `linear_exceptions`.
   */
  ink_charset_linear_form_t linear_form;
  size_t linear_range_count;
  const ink_charset_linear_range_t* linear_ranges;
  /**
   * `{index, unicode}` for the indexes out of the ranges that map to a
   * character not fitting the ranges (GB18030: 0x8135F437 = U+E7C7), sorted.
   */
  size_t linear_exception_count;
  const ink_charset_mapping_t* linear_exceptions;
  /** Ranges `[from, to]`. */
  size_t valid_count;
  const uint32_t* valid;
  /** The user-defined area (Co). The other valid codes without a mapping are Cn. */
  size_t private_use_count;
  const uint32_t* private_use;
  /** Sorted by `code`; looked up only for the codes without a mapping. */
  size_t direct_props_code_count;
  const ink_charset_direct_props_code_t* direct_props_codes;
  const ink_charset_direct_props_t* direct_props_sets;
  /**
   * The areas of the charset components or of a vendor's table, as `{first,
   * last, slot}` sorted by `first`. The codes out of them are one more slot.
   */
  size_t slot_range_count;
  const uint32_t* slot_ranges;
  /**
   * NULL if none. The Unicode charset has its table apart, and the charsets
   * of `ink_charset_builds_string_props` build theirs at run time.
   */
  const ink_string_props_t* string_props;
};

/** The char_props from `NK_CHAR_PROP_NEWLINE` to `NK_CHAR_PROP_PUNCT` have the tables of bits. */
#define INK_CTYPE_CHAR_PROP_COUNT 16

// ============================================================================
//
// Charsets defined by Naraku
//
// ============================================================================

/*
 * NARAKU_SHARED_DATA declares the data that the sources of an encoding and the
 * common sources refer to across each other. A host that builds some
 * encodings into another shared library than the common sources defines it
 * so that the symbols are visible between the libraries, e.g.
 * `-DNARAKU_SHARED_DATA='__attribute__((visibility("default"))) extern'`.
 */
#if !defined(NARAKU_SHARED_DATA)
#define NARAKU_SHARED_DATA extern
#endif

/*
 * NARAKU_SHARED_DATA_IMPORTED is for a host whose libraries cannot point to
 * the data of each other in a static initializer: with MSVC, the address of
 * data imported from a DLL is not a constant. Then the pointers of the
 * encodings of `NARAKU_INIT_ENCODINGS` to the data of the common sources are
 * NULL at first, those encodings are not `const`, and the library of each of
 * them calls `ink_encoding_NAME_init` with the addresses once when it is
 * loaded, before it uses the encoding (`INK_ENCODING_NAME_INIT()`); a second
 * call changes nothing.
 */
#if defined(NARAKU_SHARED_DATA_IMPORTED)
#define INK_ADDRESS_UNLESS_IMPORTED(address) NULL
#else
#define INK_ADDRESS_UNLESS_IMPORTED(address) (address)
#endif

NARAKU_SHARED_DATA const ink_charset_t ink_charset_unicode;
/** The Unicode charset limited to 0x00..0x7F, for US-ASCII and ASCII-8BIT. */
NARAKU_SHARED_DATA const ink_charset_t ink_charset_unicode_ascii;

#define INK_CHARSET_UNICODE_IS_LIMITED(cs) ((cs)->max_code < 0x10FFFF)

// The generated compat and consistent charsets.
#include <naraku/internal/charsets.h>

// ============================================================================
//
// Operations per kind
//
// ============================================================================

bool ink_ranges_contain(const nk_ranges_t* ranges, uint32_t code);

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
 * Standard, 3.13, Table 3-17).
 */
enum {
  INK_CASE_CONTEXT_CASED = 1U << 0,
  INK_CASE_CONTEXT_CASE_IGNORABLE = 1U << 1,
  INK_CASE_CONTEXT_SOFT_DOTTED = 1U << 2,
  INK_CASE_CONTEXT_CCC_ZERO = 1U << 3,  /**< Canonical_Combining_Class 0 */
  INK_CASE_CONTEXT_CCC_ABOVE = 1U << 4, /**< Canonical_Combining_Class 230 (Above) */
  /** Not a context: the first code of a 2-code folding. */
  INK_CASE_INFO_UNFOLD2_HEAD = 1U << 5,
  /** Not a context: the first code of a 3-code folding. */
  INK_CASE_INFO_UNFOLD3_HEAD = 1U << 6,
  /** Not a context: a code with conditional mappings. */
  INK_CASE_INFO_CONDITIONAL = 1U << 7,
};
uint8_t ink_charset_unicode_case_context_classes(uint32_t code);

/**
 * `item` is 0 for none, a fold item i as i + 1, or a case map item j as
 * `INK_UNICODE_CASE_INFO_CASE_MAP_ITEM | (j + 1)`; `simple` indexes
 * `INK_UNICODE_CASE_SIMPLE_DELTAS` (0 for none).
 */
struct ink_unicode_case_info {
  uint16_t item;
  uint8_t classes;
  uint8_t simple;
};
#define INK_UNICODE_CASE_INFO_CASE_MAP_ITEM 0x8000
extern const struct ink_unicode_case_info INK_UNICODE_CASE_INFOS[];

/**
 * 1..127 for a lowercase code (to its uppercase), and
 * `INK_UNICODE_CASE_SIMPLE_TO_LOWER` | 1..127 for an uppercase code (to its
 * lowercase).
 */
extern const int32_t INK_UNICODE_CASE_SIMPLE_DELTAS[256];
#define INK_UNICODE_CASE_SIMPLE_TO_LOWER 0x80

/**
 * The case mapping of a code with a simple mapping (`info->simple != 0`), by
 * `op` other than `NK_CASE_MAP_CAPITALIZE` and a locale other than
 * `NK_CASE_MAP_LOCALE_ASCII`. Such a code is not ASCII, has no conditional
 * mappings, and maps to itself or the other code of its pair. The same as
 * `ink_charset_unicode_case_map` without its lookups.
 */
static inline uint32_t
ink_unicode_case_simple_map(const struct ink_unicode_case_info* info, nk_case_map_op_t op, uint32_t code) {
  bool to_lower = (info->simple & INK_UNICODE_CASE_SIMPLE_TO_LOWER) != 0;
  bool maps = op == NK_CASE_MAP_SWAPCASE ||
              (to_lower ? op == NK_CASE_MAP_DOWNCASE || op == NK_CASE_MAP_FOLD : op == NK_CASE_MAP_UPCASE);
  return maps ? (uint32_t)((int32_t)code + INK_UNICODE_CASE_SIMPLE_DELTAS[info->simple]) : code;
}

/** The conditions of SpecialCasing.txt, as bits (`INK_CASE_CONDITION_BIT`). */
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
/** The conditions that hold for a code alone in the text. */
#define INK_CASE_CONDITIONS_ISOLATED \
  (INK_CASE_CONDITION_BIT(INK_CASE_CONDITION_NONE) | INK_CASE_CONDITION_BIT(INK_CASE_CONDITION_NOT_BEFORE_DOT))

/**
 * Returns the conditions the conditional mappings of `code` use with `op` and
 * `locale` (0 if `code` has none).
 */
uint32_t ink_charset_unicode_case_conditions(nk_case_map_op_t op, nk_case_map_locale_t locale, uint32_t code);

/**
 * The simple case mapping (UnicodeData.txt; the simple case folding for
 * `NK_CASE_MAP_FOLD`): always one code. `NK_CASE_MAP_CAPITALIZE` is the
 * titlecase.
 */
size_t ink_charset_unicode_case_map_simple(nk_case_map_op_t op, uint32_t code, uint32_t* out_codes);

/** Whether `code` has `char_prop` (less than `INK_CTYPE_CHAR_PROP_COUNT`), with one lookup. */
bool ink_charset_unicode_has_ctype(uint32_t code, nk_char_prop_t char_prop);

/**
 * `satisfied` is the set of the conditions that hold at the code.
 * `NK_CASE_MAP_CAPITALIZE` is the titlecase. Returns the number of the codes
 * (may be 0).
 */
size_t ink_charset_unicode_case_map(
  nk_case_map_op_t op,
  nk_case_map_locale_t locale,
  uint32_t code,
  uint32_t satisfied,
  uint32_t* out_codes
);
/** `ink_charset_unicode_case_map` with the information and the conditions of `code`, which the caller has. */
size_t ink_charset_unicode_case_map_info(
  nk_case_map_op_t op,
  nk_case_map_locale_t locale,
  uint32_t code,
  const struct ink_unicode_case_info* info,
  uint32_t conditions,
  uint32_t satisfied,
  uint32_t* out_codes
);
/**
 * Visits each code once: `code` folds to `folded[0..folded_len)`, which is not
 * `code` itself. A value other than `NK_SUCCESS` stops the visits and is
 * returned.
 */
typedef nk_error_t (*ink_fold_visit_t)(uint32_t code, const uint32_t* folded, size_t folded_len, void* user_data);

nk_error_t ink_charset_unicode_each_fold(nk_case_fold_t case_fold, ink_fold_visit_t callback, void* user_data);

#define INK_CHARSET_UNMAPPED UINT32_MAX
/** The Unicode character of `code` in a mapped charset, or `INK_CHARSET_UNMAPPED`. */
uint32_t ink_charset_mapped_to_unicode(const ink_charset_t* cs, uint32_t code);
/** The Unicode character of `code` for the case, or `INK_CHARSET_UNMAPPED` (also for a sequence). */
uint32_t ink_charset_mapped_case_unicode(const ink_charset_t* cs, uint32_t code);
/** `sequence_chars` of `code`, or NULL for a code not mapped to a sequence. */
const uint32_t* ink_charset_mapped_sequence_chars(const ink_charset_t* cs, uint32_t code);
/** `INK_CHARSET_UNMAPPED` if `code` is not in the area. */
uint32_t ink_charset_linear_index(ink_charset_linear_form_t form, uint32_t code);
/**
 * The code of the Unicode character `u` for the case mapping of `original`:
 * the one in the slot of `original` if any, or its code in encoding, or
 * `INK_CHARSET_UNMAPPED` if it has none.
 */
uint32_t ink_charset_mapped_from_unicode_near(const ink_charset_t* cs, uint32_t u, uint32_t original);
/**
 * The code of the Unicode character `u` in a mapped charset, or
 * `INK_CHARSET_UNMAPPED`. Of the codes mapped to `u`, the one that encoding
 * gives: a code out of every slot first, then the slots in their order, and
 * the smallest code in a slot. Works for any character, not only those of the
 * reverse table.
 */
uint32_t ink_charset_mapped_from_unicode(const ink_charset_t* cs, uint32_t u);
/**
 * Whether `code` begins a constant name by the rule of
 * `ink_constant_start_set_t`, on the properties and the case folding of
 * Unicode.
 */
bool ink_charset_unicode_starts_constant_by_rule(uint32_t code);

/**
 * The case folding of Unicode for the linear ranges of an
 * `INK_CHARSET_LINEAR_UNICODE` charset: without the locales, as the tables of
 * the mapped charsets.
 */
static inline nk_case_fold_t ink_charset_unicode_form_case_fold(nk_case_fold_t case_fold) {
  case_fold.locale = NK_CASE_FOLD_LOCALE_NONE;
  return case_fold;
}

/**
 * Whether `code` may be in the case folding tables of an
 * `INK_CHARSET_LINEAR_UNICODE` charset; the other codes fold as Unicode.
 */
static inline bool ink_charset_unicode_form_may_fold(const ink_charset_t* cs, uint32_t code) {
  return cs->fold_count > 0 && code >= cs->folds[0].code && code <= cs->folds[cs->fold_count - 1].code;
}

/**
 * The case folding of an `INK_CHARSET_LINEAR_UNICODE` charset: its tables for
 * the codes out of the linear ranges, and Unicode without the locales for the
 * others. The items of the unfolding are in the same order as
 * `ink_charset_table_unfold`.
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
  ink_fold_visit_t callback,
  void* user_data
);
/** By `constant_start`, or by `ink_charset_unicode_starts_constant_by_rule`. */
bool ink_charset_unicode_form_starts_constant(const ink_charset_t* cs, uint32_t code);

/**
 * Whether the strings of the properties of strings are built at run time into
 * the host's cache: for an `INK_CHARSET_LINEAR_UNICODE` charset, whose strings
 * combine every code of their characters, too many to list.
 */
static inline bool ink_charset_builds_string_props(const ink_charset_t* cs) {
  return cs->kind == INK_CHARSET_KIND_MAPPED && cs->linear_form == INK_CHARSET_LINEAR_UNICODE;
}
/**
 * Builds into `out_props` and a newly allocated `*out_data` of `*out_cap`
 * elements, at least 1, freed with `NARAKU_XFREE_SIZED`. Returns
 * `NK_ERR_MEMORY_ALLOCATION_FAILED` on failure, with nothing left allocated.
 */
nk_error_t
ink_string_props_build(const ink_charset_t* cs, ink_string_props_t* out_props, uint32_t** out_data, size_t* out_cap);
/** `out_props->data` is valid until the cache is freed. Built on the first call. */
nk_error_t ink_encoding_cache_string_props(
  nk_encoding_cache_t* cache,
  const ink_charset_t* cs,
  nk_scheme_t scheme,
  ink_string_props_t* out_props
);

nk_prop_kind_t ink_charset_mapped_prop_kind(nk_char_prop_t char_prop);
bool ink_charset_mapped_has(const ink_charset_t* cs, uint32_t code, nk_char_prop_t char_prop);
/**
 * Derives the sorted and apart ranges of `char_prop` into a newly allocated
 * `*out_ranges` of `*out_cap` ranges, freed with `NARAKU_XFREE_SIZED`.
 * Returns `NK_ERR_MEMORY_ALLOCATION_FAILED` on failure.
 */
nk_error_t ink_charset_mapped_prop_ranges(
  const ink_charset_t* cs,
  nk_char_prop_t char_prop,
  nk_range_t** out_ranges,
  size_t* out_len,
  size_t* out_cap
);
/**
 * A code up to `max_code` has the properties of its Unicode character, and a
 * code of the scheme above it is Cn.
 */
bool ink_charset_unicode_limited_has(
  const ink_charset_t* cs,
  nk_scheme_t scheme,
  uint32_t code,
  nk_char_prop_t char_prop
);
/** As `ink_charset_mapped_prop_ranges`. */
nk_error_t ink_charset_unicode_limited_prop_ranges(
  const ink_charset_t* cs,
  nk_scheme_t scheme,
  nk_char_prop_t char_prop,
  nk_range_t** out_ranges,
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
/** `table` NULL: no mapping. */
size_t ink_charset_table_case_map(
  const ink_case_map_table_t* table,
  nk_case_map_op_t op,
  nk_case_map_locale_t locale,
  uint32_t code,
  uint32_t* out_codes
);
bool ink_constant_start_set_contains(const ink_constant_start_set_t* set, uint32_t code);

nk_error_t ink_charset_table_each_fold(
  const ink_charset_t* cs,
  nk_case_fold_t case_fold,
  ink_fold_visit_t callback,
  void* user_data
);

/** For the tests: without the scan by the quick check. */
#define INK_NORMALIZE_WITHOUT_QUICK_CHECK (1U << 0)
/** For the tests: every piece as a stream, without the buffer on the stack. */
#define INK_NORMALIZE_STREAM_PIECES (1U << 1)

/**
 * For the tests that check that the ways agree. With `dst` NULL, only tells
 * whether the text changes.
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
