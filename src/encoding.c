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

static bool fold_flags_valid(nk_fold_flag_t flags) {
  return (flags & ~(uint32_t)NK_FOLD_ALL_FLAGS) == 0;
}

size_t nk_encoding_fold(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_fold_flag_t flags,
  uint32_t code,
  uint32_t* out_codes
) {
  if (!fold_flags_valid(flags)) {
    return 0;
  }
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
  if (len == 0 || !fold_flags_valid(flags)) {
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
  if (!fold_flags_valid(flags)) {
    return NK_ERR_INVALID_FOLD_FLAGS;
  }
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

static size_t case_map_code(
  const nk_charset_t* cs,
  nk_casemap_op_t op,
  nk_casemap_tailoring_t tailoring,
  uint32_t code,
  uint32_t satisfied,
  uint32_t* out_codes
) {
  switch (cs->kind) {
    case NK_CHARSET_KIND_UNICODE:
      return nk_charset_unicode_case_map(op, tailoring, code, satisfied, out_codes);
    case NK_CHARSET_KIND_TABLE:
      return nk_charset_table_case_map(cs, op, tailoring, code, out_codes);
  }
  out_codes[0] = code;
  return 1;
}

// Maps the case of one code, where `satisfied` is the set of the conditions of
// SpecialCasing.txt that hold at the code. For `NK_CASEMAP_CAPITALIZE`, it
// follows Ruby's definition of String#capitalize
// (capitalize-follows-ruby-definition): downcase the code, then the titlecase
// of the first code of the result (the titlecase of a code at the start of the
// text, so without the conditions). The charsets take `NK_CASEMAP_CAPITALIZE`
// as the titlecase of one code. The generators check that the result has at
// most NK_MAX_CASEMAP_LEN codes.
static size_t map_code(
  const nk_charset_t* cs,
  nk_casemap_op_t op,
  nk_casemap_tailoring_t tailoring,
  uint32_t code,
  uint32_t satisfied,
  uint32_t* out_codes
) {
  if (op != NK_CASEMAP_CAPITALIZE) {
    return case_map_code(cs, op, tailoring, code, satisfied, out_codes);
  }

  uint32_t lower[NK_MAX_CASEMAP_LEN];
  size_t lower_len = case_map_code(cs, NK_CASEMAP_DOWNCASE, tailoring, code, satisfied, lower);
  if (lower_len == 0) {
    return 0;
  }
  uint32_t title[NK_MAX_CASEMAP_LEN];
  size_t title_len = case_map_code(cs, NK_CASEMAP_CAPITALIZE, tailoring, lower[0], NK_CASE_CONDITIONS_ISOLATED, title);
  if (title_len + lower_len - 1 > NK_MAX_CASEMAP_LEN) {
    // Not in the generated data; keep the code as it is rather than truncate.
    out_codes[0] = code;
    return 1;
  }

  memcpy(out_codes, title, title_len * sizeof(uint32_t));
  memcpy(out_codes + title_len, lower + 1, (lower_len - 1) * sizeof(uint32_t));
  return title_len + lower_len - 1;
}

// The tailorings an operation accepts (case-map-follows-unicode).
static bool case_map_tailoring_valid(nk_casemap_op_t op, nk_casemap_tailoring_t tailoring) {
  switch (tailoring) {
    case NK_CASEMAP_TAILORING_NONE:
    case NK_CASEMAP_TAILORING_ASCII_ONLY:
    case NK_CASEMAP_TAILORING_TURKIC:
      return true;
    case NK_CASEMAP_TAILORING_LITHUANIAN:
      // The case folding has the Turkic rules (CaseFolding.txt, status T), but no Lithuanian ones.
      return op != NK_CASEMAP_FOLD;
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
  const nk_charset_t* cs = charset_of(enc, m);
  if (cs == NULL) {
    out_codes[0] = code;
    return 1;
  }
  return map_code(cs, op, tailoring, code, NK_CASE_CONDITIONS_ISOLATED, out_codes);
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
  bool blocks = (classes & (NK_CASE_CONTEXT_CCC_ZERO | NK_CASE_CONTEXT_CCC_ABOVE)) != 0;
  if (
    (classes & NK_CASE_CONTEXT_CASED) != 0 ||
    ((classes & NK_CASE_CONTEXT_CASE_IGNORABLE) != 0 && (state & STATE_CASED_BEFORE) != 0)
  ) {
    next |= STATE_CASED_BEFORE;
  }
  if ((classes & NK_CASE_CONTEXT_SOFT_DOTTED) != 0 || (!blocks && (state & STATE_SOFT_DOTTED_BEFORE) != 0)) {
    next |= STATE_SOFT_DOTTED_BEFORE;
  }
  if (code == 'I' || (!blocks && (state & STATE_I_BEFORE) != 0)) {
    next |= STATE_I_BEFORE;
  }
  return next;
}

// Evaluates the conditions in `conditions` at a character, from the state
// (what precedes it) and the characters after it in `src[0..n)`.
static uint32_t
satisfied_conditions(nk_scheme_t scheme, uint32_t conditions, uint32_t state, const uint8_t* src, size_t n) {
  uint32_t satisfied = NK_CASE_CONDITION_BIT(NK_CASE_CONDITION_NONE);
  if ((state & STATE_SOFT_DOTTED_BEFORE) != 0) {
    satisfied |= NK_CASE_CONDITION_BIT(NK_CASE_CONDITION_AFTER_SOFT_DOTTED);
  }
  if ((state & STATE_I_BEFORE) != 0) {
    satisfied |= NK_CASE_CONDITION_BIT(NK_CASE_CONDITION_AFTER_I);
  }

  // Look ahead.
  bool cased_after = false;
  bool more_above = false;
  bool before_dot = false;
  bool scan_cased =
    (conditions & NK_CASE_CONDITION_BIT(NK_CASE_CONDITION_FINAL_SIGMA)) != 0 && (state & STATE_CASED_BEFORE) != 0;
  bool scan_above = (conditions & NK_CASE_CONDITION_BIT(NK_CASE_CONDITION_MORE_ABOVE)) != 0;
  bool scan_dot = (conditions & (NK_CASE_CONDITION_BIT(NK_CASE_CONDITION_BEFORE_DOT) |
                                 NK_CASE_CONDITION_BIT(NK_CASE_CONDITION_NOT_BEFORE_DOT))) != 0;
  size_t i = 0;
  while ((scan_cased || scan_above || scan_dot) && i < n) {
    nk_char_t c = nk_scheme_next(scheme, src + i, n - i);
    if (c.status != NK_CHAR_VALID) {
      break;
    }
    i += c.len;
    uint8_t classes = nk_charset_unicode_case_context_classes(c.code);
    bool blocks = (classes & (NK_CASE_CONTEXT_CCC_ZERO | NK_CASE_CONTEXT_CCC_ABOVE)) != 0;
    if (scan_cased) {
      if ((classes & NK_CASE_CONTEXT_CASED) != 0) {
        cased_after = true;
        scan_cased = false;
      } else if ((classes & NK_CASE_CONTEXT_CASE_IGNORABLE) == 0) {
        scan_cased = false;
      }
    }
    if (scan_above) {
      if ((classes & NK_CASE_CONTEXT_CCC_ABOVE) != 0) {
        more_above = true;
      }
      if (blocks) {
        scan_above = false;
      }
    }
    if (scan_dot) {
      if (c.code == 0x0307) {
        before_dot = true;
      }
      if (c.code == 0x0307 || blocks) {
        scan_dot = false;
      }
    }
  }

  if ((state & STATE_CASED_BEFORE) != 0 && !cased_after) {
    satisfied |= NK_CASE_CONDITION_BIT(NK_CASE_CONDITION_FINAL_SIGMA);
  }
  if (more_above) {
    satisfied |= NK_CASE_CONDITION_BIT(NK_CASE_CONDITION_MORE_ABOVE);
  }
  satisfied |= NK_CASE_CONDITION_BIT(before_dot ? NK_CASE_CONDITION_BEFORE_DOT : NK_CASE_CONDITION_NOT_BEFORE_DOT);
  return satisfied;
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
  nk_casemap_t result = {.read = 0, .written = 0, .error = NK_SUCCESS, .modified = false};
  if (!case_map_tailoring_valid(op, tailoring)) {
    result.error = NK_ERR_INVALID_CASEMAP_TAILORING;
    return result;
  }
  const nk_charset_t* cs = charset_of(enc, m);
  if (cs == NULL) {
    result.error = NK_ERR_CHARSET_NOT_AVAILABLE;
    return result;
  }

  nk_casemap_state_t local = {0};
  if (state == NULL) {
    state = &local;
  }
  // The contexts matter only for the Unicode charset, and not for the case folding.
  bool contexts =
    cs->kind == NK_CHARSET_KIND_UNICODE && op != NK_CASEMAP_FOLD && tailoring != NK_CASEMAP_TAILORING_ASCII_ONLY;

  while (result.read < n) {
    nk_char_t c = nk_scheme_next(enc->scheme, src + result.read, n - result.read);
    if (c.status != NK_CHAR_VALID) {
      result.error = NK_ERR_INVALID_BYTE_SEQUENCE;
      return result;
    }

    nk_casemap_op_t char_op =
      op == NK_CASEMAP_CAPITALIZE && (state->bits & STATE_STARTED) != 0 ? NK_CASEMAP_DOWNCASE : op;
    uint32_t satisfied = NK_CASE_CONDITIONS_ISOLATED;
    if (contexts) {
      // For capitalize, the conditions are those of the downcase.
      nk_casemap_op_t condition_op = char_op == NK_CASEMAP_CAPITALIZE ? NK_CASEMAP_DOWNCASE : char_op;
      uint32_t conditions = nk_charset_unicode_case_conditions(condition_op, tailoring, c.code);
      if (conditions != 0) {
        size_t next = result.read + c.len;
        satisfied = satisfied_conditions(enc->scheme, conditions, state->bits, src + next, n - next);
      }
    }

    uint32_t codes[NK_MAX_CASEMAP_LEN];
    size_t count = map_code(cs, char_op, tailoring, c.code, satisfied, codes);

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
    state->bits = contexts ? next_state(state->bits, c.code, nk_charset_unicode_case_context_classes(c.code))
                           : (state->bits | STATE_STARTED);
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
