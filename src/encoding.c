#include <naraku_charset_internal.h>

// ============================================================================
//
// Encodings defined by Naraku
//
// ============================================================================

const nk_encoding_t nk_encoding_ascii_8bit = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .charset = &nk_charset_ascii,
  .charset_v = &nk_charset_ascii,
};

const nk_encoding_t nk_encoding_us_ascii = {
  .scheme = NK_SCHEME_US_ASCII,
  .charset = &nk_charset_ascii,
  .charset_v = &nk_charset_ascii,
};

const nk_encoding_t nk_encoding_utf_8 = {
  .scheme = NK_SCHEME_UTF_8,
  .charset = &nk_charset_unicode,
  .charset_v = &nk_charset_unicode,
};

const nk_encoding_t nk_encoding_iso_8859_1 = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .charset = &nk_charset_iso_8859_1_compat,
  .charset_v = NULL,  // not implemented in M1
};

const nk_encoding_t nk_encoding_shift_jis = {
  .scheme = NK_SCHEME_SHIFT_JIS,
  .charset = &nk_charset_shift_jis_compat,
  .charset_v = NULL,  // not implemented in M1
};

// ============================================================================
//
// Dispatch to the charsets
//
// ============================================================================

static inline const nk_charset_t* charset_of(const nk_encoding_t* enc, nk_charset_mode_t m) {
  return m == NK_CHARSET_COMPAT ? enc->charset : enc->charset_v;
}

bool nk_encoding_has_charset(const nk_encoding_t* enc, nk_charset_mode_t m) {
  return charset_of(enc, m) != NULL;
}

nk_prop_kind_t nk_encoding_prop_kind(const nk_encoding_t* enc, nk_charset_mode_t m, nk_cprop_t cprop) {
  const nk_charset_t* cs = charset_of(enc, m);
  if (cs == NULL) {
    return NK_PROP_UNSUPPORTED;
  }

  switch (cs->kind) {
    case NK_CHARSET_KIND_UNICODE:
      return nk_charset_unicode_prop_kind(cprop);
    case NK_CHARSET_KIND_TABLE:
      return nk_charset_table_find_prop(cs, cprop) != NULL ? NK_PROP_STATIC : NK_PROP_UNSUPPORTED;
  }
  return NK_PROP_UNSUPPORTED;
}

bool nk_encoding_prop_named(const nk_encoding_t* enc, nk_charset_mode_t m, nk_cprop_t cprop) {
  const nk_charset_t* cs = charset_of(enc, m);
  if (cs == NULL) {
    return false;
  }

  switch (cs->kind) {
    case NK_CHARSET_KIND_UNICODE:
      return nk_charset_unicode_prop_named(cprop);
    case NK_CHARSET_KIND_TABLE:
    {
      const nk_charset_prop_t* prop = nk_charset_table_find_prop(cs, cprop);
      return prop != NULL && (prop->flags & NK_CHARSET_PROP_NAMED) != 0;
    }
  }
  return false;
}

nk_error_t
nk_encoding_prop_ranges(const nk_encoding_t* enc, nk_charset_mode_t m, nk_cprop_t cprop, nk_ranges_t* out_ranges) {
  const nk_charset_t* cs = charset_of(enc, m);
  if (cs == NULL) {
    return NK_ERR_CHARSET_NOT_AVAILABLE;
  }

  switch (cs->kind) {
    case NK_CHARSET_KIND_UNICODE:
      return nk_charset_unicode_prop_ranges(cprop, out_ranges);
    case NK_CHARSET_KIND_TABLE:
    {
      const nk_charset_prop_t* prop = nk_charset_table_find_prop(cs, cprop);
      if (prop == NULL) {
        return NK_ERR_UNSUPPORTED_CHAR_PROPERTY;
      }
      out_ranges->len = prop->len;
      out_ranges->intervals = prop->intervals;
      return NK_SUCCESS;
    }
  }
  return NK_ERR_UNSUPPORTED_CHAR_PROPERTY;
}

bool nk_encoding_has(const nk_encoding_t* enc, nk_charset_mode_t m, uint32_t code, nk_cprop_t cprop) {
  nk_ranges_t ranges;
  if (nk_encoding_prop_ranges(enc, m, cprop, &ranges) != NK_SUCCESS) {
    return false;
  }
  return nk_ranges_contain(ranges.intervals, ranges.len, code);
}

size_t nk_encoding_fold(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_fold_flag_t flags,
  uint32_t code,
  uint32_t* out_codes
) {
  if ((flags & NK_FOLD_ASCII_ONLY) != 0) {
    return nk_charset_table_fold(&nk_charset_ascii, flags, code, out_codes);
  }

  const nk_charset_t* cs = charset_of(enc, m);
  if (cs != NULL) {
    switch (cs->kind) {
      case NK_CHARSET_KIND_UNICODE:
        return nk_charset_unicode_fold(flags, code, out_codes);
      case NK_CHARSET_KIND_TABLE:
        return nk_charset_table_fold(cs, flags, code, out_codes);
    }
  }

  out_codes[0] = code;
  return 1;
}

size_t nk_encoding_unfold(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_fold_flag_t flags,
  const uint32_t* codes,
  size_t len,
  nk_unfold_item_t* out_items,
  size_t cap
) {
  if (len == 0) {
    return 0;
  }

  if ((flags & NK_FOLD_ASCII_ONLY) != 0) {
    return nk_charset_table_unfold(&nk_charset_ascii, flags, codes, len, out_items, cap);
  }

  const nk_charset_t* cs = charset_of(enc, m);
  if (cs != NULL) {
    switch (cs->kind) {
      case NK_CHARSET_KIND_UNICODE:
        return nk_charset_unicode_unfold(flags, codes, len, out_items, cap);
      case NK_CHARSET_KIND_TABLE:
        return nk_charset_table_unfold(cs, flags, codes, len, out_items, cap);
    }
  }
  return 0;
}

nk_error_t nk_encoding_each_fold(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_fold_flag_t flags,
  nk_fold_callback_t callback,
  void* user_data
) {
  if ((flags & NK_FOLD_ASCII_ONLY) != 0) {
    return nk_charset_table_each_fold(&nk_charset_ascii, flags, callback, user_data);
  }

  const nk_charset_t* cs = charset_of(enc, m);
  if (cs != NULL) {
    switch (cs->kind) {
      case NK_CHARSET_KIND_UNICODE:
        return nk_charset_unicode_each_fold(flags, callback, user_data);
      case NK_CHARSET_KIND_TABLE:
        return nk_charset_table_each_fold(cs, flags, callback, user_data);
    }
  }
  return NK_SUCCESS;
}
