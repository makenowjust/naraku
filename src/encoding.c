#include <naraku_charset_internal.h>

#include <string.h>  // for memcpy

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

// ============================================================================
//
// Case mapping
//
// ============================================================================

static size_t
case_map_code(const nk_charset_t* cs, nk_casemap_op_t op, uint32_t options, uint32_t code, uint32_t* out_codes) {
  switch (cs->kind) {
    case NK_CHARSET_KIND_UNICODE:
      return nk_charset_unicode_case_map(op, options, code, out_codes);
    case NK_CHARSET_KIND_TABLE:
      return nk_charset_table_case_map(cs, op, options, code, out_codes);
  }
  out_codes[0] = code;
  return 1;
}

// Maps the case of one code. For `NK_CASEMAP_CAPITALIZE`, it follows Ruby's
// definition of String#capitalize (capitalize-follows-ruby-definition):
// downcase the code, then the titlecase of the first code of the result. (The
// charsets take `NK_CASEMAP_CAPITALIZE` as the titlecase of one code.) The
// generators check that the result has at most NK_MAX_CASEMAP_LEN codes.
static size_t
map_code(const nk_charset_t* cs, nk_casemap_op_t op, uint32_t options, uint32_t code, uint32_t* out_codes) {
  if (op != NK_CASEMAP_CAPITALIZE) {
    return case_map_code(cs, op, options, code, out_codes);
  }

  uint32_t lower[NK_MAX_CASEMAP_LEN];
  size_t lower_len = case_map_code(cs, NK_CASEMAP_DOWNCASE, options, code, lower);
  uint32_t title[NK_MAX_CASEMAP_LEN];
  size_t title_len = case_map_code(cs, NK_CASEMAP_CAPITALIZE, options, lower[0], title);
  if (title_len + lower_len - 1 > NK_MAX_CASEMAP_LEN) {
    // Not in the generated data; keep the code as it is rather than truncate.
    out_codes[0] = code;
    return 1;
  }

  memcpy(out_codes, title, title_len * sizeof(uint32_t));
  memcpy(out_codes + title_len, lower + 1, (lower_len - 1) * sizeof(uint32_t));
  return title_len + lower_len - 1;
}

size_t nk_encoding_case_map_code(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_casemap_op_t op,
  uint32_t options,
  uint32_t code,
  uint32_t* out_codes
) {
  const nk_charset_t* cs = charset_of(enc, m);
  if (cs == NULL) {
    out_codes[0] = code;
    return 1;
  }
  return map_code(cs, op, options, code, out_codes);
}

nk_casemap_t nk_encoding_case_map(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_casemap_op_t op,
  uint32_t options,
  const uint8_t* src,
  size_t n,
  uint8_t* dst,
  size_t cap
) {
  nk_casemap_t result = {.read = 0, .written = 0, .error = NK_SUCCESS, .modified = false};
  const nk_charset_t* cs = charset_of(enc, m);
  if (cs == NULL) {
    result.error = NK_ERR_CHARSET_NOT_AVAILABLE;
    return result;
  }

  while (result.read < n) {
    nk_char_t c = nk_scheme_next(enc->scheme, src + result.read, n - result.read);
    if (c.status != NK_CHAR_VALID) {
      result.error = NK_ERR_INVALID_BYTE_SEQUENCE;
      return result;
    }

    uint32_t codes[NK_MAX_CASEMAP_LEN];
    size_t count = map_code(cs, op, options, c.code, codes);

    // Encode the whole mapping first, so that a character is written entirely or not at all.
    uint8_t buf[NK_MAX_CASEMAP_LEN * NK_SCHEME_MAX_CHAR_LEN];
    size_t len = 0;
    for (size_t i = 0; i < count; i++) {
      nk_encode_t e = nk_scheme_encode(enc->scheme, codes[i], buf + len, sizeof(buf) - len);
      if (e.status != NK_ENCODE_OK) {
        // The charset maps only to the characters of the scheme; keep the character as it is.
        count = 1;
        codes[0] = c.code;
        memcpy(buf, src + result.read, c.len);
        len = c.len;
        break;
      }
      len += e.len;
    }

    if (len > cap - result.written) {
      return result;
    }

    memcpy(dst + result.written, buf, len);
    result.written += len;
    result.read += c.len;
    if (count != 1 || codes[0] != c.code) {
      result.modified = true;
    }
    if (op == NK_CASEMAP_CAPITALIZE) {
      op = NK_CASEMAP_DOWNCASE;
    }
  }
  return result;
}

size_t nk_encoding_case_map_bound(const nk_encoding_t* enc, nk_casemap_op_t op, size_t n) {
  (void)op;
  // A character of k bytes maps to at most NK_MAX_CASEMAP_LEN characters of at
  // most k bytes each in the implemented schemes, except that an ASCII
  // character may map to a 2-byte one in UTF-8 (`i` to `İ` with :turkic).
  if (enc->scheme == NK_SCHEME_UTF_8) {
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
  nk_fold_flag_t flags;
  nk_fold_class_callback_t callback;
  void* user_data;
} fold_class_context_t;

static nk_error_t fold_class_visit(uint32_t code, const uint32_t* folded, size_t folded_len, void* user_data) {
  fold_class_context_t* ctx = (fold_class_context_t*)user_data;
  nk_unfold_item_t items[FOLD_CLASS_CAP];
  size_t total = nk_encoding_unfold(ctx->enc, ctx->mode, ctx->flags, folded, folded_len, items, FOLD_CLASS_CAP);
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
  nk_fold_flag_t flags,
  nk_fold_class_callback_t callback,
  void* user_data
) {
  fold_class_context_t ctx = {.enc = enc, .mode = m, .flags = flags, .callback = callback, .user_data = user_data};
  return nk_encoding_each_fold(enc, m, flags, fold_class_visit, &ctx);
}
