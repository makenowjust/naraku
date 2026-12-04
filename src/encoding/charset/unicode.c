#include <naraku/internal/charset.h>

#include <string.h>  // for memcpy

#define FOLD (1 << 0)
#define FOLD_FULL (1 << 1)
#define LOWER (1 << 2)
#define TITLE (1 << 3)
#define UPPER (1 << 4)

#define SPECIAL_FOLD_FULL (1 << 5)
#define SPECIAL_SWAP (1 << 6)
#define SPECIAL_TITLE (1 << 7)
#define SPECIAL_UPPER (1 << 8)
#define SPECIAL_UPPER_TITLE (1 << 9)

#define SET_SPECIAL_INDEX(index) (index << 10)
#define SPECIAL_INDEX(flags) (flags >> 10)

#define UNICODE_SPECIAL_LENGTH_SHIFT 21
#define UNICODE_SPECIAL_CODE_MASK ((1 << UNICODE_SPECIAL_LENGTH_SHIFT) - 1)
#define UNICODE_SPECIAL_LENGTH(code) ((code) >> UNICODE_SPECIAL_LENGTH_SHIFT)
#define UNICODE_SPECIAL_CODE(code) ((code) & UNICODE_SPECIAL_CODE_MASK)

#include "generated/char_prop_range_unicode.gen.h"

struct unicode_fold_item {
  uint32_t from_code;
  uint32_t to_type_flags;
  uint32_t to_codes[NK_MAX_FOLD_LEN];
};

struct unicode_unfold2_entry {
  uint32_t code1;
  uint32_t code2;
  uint32_t index;
};

struct unicode_unfold3_entry {
  uint32_t code1;
  uint32_t code2;
  uint32_t code3;
  uint32_t index;
};

struct unicode_case_map_item {
  uint32_t from_code;
  uint32_t type_flags;
  uint32_t to_code;
};

#define F FOLD
#define FF FOLD_FULL
#define L LOWER
#define T TITLE
#define U UPPER
#define SFF SPECIAL_FOLD_FULL
#define SS SPECIAL_SWAP
#define ST SPECIAL_TITLE
#define SU SPECIAL_UPPER
#define SUT SPECIAL_UPPER_TITLE
#define SI(index) SET_SPECIAL_INDEX(index)

struct unicode_case_context_range {
  uint32_t from;
  uint32_t to;
  uint8_t classes;
};

enum {
  CASE_LANGUAGE_LITHUANIAN,
  CASE_LANGUAGE_NONE,
  CASE_LANGUAGE_TURKIC,
};

struct unicode_simple_case_map {
  uint32_t code;
  uint8_t kind;  // 0: lower, 1: title, 2: upper
  uint32_t to;
};

struct unicode_conditional_case_map {
  uint32_t code;
  uint8_t language;
  uint8_t condition;
  uint8_t lower_len;
  uint8_t title_len;
  uint8_t upper_len;
  uint32_t lower[NK_MAX_CASEMAP_LEN];
  uint32_t title[NK_MAX_CASEMAP_LEN];
  uint32_t upper[NK_MAX_CASEMAP_LEN];
};

#include "../generated/case_info_unicode.gen.h"
#include "generated/case_map_unicode.gen.h"

#undef F
#undef FF
#undef L
#undef T
#undef U
#undef SFF
#undef SS
#undef ST
#undef SU
#undef SUT

// The information of a code: one lookup of a three-stage table.
static inline const struct ink_unicode_case_info* unicode_case_info(uint32_t code) {
  return ink_unicode_case_info(code);
}

static inline const struct unicode_fold_item* unicode_fold_item_of(const struct ink_unicode_case_info* info) {
  return info->item != 0 && (info->item & INK_UNICODE_CASE_INFO_CASE_MAP_ITEM) == 0
           ? &UNICODE_FOLD_ITEMS[info->item - 1]
           : NULL;
}

