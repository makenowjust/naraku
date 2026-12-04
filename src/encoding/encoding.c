#include <naraku/internal/allocator.h>
#include <naraku/internal/charset.h>

#include <string.h>  // for memcpy
#include "generated/case_info_unicode.gen.h"

// ============================================================================
//
// Encodings defined by Naraku
//
// ============================================================================

const nk_encoding_t nk_encoding_ascii_8bit = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &ink_charset_ascii,
  .consistent_charset = &ink_charset_unicode_ascii,
  .case_map_table = &ink_charset_ascii_case_maps,
};

const nk_encoding_t nk_encoding_us_ascii = {
  .scheme = NK_SCHEME_US_ASCII,
  .compat_charset = &ink_charset_ascii,
  .consistent_charset = &ink_charset_unicode_ascii,
  .case_map_table = &ink_charset_ascii_case_maps,
};

const nk_encoding_t nk_encoding_utf_8 = {
  .scheme = NK_SCHEME_UTF_8,
  .compat_charset = &ink_charset_unicode,
  .consistent_charset = &ink_charset_unicode,
};

const nk_encoding_t nk_encoding_iso_8859_1 = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &ink_charset_iso_8859_1_compat,
  .consistent_charset = &ink_charset_iso_8859_1_consistent,
  .case_map_table = &ink_charset_iso_8859_1_compat_case_maps,
};

const nk_encoding_t nk_encoding_shift_jis = {
  .scheme = NK_SCHEME_SHIFT_JIS,
  .compat_charset = &ink_charset_shift_jis_compat,
  .consistent_charset = &ink_charset_shift_jis_consistent,
  .case_map_table = &ink_charset_shift_jis_compat_case_maps,
};

const nk_encoding_t nk_encoding_euc_jp = {
  .scheme = NK_SCHEME_EUC_JP,
  .compat_charset = &ink_charset_euc_jp_compat,
  .consistent_charset = &ink_charset_euc_jp_consistent,
  .case_map_table = &ink_charset_euc_jp_compat_case_maps,
};

const nk_encoding_t nk_encoding_windows_31j = {
  .scheme = NK_SCHEME_SHIFT_JIS,
  .compat_charset = &ink_charset_windows_31j_compat,
  .consistent_charset = &ink_charset_windows_31j_consistent,
  .case_map_table = &ink_charset_windows_31j_compat_case_maps,
};

// The replicas of Windows-31J in Ruby (the Shift_JIS of the Japanese mobile
// carriers): the compat charset of Windows-31J (as Onigmo's), and their own
// consistent charsets with their emoji.
const nk_encoding_t nk_encoding_sjis_docomo = {
  .scheme = NK_SCHEME_SHIFT_JIS,
  .compat_charset = &ink_charset_windows_31j_compat,
  .consistent_charset = &ink_charset_sjis_docomo_consistent,
  .case_map_table = &ink_charset_windows_31j_compat_case_maps,
};

const nk_encoding_t nk_encoding_sjis_kddi = {
  .scheme = NK_SCHEME_SHIFT_JIS,
  .compat_charset = &ink_charset_windows_31j_compat,
  .consistent_charset = &ink_charset_sjis_kddi_consistent,
  .case_map_table = &ink_charset_windows_31j_compat_case_maps,
};

const nk_encoding_t nk_encoding_sjis_softbank = {
  .scheme = NK_SCHEME_SHIFT_JIS,
  .compat_charset = &ink_charset_windows_31j_compat,
  .consistent_charset = &ink_charset_sjis_softbank_consistent,
  .case_map_table = &ink_charset_windows_31j_compat_case_maps,
};

// The replicas of EUC-JP in Ruby: the compat charset of EUC-JP (as Onigmo), and
// their own consistent charsets.
const nk_encoding_t nk_encoding_cp51932 = {
  .scheme = NK_SCHEME_EUC_JP,
  .compat_charset = &ink_charset_euc_jp_compat,
  .consistent_charset = &ink_charset_cp51932_consistent,
  .case_map_table = &ink_charset_euc_jp_compat_case_maps,
};

const nk_encoding_t nk_encoding_eucjp_ms = {
  .scheme = NK_SCHEME_EUC_JP,
  .compat_charset = &ink_charset_euc_jp_compat,
  .consistent_charset = &ink_charset_eucjp_ms_consistent,
  .case_map_table = &ink_charset_euc_jp_compat_case_maps,
};

const nk_encoding_t nk_encoding_euc_jis_2004 = {
  .scheme = NK_SCHEME_EUC_JP,
  .compat_charset = &ink_charset_euc_jp_compat,
  .consistent_charset = &ink_charset_euc_jis_2004_consistent,
  .case_map_table = &ink_charset_euc_jp_compat_case_maps,
};

// Shift_JIS-2004 (the Shift_JIS scheme with JIS X 0201 katakana and JIS X 0213
// planes 1 and 2, sharing the charset components of EUC-JIS-2004, so that
// the characters of JIS X 0213 have an encoding of the Shift_JIS form) is not
// in Ruby: it has no
// Onigmo behavior to keep, so its compat charset is the consistent one.
const nk_encoding_t nk_encoding_shift_jis_2004 = {
  .scheme = NK_SCHEME_SHIFT_JIS,
  .compat_charset = &ink_charset_shift_jis_2004_consistent,
  .consistent_charset = &ink_charset_shift_jis_2004_consistent,
};

const nk_encoding_t nk_encoding_utf_16le = {
  .scheme = NK_SCHEME_UTF_16LE,
  .compat_charset = &ink_charset_unicode,
  .consistent_charset = &ink_charset_unicode,
};

const nk_encoding_t nk_encoding_utf_16be = {
  .scheme = NK_SCHEME_UTF_16BE,
  .compat_charset = &ink_charset_unicode,
  .consistent_charset = &ink_charset_unicode,
};

const nk_encoding_t nk_encoding_utf_32le = {
  .scheme = NK_SCHEME_UTF_32LE,
  .compat_charset = &ink_charset_unicode,
  .consistent_charset = &ink_charset_unicode,
};

const nk_encoding_t nk_encoding_utf_32be = {
  .scheme = NK_SCHEME_UTF_32BE,
  .compat_charset = &ink_charset_unicode,
  .consistent_charset = &ink_charset_unicode,
};

const nk_encoding_t nk_encoding_cesu_8 = {
  .scheme = NK_SCHEME_CESU_8,
  .compat_charset = &ink_charset_unicode,
  .consistent_charset = &ink_charset_unicode,
};

const nk_encoding_t nk_encoding_wtf_8 = {
  .scheme = NK_SCHEME_WTF_8,
  .compat_charset = &ink_charset_unicode,
  .consistent_charset = &ink_charset_unicode,
};

const nk_encoding_t nk_encoding_wtf_16le = {
  .scheme = NK_SCHEME_WTF_16LE,
  .compat_charset = &ink_charset_unicode,
  .consistent_charset = &ink_charset_unicode,
};

const nk_encoding_t nk_encoding_wtf_16be = {
  .scheme = NK_SCHEME_WTF_16BE,
  .compat_charset = &ink_charset_unicode,
  .consistent_charset = &ink_charset_unicode,
};

// UTF8-MAC (a replica of UTF-8 in Ruby, which differs only in the conversion
// from and to UTF-8: NFD and NFC) is UTF-8.
const nk_encoding_t nk_encoding_utf8_mac = {
  .scheme = NK_SCHEME_UTF_8,
  .compat_charset = &ink_charset_unicode,
  .consistent_charset = &ink_charset_unicode,
};

// The UTF-8 of the Japanese mobile carriers (replicas of UTF-8 in Ruby): the
// compat charset of UTF-8 (the private use characters of the emoji are Co),
// and their own consistent charsets, which map the private use characters of
// their emoji as the consistent charsets of their Shift_JIS.
const nk_encoding_t nk_encoding_utf8_docomo = {
  .scheme = NK_SCHEME_UTF_8,
  .compat_charset = &ink_charset_unicode,
  .consistent_charset = &ink_charset_utf8_docomo_consistent,
};

const nk_encoding_t nk_encoding_utf8_kddi = {
  .scheme = NK_SCHEME_UTF_8,
  .compat_charset = &ink_charset_unicode,
  .consistent_charset = &ink_charset_utf8_kddi_consistent,
};

const nk_encoding_t nk_encoding_utf8_softbank = {
  .scheme = NK_SCHEME_UTF_8,
  .compat_charset = &ink_charset_unicode,
  .consistent_charset = &ink_charset_utf8_softbank_consistent,
};

// ============================================================================
//
// Dispatch to the charsets
//
// ============================================================================

static inline const ink_charset_t* charset_of(const nk_encoding_t* enc, nk_charset_mode_t m) {
  return m == NK_CHARSET_COMPAT ? enc->compat_charset : enc->consistent_charset;
}

