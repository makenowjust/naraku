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

size_t nk_charset_table_fold(const nk_charset_t* cs, nk_fold_flag_t flags, uint32_t code, uint32_t* out_codes) {
  size_t left = 0;
  size_t right = cs->fold_count;
  while (left < right) {
    size_t mid = left + (right - left) / 2;
    const nk_charset_fold_t* fold = &cs->folds[mid];
    if (fold->code < code) {
      left = mid + 1;
    } else if (fold->code > code) {
      right = mid;
    } else {
      if (!fold_applies(fold->flags, flags)) {
        break;
      }
      for (size_t i = 0; i < fold->len; i++) {
        out_codes[i] = fold->to[i];
      }
      return fold->len;
    }
  }

  out_codes[0] = code;
  return 1;
}

size_t nk_charset_table_unfold(
  const nk_charset_t* cs,
  nk_fold_flag_t flags,
  const uint32_t* codes,
  size_t len,
  nk_unfold_item_t* out_items,
  size_t cap
) {
  size_t count = 0;
  // The reverse table is small (at most a few hundred entries), so it is
  // searched linearly.
  for (size_t i = 0; i < cs->unfold_count; i++) {
    const nk_charset_unfold_t* unfold = &cs->unfolds[i];
    if (unfold->len > len || !fold_applies(unfold->flags, flags)) {
      continue;
    }

    bool matched = true;
    for (size_t j = 0; j < unfold->len; j++) {
      if (unfold->to[j] != codes[j]) {
        matched = false;
        break;
      }
    }
    if (!matched) {
      continue;
    }

    if (count < cap) {
      out_items[count].folded_len = unfold->len;
      out_items[count].code = unfold->code;
    }
    count++;
  }
  return count;
}

nk_error_t
nk_charset_table_each_fold(const nk_charset_t* cs, nk_fold_flag_t flags, nk_fold_callback_t callback, void* user_data) {
  for (size_t i = 0; i < cs->fold_count; i++) {
    const nk_charset_fold_t* fold = &cs->folds[i];
    if (!fold_applies(fold->flags, flags)) {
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
  const nk_charset_t* cs,
  nk_casemap_op_t op,
  nk_casemap_tailoring_t tailoring,
  uint32_t code,
  uint32_t* out_codes
) {
  uint8_t option = NK_CHARSET_CASE_MAP_OPTION_NONE;
  if (tailoring == NK_CASEMAP_TAILORING_ASCII_ONLY) {
    option = NK_CHARSET_CASE_MAP_OPTION_ASCII;
  } else if (tailoring == NK_CASEMAP_TAILORING_TURKIC) {
    option = NK_CHARSET_CASE_MAP_OPTION_TURKIC;
  }

  // Binary search for the first entry of `code`.
  size_t lo = 0;
  size_t hi = cs->case_map_count;
  while (lo < hi) {
    size_t mid = lo + (hi - lo) / 2;
    if (cs->case_maps[mid].code < code) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }

  for (size_t i = lo; i < cs->case_map_count && cs->case_maps[i].code == code; i++) {
    const nk_charset_case_map_t* entry = &cs->case_maps[i];
    if (entry->op == (uint8_t)op && entry->option == option) {
      for (size_t k = 0; k < entry->len; k++) {
        out_codes[k] = entry->to[k];
      }
      return entry->len;
    }
  }

  out_codes[0] = code;
  return 1;
}