static inline const struct unicode_case_map_item* unicode_case_map_item_of(const struct ink_unicode_case_info* info) {
  return (info->item & INK_UNICODE_CASE_INFO_CASE_MAP_ITEM) != 0
           ? &UNICODE_CASE_MAP_ITEMS[(info->item & ~INK_UNICODE_CASE_INFO_CASE_MAP_ITEM) - 1]
           : NULL;
}

static const struct unicode_fold_item* unicode_fold_item_lookup(uint32_t code) {
  return unicode_fold_item_of(unicode_case_info(code));
}

#define UNICODE_UNFOLD_NOT_FOUND ((uint32_t)(-1))

static uint32_t unicode_unfold1_lookup(uint32_t code1) {
  uint32_t index = code1 < 0x110000 ? unicode_unfold1_index(code1) : 0;
  return index == 0 ? UNICODE_UNFOLD_NOT_FOUND : index - 1;
}

static uint32_t unicode_unfold2_lookup(uint32_t code1, uint32_t code2) {
  size_t lo = 0;
  size_t hi = sizeof(UNICODE_UNFOLD2) / sizeof(UNICODE_UNFOLD2[0]);
  while (lo < hi) {
    size_t mid = lo + (hi - lo) / 2;
    const struct unicode_unfold2_entry* e = &UNICODE_UNFOLD2[mid];
    if (e->code1 < code1 || (e->code1 == code1 && e->code2 < code2)) {
      lo = mid + 1;
    } else if (e->code1 == code1 && e->code2 == code2) {
      return e->index;
    } else {
      hi = mid;
    }
  }
  return UNICODE_UNFOLD_NOT_FOUND;
}

static uint32_t unicode_unfold3_lookup(uint32_t code1, uint32_t code2, uint32_t code3) {
  size_t lo = 0;
  size_t hi = sizeof(UNICODE_UNFOLD3) / sizeof(UNICODE_UNFOLD3[0]);
  while (lo < hi) {
    size_t mid = lo + (hi - lo) / 2;
    const struct unicode_unfold3_entry* e = &UNICODE_UNFOLD3[mid];
    int cmp = e->code1 != code1   ? (e->code1 < code1 ? -1 : 1)
              : e->code2 != code2 ? (e->code2 < code2 ? -1 : 1)
              : e->code3 != code3 ? (e->code3 < code3 ? -1 : 1)
                                  : 0;
    if (cmp < 0) {
      lo = mid + 1;
    } else if (cmp == 0) {
      return e->index;
    } else {
      hi = mid;
    }
  }
  return UNICODE_UNFOLD_NOT_FOUND;
}

size_t ink_charset_unicode_fold(nk_case_fold_t case_fold, uint32_t code, uint32_t* out_folded_codes) {
  const struct unicode_fold_item* item = unicode_fold_item_lookup(code);
  if (item == NULL) {
    out_folded_codes[0] = code;
    return 1;
  }

  uint32_t type_flags = 0;
  if (case_fold.mode == NK_CASE_FOLD_MODE_SIMPLE) {
    type_flags |= FOLD;
  } else {
    type_flags |= FOLD_FULL;
  }

  if (case_fold.locale == NK_CASE_FOLD_LOCALE_TURKIC) {
    if (code == 0x0049) {            // LATIN CAPITAL LETTER I
      out_folded_codes[0] = 0x0131;  // LATIN SMALL LETTER DOTLESS I
      return 1;
    }

    if (code == 0x0130) {            // LATIN CAPITAL LETTER I WITH DOT ABOVE
      out_folded_codes[0] = 0x0069;  // LATIN SMALL LETTER I
      return 1;
    }
  }

  if ((type_flags & item->to_type_flags) != 0) {
    for (size_t i = 0; i < NK_MAX_FOLD_LEN; i++) {
      if (item->to_codes[i] == 0) {
        return i;
      }
      out_folded_codes[i] = item->to_codes[i];
    }
    return NK_MAX_FOLD_LEN;
  }

  if ((type_flags & FOLD_FULL) != 0 && (item->to_type_flags & SPECIAL_FOLD_FULL) != 0) {
    size_t special_index = SPECIAL_INDEX(item->to_type_flags);
    size_t len = UNICODE_SPECIAL_LENGTH(UNICODE_SPECIALS[special_index]);
    for (size_t i = 0; i < len; i++) {
      out_folded_codes[i] = UNICODE_SPECIAL_CODE(UNICODE_SPECIALS[special_index + i]);
    }
    return len;
  }

  out_folded_codes[0] = code;
  return 1;
}