// The case mapping of strings of a table charset of `enc` (NULL for the other
// charsets, which map through Unicode).
static inline const ink_case_map_table_t* case_map_table_of(const nk_encoding_t* enc, const ink_charset_t* cs) {
  return cs->kind == INK_CHARSET_KIND_TABLE && cs == enc->compat_charset ? enc->case_map_table : NULL;
}

bool nk_encoding_starts_constant(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  uint32_t code,
  uint32_t unicode_version
) {
  const ink_charset_t* cs = charset_of(enc, m);
  if (cs->kind == INK_CHARSET_KIND_UNICODE) {
    return code <= cs->max_code && nk_unicode_is_upper_or_titlecase(code, unicode_version);
  }
  if (cs->linear_form == INK_CHARSET_LINEAR_UNICODE) {
    return ink_charset_unicode_form_starts_constant(cs, code);
  }
  return ink_constant_start_set_contains(cs->constant_start, code);
}

nk_prop_kind_t nk_encoding_prop_kind(const nk_encoding_t* enc, nk_charset_mode_t m, nk_char_prop_t char_prop) {
  const ink_charset_t* cs = charset_of(enc, m);
  switch (cs->kind) {
    case INK_CHARSET_KIND_UNICODE:
      // A limited one derives its ranges (as a mapped charset).
      return INK_CHARSET_UNICODE_IS_LIMITED(cs) ? ink_charset_mapped_prop_kind(char_prop)
                                                : ink_charset_unicode_prop_kind(char_prop);
    case INK_CHARSET_KIND_TABLE:
      return ink_charset_table_find_prop(cs, char_prop) != NULL ? NK_PROP_STATIC : NK_PROP_UNSUPPORTED;
    case INK_CHARSET_KIND_MAPPED:
      return ink_charset_mapped_prop_kind(char_prop);
  }
  return NK_PROP_UNSUPPORTED;
}

nk_error_t nk_encoding_prop_ranges(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_char_prop_t char_prop,
  nk_ranges_t* out_ranges
) {
  const ink_charset_t* cs = charset_of(enc, m);
  switch (cs->kind) {
    case INK_CHARSET_KIND_UNICODE:
      if (INK_CHARSET_UNICODE_IS_LIMITED(cs)) {
        // NK_PROP_DERIVED: use nk_encoding_prop_ranges_cached.
        return NK_ERR_UNSUPPORTED_CHAR_PROPERTY;
      }
      return ink_charset_unicode_prop_ranges(char_prop, out_ranges);
    case INK_CHARSET_KIND_TABLE:
    {
      const ink_charset_prop_t* prop = ink_charset_table_find_prop(cs, char_prop);
      if (prop == NULL) {
        return NK_ERR_UNSUPPORTED_CHAR_PROPERTY;
      }
      out_ranges->len = prop->len;
      out_ranges->intervals = prop->intervals;
      return NK_SUCCESS;
    }
    case INK_CHARSET_KIND_MAPPED:
      // NK_PROP_DERIVED: use nk_encoding_prop_ranges_cached.
      return NK_ERR_UNSUPPORTED_CHAR_PROPERTY;
  }
  return NK_ERR_UNSUPPORTED_CHAR_PROPERTY;
}

// ============================================================================
//
// The cache of the derived ranges
//
// ============================================================================

// The ranges of a limited Unicode charset depend on the scheme too (US-ASCII
// and ASCII-8BIT share one, and only ASCII-8BIT has the codes above 0x7F).
typedef struct {
  const ink_charset_t* charset;
  nk_scheme_t scheme;
  nk_char_prop_t char_prop;
  uint32_t* intervals;
  size_t len;
  size_t cap;  // the ranges that `intervals` has room for
} prop_cache_entry_t;

// The strings of the properties of strings built for a charset and a scheme
// (`ink_string_props_build`; `props.data` is `data`).
typedef struct {
  const ink_charset_t* charset;
  nk_scheme_t scheme;
  ink_string_props_t props;
  uint32_t* data;
  size_t data_cap;  // the elements that `data` has room for
} string_props_cache_entry_t;

struct nk_prop_cache {
  size_t len;
  size_t cap;
  prop_cache_entry_t* entries;
  size_t strings_len;
  size_t strings_cap;
  string_props_cache_entry_t* strings;
};

nk_prop_cache_t* nk_prop_cache_new(void) {
  nk_prop_cache_t* cache = NARAKU_XMALLOC(sizeof(nk_prop_cache_t));
  if (cache != NULL) {
    cache->len = 0;
    cache->cap = 0;
    cache->entries = NULL;
    cache->strings_len = 0;
    cache->strings_cap = 0;
    cache->strings = NULL;
  }
  return cache;
}

void nk_prop_cache_free(nk_prop_cache_t* cache) {
  if (cache == NULL) {
    return;
  }
  for (size_t i = 0; i < cache->len; i++) {
    NARAKU_XFREE_SIZED(cache->entries[i].intervals, cache->entries[i].cap * 2 * sizeof(uint32_t));
  }
  NARAKU_XFREE_SIZED(cache->entries, cache->cap * sizeof(prop_cache_entry_t));
  for (size_t i = 0; i < cache->strings_len; i++) {
    NARAKU_XFREE_SIZED(cache->strings[i].data, cache->strings[i].data_cap * sizeof(uint32_t));
  }
  NARAKU_XFREE_SIZED(cache->strings, cache->strings_cap * sizeof(string_props_cache_entry_t));
  NARAKU_XFREE_SIZED(cache, sizeof(nk_prop_cache_t));
}

nk_error_t ink_prop_cache_string_props(
  nk_prop_cache_t* cache,
  const ink_charset_t* cs,
  nk_scheme_t scheme,
  ink_string_props_t* out_props
) {
  for (size_t i = 0; i < cache->strings_len; i++) {
    string_props_cache_entry_t* entry = &cache->strings[i];
    if (entry->charset == cs && entry->scheme == scheme) {
      *out_props = entry->props;
      return NK_SUCCESS;
    }
  }

  if (cache->strings_len == cache->strings_cap) {
    size_t cap = cache->strings_cap == 0 ? 4 : cache->strings_cap * 2;
    string_props_cache_entry_t* strings = NARAKU_XREALLOC_SIZED(
      cache->strings,
      cap * sizeof(string_props_cache_entry_t),
      cache->strings_cap * sizeof(string_props_cache_entry_t)
    );
    if (strings == NULL) {
      return NK_ERR_MEMORY_ALLOCATION_FAILED;
    }
    cache->strings = strings;
    cache->strings_cap = cap;
  }

  string_props_cache_entry_t* entry = &cache->strings[cache->strings_len];
  nk_error_t err = ink_string_props_build(cs, &entry->props, &entry->data, &entry->data_cap);
  if (err != NK_SUCCESS) {
    return err;
  }
  entry->charset = cs;
  entry->scheme = scheme;
  cache->strings_len++;
  *out_props = entry->props;
  return NK_SUCCESS;
}

nk_error_t nk_encoding_prop_ranges_cached(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_char_prop_t char_prop,
  nk_prop_cache_t* cache,
  nk_ranges_t* out_ranges
) {
  if (char_prop > NK_MAX_CHAR_PROP) {
    return NK_ERR_UNSUPPORTED_CHAR_PROPERTY;
  }
  const ink_charset_t* cs = charset_of(enc, m);
  bool limited = cs->kind == INK_CHARSET_KIND_UNICODE && INK_CHARSET_UNICODE_IS_LIMITED(cs);
  if (cs->kind != INK_CHARSET_KIND_MAPPED && !limited) {
    return nk_encoding_prop_ranges(enc, m, char_prop, out_ranges);
  }

  for (size_t i = 0; i < cache->len; i++) {
    prop_cache_entry_t* entry = &cache->entries[i];
    if (entry->charset == cs && entry->scheme == enc->scheme && entry->char_prop == char_prop) {
      out_ranges->len = entry->len;
      out_ranges->intervals = entry->intervals;
      return NK_SUCCESS;
    }
  }

  if (cache->len == cache->cap) {
    size_t cap = cache->cap == 0 ? 8 : cache->cap * 2;
    prop_cache_entry_t* entries =
      NARAKU_XREALLOC_SIZED(cache->entries, cap * sizeof(prop_cache_entry_t), cache->cap * sizeof(prop_cache_entry_t));
    if (entries == NULL) {
      return NK_ERR_MEMORY_ALLOCATION_FAILED;
    }
    cache->entries = entries;
    cache->cap = cap;
  }

  uint32_t* intervals;
  size_t len;
  size_t cap;
  nk_error_t err = limited ? ink_charset_unicode_limited_prop_ranges(cs, enc->scheme, char_prop, &intervals, &len, &cap)
                           : ink_charset_mapped_prop_ranges(cs, char_prop, &intervals, &len, &cap);
  if (err != NK_SUCCESS) {
    return err;
  }
  cache->entries[cache->len++] = (prop_cache_entry_t){
    .charset = cs,
    .scheme = enc->scheme,
    .char_prop = char_prop,
    .intervals = intervals,
    .len = len,
    .cap = cap,
  };
  out_ranges->len = len;
  out_ranges->intervals = intervals;
  return NK_SUCCESS;
}

