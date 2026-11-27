#include <naraku_charset_internal.h>

// Operations of table charsets (`NK_CHARSET_KIND_TABLE`).

const nk_charset_prop_t* nk_charset_table_find_prop(const nk_charset_t* cs, nk_cprop_t cprop) {
  for (size_t i = 0; i < cs->prop_count; i++) {
    if (cs->props[i].cprop == cprop) {
      return &cs->props[i];
    }
  }
  return NULL;
}

static bool fold_applies(uint8_t entry_flags, nk_fold_flag_t flags) {
  return (entry_flags & NK_CHARSET_FOLD_FULL_ONLY) == 0 || (flags & NK_FOLD_FULL) != 0;
}

// The index of the first entry of `code` in the table of folding (or
// `fold_count`). A code may have two entries, its simple folding and then its
// full folding (`NK_CHARSET_FOLD_FULL_ONLY`, as U+1F88 to U+1F80 and to U+1F00
// U+03B9).
static size_t first_fold_of(const nk_charset_t* cs, uint32_t code) {
  if (cs->fold_count == 0) {
    return 0;
  }
  // A binary search without branches on the codes (they are not predictable
  // for the codes without a folding): the range [base, base + len) holds the
  // first entry not less than `code`, or its end is it.
  const nk_charset_fold_t* base = cs->folds;
  size_t len = cs->fold_count;
  while (len > 1) {
    size_t half = len / 2;
    base = base[half].code < code ? base + half : base;
    len -= half;
  }
  return (size_t)(base - cs->folds) + (base->code < code ? 1 : 0);
}

// The entry of the folding of `code` with `flags`, or NULL: the full folding
// with `NK_FOLD_FULL` if the code has one, otherwise the simple folding.
static const nk_charset_fold_t* fold_entry(const nk_charset_t* cs, nk_fold_flag_t flags, uint32_t code) {
  // Most codes of a multibyte charset are above the last code with a folding
  // (the ideographs of the CJK charsets): no search for them.
  if (cs->fold_count == 0 || code > cs->folds[cs->fold_count - 1].code) {
    return NULL;
  }
  const nk_charset_fold_t* found = NULL;
  for (size_t i = first_fold_of(cs, code); i < cs->fold_count && cs->folds[i].code == code; i++) {
    const nk_charset_fold_t* fold = &cs->folds[i];
    if ((fold->flags & NK_CHARSET_FOLD_FULL_ONLY) != 0) {
      if ((flags & NK_FOLD_FULL) != 0) {
        return fold;
      }
    } else {
      found = fold;
    }
  }
  return found;
}

// Whether `code` has a full folding apart from its simple one.
static bool has_full_only_fold(const nk_charset_t* cs, uint32_t code) {
  for (size_t i = first_fold_of(cs, code); i < cs->fold_count && cs->folds[i].code == code; i++) {
    if ((cs->folds[i].flags & NK_CHARSET_FOLD_FULL_ONLY) != 0) {
      return true;
    }
  }
  return false;
}

// Whether an entry (of the folding or of the reverse table) of `code` is the
// folding of `code` with `flags`: a full one only with `NK_FOLD_FULL`, and a
// simple one unless the full folding takes its place.
static bool entry_applies(const nk_charset_t* cs, uint8_t entry_flags, nk_fold_flag_t flags, uint32_t code) {
  if (!fold_applies(entry_flags, flags)) {
    return false;
  }
  return (entry_flags & NK_CHARSET_FOLD_FULL_ONLY) != 0 || (flags & NK_FOLD_FULL) == 0 || !has_full_only_fold(cs, code);
}

size_t nk_charset_table_fold(const nk_charset_t* cs, nk_fold_flag_t flags, uint32_t code, uint32_t* out_codes) {
  const nk_charset_fold_t* fold = fold_entry(cs, flags, code);
  if (fold != NULL) {
    for (size_t i = 0; i < fold->len; i++) {
      out_codes[i] = fold->to[i];
    }
    return fold->len;
  }

  out_codes[0] = code;
  return 1;
}

// Compares the key (the length and the folding) of `unfold` with `codes[0..len)`.
static int unfold_key_compare(const nk_charset_unfold_t* unfold, const uint32_t* codes, size_t len) {
  if (unfold->len != len) {
    return unfold->len < len ? -1 : 1;
  }
  for (size_t j = 0; j < len; j++) {
    if (unfold->to[j] != codes[j]) {
      return unfold->to[j] < codes[j] ? -1 : 1;
    }
  }
  return 0;
}

size_t nk_charset_table_unfold(
  const nk_charset_t* cs,
  nk_fold_flag_t flags,
  const uint32_t* codes,
  size_t len,
  nk_unfold_item_t* out_items,
  size_t cap,
  bool exact
) {
  size_t count = 0;
  // The reverse table is sorted by the length of the folding, the folding, and
  // the code: find the entries of each prefix of `codes` by binary search.
  for (size_t k = exact ? len : 1; k <= len && k <= NK_MAX_FOLD_LEN; k++) {
    size_t lo = 0;
    size_t hi = cs->unfold_count;
    while (lo < hi) {
      size_t mid = lo + (hi - lo) / 2;
      if (unfold_key_compare(&cs->unfolds[mid], codes, k) < 0) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }

    for (size_t i = lo; i < cs->unfold_count && unfold_key_compare(&cs->unfolds[i], codes, k) == 0; i++) {
      const nk_charset_unfold_t* unfold = &cs->unfolds[i];
      if (!entry_applies(cs, unfold->flags, flags, unfold->code)) {
        continue;
      }
      if (count < cap) {
        out_items[count].folded_len = unfold->len;
        out_items[count].code = unfold->code;
      }
      count++;
    }
  }
  return count;
}

nk_error_t
nk_charset_table_each_fold(const nk_charset_t* cs, nk_fold_flag_t flags, nk_fold_callback_t callback, void* user_data) {
  for (size_t i = 0; i < cs->fold_count; i++) {
    const nk_charset_fold_t* fold = &cs->folds[i];
    if (!entry_applies(cs, fold->flags, flags, fold->code)) {
      continue;
    }

    nk_error_t err = callback(fold->code, fold->to, fold->len, user_data);
    if (err != NK_SUCCESS) {
      return err;
    }
  }
  return NK_SUCCESS;
}

size_t nk_charset_table_case_map(
  const nk_case_map_table_t* table,
  nk_casemap_op_t op,
  nk_casemap_tailoring_t tailoring,
  uint32_t code,
  uint32_t* out_codes
) {
  out_codes[0] = code;
  if (table == NULL) {
    return 1;
  }
  uint8_t option = NK_CHARSET_CASE_MAP_OPTION_NONE;
  if (tailoring == NK_CASEMAP_TAILORING_ASCII_ONLY) {
    option = NK_CHARSET_CASE_MAP_OPTION_ASCII;
  } else if (tailoring == NK_CASEMAP_TAILORING_TURKIC) {
    option = NK_CHARSET_CASE_MAP_OPTION_TURKIC;
  }

  // Binary search for the first entry of `code`.
  size_t lo = 0;
  size_t hi = table->count;
  while (lo < hi) {
    size_t mid = lo + (hi - lo) / 2;
    if (table->entries[mid].code < code) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }

  for (size_t i = lo; i < table->count && table->entries[i].code == code; i++) {
    const nk_charset_case_map_t* entry = &table->entries[i];
    if (entry->op == (uint8_t)op && entry->option == option) {
      for (size_t k = 0; k < entry->len; k++) {
        out_codes[k] = entry->to[k];
      }
      return entry->len;
    }
  }
  return 1;
}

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