// Writes an item if there is room, and returns the new number of the items.
static inline size_t
unfold_item_add(nk_unfold_item_t* out_items, size_t cap, size_t n, size_t folded_len, uint32_t code) {
  if (n < cap) {
    out_items[n].folded_len = folded_len;
    out_items[n].code = code;
  }
  return n + 1;
}

static size_t unicode_unfold_all(
  nk_case_fold_t case_fold,
  const uint32_t* folded_codes,
  size_t folded_codes_len,
  nk_unfold_item_t* out_unfold_items,
  size_t cap,
  size_t min_len
) {
  uint32_t type_flags = 0;
  if (case_fold.mode == NK_CASE_FOLD_MODE_SIMPLE) {
    type_flags |= FOLD;
  } else {
    type_flags |= FOLD_FULL;
  }

  size_t unfold_items_len = 0;

  if (min_len <= 1 && case_fold.locale == NK_CASE_FOLD_LOCALE_TURKIC) {
    if (folded_codes[0] == 0x0131) {  // LATIN SMALL LETTER DOTLESS I
      unfold_items_len = unfold_item_add(out_unfold_items, cap, unfold_items_len, 1, 0x0049);  // LATIN CAPITAL LETTER I
    }

    if (folded_codes[0] == 0x0069) {  // LATIN SMALL LETTER I
      unfold_items_len =
        unfold_item_add(out_unfold_items, cap, unfold_items_len, 1, 0x0130);  // LATIN CAPITAL LETTER I WITH DOT ABOVE
    }
  }

  uint32_t unfold_index = min_len <= 1 ? unicode_unfold1_lookup(folded_codes[0]) : UNICODE_UNFOLD_NOT_FOUND;
  if (unfold_index != UNICODE_UNFOLD_NOT_FOUND) {
    size_t len = UNICODE_UNFOLD_INDEX_COUNT(UNICODE_UNFOLD_INDICES[unfold_index]);
    for (size_t i = 0; i < len; i++) {
      uint32_t fold_index = UNICODE_UNFOLD_INDEX(UNICODE_UNFOLD_INDICES[unfold_index + i]);
      const struct unicode_fold_item* fold_item = &UNICODE_FOLD_ITEMS[fold_index];
      if (
        case_fold.locale == NK_CASE_FOLD_LOCALE_TURKIC &&
        (fold_item->from_code == 0x0049 || fold_item->from_code == 0x0130)
      ) {
        continue;
      }

      if ((type_flags & fold_item->to_type_flags) != 0) {
        unfold_items_len = unfold_item_add(out_unfold_items, cap, unfold_items_len, 1, fold_item->from_code);
      }

      if ((type_flags & FOLD_FULL) != 0 && (fold_item->to_type_flags & SPECIAL_FOLD_FULL) != 0) {
        unfold_items_len = unfold_item_add(out_unfold_items, cap, unfold_items_len, 1, fold_item->from_code);
      }
    }
  }

  if ((type_flags & FOLD_FULL) == 0 || folded_codes_len < 2) {
    return unfold_items_len;
  }

  // Most codes are not the first code of a multi-code folding (one lookup).
  uint8_t head_classes = unicode_case_info(folded_codes[0])->classes;
  unfold_index = min_len <= 2 && (head_classes & INK_CASE_INFO_UNFOLD2_HEAD) != 0
                   ? unicode_unfold2_lookup(folded_codes[0], folded_codes[1])
                   : UNICODE_UNFOLD_NOT_FOUND;
  if (unfold_index != UNICODE_UNFOLD_NOT_FOUND) {
    size_t len = UNICODE_UNFOLD_INDEX_COUNT(UNICODE_UNFOLD_INDICES[unfold_index]);
    for (size_t i = 0; i < len; i++) {
      uint32_t fold_index = UNICODE_UNFOLD_INDEX(UNICODE_UNFOLD_INDICES[unfold_index + i]);
      const struct unicode_fold_item* fold_item = &UNICODE_FOLD_ITEMS[fold_index];
      if (
        case_fold.locale == NK_CASE_FOLD_LOCALE_TURKIC &&
        (fold_item->from_code == 0x0049 || fold_item->from_code == 0x0130)
      ) {
        continue;
      }

      if ((type_flags & fold_item->to_type_flags) != 0) {
        unfold_items_len = unfold_item_add(out_unfold_items, cap, unfold_items_len, 2, fold_item->from_code);
      }

      if ((type_flags & FOLD_FULL) != 0 && (fold_item->to_type_flags & SPECIAL_FOLD_FULL) != 0) {
        unfold_items_len = unfold_item_add(out_unfold_items, cap, unfold_items_len, 2, fold_item->from_code);
      }
    }
  }

  if (folded_codes_len < 3) {
    return unfold_items_len;
  }

  unfold_index = (head_classes & INK_CASE_INFO_UNFOLD3_HEAD) != 0
                   ? unicode_unfold3_lookup(folded_codes[0], folded_codes[1], folded_codes[2])
                   : UNICODE_UNFOLD_NOT_FOUND;
  if (unfold_index != UNICODE_UNFOLD_NOT_FOUND) {
    size_t len = UNICODE_UNFOLD_INDEX_COUNT(UNICODE_UNFOLD_INDICES[unfold_index]);
    for (size_t i = 0; i < len; i++) {
      uint32_t fold_index = UNICODE_UNFOLD_INDEX(UNICODE_UNFOLD_INDICES[unfold_index + i]);
      const struct unicode_fold_item* fold_item = &UNICODE_FOLD_ITEMS[fold_index];
      if (
        case_fold.locale == NK_CASE_FOLD_LOCALE_TURKIC &&
        (fold_item->from_code == 0x0049 || fold_item->from_code == 0x0130)
      ) {
        continue;
      }

      if ((type_flags & fold_item->to_type_flags) != 0) {
        unfold_items_len = unfold_item_add(out_unfold_items, cap, unfold_items_len, 3, fold_item->from_code);
      }

      if ((type_flags & FOLD_FULL) != 0 && (fold_item->to_type_flags & SPECIAL_FOLD_FULL) != 0) {
        unfold_items_len = unfold_item_add(out_unfold_items, cap, unfold_items_len, 3, fold_item->from_code);
      }
    }
  }

  return unfold_items_len;
}