bool nk_encoding_has(const nk_encoding_t* enc, nk_charset_mode_t m, uint32_t code, nk_char_prop_t char_prop) {
  const ink_charset_t* cs = charset_of(enc, m);
  // The char_props of the POSIX bracket classes and the like have the tables of
  // bits (one lookup, as Onigmo's ctype tables). In the CJK compat charsets,
  // the codes above 0xFF have the char_props of `wide_ctypes` in one interval
  // (word, graph and print, as Onigmo decides them by the length of the code).
  if (char_prop < INK_CTYPE_CHAR_PROP_COUNT && cs->byte_ctypes != NULL) {
    if (code < 0x100) {
      return ((cs->byte_ctypes[code] >> char_prop) & 1) != 0;
    }
    return ((cs->wide_ctypes >> char_prop) & 1) != 0 && code >= cs->wide_first && code <= cs->wide_last;
  }
  // A mapped charset is also the compat charset of an encoding without Onigmo
  // behavior to keep (Shift_JIS-2004).
  if (cs->kind == INK_CHARSET_KIND_MAPPED) {
    return ink_charset_mapped_has(cs, code, char_prop);
  }
  if (cs->kind == INK_CHARSET_KIND_UNICODE && INK_CHARSET_UNICODE_IS_LIMITED(cs)) {
    return ink_charset_unicode_limited_has(cs, enc->scheme, code, char_prop);
  }
  if (char_prop < INK_CTYPE_CHAR_PROP_COUNT && cs->kind == INK_CHARSET_KIND_UNICODE) {
    return ink_charset_unicode_has_ctype(code, char_prop);
  }

  nk_ranges_t ranges;
  if (nk_encoding_prop_ranges(enc, m, char_prop, &ranges) != NK_SUCCESS) {
    return false;
  }
  return ink_ranges_contain(ranges.intervals, ranges.len, code);
}

// The case folding of a limited Unicode charset: the folding of the Unicode
// charset when all its codes are in the charset; otherwise, as in a mapped
// charset (its folding restricted to its characters), the folding without the
// Turkic locale, then the simple one, and else the code itself.

// The case foldings that a limited Unicode charset tries (`limited_unicode_fold`).
#define LIMITED_UNICODE_FOLD_TRIES 3

static void limited_unicode_fold_tries(nk_case_fold_t case_fold, nk_case_fold_t* out_tries) {
  out_tries[0] = case_fold;
  out_tries[1] = case_fold;
  if (out_tries[1].locale == NK_CASE_FOLD_LOCALE_TURKIC) {
    out_tries[1].locale = NK_CASE_FOLD_LOCALE_NONE;
  }
  out_tries[2] = out_tries[1];
  out_tries[2].mode = NK_CASE_FOLD_MODE_SIMPLE;
}

static bool same_case_fold(nk_case_fold_t a, nk_case_fold_t b) {
  return a.mode == b.mode && a.locale == b.locale;
}

static size_t
limited_unicode_fold(const ink_charset_t* cs, nk_case_fold_t case_fold, uint32_t code, uint32_t* out_codes) {
  if (code <= cs->max_code) {
    nk_case_fold_t tries[LIMITED_UNICODE_FOLD_TRIES];
    limited_unicode_fold_tries(case_fold, tries);
    for (size_t t = 0; t < LIMITED_UNICODE_FOLD_TRIES; t++) {
      size_t n = ink_charset_unicode_fold(tries[t], code, out_codes);
      bool within = true;
      for (size_t i = 0; i < n; i++) {
        within &= out_codes[i] <= cs->max_code;
      }
      if (within) {
        return n;
      }
    }
  }
  out_codes[0] = code;
  return 1;
}

// The codes of a limited Unicode charset other than `codes[0]` whose folding
// (`limited_unicode_fold`) is a prefix of `codes[0..len)` (the whole of it
// when `exact`): those of the Unicode charset whose foldings are the ones of
// the charset, out of the codes that fold to a prefix with the case foldings
// that `limited_unicode_fold` tries.
static size_t limited_unicode_unfold(
  const ink_charset_t* cs,
  nk_case_fold_t case_fold,
  const uint32_t* codes,
  size_t len,
  nk_unfold_item_t* out_items,
  size_t cap,
  bool exact
) {
  for (size_t i = 0; i < len; i++) {
    if (codes[i] > cs->max_code) {
      return 0;
    }
  }
  nk_case_fold_t tries[LIMITED_UNICODE_FOLD_TRIES];
  limited_unicode_fold_tries(case_fold, tries);
  nk_unfold_item_t found[LIMITED_UNICODE_FOLD_TRIES * NK_MAX_UNFOLD_ITEMS];
  size_t count = 0;
  for (size_t t = 0; t < LIMITED_UNICODE_FOLD_TRIES; t++) {
    if (t > 0 && same_case_fold(tries[t], tries[t - 1])) {
      continue;
    }
    nk_unfold_item_t items[NK_MAX_UNFOLD_ITEMS];
    size_t n = ink_charset_unicode_unfold(tries[t], codes, len, items, NK_MAX_UNFOLD_ITEMS, exact);
    for (size_t i = 0; i < n && i < NK_MAX_UNFOLD_ITEMS; i++) {
      uint32_t code = items[i].code;
      size_t folded_len = items[i].folded_len;
      uint32_t folded[NK_MAX_FOLD_LEN];
      if (code > cs->max_code || limited_unicode_fold(cs, case_fold, code, folded) != folded_len) {
        continue;
      }
      bool fresh = true;
      for (size_t j = 0; j < folded_len; j++) {
        fresh &= folded[j] == codes[j];
      }
      for (size_t j = 0; j < count && fresh; j++) {
        fresh = found[j].code != code || found[j].folded_len != folded_len;
      }
      if (fresh) {
        found[count++] = items[i];
      }
    }
  }
  for (size_t i = 0; i < count && i < cap; i++) {
    out_items[i] = found[i];
  }
  return count;
}

size_t nk_encoding_fold(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_case_fold_t case_fold,
  uint32_t code,
  uint32_t* out_codes
) {
  if (!nk_case_fold_valid(case_fold)) {
    return 0;
  }
  if (case_fold.locale == NK_CASE_FOLD_LOCALE_ASCII) {
    return ink_charset_table_fold(&ink_charset_ascii, case_fold, code, out_codes);
  }

  const ink_charset_t* cs = charset_of(enc, m);
  switch (cs->kind) {
    case INK_CHARSET_KIND_UNICODE:
      if (INK_CHARSET_UNICODE_IS_LIMITED(cs)) {
        return limited_unicode_fold(cs, case_fold, code, out_codes);
      }
      return ink_charset_unicode_fold(case_fold, code, out_codes);
    case INK_CHARSET_KIND_MAPPED:
      if (cs->linear_form == INK_CHARSET_LINEAR_UNICODE) {
        return ink_charset_unicode_form_may_fold(cs, code)
                 ? ink_charset_unicode_form_fold(cs, case_fold, code, out_codes)
                 : ink_charset_unicode_fold(ink_charset_unicode_form_case_fold(case_fold), code, out_codes);
      }
      return ink_charset_table_fold(cs, case_fold, code, out_codes);
    case INK_CHARSET_KIND_TABLE:
      return ink_charset_table_fold(cs, case_fold, code, out_codes);
  }

  out_codes[0] = code;
  return 1;
}

static size_t unfold(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_case_fold_t case_fold,
  const uint32_t* codes,
  size_t len,
  nk_unfold_item_t* out_items,
  size_t cap,
  bool exact
) {
  if (len == 0 || !nk_case_fold_valid(case_fold)) {
    return 0;
  }

  if (case_fold.locale == NK_CASE_FOLD_LOCALE_ASCII) {
    return ink_charset_table_unfold(&ink_charset_ascii, case_fold, codes, len, out_items, cap, exact);
  }

  const ink_charset_t* cs = charset_of(enc, m);
  switch (cs->kind) {
    case INK_CHARSET_KIND_UNICODE:
      if (INK_CHARSET_UNICODE_IS_LIMITED(cs)) {
        return limited_unicode_unfold(cs, case_fold, codes, len, out_items, cap, exact);
      }
      return ink_charset_unicode_unfold(case_fold, codes, len, out_items, cap, exact);
    case INK_CHARSET_KIND_MAPPED:
      if (cs->linear_form == INK_CHARSET_LINEAR_UNICODE) {
        return ink_charset_unicode_form_unfold(cs, case_fold, codes, len, out_items, cap, exact);
      }
      return ink_charset_table_unfold(cs, case_fold, codes, len, out_items, cap, exact);
    case INK_CHARSET_KIND_TABLE:
      return ink_charset_table_unfold(cs, case_fold, codes, len, out_items, cap, exact);
  }
  return 0;
}

