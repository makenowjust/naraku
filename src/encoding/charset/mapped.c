#include <naraku/internal/allocator.h>
#include <naraku/internal/charset.h>

// ============================================================================
//
// Mapped charsets: the consistent charsets of non-Unicode encodings, with only
// a table from codes to Unicode and a table of case folding. The properties of a code are
// those of its Unicode character; a code without a mapping has the properties
// given to it directly (a character not in Unicode yet), or is Co in the
// user-defined area, and Cn otherwise.
//
// ============================================================================

#define UNMAPPED INK_CHARSET_UNMAPPED

static uint32_t exception_unicode(const ink_charset_t* cs, uint32_t code) {
  size_t lo = 0;
  size_t hi = cs->mapping_exception_count;
  while (lo < hi) {
    size_t mid = lo + (hi - lo) / 2;
    if (cs->mapping_exceptions[mid].code < code) {
      lo = mid + 1;
    } else if (cs->mapping_exceptions[mid].code > code) {
      hi = mid;
    } else {
      return cs->mapping_exceptions[mid].unicode;
    }
  }
  return UNMAPPED;
}

// ----------------------------------------------------------------------------
// The linear ranges (the four-byte codes of GB18030, and the code points of
// the charsets of the carriers' UTF-8)
// ----------------------------------------------------------------------------

uint32_t ink_charset_linear_index(ink_charset_linear_form_t form, uint32_t code) {
  if (form == INK_CHARSET_LINEAR_UNICODE) {
    // The code points but the surrogates (not valid in the schemes).
    return code <= 0x10FFFF && (code < 0xD800 || code > 0xDFFF) ? code : UNMAPPED;
  }
  if (form != INK_CHARSET_LINEAR_GB18030_FOUR_BYTE) {
    return UNMAPPED;
  }
  uint32_t b1 = code >> 24;
  uint32_t b2 = (code >> 16) & 0xFF;
  uint32_t b3 = (code >> 8) & 0xFF;
  uint32_t b4 = code & 0xFF;
  if (b1 < 0x81 || b1 > 0xFE || b2 < 0x30 || b2 > 0x39 || b3 < 0x81 || b3 > 0xFE || b4 < 0x30 || b4 > 0x39) {
    return UNMAPPED;
  }
  return (((b1 - 0x81) * 10 + (b2 - 0x30)) * 126 + (b3 - 0x81)) * 10 + (b4 - 0x30);
}

// The number of the indexes of the area of `form`.
static uint32_t linear_index_count(ink_charset_linear_form_t form) {
  return form == INK_CHARSET_LINEAR_UNICODE ? 0x110000U : 126U * 10U * 126U * 10U;
}

// The code of the index `index` of the area of `form`.
static uint32_t linear_code(ink_charset_linear_form_t form, uint32_t index) {
  if (form == INK_CHARSET_LINEAR_UNICODE) {
    return index;
  }
  // INK_CHARSET_LINEAR_GB18030_FOUR_BYTE
  uint32_t b4 = index % 10;
  index /= 10;
  uint32_t b3 = index % 126;
  index /= 126;
  uint32_t b2 = index % 10;
  uint32_t b1 = index / 10;
  return ((b1 + 0x81) << 24) | ((b2 + 0x30) << 16) | ((b3 + 0x81) << 8) | (b4 + 0x30);
}

// The Unicode character of the index `index` by the linear ranges, or UNMAPPED.
static uint32_t linear_unicode(const ink_charset_t* cs, uint32_t index) {
  size_t lo = 0;
  size_t hi = cs->linear_range_count;
  while (lo < hi) {
    size_t mid = lo + (hi - lo) / 2;
    const ink_charset_linear_range_t* r = &cs->linear_ranges[mid];
    if (r->last < index) {
      lo = mid + 1;
    } else if (r->first > index) {
      hi = mid;
    } else {
      return r->unicode + (index - r->first);
    }
  }
  for (size_t i = 0; i < cs->linear_exception_count; i++) {
    if (cs->linear_exceptions[i].code == index) {
      return cs->linear_exceptions[i].unicode;
    }
  }
  return UNMAPPED;
}