nk_error_t ink_charset_unicode_each_fold(nk_case_fold_t case_fold, nk_fold_callback_t callback, void* user_data) {
  uint32_t type_flags = 0;
  if (case_fold.mode == NK_CASE_FOLD_MODE_SIMPLE) {
    type_flags |= FOLD;
  } else {
    type_flags |= FOLD_FULL;
  }

  for (size_t i = 0; i < sizeof(UNICODE_FOLD_ITEMS) / sizeof(struct unicode_fold_item); i++) {
    const struct unicode_fold_item* item = &UNICODE_FOLD_ITEMS[i];

    if (item->from_code == 0x0049 && case_fold.locale == NK_CASE_FOLD_LOCALE_TURKIC) {  // LATIN CAPITAL
                                                                                        // LETTER I
      uint32_t folded_code = 0x0131;                                                    // LATIN SMALL LETTER DOTLESS I
      nk_error_t err = callback(item->from_code, &folded_code, 1, user_data);
      if (err != 0) {
        return err;
      }
      continue;
    }

    if (item->from_code == 0x0130 && case_fold.locale == NK_CASE_FOLD_LOCALE_TURKIC) {  // LATIN CAPITAL
                                                                                        // LETTER I WITH DOT
                                                                                        // ABOVE
      uint32_t folded_code = 0x0069;                                                    // LATIN SMALL LETTER I
      nk_error_t err = callback(item->from_code, &folded_code, 1, user_data);
      if (err != 0) {
        return err;
      }
      continue;
    }

    if ((type_flags & item->to_type_flags) != 0) {
      size_t folded_codes_len = 0;
      for (size_t j = 0; j < NK_MAX_FOLD_LEN; j++) {
        if (item->to_codes[j] == 0) {
          break;
        }
        folded_codes_len++;
      }
      nk_error_t err = callback(item->from_code, item->to_codes, folded_codes_len, user_data);
      if (err != 0) {
        return err;
      }
      continue;
    }

    if ((type_flags & FOLD_FULL) != 0 && (item->to_type_flags & SPECIAL_FOLD_FULL) != 0) {
      size_t special_index = SPECIAL_INDEX(item->to_type_flags);
      size_t len = UNICODE_SPECIAL_LENGTH(UNICODE_SPECIALS[special_index]);
      uint32_t folded_codes[NK_MAX_FOLD_LEN];
      for (size_t j = 0; j < len; j++) {
        folded_codes[j] = UNICODE_SPECIAL_CODE(UNICODE_SPECIALS[special_index + j]);
      }
      nk_error_t err = callback(item->from_code, folded_codes, len, user_data);
      if (err != 0) {
        return err;
      }
    }
  }

  return NK_SUCCESS;
}