size_t nk_encoding_unfold(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_case_fold_t case_fold,
  const uint32_t* codes,
  size_t len,
  nk_unfold_item_t* out_items,
  size_t cap
) {
  return unfold(enc, m, case_fold, codes, len, out_items, cap, false);
}

size_t nk_encoding_unfold_exact(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_case_fold_t case_fold,
  const uint32_t* codes,
  size_t len,
  nk_unfold_item_t* out_items,
  size_t cap
) {
  return unfold(enc, m, case_fold, codes, len, out_items, cap, true);
}

nk_error_t nk_encoding_each_fold(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_case_fold_t case_fold,
  nk_fold_callback_t callback,
  void* user_data
) {
  if (!nk_case_fold_valid(case_fold)) {
    return NK_ERR_INVALID_CASE_FOLD;
  }
  if (case_fold.locale == NK_CASE_FOLD_LOCALE_ASCII) {
    return ink_charset_table_each_fold(&ink_charset_ascii, case_fold, callback, user_data);
  }

  const ink_charset_t* cs = charset_of(enc, m);
  switch (cs->kind) {
    case INK_CHARSET_KIND_UNICODE:
      if (INK_CHARSET_UNICODE_IS_LIMITED(cs)) {
        // The codes of the charset in order (a few).
        for (uint32_t code = 0; code <= cs->max_code; code++) {
          uint32_t folded[NK_MAX_FOLD_LEN];
          size_t n = limited_unicode_fold(cs, case_fold, code, folded);
          if (n != 1 || folded[0] != code) {
            nk_error_t err = callback(code, folded, n, user_data);
            if (err != NK_SUCCESS) {
              return err;
            }
          }
        }
        return NK_SUCCESS;
      }
      return ink_charset_unicode_each_fold(case_fold, callback, user_data);
    case INK_CHARSET_KIND_MAPPED:
      if (cs->linear_form == INK_CHARSET_LINEAR_UNICODE) {
        return ink_charset_unicode_form_each_fold(cs, case_fold, callback, user_data);
      }
      return ink_charset_table_each_fold(cs, case_fold, callback, user_data);
    case INK_CHARSET_KIND_TABLE:
      return ink_charset_table_each_fold(cs, case_fold, callback, user_data);
  }
  return NK_SUCCESS;
}

// ============================================================================
//
// Case mapping
//
// ============================================================================

static size_t case_map_code(
  const ink_charset_t* cs,
  const ink_case_map_table_t* table,
  nk_casemap_op_t op,
  nk_casemap_tailoring_t tailoring,
  uint32_t code,
  uint32_t satisfied,
  uint32_t* out_codes
) {
  switch (cs->kind) {
    case INK_CHARSET_KIND_UNICODE:
      return ink_charset_unicode_case_map(op, tailoring, code, satisfied, out_codes);
    case INK_CHARSET_KIND_TABLE:
      return ink_charset_table_case_map(table, op, tailoring, code, out_codes);
    case INK_CHARSET_KIND_MAPPED:
      break;  // no case mapping (the callers do not come here)
  }
  out_codes[0] = code;
  return 1;
}

// Rule `capitalize-georgian-mtavruli-to-mkhedruli`: capitalize gives a first
// character of Georgian Mtavruli (U+1C90..U+1CBF) its downcase (Mkhedruli)
// instead of its titlecase. Georgian has no custom of capitalizing the start of
// a word, and the UCD makes the titlecase of Mkhedruli itself (e.g. U+10D0);
// with the titlecase, a word of Mtavruli such as `ᲐᲑᲒ` would become the
// mixed `Აბგ`. Ruby has it since 3628eae2e7 (Ruby's issue #14839). The UCD
// data does not give it, so it is a rule here. It is the same in both modes.
#define GEORGIAN_MTAVRULI_FIRST 0x1C90
#define GEORGIAN_MTAVRULI_LAST 0x1CBF

// Maps the case of one code, where `satisfied` is the set of the conditions of
// SpecialCasing.txt that hold at the code. `NK_CASEMAP_CAPITALIZE` is for the
// first character of the text: its titlecase (as Ruby's String#capitalize;
// the rest of the text is downcased by the caller), except for Georgian
// Mtavruli.
static size_t map_code(
  const ink_charset_t* cs,
  const ink_case_map_table_t* table,
  nk_casemap_op_t op,
  nk_casemap_tailoring_t tailoring,
  uint32_t code,
  uint32_t satisfied,
  uint32_t* out_codes
) {
  if (op == NK_CASEMAP_CAPITALIZE && code >= GEORGIAN_MTAVRULI_FIRST && code <= GEORGIAN_MTAVRULI_LAST) {
    op = NK_CASEMAP_DOWNCASE;
  }
  return case_map_code(cs, table, op, tailoring, code, satisfied, out_codes);
}

// Writes the codes of a mapped charset (or of a limited Unicode charset) for
// the Unicode characters `codes` (in the slot of `original` when they have
// codes in several slots), and returns whether all of them are in the charset.
static bool to_charset_codes(
  const ink_charset_t* mapped,
  const uint32_t* codes,
  size_t count,
  uint32_t original,
  uint32_t* out_codes
) {
  for (size_t i = 0; i < count; i++) {
    if (mapped->kind == INK_CHARSET_KIND_UNICODE) {
      out_codes[i] = codes[i];
      if (codes[i] > mapped->max_code) {
        return false;
      }
      continue;
    }
    out_codes[i] = ink_charset_mapped_from_unicode_near(mapped, codes[i], original);
    if (out_codes[i] == INK_CHARSET_UNMAPPED) {
      return false;
    }
  }
  return true;
}

// The case mapping of the Unicode character `u` in a mapped charset (or in a
// limited Unicode charset), as codes of the charset. When some character of a mapping is not in the charset, it
// falls back in order: (a) the mapping
// with the conditions and the tailoring, (b) the full mapping without them,
// (c) the simple mapping. Returns SIZE_MAX when none of them is in the charset,
// or when the mapping taken is the character itself (the character stays as
// it is: not another code of the same character). `original` is the code of `u`.
static size_t mapped_case_map(
  const ink_charset_t* mapped,
  nk_casemap_op_t op,
  nk_casemap_tailoring_t tailoring,
  uint32_t u,
  uint32_t original,
  uint32_t satisfied,
  uint32_t* out_codes
) {
  uint32_t codes[NK_MAX_CASEMAP_LEN];
  size_t count = map_code(&ink_charset_unicode, NULL, op, tailoring, u, satisfied, codes);
  if (count == 1 && codes[0] == u) {
    return SIZE_MAX;
  }
  if (to_charset_codes(mapped, codes, count, original, out_codes)) {
    return count;
  }

  nk_casemap_tailoring_t plain =
    tailoring == NK_CASEMAP_TAILORING_ASCII_ONLY ? NK_CASEMAP_TAILORING_ASCII_ONLY : NK_CASEMAP_TAILORING_NONE;
  count = map_code(&ink_charset_unicode, NULL, op, plain, u, INK_CASE_CONDITION_BIT(INK_CASE_CONDITION_NONE), codes);
  if (count == 1 && codes[0] == u) {
    return SIZE_MAX;
  }
  if (to_charset_codes(mapped, codes, count, original, out_codes)) {
    return count;
  }

  if (plain == NK_CASEMAP_TAILORING_ASCII_ONLY && u >= 0x80) {
    return SIZE_MAX;
  }
  nk_casemap_op_t simple_op = op == NK_CASEMAP_CAPITALIZE && u >= GEORGIAN_MTAVRULI_FIRST && u <= GEORGIAN_MTAVRULI_LAST
                                ? NK_CASEMAP_DOWNCASE
                                : op;
  count = ink_charset_unicode_case_map_simple(simple_op, u, codes);
  if (count == 1 && codes[0] == u) {
    return SIZE_MAX;
  }
  if (to_charset_codes(mapped, codes, count, original, out_codes)) {
    return count;
  }
  return SIZE_MAX;
}

// The tailorings (the Turkic and Lithuanian rules of SpecialCasing.txt). Every operation accepts every
// tailoring: the case folding with the Lithuanian one is the default case
// folding (Unicode has only the Turkic tailoring of it, CaseFolding.txt status T).
static bool case_map_tailoring_valid(nk_casemap_op_t op, nk_casemap_tailoring_t tailoring) {
  (void)op;
  switch (tailoring) {
    case NK_CASEMAP_TAILORING_NONE:
    case NK_CASEMAP_TAILORING_ASCII_ONLY:
    case NK_CASEMAP_TAILORING_TURKIC:
    case NK_CASEMAP_TAILORING_LITHUANIAN:
      return true;
  }
  return false;
}