// The code of the Unicode character `u` by the linear ranges, or UNMAPPED.
static uint32_t linear_code_of(const ink_charset_t* cs, uint32_t u) {
  size_t lo = 0;
  size_t hi = cs->linear_range_count;
  while (lo < hi) {
    size_t mid = lo + (hi - lo) / 2;
    const ink_charset_linear_range_t* r = &cs->linear_ranges[mid];
    if (r->unicode + (r->last - r->first) < u) {
      lo = mid + 1;
    } else if (r->unicode > u) {
      hi = mid;
    } else {
      return linear_code(cs->linear_form, r->first + (u - r->unicode));
    }
  }
  for (size_t i = 0; i < cs->linear_exception_count; i++) {
    if (cs->linear_exceptions[i].unicode == u) {
      return linear_code(cs->linear_form, cs->linear_exceptions[i].code);
    }
  }
  return UNMAPPED;
}

static uint32_t mapped_unicode(const ink_charset_t* cs, uint32_t code) {
  if (cs->linear_form == INK_CHARSET_LINEAR_UNICODE) {
    // Most code points are in the first range (below the surrogates) or in
    // the last one (above the private use characters of the emoji).
    const ink_charset_linear_range_t* first = &cs->linear_ranges[0];
    const ink_charset_linear_range_t* last = &cs->linear_ranges[cs->linear_range_count - 1];
    if (code >= first->first && code <= first->last) {
      return first->unicode + (code - first->first);
    }
    if (code >= last->first && code <= last->last) {
      return last->unicode + (code - last->first);
    }
  }
  if (cs->linear_form != INK_CHARSET_LINEAR_NONE) {
    uint32_t index = ink_charset_linear_index(cs->linear_form, code);
    if (index != UNMAPPED) {
      // With INK_CHARSET_LINEAR_UNICODE, the codes out of the ranges are in the rows.
      uint32_t u = linear_unicode(cs, index);
      if (u != UNMAPPED || cs->linear_form != INK_CHARSET_LINEAR_UNICODE) {
        return u;
      }
    }
  }
  uint32_t row = code >> 8;
  size_t lo = 0;
  size_t hi = cs->mapping_row_count;
  while (lo < hi) {
    size_t mid = lo + (hi - lo) / 2;
    if (cs->mapping_rows[mid].row < row) {
      lo = mid + 1;
    } else if (cs->mapping_rows[mid].row > row) {
      hi = mid;
    } else {
      const ink_charset_mapping_row_t* r = &cs->mapping_rows[mid];
      uint32_t b = code & 0xFF;
      if (b < r->first || b >= (uint32_t)r->first + r->count) {
        return UNMAPPED;
      }
      uint16_t v = cs->mapping_values[r->offset + b - r->first];
      if (v == 0xFFFF) {
        return exception_unicode(cs, code);
      }
      return v != 0 || code == 0 ? v : UNMAPPED;
    }
  }
  return UNMAPPED;
}

uint32_t ink_charset_mapped_to_unicode(const ink_charset_t* cs, uint32_t code) {
  return mapped_unicode(cs, code);
}

uint32_t ink_charset_mapped_case_unicode(const ink_charset_t* cs, uint32_t code) {
  size_t lo = 0;
  size_t hi = cs->sequence_count;
  while (lo < hi) {
    size_t mid = lo + (hi - lo) / 2;
    if (cs->sequence_codes[mid] < code) {
      lo = mid + 1;
    } else if (cs->sequence_codes[mid] > code) {
      hi = mid;
    } else {
      return UNMAPPED;
    }
  }
  return mapped_unicode(cs, code);
}

const uint32_t* ink_charset_mapped_sequence_chars(const ink_charset_t* cs, uint32_t code) {
  if (cs->sequence_count == 0 || code < cs->sequence_codes[0] || code > cs->sequence_codes[cs->sequence_count - 1]) {
    return NULL;
  }
  size_t lo = 0;
  size_t hi = cs->sequence_count;
  while (lo < hi) {
    size_t mid = lo + (hi - lo) / 2;
    if (cs->sequence_codes[mid] < code) {
      lo = mid + 1;
    } else if (cs->sequence_codes[mid] > code) {
      hi = mid;
    } else {
      return cs->sequence_chars[mid];
    }
  }
  return NULL;
}

// The slot of `code` (UINT32_MAX out of every slot).
static uint32_t slot_of(const ink_charset_t* cs, uint32_t code) {
  size_t lo = 0;
  size_t hi = cs->slot_range_count;
  while (lo < hi) {
    size_t mid = lo + (hi - lo) / 2;
    if (cs->slot_ranges[3 * mid + 1] < code) {
      lo = mid + 1;
    } else if (cs->slot_ranges[3 * mid] > code) {
      hi = mid;
    } else {
      return cs->slot_ranges[3 * mid + 2];
    }
  }
  return UINT32_MAX;
}

