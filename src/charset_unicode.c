#include <naraku_charset_internal.h>

#include <string.h>  // for strncmp in the generated tables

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

#include ".gen/cprop_range_unicode.gen.h"

struct unicode_fold_item {
  uint32_t from_code;
  uint32_t to_type_flags;
  uint32_t to_codes[NK_MAX_FOLD_LEN];
};

struct unicode_case_map_item {
  uint32_t from_code;
  uint32_t type_flags;
  uint32_t to_code;
};

struct unicode_table_entry {
  int16_t name;
  uint16_t index;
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

#include ".gen/case_map_unicode.gen.h"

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

static struct unicode_fold_item* unicode_fold_item_lookup(uint32_t code) {
  uint8_t bytes[3];
  bytes[0] = (code >> 16) & 0xFF;
  bytes[1] = (code >> 8) & 0xFF;
  bytes[2] = code & 0xFF;
  const struct unicode_table_entry* entry = unicode_fold_table_lookup((const char*)bytes, 3);
  if (entry == NULL) {
    return NULL;
  }

  return (struct unicode_fold_item*)(UNICODE_FOLD_ITEMS + entry->index);
}

#define UNICODE_UNFOLD_NOT_FOUND ((uint32_t)(-1))

static uint32_t unicode_unfold1_lookup(uint32_t code1) {
  uint8_t bytes[3];
  bytes[0] = (code1 >> 16) & 0xFF;
  bytes[1] = (code1 >> 8) & 0xFF;
  bytes[2] = code1 & 0xFF;
  const struct unicode_table_entry* entry = unicode_unfold1_table_lookup((const char*)bytes, 3);
  if (entry == NULL) {
    return UNICODE_UNFOLD_NOT_FOUND;
  }
  return entry->index;
}

static uint32_t unicode_unfold2_lookup(uint32_t code1, uint32_t code2) {
  uint8_t bytes[6];
  bytes[0] = (code1 >> 16) & 0xFF;
  bytes[1] = (code1 >> 8) & 0xFF;
  bytes[2] = code1 & 0xFF;
  bytes[3] = (code2 >> 16) & 0xFF;
  bytes[4] = (code2 >> 8) & 0xFF;
  bytes[5] = code2 & 0xFF;
  const struct unicode_table_entry* entry = unicode_unfold2_table_lookup((const char*)bytes, 6);
  if (entry == NULL) {
    return UNICODE_UNFOLD_NOT_FOUND;
  }
  return entry->index;
}

static uint32_t unicode_unfold3_lookup(uint32_t code1, uint32_t code2, uint32_t code3) {
  uint8_t bytes[9];
  bytes[0] = (code1 >> 16) & 0xFF;
  bytes[1] = (code1 >> 8) & 0xFF;
  bytes[2] = code1 & 0xFF;
  bytes[3] = (code2 >> 16) & 0xFF;
  bytes[4] = (code2 >> 8) & 0xFF;
  bytes[5] = code2 & 0xFF;
  bytes[6] = (code3 >> 16) & 0xFF;
  bytes[7] = (code3 >> 8) & 0xFF;
  bytes[8] = code3 & 0xFF;
  const struct unicode_table_entry* entry = unicode_unfold3_table_lookup((const char*)bytes, 9);
  if (entry == NULL) {
    return UNICODE_UNFOLD_NOT_FOUND;
  }
  return entry->index;
}

size_t nk_charset_unicode_fold(nk_fold_flag_t flags, uint32_t code, uint32_t* out_folded_codes) {
  struct unicode_fold_item* item = unicode_fold_item_lookup(code);
  if (item == NULL) {
    out_folded_codes[0] = code;
    return 1;
  }

  uint32_t type_flags = 0;
  if ((flags & NK_FOLD_FULL) != 0) {
    type_flags |= FOLD_FULL;
  } else {
    type_flags |= FOLD;
  }

  if ((flags & NK_FOLD_TURKISH_AZERI) != 0) {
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

static size_t unicode_unfold_all(
  nk_fold_flag_t flags,
  const uint32_t* folded_codes,
  size_t folded_codes_len,
  nk_unfold_item_t* out_unfold_items
) {
  uint32_t type_flags = 0;
  if ((flags & NK_FOLD_FULL) != 0) {
    type_flags |= FOLD_FULL;
  } else {
    type_flags |= FOLD;
  }

  size_t unfold_items_len = 0;

  if ((flags & NK_FOLD_TURKISH_AZERI) != 0) {
    if (folded_codes[0] == 0x0131) {  // LATIN SMALL LETTER DOTLESS I
      out_unfold_items[unfold_items_len].folded_len = 1;
      out_unfold_items[unfold_items_len].code = 0x0049;  // LATIN CAPITAL LETTER I
      unfold_items_len++;
    }

    if (folded_codes[0] == 0x0069) {  // LATIN SMALL LETTER I
      out_unfold_items[unfold_items_len].folded_len = 1;
      out_unfold_items[unfold_items_len].code = 0x0130;  // LATIN CAPITAL LETTER I WITH DOT ABOVE
      unfold_items_len++;
    }
  }

  uint32_t unfold_index = unicode_unfold1_lookup(folded_codes[0]);
  if (unfold_index != UNICODE_UNFOLD_NOT_FOUND) {
    size_t len = UNICODE_UNFOLD_INDEX_COUNT(UNICODE_UNFOLD_INDICES[unfold_index]);
    for (size_t i = 0; i < len; i++) {
      uint32_t fold_index = UNICODE_UNFOLD_INDEX(UNICODE_UNFOLD_INDICES[unfold_index + i]);
      const struct unicode_fold_item* fold_item = &UNICODE_FOLD_ITEMS[fold_index];
      if ((flags & NK_FOLD_TURKISH_AZERI) != 0 && (fold_item->from_code == 0x0049 || fold_item->from_code == 0x0130)) {
        continue;
      }

      if ((type_flags & fold_item->to_type_flags) != 0) {
        out_unfold_items[unfold_items_len].folded_len = 1;
        out_unfold_items[unfold_items_len].code = fold_item->from_code;
        unfold_items_len++;
      }

      if ((type_flags & FOLD_FULL) != 0 && (fold_item->to_type_flags & SPECIAL_FOLD_FULL) != 0) {
        out_unfold_items[unfold_items_len].folded_len = 1;
        out_unfold_items[unfold_items_len].code = fold_item->from_code;
        unfold_items_len++;
      }
    }
  }

  if ((type_flags & FOLD_FULL) == 0 || folded_codes_len < 2) {
    return unfold_items_len;
  }

  unfold_index = unicode_unfold2_lookup(folded_codes[0], folded_codes[1]);
  if (unfold_index != UNICODE_UNFOLD_NOT_FOUND) {
    size_t len = UNICODE_UNFOLD_INDEX_COUNT(UNICODE_UNFOLD_INDICES[unfold_index]);
    for (size_t i = 0; i < len; i++) {
      uint32_t fold_index = UNICODE_UNFOLD_INDEX(UNICODE_UNFOLD_INDICES[unfold_index + i]);
      const struct unicode_fold_item* fold_item = &UNICODE_FOLD_ITEMS[fold_index];
      if ((flags & NK_FOLD_TURKISH_AZERI) != 0 && (fold_item->from_code == 0x0049 || fold_item->from_code == 0x0130)) {
        continue;
      }

      if ((type_flags & fold_item->to_type_flags) != 0) {
        out_unfold_items[unfold_items_len].folded_len = 2;
        out_unfold_items[unfold_items_len].code = fold_item->from_code;
        unfold_items_len++;
      }

      if ((type_flags & FOLD_FULL) != 0 && (fold_item->to_type_flags & SPECIAL_FOLD_FULL) != 0) {
        out_unfold_items[unfold_items_len].folded_len = 2;
        out_unfold_items[unfold_items_len].code = fold_item->from_code;
        unfold_items_len++;
      }
    }
  }

  if (folded_codes_len < 3) {
    return unfold_items_len;
  }

  unfold_index = unicode_unfold3_lookup(folded_codes[0], folded_codes[1], folded_codes[2]);
  if (unfold_index != UNICODE_UNFOLD_NOT_FOUND) {
    size_t len = UNICODE_UNFOLD_INDEX_COUNT(UNICODE_UNFOLD_INDICES[unfold_index]);
    for (size_t i = 0; i < len; i++) {
      uint32_t fold_index = UNICODE_UNFOLD_INDEX(UNICODE_UNFOLD_INDICES[unfold_index + i]);
      const struct unicode_fold_item* fold_item = &UNICODE_FOLD_ITEMS[fold_index];
      if ((flags & NK_FOLD_TURKISH_AZERI) != 0 && (fold_item->from_code == 0x0049 || fold_item->from_code == 0x0130)) {
        continue;
      }

      if ((type_flags & fold_item->to_type_flags) != 0) {
        out_unfold_items[unfold_items_len].folded_len = 3;
        out_unfold_items[unfold_items_len].code = fold_item->from_code;
        unfold_items_len++;
      }

      if ((type_flags & FOLD_FULL) != 0 && (fold_item->to_type_flags & SPECIAL_FOLD_FULL) != 0) {
        out_unfold_items[unfold_items_len].folded_len = 3;
        out_unfold_items[unfold_items_len].code = fold_item->from_code;
        unfold_items_len++;
      }
    }
  }

  return unfold_items_len;
}

nk_error_t nk_charset_unicode_each_fold(nk_fold_flag_t flags, nk_fold_callback_t callback, void* user_data) {
  uint32_t type_flags = 0;
  if ((flags & NK_FOLD_FULL) != 0) {
    type_flags |= FOLD_FULL;
  } else {
    type_flags |= FOLD;
  }

  for (size_t i = 0; i < sizeof(UNICODE_FOLD_ITEMS) / sizeof(struct unicode_fold_item); i++) {
    const struct unicode_fold_item* item = &UNICODE_FOLD_ITEMS[i];

    if (item->from_code == 0x0049 && (flags & NK_FOLD_TURKISH_AZERI) != 0) {  // LATIN CAPITAL
                                                                              // LETTER I
      uint32_t folded_code = 0x0131;                                          // LATIN SMALL LETTER DOTLESS I
      nk_error_t err = callback(item->from_code, &folded_code, 1, user_data);
      if (err != 0) {
        return err;
      }
      continue;
    }

    if (item->from_code == 0x0130 && (flags & NK_FOLD_TURKISH_AZERI) != 0) {  // LATIN CAPITAL
                                                                              // LETTER I WITH DOT
                                                                              // ABOVE
      uint32_t folded_code = 0x0069;                                          // LATIN SMALL LETTER I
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

size_t nk_charset_unicode_unfold(
  nk_fold_flag_t flags,
  const uint32_t* codes,
  size_t len,
  nk_unfold_item_t* out_items,
  size_t cap
) {
  // `unicode_unfold_all` writes at most `NK_MAX_UNFOLD_ITEMS` items for any
  // folded sequence of Unicode (checked by the tests), with some margin here.
  nk_unfold_item_t items[NK_MAX_UNFOLD_ITEMS * 2];
  size_t count = unicode_unfold_all(flags, codes, len, items);
  for (size_t i = 0; i < count && i < cap; i++) {
    out_items[i] = items[i];
  }
  return count;
}

nk_prop_kind_t nk_charset_unicode_prop_kind(nk_cprop_t cprop) {
  return cprop <= NK_MAX_CPROP ? NK_PROP_STATIC : NK_PROP_UNSUPPORTED;
}

bool nk_charset_unicode_prop_named(nk_cprop_t cprop) {
  // Ruby does not accept `\p{Newline}`; the property is only for internal use.
  return cprop <= NK_MAX_CPROP && cprop != NK_CPROP_NEWLINE;
}

nk_error_t nk_charset_unicode_prop_ranges(nk_cprop_t cprop, nk_ranges_t* out_ranges) {
  if (cprop > NK_MAX_CPROP) {
    return NK_ERR_UNSUPPORTED_CHAR_PROPERTY;
  }

  out_ranges->len = (size_t)UNICODE_CPROP_RANGES[cprop][0];
  out_ranges->intervals = &UNICODE_CPROP_RANGES[cprop][1];
  return NK_SUCCESS;
}

// ============================================================================
//
// Case mapping
//
// ============================================================================

static const struct unicode_case_map_item* unicode_case_map_item_lookup(uint32_t code) {
  uint8_t bytes[3];
  bytes[0] = (code >> 16) & 0xFF;
  bytes[1] = (code >> 8) & 0xFF;
  bytes[2] = code & 0xFF;
  const struct unicode_table_entry* entry = unicode_case_map_table_lookup((const char*)bytes, 3);
  if (entry == NULL) {
    return NULL;
  }
  return UNICODE_CASE_MAP_ITEMS + entry->index;
}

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

size_t nk_charset_unicode_case_map(nk_casemap_op_t op, uint32_t options, uint32_t code, uint32_t* out_codes) {
  bool turkic = (options & NK_CASEMAP_TURKIC) != 0;
  bool up = op == NK_CASEMAP_UPCASE || op == NK_CASEMAP_CAPITALIZE || op == NK_CASEMAP_SWAPCASE;
  bool down = op == NK_CASEMAP_DOWNCASE || op == NK_CASEMAP_FOLD || op == NK_CASEMAP_SWAPCASE;

  out_codes[0] = code;

  // ASCII comes first (also with `NK_CASEMAP_ASCII_ONLY`).
  if (code <= 'z') {
    if (code >= 'a' && up) {
      out_codes[0] = turkic && code == 'i' ? LATIN_CAPITAL_I_WITH_DOT_ABOVE : code - ('a' - 'A');
    } else if (code >= 'A' && code <= 'Z' && down) {
      out_codes[0] = turkic && code == 'I' ? LATIN_SMALL_DOTLESS_I : code + ('a' - 'A');
    }
    return 1;
  }

  // U+00B5 (MICRO SIGN) is the lowest non-ASCII code that changes.
  if ((options & NK_CASEMAP_ASCII_ONLY) != 0 || code < 0x00B5) {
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

  const struct unicode_fold_item* fold_item = unicode_fold_item_lookup(code);
  if (fold_item != NULL) {
    // Georgian Mtavruli capitalizes to Mkhedruli (as Ruby does). Only the
    // assigned ones (they have case folding); unassigned codes do not change.
    if (op == NK_CASEMAP_CAPITALIZE && code >= 0x1C90 && code <= 0x1CBF) {
      out_codes[0] = code - (0x1C90 - 0x10D0);
      return 1;
    }

    size_t len = case_map_special(fold_item->to_type_flags, specials, out_codes);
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

  const struct unicode_case_map_item* item = unicode_case_map_item_lookup(code);
  if (item != NULL) {
    size_t len = case_map_special(item->type_flags, specials, out_codes);
    if (len > 0) {
      return len;
    }
    if ((item->type_flags & ordinary) != 0) {
      out_codes[0] = item->to_code;
    }
  }
  return 1;
}

const nk_charset_t nk_charset_unicode = {
  .format_version = NK_CHARSET_FORMAT_VERSION,
  .kind = NK_CHARSET_KIND_UNICODE,
  .unicode_codes = true,
  .scheme = NK_SCHEME_UTF_8,
  .prop_count = 0,
  .props = NULL,
  .fold_count = 0,
  .folds = NULL,
  .unfold_count = 0,
  .unfolds = NULL,
};