size_t ink_charset_unicode_unfold(
  nk_case_fold_t case_fold,
  const uint32_t* codes,
  size_t len,
  nk_unfold_item_t* out_items,
  size_t cap,
  bool exact
) {
  return unicode_unfold_all(case_fold, codes, len, out_items, cap, exact ? len : 1);
}

bool ink_charset_unicode_starts_constant_by_rule(uint32_t code) {
  // ASCII: the uppercase letters (the others neither are uppercase nor fold).
  if (code < 0x80) {
    return code - 'A' < 26;
  }
  // Most codes are not cased (neither uppercase nor lowercase) and do not
  // fold (one lookup).
  const struct ink_unicode_case_info* info = unicode_case_info(code);
  const struct unicode_fold_item* fold = unicode_fold_item_of(info);
  if ((info->classes & INK_CASE_CONTEXT_CASED) == 0 && fold == NULL) {
    return false;
  }
  if (ink_charset_unicode_has_ctype(code, NK_CHAR_PROP_UPPER)) {
    return true;
  }
  if (fold == NULL || ink_charset_unicode_has_ctype(code, NK_CHAR_PROP_LOWER)) {
    return false;
  }
  uint32_t folded[NK_MAX_FOLD_LEN];
  size_t n = ink_charset_unicode_fold(nk_case_fold_default(), code, folded);
  return n != 1 || folded[0] != code;
}

nk_prop_kind_t ink_charset_unicode_prop_kind(nk_char_prop_t char_prop) {
  return char_prop <= NK_MAX_CHAR_PROP ? NK_PROP_STATIC : NK_PROP_UNSUPPORTED;
}

// The simple mapping (UnicodeData.txt) of a code for `op`, one code.
static uint32_t simple_case_map_code(int kind, uint32_t code) {
  size_t lo = 0;
  size_t hi = sizeof(UNICODE_SIMPLE_CASE_MAPS) / sizeof(UNICODE_SIMPLE_CASE_MAPS[0]);
  while (lo < hi) {
    size_t mid = lo + (hi - lo) / 2;
    const struct unicode_simple_case_map* e = &UNICODE_SIMPLE_CASE_MAPS[mid];
    if (e->code < code || (e->code == code && e->kind < kind)) {
      lo = mid + 1;
    } else if (e->code == code && e->kind == kind) {
      return e->to;
    } else {
      hi = mid;
    }
  }
  return UINT32_MAX;
}