size_t nk_encoding_case_map_code(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_casemap_op_t op,
  nk_casemap_tailoring_t tailoring,
  uint32_t code,
  uint32_t* out_codes
) {
  if (!case_map_tailoring_valid(op, tailoring)) {
    return 0;
  }
  const ink_charset_t* cs = charset_of(enc, m);
  if (cs->kind == INK_CHARSET_KIND_MAPPED) {
    // Through Unicode, with the fallbacks; a code stays when none is in the charset.
    uint32_t u = ink_charset_mapped_case_unicode(cs, code);
    if (u == INK_CHARSET_UNMAPPED) {
      // A code mapped to a sequence maps by sequence (the others stay).
      if (cs->sequence_case_maps != NULL) {
        return ink_charset_table_case_map(cs->sequence_case_maps, op, tailoring, code, out_codes);
      }
      out_codes[0] = code;
      return 1;
    }
    size_t count = mapped_case_map(cs, op, tailoring, u, code, INK_CASE_CONDITIONS_ISOLATED, out_codes);
    if (count == SIZE_MAX || count == 0) {
      out_codes[0] = code;
      return 1;
    }
    return count;
  }
  if (cs->kind == INK_CHARSET_KIND_UNICODE && INK_CHARSET_UNICODE_IS_LIMITED(cs)) {
    // As a mapped charset, with the codes up to the limit.
    size_t count = code <= cs->max_code
                     ? mapped_case_map(cs, op, tailoring, code, code, INK_CASE_CONDITIONS_ISOLATED, out_codes)
                     : SIZE_MAX;
    if (count == SIZE_MAX || count == 0) {
      out_codes[0] = code;
      return 1;
    }
    return count;
  }
  return map_code(cs, case_map_table_of(enc, cs), op, tailoring, code, INK_CASE_CONDITIONS_ISOLATED, out_codes);
}

// The bits of `nk_casemap_state_t`: what precedes the next character.
enum {
  // The first character has been mapped (for `NK_CASEMAP_CAPITALIZE`).
  STATE_STARTED = 1U << 0,
  // A cased character, then zero or more case-ignorable ones (Final_Sigma).
  STATE_CASED_BEFORE = 1U << 1,
  // A Soft_Dotted character, then no character of the combining class 0 or 230 (After_Soft_Dotted).
  STATE_SOFT_DOTTED_BEFORE = 1U << 2,
  // `I`, then no character of the combining class 0 or 230 (After_I).
  STATE_I_BEFORE = 1U << 3,
};

static uint32_t next_state(uint32_t state, uint32_t code, uint8_t classes) {
  uint32_t next = STATE_STARTED;
  bool blocks = (classes & (INK_CASE_CONTEXT_CCC_ZERO | INK_CASE_CONTEXT_CCC_ABOVE)) != 0;
  if (
    (classes & INK_CASE_CONTEXT_CASED) != 0 ||
    ((classes & INK_CASE_CONTEXT_CASE_IGNORABLE) != 0 && (state & STATE_CASED_BEFORE) != 0)
  ) {
    next |= STATE_CASED_BEFORE;
  }
  if ((classes & INK_CASE_CONTEXT_SOFT_DOTTED) != 0 || (!blocks && (state & STATE_SOFT_DOTTED_BEFORE) != 0)) {
    next |= STATE_SOFT_DOTTED_BEFORE;
  }
  if (code == 'I' || (!blocks && (state & STATE_I_BEFORE) != 0)) {
    next |= STATE_I_BEFORE;
  }
  return next;
}

// The state after a character, keeping the bits in `tracked` (and
// STATE_STARTED): the operations without a tailoring other than upcase track
// only STATE_CASED_BEFORE, whose update is short.
NARAKU_INLINE uint32_t advance_state(uint32_t state, uint32_t tracked, uint32_t code, uint8_t classes) {
  if (tracked == 0) {
    return state | STATE_STARTED;
  }
  if (tracked == STATE_CASED_BEFORE) {
    bool cased = (classes & INK_CASE_CONTEXT_CASED) != 0 ||
                 ((classes & INK_CASE_CONTEXT_CASE_IGNORABLE) != 0 && (state & STATE_CASED_BEFORE) != 0);
    return STATE_STARTED | (cased ? STATE_CASED_BEFORE : 0);
  }
  return next_state(state, code, classes) & (tracked | STATE_STARTED);
}

// Evaluates the conditions in `conditions` at a character, from the state
// (what precedes it) and the characters after it in `src[0..n)`.
static uint32_t satisfied_conditions(
  nk_scheme_t scheme,
  const ink_charset_t* mapped,
  uint32_t limit,
  uint32_t conditions,
  uint32_t state,
  const uint8_t* src,
  size_t n
) {
  uint32_t satisfied = INK_CASE_CONDITION_BIT(INK_CASE_CONDITION_NONE);
  if ((state & STATE_SOFT_DOTTED_BEFORE) != 0) {
    satisfied |= INK_CASE_CONDITION_BIT(INK_CASE_CONDITION_AFTER_SOFT_DOTTED);
  }
  if ((state & STATE_I_BEFORE) != 0) {
    satisfied |= INK_CASE_CONDITION_BIT(INK_CASE_CONDITION_AFTER_I);
  }

  // Look ahead.
  bool cased_after = false;
  bool more_above = false;
  bool before_dot = false;
  bool scan_cased =
    (conditions & INK_CASE_CONDITION_BIT(INK_CASE_CONDITION_FINAL_SIGMA)) != 0 && (state & STATE_CASED_BEFORE) != 0;
  bool scan_above = (conditions & INK_CASE_CONDITION_BIT(INK_CASE_CONDITION_MORE_ABOVE)) != 0;
  bool scan_dot = (conditions & (INK_CASE_CONDITION_BIT(INK_CASE_CONDITION_BEFORE_DOT) |
                                 INK_CASE_CONDITION_BIT(INK_CASE_CONDITION_NOT_BEFORE_DOT))) != 0;
  size_t i = 0;
  while ((scan_cased || scan_above || scan_dot) && i < n) {
    nk_char_t c = nk_scheme_next(scheme, src + i, n - i);
    if (c.status != NK_CHAR_VALID) {
      break;
    }
    i += c.len;
    uint32_t code = mapped != NULL ? ink_charset_mapped_case_unicode(mapped, c.code) : c.code;
    if (code > limit) {
      code = INK_CHARSET_UNMAPPED;
    }
    uint8_t classes =
      code == INK_CHARSET_UNMAPPED ? INK_CASE_CONTEXT_CCC_ZERO : ink_charset_unicode_case_context_classes(code);
    bool blocks = (classes & (INK_CASE_CONTEXT_CCC_ZERO | INK_CASE_CONTEXT_CCC_ABOVE)) != 0;
    if (scan_cased) {
      if ((classes & INK_CASE_CONTEXT_CASED) != 0) {
        cased_after = true;
        scan_cased = false;
      } else if ((classes & INK_CASE_CONTEXT_CASE_IGNORABLE) == 0) {
        scan_cased = false;
      }
    }
    if (scan_above) {
      if ((classes & INK_CASE_CONTEXT_CCC_ABOVE) != 0) {
        more_above = true;
      }
      if (blocks) {
        scan_above = false;
      }
    }
    if (scan_dot) {
      if (code == 0x0307) {
        before_dot = true;
      }
      if (code == 0x0307 || blocks) {
        scan_dot = false;
      }
    }
  }

  if ((state & STATE_CASED_BEFORE) != 0 && !cased_after) {
    satisfied |= INK_CASE_CONDITION_BIT(INK_CASE_CONDITION_FINAL_SIGMA);
  }
  if (more_above) {
    satisfied |= INK_CASE_CONDITION_BIT(INK_CASE_CONDITION_MORE_ABOVE);
  }
  satisfied |= INK_CASE_CONDITION_BIT(before_dot ? INK_CASE_CONDITION_BEFORE_DOT : INK_CASE_CONDITION_NOT_BEFORE_DOT);
  return satisfied;
}

// Copies a few bytes (a character or a short mapping) without a call of memcpy.
static inline void copy_char(uint8_t* dst, const uint8_t* src, size_t len) {
  for (size_t i = 0; i < len; i++) {
    dst[i] = src[i];
  }
}

// The length of `code` in UTF-8, or 0 for a code that UTF-8 cannot encode.
static inline size_t utf_8_code_length(uint32_t code) {
  if (code < 0x80) {
    return 1;
  }
  if (code < 0x800) {
    return 2;
  }
  if (code < 0x10000) {
    return code >= 0xD800 && code <= 0xDFFF ? 0 : 3;
  }
  return code <= 0x10FFFF ? 4 : 0;
}

// Writes `code` of the length `len` (`utf_8_code_length`) in UTF-8.
static inline void utf_8_put_code(uint8_t* dst, uint32_t code, size_t len) {
  switch (len) {
    case 1:
      dst[0] = (uint8_t)code;
      return;
    case 2:
      dst[0] = (uint8_t)(0xC0 | (code >> 6));
      dst[1] = (uint8_t)(0x80 | (code & 0x3F));
      return;
    case 3:
      dst[0] = (uint8_t)(0xE0 | (code >> 12));
      dst[1] = (uint8_t)(0x80 | ((code >> 6) & 0x3F));
      dst[2] = (uint8_t)(0x80 | (code & 0x3F));
      return;
    default:
      dst[0] = (uint8_t)(0xF0 | (code >> 18));
      dst[1] = (uint8_t)(0x80 | ((code >> 12) & 0x3F));
      dst[2] = (uint8_t)(0x80 | ((code >> 6) & 0x3F));
      dst[3] = (uint8_t)(0x80 | (code & 0x3F));
      return;
  }
}