uint32_t ink_charset_mapped_from_unicode_near(const ink_charset_t* cs, uint32_t u, uint32_t original) {
  size_t lo = 0;
  size_t hi = cs->reverse_mapping_count;
  while (lo < hi) {
    size_t mid = lo + (hi - lo) / 2;
    if (cs->reverse_mappings[mid].unicode < u) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  if (lo == cs->reverse_mapping_count || cs->reverse_mappings[lo].unicode != u) {
    return cs->linear_form != INK_CHARSET_LINEAR_NONE ? linear_code_of(cs, u) : UNMAPPED;
  }
  // The other entries of `u` are its codes in the other slots.
  if (original != UNMAPPED && lo + 1 < cs->reverse_mapping_count && cs->reverse_mappings[lo + 1].unicode == u) {
    uint32_t slot = slot_of(cs, original);
    for (size_t i = lo; i < cs->reverse_mapping_count && cs->reverse_mappings[i].unicode == u; i++) {
      if (slot_of(cs, cs->reverse_mappings[i].code) == slot) {
        return cs->reverse_mappings[i].code;
      }
    }
  }
  return cs->reverse_mappings[lo].code;
}

// Whether `code` comes before `best` in the order of the codes of a
// character (`best` may be UNMAPPED): a code out of every slot first, then
// the slots in their order, and the smaller code in a slot.
static bool precedes(const ink_charset_t* cs, uint32_t code, uint32_t best) {
  if (best == UNMAPPED) {
    return true;
  }
  // UINT32_MAX (out of every slot) + 1 is 0, the first.
  uint32_t rank = slot_of(cs, code) + 1;
  uint32_t best_rank = slot_of(cs, best) + 1;
  return rank != best_rank ? rank < best_rank : code < best;
}

// Whether `code` is mapped to a sequence (the table has its base character).
static bool is_sequence_code(const ink_charset_t* cs, uint32_t code) {
  return ink_charset_mapped_sequence_chars(cs, code) != NULL;
}

uint32_t ink_charset_mapped_from_unicode(const ink_charset_t* cs, uint32_t u) {
  // An ASCII code mapped to itself out of every slot comes first: every
  // other code of the character is larger.
  if (cs->ascii_identity && u < 0x80 && slot_of(cs, u) == UINT32_MAX) {
    return u;
  }
  // The reverse table has the first code of each of its characters.
  size_t lo = 0;
  size_t hi = cs->reverse_mapping_count;
  while (lo < hi) {
    size_t mid = lo + (hi - lo) / 2;
    if (cs->reverse_mappings[mid].unicode < u) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  if (lo < cs->reverse_mapping_count && cs->reverse_mappings[lo].unicode == u) {
    return cs->reverse_mappings[lo].code;
  }
  // The others: the codes are searched in increasing order, so the first one
  // out of every slot is the first of all.
  uint32_t best = UNMAPPED;
  if (u >= 0xFFFF) {
    for (size_t i = 0; i < cs->mapping_exception_count; i++) {
      uint32_t code = cs->mapping_exceptions[i].code;
      if (cs->mapping_exceptions[i].unicode == u && !is_sequence_code(cs, code) && precedes(cs, code, best)) {
        best = code;
        if (slot_of(cs, code) == UINT32_MAX) {
          break;
        }
      }
    }
  } else {
    uint16_t value = (uint16_t)u;
    for (size_t i = 0; i < cs->mapping_row_count; i++) {
      const ink_charset_mapping_row_t* r = &cs->mapping_rows[i];
      const uint16_t* values = cs->mapping_values + r->offset;
      for (uint32_t b = 0; b < r->count; b++) {
        if (values[b] != value) {
          continue;
        }
        uint32_t code = (r->row << 8) | (r->first + b);
        if ((u != 0 || code == 0) && !is_sequence_code(cs, code) && precedes(cs, code, best)) {
          best = code;
          if (slot_of(cs, code) == UINT32_MAX) {
            return best;
          }
        }
      }
    }
  }
  if (best == UNMAPPED && cs->linear_form != INK_CHARSET_LINEAR_NONE) {
    best = linear_code_of(cs, u);
  }
  return best;
}

static bool in_ranges(const uint32_t* ranges, size_t count, uint32_t code) {
  size_t lo = 0;
  size_t hi = count;
  while (lo < hi) {
    size_t mid = lo + (hi - lo) / 2;
    if (ranges[2 * mid + 1] < code) {
      lo = mid + 1;
    } else if (ranges[2 * mid] > code) {
      hi = mid;
    } else {
      return true;
    }
  }
  return false;
}

static bool unicode_has(uint32_t u, nk_char_prop_t char_prop) {
  if (char_prop < INK_CTYPE_CHAR_PROP_COUNT) {
    return ink_charset_unicode_has_ctype(u, char_prop);
  }
  nk_ranges_t ranges;
  if (ink_charset_unicode_prop_ranges(char_prop, &ranges) != NK_SUCCESS) {
    return false;
  }
  return ink_ranges_contain(ranges.intervals, ranges.len, u);
}

// The properties of a code without a mapping: those of a code of the private
// use area (Co) or of an unassigned code (Cn) for the POSIX classes and the
// like, and the general category, Any, Assigned and the script Unknown.
static bool unmapped_has(bool private_use, nk_char_prop_t char_prop) {
  if (char_prop < INK_CTYPE_CHAR_PROP_COUNT) {
    return ink_charset_unicode_has_ctype(private_use ? 0xE000 : 0x0378, char_prop);
  }
  switch (char_prop) {
    case NK_CHAR_PROP_ANY:
    case NK_CHAR_PROP_GENERAL_CATEGORY_OTHER:
    case NK_CHAR_PROP_SCRIPT_UNKNOWN:
    case NK_CHAR_PROP_SCRIPT_EXTENSIONS_UNKNOWN:
      return true;
    case NK_CHAR_PROP_ASSIGNED:
    case NK_CHAR_PROP_GENERAL_CATEGORY_PRIVATE_USE:
      return private_use;
    case NK_CHAR_PROP_GENERAL_CATEGORY_UNASSIGNED:
      return !private_use;
    default:
      return false;
  }
}

// The set of properties given directly to `code` (a code without a mapping), or NULL.
static const ink_charset_direct_props_t* direct_props_of(const ink_charset_t* cs, uint32_t code) {
  size_t lo = 0;
  size_t hi = cs->direct_props_code_count;
  while (lo < hi) {
    size_t mid = lo + (hi - lo) / 2;
    if (cs->direct_props_codes[mid].code < code) {
      lo = mid + 1;
    } else if (cs->direct_props_codes[mid].code > code) {
      hi = mid;
    } else {
      return &cs->direct_props_sets[cs->direct_props_codes[mid].set];
    }
  }
  return NULL;
}

static bool direct_props_has(const ink_charset_direct_props_t* set, nk_char_prop_t char_prop) {
  size_t lo = 0;
  size_t hi = set->char_prop_count;
  while (lo < hi) {
    size_t mid = lo + (hi - lo) / 2;
    if (set->char_props[mid] < char_prop) {
      lo = mid + 1;
    } else if (set->char_props[mid] > char_prop) {
      hi = mid;
    } else {
      return true;
    }
  }
  return false;
}

nk_prop_kind_t ink_charset_mapped_prop_kind(nk_char_prop_t char_prop) {
  return char_prop <= NK_MAX_CHAR_PROP ? NK_PROP_DERIVED : NK_PROP_UNSUPPORTED;
}

bool ink_charset_mapped_has(const ink_charset_t* cs, uint32_t code, nk_char_prop_t char_prop) {
  if (char_prop > NK_MAX_CHAR_PROP) {
    return false;
  }
  uint32_t u = mapped_unicode(cs, code);
  if (u != UNMAPPED) {
    return unicode_has(u, char_prop);
  }
  if (!in_ranges(cs->valid, cs->valid_count, code)) {
    return false;
  }
  const ink_charset_direct_props_t* direct = direct_props_of(cs, code);
  if (direct != NULL) {
    return direct_props_has(direct, char_prop);
  }
  return unmapped_has(in_ranges(cs->private_use, cs->private_use_count, code), char_prop);
}

// Appends the interval of codes `[from, to]` to `*intervals` (merged with the
// last one when adjacent or overlapping; the codes between are not valid).
static nk_error_t push_interval(uint32_t** intervals, size_t* len, size_t* cap, uint32_t from, uint32_t to) {
  if (*len > 0 && (*intervals)[2 * *len - 1] + 1 >= from) {
    if ((*intervals)[2 * *len - 1] < to) {
      (*intervals)[2 * *len - 1] = to;
    }
    return NK_SUCCESS;
  }
  if (*len == *cap) {
    size_t grown_cap = *cap * 2;
    uint32_t* grown = NARAKU_XREALLOC_SIZED(*intervals, grown_cap * 2 * sizeof(uint32_t), *cap * 2 * sizeof(uint32_t));
    if (grown == NULL) {
      return NK_ERR_MEMORY_ALLOCATION_FAILED;
    }
    *intervals = grown;
    *cap = grown_cap;
  }
  (*intervals)[2 * *len] = from;
  (*intervals)[2 * *len + 1] = to;
  (*len)++;
  return NK_SUCCESS;
}

// Appends the intervals of the codes of the indexes `[from, to)` out of the
// linear ranges: the exceptions with `char_prop`, and the others (no mapping) if
// `cn`. With INK_CHARSET_LINEAR_UNICODE, the codes out of the ranges are in
// the rows (a few), and are walked one by one.
static nk_error_t linear_gap_prop_ranges(
  const ink_charset_t* cs,
  nk_char_prop_t char_prop,
  bool cn,
  uint32_t from,
  uint32_t to,
  uint32_t** intervals,
  size_t* len,
  size_t* cap
) {
  if (cs->linear_form == INK_CHARSET_LINEAR_UNICODE) {
    for (uint32_t code = from; code < to; code++) {
      if (ink_charset_linear_index(cs->linear_form, code) == UNMAPPED) {
        continue;  // a surrogate
      }
      uint32_t u = mapped_unicode(cs, code);
      if (u != UNMAPPED ? unicode_has(u, char_prop) : cn) {
        nk_error_t err = push_interval(intervals, len, cap, code, code);
        if (err != NK_SUCCESS) {
          return err;
        }
      }
    }
    return NK_SUCCESS;
  }
  for (size_t e = 0; e <= cs->linear_exception_count && from < to; e++) {
    uint32_t index = e < cs->linear_exception_count ? cs->linear_exceptions[e].code : to;
    if (index < from || index > to) {
      continue;
    }
    if (cn && from < index) {
      nk_error_t err =
        push_interval(intervals, len, cap, linear_code(cs->linear_form, from), linear_code(cs->linear_form, index - 1));
      if (err != NK_SUCCESS) {
        return err;
      }
    }
    if (index < to && unicode_has(cs->linear_exceptions[e].unicode, char_prop)) {
      uint32_t code = linear_code(cs->linear_form, index);
      nk_error_t err = push_interval(intervals, len, cap, code, code);
      if (err != NK_SUCCESS) {
        return err;
      }
    }
    from = index + 1;
  }
  return NK_SUCCESS;
}

// Appends the intervals of the codes of the linear area with `char_prop`: a range
// of indexes maps to one interval of codes (the codes between two codes of
// the area are not valid), and the indexes out of the ranges have no mapping
// (Cn, `cn`), except the exceptions.
static nk_error_t linear_prop_ranges(
  const ink_charset_t* cs,
  nk_char_prop_t char_prop,
  bool cn,
  uint32_t** intervals,
  size_t* len,
  size_t* cap
) {
  nk_ranges_t unicode_ranges = {0};
  bool by_ranges = ink_charset_unicode_prop_ranges(char_prop, &unicode_ranges) == NK_SUCCESS;
  uint32_t next = 0;  // the first index not walked yet
  for (size_t i = 0; i <= cs->linear_range_count; i++) {
    uint32_t gap_end = i < cs->linear_range_count ? cs->linear_ranges[i].first : linear_index_count(cs->linear_form);
    nk_error_t gap_err = linear_gap_prop_ranges(cs, char_prop, cn, next, gap_end, intervals, len, cap);
    if (gap_err != NK_SUCCESS) {
      return gap_err;
    }
    if (i == cs->linear_range_count) {
      break;
    }
    const ink_charset_linear_range_t* r = &cs->linear_ranges[i];
    uint32_t u_first = r->unicode;
    uint32_t u_last = r->unicode + (r->last - r->first);
    if (by_ranges) {
      for (size_t k = 0; k < unicode_ranges.len; k++) {
        uint32_t from = unicode_ranges.intervals[2 * k] > u_first ? unicode_ranges.intervals[2 * k] : u_first;
        uint32_t to = unicode_ranges.intervals[2 * k + 1] < u_last ? unicode_ranges.intervals[2 * k + 1] : u_last;
        if (from > to) {
          continue;
        }
        nk_error_t err = push_interval(
          intervals,
          len,
          cap,
          linear_code(cs->linear_form, r->first + (from - u_first)),
          linear_code(cs->linear_form, r->first + (to - u_first))
        );
        if (err != NK_SUCCESS) {
          return err;
        }
      }
    } else {
      for (uint32_t u = u_first; u <= u_last; u++) {
        if (unicode_has(u, char_prop)) {
          uint32_t code = linear_code(cs->linear_form, r->first + (u - u_first));
          nk_error_t err = push_interval(intervals, len, cap, code, code);
          if (err != NK_SUCCESS) {
            return err;
          }
        }
      }
    }
    next = r->last + 1;
  }
  return NK_SUCCESS;
}

nk_error_t ink_charset_mapped_prop_ranges(
  const ink_charset_t* cs,
  nk_char_prop_t char_prop,
  uint32_t** out_intervals,
  size_t* out_len,
  size_t* out_cap
) {
  *out_intervals = NULL;
  *out_len = 0;
  *out_cap = 0;
  if (char_prop > NK_MAX_CHAR_PROP) {
    return NK_ERR_UNSUPPORTED_CHAR_PROPERTY;
  }

  bool co = unmapped_has(true, char_prop);
  bool cn = unmapped_has(false, char_prop);
  size_t cap = 16;
  size_t len = 0;
  uint32_t* intervals = NARAKU_XMALLOC(cap * 2 * sizeof(uint32_t));
  if (intervals == NULL) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }

  // Walk the valid codes in order, with the user-defined area (the area of the
  // linear ranges is walked by ranges below).
  size_t p = 0;
  size_t d = 0;  // the next code with properties given directly
  for (size_t v = 0; v < cs->valid_count; v++) {
    for (uint32_t code = cs->valid[2 * v];; code++) {
      if (cs->linear_form != INK_CHARSET_LINEAR_NONE && ink_charset_linear_index(cs->linear_form, code) != UNMAPPED) {
        // The rest of this valid range is in the linear area (GB18030: the
        // codes from 0x81308130; INK_CHARSET_LINEAR_UNICODE: every code).
        break;
      }
      while (p < cs->private_use_count && cs->private_use[2 * p + 1] < code) {
        p++;
      }
      bool member;
      uint32_t u = mapped_unicode(cs, code);
      if (u != UNMAPPED) {
        member = unicode_has(u, char_prop);
      } else {
        while (d < cs->direct_props_code_count && cs->direct_props_codes[d].code < code) {
          d++;
        }
        if (d < cs->direct_props_code_count && cs->direct_props_codes[d].code == code) {
          member = direct_props_has(&cs->direct_props_sets[cs->direct_props_codes[d].set], char_prop);
        } else {
          member = p < cs->private_use_count && cs->private_use[2 * p] <= code ? co : cn;
        }
      }

      if (member) {
        if (len > 0 && intervals[2 * len - 1] + 1 == code) {
          intervals[2 * len - 1] = code;
        } else {
          if (len == cap) {
            uint32_t* grown = NARAKU_XREALLOC_SIZED(intervals, cap * 4 * sizeof(uint32_t), cap * 2 * sizeof(uint32_t));
            if (grown == NULL) {
              NARAKU_XFREE_SIZED(intervals, cap * 2 * sizeof(uint32_t));
              return NK_ERR_MEMORY_ALLOCATION_FAILED;
            }
            intervals = grown;
            cap *= 2;
          }
          intervals[2 * len] = code;
          intervals[2 * len + 1] = code;
          len++;
        }
      }
      if (code == cs->valid[2 * v + 1]) {
        break;
      }
    }
  }

  if (cs->linear_form != INK_CHARSET_LINEAR_NONE) {
    nk_error_t err = linear_prop_ranges(cs, char_prop, cn, &intervals, &len, &cap);
    if (err != NK_SUCCESS) {
      NARAKU_XFREE_SIZED(intervals, cap * 2 * sizeof(uint32_t));
      return err;
    }
  }

  *out_intervals = intervals;
  *out_len = len;
  *out_cap = cap;
  return NK_SUCCESS;
}

// ============================================================================
//
// The case folding and the constant names of a mapped charset of the code
// points as themselves (INK_CHARSET_LINEAR_UNICODE): those of Unicode for the
// codes of the linear ranges, and the tables of the charset for the codes out
// of them (`folds`, `unfolds` and `constant_start` have only these). The codes
// out of the ranges have no case in Unicode as code points (the private use
// characters of the emoji), and fold to codes of the ranges, which are their
// characters; the generator checks it.
//
// ============================================================================

size_t
ink_charset_unicode_form_fold(const ink_charset_t* cs, nk_case_fold_t case_fold, uint32_t code, uint32_t* out_codes) {
  if (ink_charset_unicode_form_may_fold(cs, code)) {
    size_t n = ink_charset_table_fold(cs, case_fold, code, out_codes);
    if (n != 1 || out_codes[0] != code) {
      return n;
    }
  }
  // A code out of the ranges without an entry folds to itself in Unicode too.
  return ink_charset_unicode_fold(ink_charset_unicode_form_case_fold(case_fold), code, out_codes);
}

// Whether the item `item` of the codes `codes` is a folding of its code (the
// Unicode charset lists also, with the full case folding, a code whose simple folding is
// the key but whose full folding is another one, e.g. U+1E9E for U+00DF).
static bool unicode_form_item_folds(nk_case_fold_t case_fold, const nk_unfold_item_t* item, const uint32_t* codes) {
  uint32_t folded[NK_MAX_FOLD_LEN];
  size_t n = ink_charset_unicode_fold(case_fold, item->code, folded);
  if (n != item->folded_len) {
    return false;
  }
  for (size_t i = 0; i < n; i++) {
    if (folded[i] != codes[i]) {
      return false;
    }
  }
  return true;
}

// Whether the item `a` comes after `b` (by the length of the folding, then by the code).
static inline bool unfold_item_after(const nk_unfold_item_t* a, const nk_unfold_item_t* b) {
  return a->folded_len != b->folded_len ? a->folded_len > b->folded_len : a->code > b->code;
}

size_t ink_charset_unicode_form_unfold(
  const ink_charset_t* cs,
  nk_case_fold_t case_fold,
  const uint32_t* codes,
  size_t len,
  nk_unfold_item_t* out_items,
  size_t cap,
  bool exact
) {
  nk_case_fold_t unicode_fold = ink_charset_unicode_form_case_fold(case_fold);
  // The items of Unicode, then those of the table.
  nk_unfold_item_t items[2 * NK_MAX_UNFOLD_ITEMS];
  size_t total = ink_charset_unicode_unfold(unicode_fold, codes, len, items, NK_MAX_UNFOLD_ITEMS, exact);
  size_t count = 0;
  for (size_t i = 0; i < total && i < NK_MAX_UNFOLD_ITEMS; i++) {
    if (unicode_form_item_folds(unicode_fold, &items[i], codes)) {
      items[count++] = items[i];
    }
  }
  if (cs->unfold_count > 0) {
    size_t extra = ink_charset_table_unfold(cs, case_fold, codes, len, items + count, NK_MAX_UNFOLD_ITEMS, exact);
    count += extra < NK_MAX_UNFOLD_ITEMS ? extra : NK_MAX_UNFOLD_ITEMS;
    // In the order of the tables of the mapped charsets: by the length of the
    // folding, then by the code (insertion sort: a few items).
    for (size_t i = 1; i < count; i++) {
      nk_unfold_item_t item = items[i];
      size_t j = i;
      while (j > 0 && unfold_item_after(&items[j - 1], &item)) {
        items[j] = items[j - 1];
        j--;
      }
      items[j] = item;
    }
  }
  for (size_t i = 0; i < count && i < cap; i++) {
    out_items[i] = items[i];
  }
  return count;
}

typedef struct {
  const ink_charset_t* cs;
  nk_case_fold_t case_fold;
  /** The next entry of `folds` to visit. */
  size_t next;
  ink_fold_visit_t callback;
  void* user_data;
} unicode_form_each_fold_t;

// Visits the codes of the table below `limit` not visited yet.
static nk_error_t unicode_form_each_table_fold(unicode_form_each_fold_t* each, uint64_t limit) {
  const ink_charset_t* cs = each->cs;
  while (each->next < cs->fold_count && cs->folds[each->next].code < limit) {
    uint32_t code = cs->folds[each->next].code;
    while (each->next < cs->fold_count && cs->folds[each->next].code == code) {
      each->next++;
    }
    uint32_t folded[NK_MAX_FOLD_LEN];
    size_t n = ink_charset_table_fold(cs, each->case_fold, code, folded);
    if (n != 1 || folded[0] != code) {
      nk_error_t err = each->callback(code, folded, n, each->user_data);
      if (err != NK_SUCCESS) {
        return err;
      }
    }
  }
  return NK_SUCCESS;
}

static nk_error_t unicode_form_each_fold_visit(uint32_t code, const uint32_t* folded, size_t len, void* user_data) {
  unicode_form_each_fold_t* each = user_data;
  nk_error_t err = unicode_form_each_table_fold(each, code);
  return err != NK_SUCCESS ? err : each->callback(code, folded, len, each->user_data);
}

nk_error_t ink_charset_unicode_form_each_fold(
  const ink_charset_t* cs,
  nk_case_fold_t case_fold,
  ink_fold_visit_t callback,
  void* user_data
) {
  // The codes of Unicode and of the table in the order of the codes (Unicode
  // visits its codes in order).
  unicode_form_each_fold_t each =
    {.cs = cs, .case_fold = case_fold, .next = 0, .callback = callback, .user_data = user_data};
  nk_error_t err =
    ink_charset_unicode_each_fold(ink_charset_unicode_form_case_fold(case_fold), unicode_form_each_fold_visit, &each);
  return err != NK_SUCCESS ? err : unicode_form_each_table_fold(&each, UINT64_MAX);
}

bool ink_charset_unicode_form_starts_constant(const ink_charset_t* cs, uint32_t code) {
  // The set has only codes above 0xFF (the generator checks it).
  const ink_constant_start_set_t* set = cs->constant_start;
  if (
    set->range_count > 0 && code >= set->ranges[0] && code <= set->ranges[2 * set->range_count - 1] &&
    ink_constant_start_set_contains(set, code)
  ) {
    return true;
  }
  // The rule of the sets of the other charsets, on the properties and the
  // case folding of Unicode; a code out of the ranges has none of them in
  // Unicode.
  return ink_charset_unicode_starts_constant_by_rule(code);
}

// ============================================================================
//
// The limited Unicode charsets: as a mapped charset whose codes up to
// `max_code` map to themselves, and whose other codes (the single-byte codes
// of the scheme above `max_code`) have no mapping (Cn).
//
// ============================================================================

// Whether `code` is a code of the scheme above the limit of `cs` (a
// single-byte code).
static bool beyond_limit_valid(const ink_charset_t* cs, nk_scheme_t scheme, uint32_t code) {
  return code > cs->max_code && code < 0x100 &&
         nk_scheme_info_is_single_byte_char(nk_scheme_info(scheme), (uint8_t)code);
}

bool ink_charset_unicode_limited_has(
  const ink_charset_t* cs,
  nk_scheme_t scheme,
  uint32_t code,
  nk_char_prop_t char_prop
) {
  if (char_prop > NK_MAX_CHAR_PROP) {
    return false;
  }
  if (code <= cs->max_code) {
    return unicode_has(code, char_prop);
  }
  return beyond_limit_valid(cs, scheme, code) && unmapped_has(false, char_prop);
}

nk_error_t ink_charset_unicode_limited_prop_ranges(
  const ink_charset_t* cs,
  nk_scheme_t scheme,
  nk_char_prop_t char_prop,
  uint32_t** out_intervals,
  size_t* out_len,
  size_t* out_cap
) {
  *out_intervals = NULL;
  *out_len = 0;
  *out_cap = 0;
  nk_ranges_t ranges;
  if (char_prop > NK_MAX_CHAR_PROP || ink_charset_unicode_prop_ranges(char_prop, &ranges) != NK_SUCCESS) {
    return NK_ERR_UNSUPPORTED_CHAR_PROPERTY;
  }

  size_t cap = ranges.len + 2;
  size_t len = 0;
  uint32_t* intervals = NARAKU_XMALLOC(cap * 2 * sizeof(uint32_t));
  if (intervals == NULL) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  nk_error_t err = NK_SUCCESS;
  // The ranges of the Unicode charset up to the limit.
  for (size_t i = 0; i < ranges.len && ranges.intervals[2 * i] <= cs->max_code && err == NK_SUCCESS; i++) {
    uint32_t to = ranges.intervals[2 * i + 1];
    err = push_interval(&intervals, &len, &cap, ranges.intervals[2 * i], to < cs->max_code ? to : cs->max_code);
  }
  // The codes of the scheme above the limit (Cn).
  if (unmapped_has(false, char_prop)) {
    for (uint32_t code = cs->max_code + 1; code < 0x100 && err == NK_SUCCESS; code++) {
      if (beyond_limit_valid(cs, scheme, code)) {
        err = push_interval(&intervals, &len, &cap, code, code);
      }
    }
  }
  if (err != NK_SUCCESS) {
    NARAKU_XFREE_SIZED(intervals, cap * 2 * sizeof(uint32_t));
    return err;
  }
  *out_intervals = intervals;
  *out_len = len;
  *out_cap = cap;
  return NK_SUCCESS;
}