static size_t simple_case_map_kind(int kind, uint32_t code, uint32_t* out_codes) {
  out_codes[0] = code;
  uint32_t to = simple_case_map_code(kind, code);
  if (to != UINT32_MAX) {
    out_codes[0] = to;
    return 1;
  }
  // Otherwise the simple mapping is the full one when it is one code.
  static const nk_casemap_op_t OPS[] = {NK_CASEMAP_DOWNCASE, NK_CASEMAP_CAPITALIZE, NK_CASEMAP_UPCASE};
  uint32_t full[NK_MAX_CASEMAP_LEN];
  size_t len = ink_charset_unicode_case_map(
    OPS[kind],
    NK_CASEMAP_TAILORING_NONE,
    code,
    INK_CASE_CONDITION_BIT(INK_CASE_CONDITION_NONE),
    full
  );
  if (len == 1) {
    out_codes[0] = full[0];
  }
  return 1;
}

size_t ink_charset_unicode_case_map_simple(nk_casemap_op_t op, uint32_t code, uint32_t* out_codes) {
  switch (op) {
    case NK_CASEMAP_DOWNCASE:
      return simple_case_map_kind(0, code, out_codes);
    case NK_CASEMAP_CAPITALIZE:
      return simple_case_map_kind(1, code, out_codes);
    case NK_CASEMAP_UPCASE:
      return simple_case_map_kind(2, code, out_codes);
    case NK_CASEMAP_SWAPCASE:
    {
      // Down when the code has a lowercase other than itself, up otherwise.
      simple_case_map_kind(0, code, out_codes);
      if (out_codes[0] != code) {
        return 1;
      }
      return simple_case_map_kind(2, code, out_codes);
    }
    case NK_CASEMAP_FOLD:
    {
      nk_case_fold_t simple = {NK_CASE_FOLD_MODE_SIMPLE, NK_CASE_FOLD_LOCALE_NONE};
      return ink_charset_unicode_fold(simple, code, out_codes);
    }
  }
  out_codes[0] = code;
  return 1;
}

nk_error_t ink_charset_unicode_prop_ranges(nk_char_prop_t char_prop, nk_ranges_t* out_ranges) {
  if (char_prop > NK_MAX_CHAR_PROP) {
    return NK_ERR_UNSUPPORTED_CHAR_PROPERTY;
  }

  out_ranges->len = (size_t)UNICODE_CHAR_PROP_RANGES[char_prop][0];
  out_ranges->intervals = &UNICODE_CHAR_PROP_RANGES[char_prop][1];
  return NK_SUCCESS;
}

// ============================================================================
//
// Case mapping
//
// ============================================================================

// The special mappings an operation uses, and the ordinary mappings it uses.
static void case_map_types(nk_casemap_op_t op, uint32_t* out_specials, uint32_t* out_ordinary) {
  switch (op) {
    case NK_CASEMAP_UPCASE:
      *out_specials = SPECIAL_UPPER | SPECIAL_UPPER_TITLE;
      *out_ordinary = UPPER;
      return;
    case NK_CASEMAP_DOWNCASE:
      *out_specials = 0;
      *out_ordinary = LOWER;
      return;
    case NK_CASEMAP_CAPITALIZE:
      *out_specials = SPECIAL_TITLE | SPECIAL_UPPER_TITLE;
      *out_ordinary = TITLE;
      return;
    case NK_CASEMAP_SWAPCASE:
      *out_specials = SPECIAL_SWAP | SPECIAL_UPPER | SPECIAL_UPPER_TITLE;
      *out_ordinary = LOWER | UPPER;
      return;
    case NK_CASEMAP_FOLD:
      *out_specials = SPECIAL_FOLD_FULL;
      *out_ordinary = FOLD_FULL;
      return;
  }
  *out_specials = 0;
  *out_ordinary = 0;
}