// The case mapping of an ASCII character (the same in every charset, except
// the Turkic and Lithuanian rules of the Unicode charset for I, J and i).
static inline uint8_t ascii_case_map(nk_casemap_op_t op, uint8_t b) {
  switch (op) {
    case NK_CASEMAP_UPCASE:
    case NK_CASEMAP_CAPITALIZE:
      return b >= 'a' && b <= 'z' ? (uint8_t)(b - ('a' - 'A')) : b;
    case NK_CASEMAP_DOWNCASE:
    case NK_CASEMAP_FOLD:
      return b >= 'A' && b <= 'Z' ? (uint8_t)(b + ('a' - 'A')) : b;
    case NK_CASEMAP_SWAPCASE:
      if (b >= 'a' && b <= 'z') {
        return (uint8_t)(b - ('a' - 'A'));
      }
      return b >= 'A' && b <= 'Z' ? (uint8_t)(b + ('a' - 'A')) : b;
  }
  return b;
}

static uint8_t case_map_option(nk_casemap_tailoring_t tailoring) {
  switch (tailoring) {
    case NK_CASEMAP_TAILORING_ASCII_ONLY:
      return INK_CHARSET_CASE_MAP_OPTION_ASCII;
    case NK_CASEMAP_TAILORING_TURKIC:
      return INK_CHARSET_CASE_MAP_OPTION_TURKIC;
    default:
      return INK_CHARSET_CASE_MAP_OPTION_NONE;
  }
}

// The case mapping of a charset of single-byte codes in a single-byte scheme,
// with the tables of the bytes.
static nk_casemap_t case_map_bytes(
  const nk_encoding_t* enc,
  const ink_case_map_table_t* case_maps,
  nk_casemap_op_t op,
  nk_casemap_tailoring_t tailoring,
  nk_casemap_state_t* state,
  const uint8_t* src,
  size_t n,
  uint8_t* dst,
  size_t cap
) {
  nk_casemap_t result = {.read = 0, .written = 0, .error = NK_SUCCESS, .modified = false};
  uint8_t option = case_map_option(tailoring);
  bool ascii_only_scheme = enc->scheme == NK_SCHEME_US_ASCII;
  const uint16_t* table = case_maps->bytes[op == NK_CASEMAP_CAPITALIZE ? NK_CASEMAP_DOWNCASE : op][option];

  size_t i = 0;
  size_t w = 0;
  bool modified = false;
  if (op == NK_CASEMAP_CAPITALIZE && (state->bits & STATE_STARTED) == 0 && n > 0) {
    if (ascii_only_scheme && src[0] >= 0x80) {
      result.error = NK_ERR_INVALID_BYTE_SEQUENCE;
      return result;
    }
    uint16_t v = case_maps->bytes[NK_CASEMAP_CAPITALIZE][option][src[0]];
    size_t len = v > 0xFF ? 2 : 1;
    if (len > cap) {
      return result;
    }
    dst[0] = (uint8_t)v;
    if (len == 2) {
      dst[1] = (uint8_t)(v >> 8);
    }
    modified = v != src[0];
    i = 1;
    w = len;
    state->bits |= STATE_STARTED;
  }

  for (; i < n; i++) {
    uint8_t b = src[i];
    if (ascii_only_scheme && b >= 0x80) {
      result.error = NK_ERR_INVALID_BYTE_SEQUENCE;
      break;
    }
    uint16_t v = table[b];
    if (v <= 0xFF) {
      if (w >= cap) {
        break;
      }
      dst[w++] = (uint8_t)v;
    } else {
      if (cap - w < 2) {
        break;
      }
      dst[w++] = (uint8_t)v;
      dst[w++] = (uint8_t)(v >> 8);
    }
    modified |= v != b;
  }
  if (i > 0) {
    state->bits |= STATE_STARTED;
  }
  result.read = i;
  result.written = w;
  result.modified = modified;
  return result;
}

// The loop of the case mapping, specialized by `scheme` (a constant at each
// call in nk_encoding_case_map, so that the reading of a character is inline).
typedef struct {
  const ink_charset_t* cs;
  const ink_case_map_table_t* table;
  const ink_charset_t* mapped;
  // A limited Unicode charset (or NULL), and its limit (or UINT32_MAX).
  const ink_charset_t* limited;
  uint32_t limit;
  nk_casemap_op_t op;
  nk_casemap_tailoring_t tailoring;
  uint32_t tracked;
  bool unicode;
  bool contexts;
  bool ascii_fast;
  bool unit_ascii_fast;
  bool big_endian;
  uint32_t last_code;
} case_map_params_t;

// A cache of the mappings of the cased characters in a call of the case
// mapping of the Unicode charset: a text of a cased script repeats a few
// letters, whose mappings are found again by one lookup. An entry is the code
// (CASE_MAP_CACHE_EMPTY for none), the classes for the state, and the bytes of
// the mapping in the scheme (`len` 0: the character stays as it is). Only the
// mappings without conditions are kept, which depend on the code alone.
#define CASE_MAP_CACHE_SIZE 128
// The shortest text for which the cache is made ready: a shorter one has few
// repeated characters to pay for making the cache ready.
#define CASE_MAP_CACHE_MIN_BYTES 64
#define CASE_MAP_CACHE_EMPTY UINT32_MAX
typedef struct {
  uint32_t code;
  uint8_t len;
  uint8_t classes;
  uint8_t bytes[NK_MAX_CASEMAP_LEN * NK_SCHEME_MAX_CHAR_LEN];
} case_map_cache_entry_t;

static inline size_t case_map_cache_index(uint32_t code) {
  return (code ^ (code >> 7)) & (CASE_MAP_CACHE_SIZE - 1);
}

static inline void case_map_cache_put(
  case_map_cache_entry_t* cache,
  bool* ready,
  uint32_t code,
  uint8_t classes,
  const uint8_t* bytes,
  size_t len
) {
  if (!*ready) {
    for (size_t i = 0; i < CASE_MAP_CACHE_SIZE; i++) {
      cache[i].code = CASE_MAP_CACHE_EMPTY;
    }
    *ready = true;
  }
  case_map_cache_entry_t* entry = &cache[case_map_cache_index(code)];
  entry->code = code;
  entry->classes = classes;
  entry->len = (uint8_t)len;
  copy_char(entry->bytes, bytes, len);
}