// Finds the special mapping of a type in `wanted` among the specials of
// `type_flags`. The specials are stored in the order of their flags.
static size_t case_map_special(uint32_t type_flags, uint32_t wanted, uint32_t* out_codes) {
  static const uint32_t SPECIAL_ORDER[] = {
    SPECIAL_FOLD_FULL,
    SPECIAL_SWAP,
    SPECIAL_TITLE,
    SPECIAL_UPPER,
    SPECIAL_UPPER_TITLE,
  };

  size_t index = SPECIAL_INDEX(type_flags);
  for (size_t i = 0; i < sizeof(SPECIAL_ORDER) / sizeof(SPECIAL_ORDER[0]); i++) {
    if ((type_flags & SPECIAL_ORDER[i]) == 0) {
      continue;
    }

    size_t len = UNICODE_SPECIAL_LENGTH(UNICODE_SPECIALS[index]);
    if ((wanted & SPECIAL_ORDER[i]) != 0) {
      for (size_t k = 0; k < len; k++) {
        out_codes[k] = UNICODE_SPECIAL_CODE(UNICODE_SPECIALS[index + k]);
      }
      return len;
    }
    index += len;
  }
  return 0;
}

#define LATIN_CAPITAL_I_WITH_DOT_ABOVE 0x0130
#define LATIN_SMALL_DOTLESS_I 0x0131
#define COMBINING_DOT_ABOVE 0x0307

uint8_t ink_charset_unicode_case_context_classes(uint32_t code) {
  return unicode_case_info(code)->classes;
}

// The conditional mappings are for a few codes between U+0049 (I) and U+03A3 (Σ).
#define CONDITIONAL_CASE_MAP_COUNT (sizeof(UNICODE_CONDITIONAL_CASE_MAPS) / sizeof(UNICODE_CONDITIONAL_CASE_MAPS[0]))

static bool conditional_language_applies(uint8_t language, nk_casemap_tailoring_t tailoring) {
  switch (language) {
    case CASE_LANGUAGE_NONE:
      return true;
    case CASE_LANGUAGE_LITHUANIAN:
      return tailoring == NK_CASEMAP_TAILORING_LITHUANIAN;
    case CASE_LANGUAGE_TURKIC:
      return tailoring == NK_CASEMAP_TAILORING_TURKIC;
  }
  return false;
}

uint32_t ink_charset_unicode_case_conditions(nk_casemap_op_t op, nk_casemap_tailoring_t tailoring, uint32_t code) {
  if (op == NK_CASEMAP_FOLD || tailoring == NK_CASEMAP_TAILORING_ASCII_ONLY || code < 0x0049 || code > 0x03A3) {
    return 0;
  }
  uint32_t conditions = 0;
  for (size_t i = 0; i < CONDITIONAL_CASE_MAP_COUNT; i++) {
    const struct unicode_conditional_case_map* e = &UNICODE_CONDITIONAL_CASE_MAPS[i];
    if (e->code == code && conditional_language_applies(e->language, tailoring)) {
      conditions |= INK_CASE_CONDITION_BIT(e->condition);
    }
  }
  return conditions;
}

// Applies the first conditional mapping of `code` whose language is in
// `options` and whose condition is in `satisfied`. Returns the number of the
// codes (may be 0: the mapping removes the code), or -1 if none applies.
static int conditional_case_map(
  nk_casemap_op_t op,
  nk_casemap_tailoring_t tailoring,
  uint32_t code,
  uint32_t satisfied,
  uint32_t* out_codes
) {
  for (size_t i = 0; i < CONDITIONAL_CASE_MAP_COUNT; i++) {
    const struct unicode_conditional_case_map* e = &UNICODE_CONDITIONAL_CASE_MAPS[i];
    if (
      e->code != code || !conditional_language_applies(e->language, tailoring) ||
      (satisfied & INK_CASE_CONDITION_BIT(e->condition)) == 0
    ) {
      continue;
    }

    const uint32_t* to;
    size_t len;
    switch (op) {
      case NK_CASEMAP_DOWNCASE:
        to = e->lower;
        len = e->lower_len;
        break;
      case NK_CASEMAP_CAPITALIZE:
        to = e->title;
        len = e->title_len;
        break;
      case NK_CASEMAP_UPCASE:
        to = e->upper;
        len = e->upper_len;
        break;
      case NK_CASEMAP_SWAPCASE:
        // An uppercase code (whose lowercase is not itself) goes down; the others go up.
        if (e->lower_len != 1 || e->lower[0] != code) {
          to = e->lower;
          len = e->lower_len;
        } else {
          to = e->upper;
          len = e->upper_len;
        }
        break;
      default:
        return -1;
    }
    memcpy(out_codes, to, len * sizeof(uint32_t));
    return (int)len;
  }
  return -1;
}