NARAKU_INLINE nk_casemap_t case_map_run(
  nk_scheme_t scheme,
  bool untracked,
  const case_map_params_t* params,
  nk_casemap_state_t* state,
  const uint8_t* src,
  size_t n,
  uint8_t* dst,
  size_t cap
) {
  nk_casemap_t result = {.read = 0, .written = 0, .error = NK_SUCCESS, .modified = false};
  const ink_charset_t* cs = params->cs;
  const ink_case_map_table_t* table = params->table;
  const ink_charset_t* mapped = params->mapped;
  const ink_charset_t* limited = params->limited;
  uint32_t limit = params->limit;
  nk_casemap_op_t op = params->op;
  nk_casemap_tailoring_t tailoring = params->tailoring;
  // `untracked` (a constant at each call) tells that no bit of the state is
  // tracked, so that the loop of upcase has no update of the state.
  uint32_t tracked = untracked ? 0 : params->tracked;
  bool unicode = params->unicode;
  bool contexts = params->contexts;
  bool ascii_fast = params->ascii_fast;
  bool unit_ascii_fast = params->unit_ascii_fast;
  bool big_endian = params->big_endian;
  uint32_t last_code = params->last_code;

  uint32_t bits = state->bits;
  size_t read = 0;
  size_t written = 0;
  bool modified = false;

  // The cache is for the Unicode charset itself, and for the operation of every
  // character but the first one of NK_CASEMAP_CAPITALIZE. It is made ready at
  // the first character it keeps.
  bool cacheable = unicode && mapped == NULL && limited == NULL && n >= CASE_MAP_CACHE_MIN_BYTES;
  nk_casemap_op_t cache_op = op == NK_CASEMAP_CAPITALIZE ? NK_CASEMAP_DOWNCASE : op;
  bool cache_ready = false;
  case_map_cache_entry_t cache[CASE_MAP_CACHE_SIZE];

  while (read < n) {
    nk_casemap_op_t char_op = op == NK_CASEMAP_CAPITALIZE && (bits & STATE_STARTED) != 0 ? NK_CASEMAP_DOWNCASE : op;

    uint8_t b = src[read];
    if (b < 0x80 && ascii_fast) {
      if (written >= cap) {
        break;
      }
      uint8_t to = ascii_case_map(char_op, b);
      dst[written++] = to;
      read++;
      modified |= to != b;
      bits = advance_state(bits, tracked, b, INK_UNICODE_ASCII_CASE_CLASSES[b]);
      continue;
    }

    nk_char_t c = nk_scheme_next_inline(scheme, src + read, n - read);
    if (c.status != NK_CHAR_VALID) {
      result.error = NK_ERR_INVALID_BYTE_SEQUENCE;
      break;
    }

    // An ASCII character of UTF-16 and UTF-32 maps without the charset, as
    // in the ASCII-compatible schemes (one code unit, in its byte order).
    if (c.code < 0x80 && unit_ascii_fast) {
      if (c.len > cap - written) {
        break;
      }
      uint8_t to = ascii_case_map(char_op, (uint8_t)c.code);
      copy_char(dst + written, src + read, c.len);
      dst[written + (big_endian ? c.len - 1 : 0)] = to;
      written += c.len;
      read += c.len;
      modified |= to != c.code;
      bits = advance_state(bits, tracked, c.code, INK_UNICODE_ASCII_CASE_CLASSES[c.code]);
      continue;
    }

    if (cache_ready && char_op == cache_op) {
      const case_map_cache_entry_t* entry = &cache[case_map_cache_index(c.code)];
      if (entry->code == c.code) {
        size_t len = entry->len != 0 ? entry->len : c.len;
        if (len > cap - written) {
          break;
        }
        copy_char(dst + written, entry->len != 0 ? entry->bytes : src + read, len);
        written += len;
        read += c.len;
        modified |= entry->len != 0;
        bits = advance_state(bits, tracked, c.code, entry->classes);
        continue;
      }
    }

    // The code in the Unicode charset (through the table of a mapped charset).
    uint32_t code = c.code;
    if (mapped != NULL) {
      code = ink_charset_mapped_case_unicode(mapped, c.code);
      if (code == INK_CHARSET_UNMAPPED) {
        // A code mapped to a sequence maps by sequence (the case maps of the
        // charset); a code without a Unicode character
        // (Co or Cn) has no mapping.
        uint32_t to = c.code;
        if (mapped->sequence_case_maps != NULL) {
          uint32_t sequence_codes[NK_MAX_CASEMAP_LEN];
          ink_charset_table_case_map(mapped->sequence_case_maps, char_op, tailoring, c.code, sequence_codes);
          to = sequence_codes[0];
        }
        uint8_t to_bytes[NK_SCHEME_MAX_CHAR_LEN];
        nk_encode_t e = {.status = NK_ENCODE_INVALID_CODE, .len = 0};
        if (to != c.code) {
          e = nk_scheme_encode(scheme, to, to_bytes, sizeof(to_bytes));
        }
        bool mapped_by_sequence = e.status == NK_ENCODE_OK;
        size_t len = mapped_by_sequence ? e.len : c.len;
        if (len > cap - written) {
          break;
        }
        copy_char(dst + written, mapped_by_sequence ? to_bytes : src + read, len);
        written += len;
        read += c.len;
        modified |= mapped_by_sequence;
        bits = advance_state(bits, tracked, code, INK_CASE_CONTEXT_CCC_ZERO);
        continue;
      }
    }

    // A code above the limit of a limited Unicode charset has no mapping (Cn).
    if (code > limit) {
      if (c.len > cap - written) {
        break;
      }
      copy_char(dst + written, src + read, c.len);
      written += c.len;
      read += c.len;
      bits = advance_state(bits, tracked, INK_CHARSET_UNMAPPED, INK_CASE_CONTEXT_CCC_ZERO);
      continue;
    }

    if (!unicode && c.code > last_code) {
      if (c.len > cap - written) {
        break;
      }
      copy_char(dst + written, src + read, c.len);
      written += c.len;
      read += c.len;
      bits |= STATE_STARTED;
      continue;
    }

    // A code of the Unicode charset without mappings is copied (one lookup).
    uint8_t classes = 0;
    const struct ink_unicode_case_info* info = NULL;
    uint32_t conditions = 0;
    if (unicode) {
      info = ink_unicode_case_info(code);
      classes = info->classes;
      if ((classes & INK_CASE_INFO_CONDITIONAL) != 0) {
        conditions = ink_charset_unicode_case_conditions(char_op, tailoring, code);
      }
      if (info->item == 0 && conditions == 0) {
        if (c.len > cap - written) {
          break;
        }
        copy_char(dst + written, src + read, c.len);
        written += c.len;
        read += c.len;
        bits = advance_state(bits, tracked, code, classes);
        continue;
      }
    }

    uint32_t satisfied = INK_CASE_CONDITIONS_ISOLATED;
    if (contexts && conditions != 0) {
      size_t next = read + c.len;
      satisfied = satisfied_conditions(scheme, mapped, limit, conditions, bits, src + next, n - next);
    }

    uint32_t codes[NK_MAX_CASEMAP_LEN];
    size_t count;
    bool same;
    if (mapped != NULL || limited != NULL) {
      // The codes of the charset (with the fallbacks), or SIZE_MAX to keep it.
      count = mapped_case_map(mapped != NULL ? mapped : limited, char_op, tailoring, code, c.code, satisfied, codes);
      same = count == SIZE_MAX || (count == 1 && codes[0] == c.code);
    } else if (
      unicode && info->simple != 0 && char_op != NK_CASEMAP_CAPITALIZE && tailoring != NK_CASEMAP_TAILORING_ASCII_ONLY
    ) {
      // A simple mapping: the code itself or the other code of its pair.
      codes[0] = ink_unicode_case_simple_map(info, char_op, code);
      count = 1;
      same = codes[0] == code;
    } else if (unicode) {
      // The information and the conditions of the code are at hand.
      nk_casemap_op_t code_op =
        char_op == NK_CASEMAP_CAPITALIZE && code >= GEORGIAN_MTAVRULI_FIRST && code <= GEORGIAN_MTAVRULI_LAST
          ? NK_CASEMAP_DOWNCASE
          : char_op;
      count = ink_charset_unicode_case_map_info(code_op, tailoring, code, info, conditions, satisfied, codes);
      same = count == 1 && codes[0] == code;
    } else {
      count = map_code(cs, table, char_op, tailoring, code, satisfied, codes);
      same = count == 1 && codes[0] == code;
    }

    // UTF-8 writes the mapping directly, after its length is known.
    if (scheme == NK_SCHEME_UTF_8 && !same) {
      size_t lens[NK_MAX_CASEMAP_LEN];
      size_t len = 0;
      for (size_t i = 0; i < count; i++) {
        lens[i] = utf_8_code_length(codes[i]);
        if (lens[i] == 0) {
          // The charset maps only to the characters of the scheme; keep the character as it is.
          same = true;
          break;
        }
        len += lens[i];
      }
      if (!same) {
        if (len > cap - written) {
          break;
        }
        for (size_t i = 0; i < count; i++) {
          utf_8_put_code(dst + written, codes[i], lens[i]);
          written += lens[i];
        }
        if (cacheable && char_op == cache_op && conditions == 0) {
          case_map_cache_put(cache, &cache_ready, code, classes, dst + written - len, len);
        }
        modified = true;
        read += c.len;
        bits = advance_state(bits, tracked, code, classes);
        continue;
      }
    }

    // Encode the whole mapping first, so that a character is written entirely or not at all.
    uint8_t buf[NK_MAX_CASEMAP_LEN * NK_SCHEME_MAX_CHAR_LEN];
    size_t len = 0;
    if (!same) {
      for (size_t i = 0; i < count; i++) {
        nk_encode_t e = nk_scheme_encode(scheme, codes[i], buf + len, sizeof(buf) - len);
        if (e.status != NK_ENCODE_OK) {
          // The charset maps only to the characters of the scheme; keep the character as it is.
          same = true;
          break;
        }
        len += e.len;
      }
    }

    if (same) {
      if (c.len > cap - written) {
        break;
      }
      copy_char(dst + written, src + read, c.len);
      written += c.len;
    } else {
      if (len > cap - written) {
        break;
      }
      copy_char(dst + written, buf, len);
      written += len;
      modified = true;
    }
    if (cacheable && char_op == cache_op && conditions == 0) {
      case_map_cache_put(cache, &cache_ready, code, classes, buf, same ? 0 : len);
    }
    read += c.len;
    bits = advance_state(bits, tracked, code, classes);
  }

  state->bits = bits;
  result.read = read;
  result.written = written;
  result.modified = modified;
  return result;
}

static nk_casemap_t case_map_any(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_casemap_op_t op,
  nk_casemap_tailoring_t tailoring,
  nk_casemap_state_t* state,
  const uint8_t* src,
  size_t n,
  uint8_t* dst,
  size_t cap
) {
  nk_casemap_t result = {.read = 0, .written = 0, .error = NK_SUCCESS, .modified = false};
  if (!case_map_tailoring_valid(op, tailoring)) {
    result.error = NK_ERR_INVALID_CASEMAP_TAILORING;
    return result;
  }
  const ink_charset_t* cs = charset_of(enc, m);
  const ink_case_map_table_t* table = case_map_table_of(enc, cs);
  // A mapped charset (the consistent charset of a non-Unicode encoding) maps
  // the case through Unicode: the codes to Unicode, the case mapping of the
  // Unicode charset, and back. A character whose mapping has a character
  // without a code in the charset stays as it is.
  const ink_charset_t* mapped = NULL;
  if (cs->kind == INK_CHARSET_KIND_MAPPED) {
    mapped = cs;
    cs = &ink_charset_unicode;
  }
  // A limited Unicode charset maps the case as a mapped charset whose codes up
  // to the limit are the Unicode characters.
  const ink_charset_t* limited = cs->kind == INK_CHARSET_KIND_UNICODE && INK_CHARSET_UNICODE_IS_LIMITED(cs) ? cs : NULL;
  uint32_t limit = limited != NULL ? limited->max_code : UINT32_MAX;

  nk_casemap_state_t local = {0};
  if (state == NULL) {
    state = &local;
  }

  if (
    table != NULL && table->bytes != NULL && (enc->scheme == NK_SCHEME_SINGLE_BYTE || enc->scheme == NK_SCHEME_US_ASCII)
  ) {
    return case_map_bytes(enc, table, op, tailoring, state, src, n, dst, cap);
  }

  bool unicode = cs->kind == INK_CHARSET_KIND_UNICODE;
  // The contexts matter only for the Unicode charset, and not for the case
  // folding. Keep only the bits of the state that the mapping uses.
  uint32_t tracked = 0;
  if (unicode && op != NK_CASEMAP_FOLD && tailoring != NK_CASEMAP_TAILORING_ASCII_ONLY) {
    if (op != NK_CASEMAP_UPCASE) {
      tracked |= STATE_CASED_BEFORE;
    }
    if (tailoring == NK_CASEMAP_TAILORING_LITHUANIAN) {
      tracked |= STATE_SOFT_DOTTED_BEFORE;
    }
    if (tailoring == NK_CASEMAP_TAILORING_TURKIC) {
      tracked |= STATE_I_BEFORE;
    }
  }
  bool contexts = unicode && op != NK_CASEMAP_FOLD && tailoring != NK_CASEMAP_TAILORING_ASCII_ONLY;
  // ASCII characters map without the charset, unless the Unicode charset has
  // the rules of a language for them.
  bool ascii_fast =
    (nk_scheme_info(enc->scheme)->flags & NK_SCHEME_FLAG_ASCII_COMPATIBLE) != 0 &&
    (mapped == NULL || mapped->ascii_identity) && limit >= 0x7F &&
    (!unicode || tailoring == NK_CASEMAP_TAILORING_NONE || tailoring == NK_CASEMAP_TAILORING_ASCII_ONLY);
  bool unit_ascii_fast = unicode && mapped == NULL &&
                         (enc->scheme == NK_SCHEME_UTF_16LE || enc->scheme == NK_SCHEME_UTF_16BE ||
                          enc->scheme == NK_SCHEME_UTF_32LE || enc->scheme == NK_SCHEME_UTF_32BE) &&
                         (tailoring == NK_CASEMAP_TAILORING_NONE || tailoring == NK_CASEMAP_TAILORING_ASCII_ONLY);
  bool big_endian = enc->scheme == NK_SCHEME_UTF_16BE || enc->scheme == NK_SCHEME_UTF_32BE;
  // A table charset maps no code above its last entry.
  uint32_t last_code = !unicode && table != NULL && table->count > 0 ? table->entries[table->count - 1].code : 0;

  case_map_params_t params = {
    .cs = cs,
    .table = table,
    .mapped = mapped,
    .limited = limited,
    .limit = limit,
    .op = op,
    .tailoring = tailoring,
    .tracked = tracked,
    .unicode = unicode,
    .contexts = contexts,
    .ascii_fast = ascii_fast,
    .unit_ascii_fast = unit_ascii_fast,
    .big_endian = big_endian,
    .last_code = last_code,
  };
  switch (enc->scheme) {
    case NK_SCHEME_UTF_8:
      return tracked == 0 ? case_map_run(NK_SCHEME_UTF_8, true, &params, state, src, n, dst, cap)
                          : case_map_run(NK_SCHEME_UTF_8, false, &params, state, src, n, dst, cap);
    case NK_SCHEME_UTF_16LE:
      return case_map_run(NK_SCHEME_UTF_16LE, false, &params, state, src, n, dst, cap);
    case NK_SCHEME_UTF_16BE:
      return case_map_run(NK_SCHEME_UTF_16BE, false, &params, state, src, n, dst, cap);
    case NK_SCHEME_UTF_32LE:
      return case_map_run(NK_SCHEME_UTF_32LE, false, &params, state, src, n, dst, cap);
    case NK_SCHEME_UTF_32BE:
      return case_map_run(NK_SCHEME_UTF_32BE, false, &params, state, src, n, dst, cap);
    default:
      return case_map_run(enc->scheme, false, &params, state, src, n, dst, cap);
  }
}

nk_casemap_t nk_encoding_case_map(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_casemap_op_t op,
  nk_casemap_tailoring_t tailoring,
  nk_casemap_state_t* state,
  const uint8_t* src,
  size_t n,
  uint8_t* dst,
  size_t cap
) {
  nk_casemap_t result = case_map_any(enc, m, op, tailoring, state, src, n, dst, cap);
  // The mapping stops without an error only when the next character does not
  // fit in `dst`; when not even the first one fits, the caller must know that
  // a larger buffer is needed.
  if (result.error == NK_SUCCESS && result.read == 0 && n > 0) {
    result.no_room = true;
  }
  return result;
}

size_t nk_encoding_case_map_bound(const nk_encoding_t* enc, nk_casemap_op_t op, size_t n) {
  (void)op;
  // A character of k bytes maps to at most NK_MAX_CASEMAP_LEN characters of at
  // most k bytes each in the implemented schemes, except that an ASCII
  // character may map to a 2-byte one in UTF-8 (`i` to `İ` with :turkic).
  // A mapped charset maps through Unicode, to at most NK_MAX_CASEMAP_LEN
  // characters of the charset, each of up to the longest character of the
  // scheme (in GB18030, the 1-byte `i` maps to the 4-byte `İ` with :turkic).
  if (enc->consistent_charset->kind == INK_CHARSET_KIND_MAPPED) {
    return n * NK_MAX_CASEMAP_LEN * nk_scheme_info(enc->scheme)->max_len;
  }
  if (enc->consistent_charset->kind == INK_CHARSET_KIND_UNICODE) {
    return n * NK_MAX_CASEMAP_LEN;
  }
  return n * 2;
}

// ============================================================================
//
// Classes of case folding
//
// ============================================================================

// The largest class: the codes folding to one sequence (e.g. s, S and U+017F
// to "s"; or ß and U+1E9E to "ss"). With the prefix items of
// `nk_encoding_unfold`, the items are a few more.
#define FOLD_CLASS_CAP 32

typedef struct {
  const nk_encoding_t* enc;
  nk_charset_mode_t mode;
  nk_case_fold_t case_fold;
  nk_fold_class_callback_t callback;
  void* user_data;
} fold_class_context_t;

static nk_error_t fold_class_visit(uint32_t code, const uint32_t* folded, size_t folded_len, void* user_data) {
  fold_class_context_t* ctx = (fold_class_context_t*)user_data;
  nk_unfold_item_t items[FOLD_CLASS_CAP];
  size_t total = nk_encoding_unfold(ctx->enc, ctx->mode, ctx->case_fold, folded, folded_len, items, FOLD_CLASS_CAP);
  if (total > FOLD_CLASS_CAP) {
    return NK_ERR_INTERNAL_ERROR;
  }

  uint32_t codes[FOLD_CLASS_CAP];
  size_t count = 0;
  for (size_t i = 0; i < total; i++) {
    if (items[i].folded_len != folded_len) {
      continue;
    }
    // Insertion sort (the classes are small).
    size_t j = count++;
    while (j > 0 && codes[j - 1] > items[i].code) {
      codes[j] = codes[j - 1];
      j--;
    }
    codes[j] = items[i].code;
  }

  // Visit each class once: from its smallest code.
  if (count == 0 || codes[0] != code) {
    return NK_SUCCESS;
  }
  return ctx->callback(folded, folded_len, codes, count, ctx->user_data);
}

nk_error_t nk_encoding_each_fold_class(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_case_fold_t case_fold,
  nk_fold_class_callback_t callback,
  void* user_data
) {
  fold_class_context_t ctx =
    {.enc = enc, .mode = m, .case_fold = case_fold, .callback = callback, .user_data = user_data};
  return nk_encoding_each_fold(enc, m, case_fold, fold_class_visit, &ctx);
}