size_t ink_charset_unicode_case_map(
  nk_casemap_op_t op,
  nk_casemap_tailoring_t tailoring,
  uint32_t code,
  uint32_t satisfied,
  uint32_t* out_codes
) {
  return ink_charset_unicode_case_map_info(
    op,
    tailoring,
    code,
    unicode_case_info(code),
    ink_charset_unicode_case_conditions(op, tailoring, code),
    satisfied,
    out_codes
  );
}

size_t ink_charset_unicode_case_map_info(
  nk_casemap_op_t op,
  nk_casemap_tailoring_t tailoring,
  uint32_t code,
  const struct ink_unicode_case_info* info,
  uint32_t conditions,
  uint32_t satisfied,
  uint32_t* out_codes
) {
  bool turkic = tailoring == NK_CASEMAP_TAILORING_TURKIC;
  bool up = op == NK_CASEMAP_UPCASE || op == NK_CASEMAP_CAPITALIZE || op == NK_CASEMAP_SWAPCASE;
  bool down = op == NK_CASEMAP_DOWNCASE || op == NK_CASEMAP_FOLD || op == NK_CASEMAP_SWAPCASE;

  out_codes[0] = code;

  // The mappings of SpecialCasing.txt with a condition or a language (the
  // Unicode Standard, 3.13), first.
  if (conditions != 0) {
    int len = conditional_case_map(op, tailoring, code, satisfied, out_codes);
    if (len >= 0) {
      return (size_t)len;
    }
  }

  // ASCII comes first (also with `NK_CASEMAP_ASCII_ONLY`).
  if (code <= 'z') {
    if (code >= 'a' && up) {
      out_codes[0] = code - ('a' - 'A');
    } else if (code >= 'A' && code <= 'Z' && down) {
      // The Turkic case folding (CaseFolding.txt, status T).
      out_codes[0] = turkic && op == NK_CASEMAP_FOLD && code == 'I' ? LATIN_SMALL_DOTLESS_I : code + ('a' - 'A');
    }
    return 1;
  }

  // U+00B5 (MICRO SIGN) is the lowest non-ASCII code that changes.
  if (tailoring == NK_CASEMAP_TAILORING_ASCII_ONLY || code < 0x00B5) {
    return 1;
  }

  if (code == LATIN_CAPITAL_I_WITH_DOT_ABOVE) {
    if (!down) {
      return 1;
    }
    out_codes[0] = 'i';
    if (turkic) {
      return 1;
    }
    out_codes[1] = COMBINING_DOT_ABOVE;  // make the dot above explicit
    return 2;
  }

  if (code == LATIN_SMALL_DOTLESS_I) {
    // Not involved in case folding.
    if (up) {
      out_codes[0] = 'I';
    }
    return 1;
  }

  uint32_t specials;
  uint32_t ordinary;
  case_map_types(op, &specials, &ordinary);

  const struct unicode_fold_item* fold_item = unicode_fold_item_of(info);
  if (fold_item != NULL) {
    size_t len =
      (fold_item->to_type_flags & specials) != 0 ? case_map_special(fold_item->to_type_flags, specials, out_codes) : 0;
    if (len > 0) {
      return len;
    }
    if ((fold_item->to_type_flags & ordinary) != 0) {
      for (len = 0; len < NK_MAX_FOLD_LEN && fold_item->to_codes[len] != 0; len++) {
        out_codes[len] = fold_item->to_codes[len];
      }
      return len;
    }
    return 1;
  }

  const struct unicode_case_map_item* item = unicode_case_map_item_of(info);
  if (item != NULL) {
    size_t len = (item->type_flags & specials) != 0 ? case_map_special(item->type_flags, specials, out_codes) : 0;
    if (len > 0) {
      return len;
    }
    if ((item->type_flags & ordinary) != 0) {
      out_codes[0] = item->to_code;
    }
  }
  return 1;
}
