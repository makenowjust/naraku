#include <naraku_charset_internal.h>

#include <stdlib.h>  // for malloc, realloc, free

// ============================================================================
//
// Mapped charsets: the consistent charsets of non-Unicode encodings
// (consistent-charset-runtime-form-and-cache). The properties of a code are
// those of its Unicode character; a code without a mapping is Co in the
// user-defined area, and Cn otherwise (unmappable-codes-by-reason).
//
// ============================================================================

#define UNMAPPED NK_CHARSET_UNMAPPED

static uint32_t exception_unicode(const nk_charset_t* cs, uint32_t code) {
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

static uint32_t mapped_unicode(const nk_charset_t* cs, uint32_t code) {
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
      const nk_charset_mapping_row_t* r = &cs->mapping_rows[mid];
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

uint32_t nk_charset_mapped_to_unicode(const nk_charset_t* cs, uint32_t code) {
  return mapped_unicode(cs, code);
}

uint32_t nk_charset_mapped_case_unicode(const nk_charset_t* cs, uint32_t code) {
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

uint32_t nk_charset_mapped_from_unicode(const nk_charset_t* cs, uint32_t u) {
  size_t lo = 0;
  size_t hi = cs->reverse_mapping_count;
  while (lo < hi) {
    size_t mid = lo + (hi - lo) / 2;
    if (cs->reverse_mappings[mid].unicode < u) {
      lo = mid + 1;
    } else if (cs->reverse_mappings[mid].unicode > u) {
      hi = mid;
    } else {
      return cs->reverse_mappings[mid].code;
    }
  }
  return UNMAPPED;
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

static bool unicode_has(uint32_t u, nk_cprop_t cprop) {
  if (cprop < NK_CTYPE_CPROP_COUNT) {
    return nk_charset_unicode_has_ctype(u, cprop);
  }
  nk_ranges_t ranges;
  if (nk_charset_unicode_prop_ranges(cprop, &ranges) != NK_SUCCESS) {
    return false;
  }
  return nk_ranges_contain(ranges.intervals, ranges.len, u);
}

// The properties of a code without a mapping: those of a code of the private
// use area (Co) or of an unassigned code (Cn) for the POSIX classes and the
// like, and the general category, Any, Assigned and the script Unknown.
static bool unmapped_has(bool private_use, nk_cprop_t cprop) {
  if (cprop < NK_CTYPE_CPROP_COUNT) {
    return nk_charset_unicode_has_ctype(private_use ? 0xE000 : 0x0378, cprop);
  }
  switch (cprop) {
    case NK_CPROP_ANY:
    case NK_CPROP_GENERAL_CATEGORY_OTHER:
    case NK_CPROP_SCRIPT_UNKNOWN:
    case NK_CPROP_SCRIPT_EXTENSIONS_UNKNOWN:
      return true;
    case NK_CPROP_ASSIGNED:
    case NK_CPROP_GENERAL_CATEGORY_PRIVATE_USE:
      return private_use;
    case NK_CPROP_GENERAL_CATEGORY_UNASSIGNED:
      return !private_use;
    default:
      return false;
  }
}

nk_prop_kind_t nk_charset_mapped_prop_kind(nk_cprop_t cprop) {
  return cprop <= NK_MAX_CPROP ? NK_PROP_DERIVED : NK_PROP_UNSUPPORTED;
}

bool nk_charset_mapped_has(const nk_charset_t* cs, uint32_t code, nk_cprop_t cprop) {
  if (cprop > NK_MAX_CPROP) {
    return false;
  }
  uint32_t u = mapped_unicode(cs, code);
  if (u != UNMAPPED) {
    return unicode_has(u, cprop);
  }
  if (!in_ranges(cs->valid, cs->valid_count, code)) {
    return false;
  }
  return unmapped_has(in_ranges(cs->private_use, cs->private_use_count, code), cprop);
}

nk_error_t
nk_charset_mapped_prop_ranges(const nk_charset_t* cs, nk_cprop_t cprop, uint32_t** out_intervals, size_t* out_len) {
  *out_intervals = NULL;
  *out_len = 0;
  if (cprop > NK_MAX_CPROP) {
    return NK_ERR_UNSUPPORTED_CHAR_PROPERTY;
  }

  bool co = unmapped_has(true, cprop);
  bool cn = unmapped_has(false, cprop);
  size_t cap = 16;
  size_t len = 0;
  uint32_t* intervals = malloc(cap * 2 * sizeof(uint32_t));
  if (intervals == NULL) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }

  // Walk the valid codes in order, with the user-defined area.
  size_t p = 0;
  for (size_t v = 0; v < cs->valid_count; v++) {
    for (uint32_t code = cs->valid[2 * v];; code++) {
      while (p < cs->private_use_count && cs->private_use[2 * p + 1] < code) {
        p++;
      }
      bool member;
      uint32_t u = mapped_unicode(cs, code);
      if (u != UNMAPPED) {
        member = unicode_has(u, cprop);
      } else {
        member = p < cs->private_use_count && cs->private_use[2 * p] <= code ? co : cn;
      }

      if (member) {
        if (len > 0 && intervals[2 * len - 1] + 1 == code) {
          intervals[2 * len - 1] = code;
        } else {
          if (len == cap) {
            cap *= 2;
            uint32_t* grown = realloc(intervals, cap * 2 * sizeof(uint32_t));
            if (grown == NULL) {
              free(intervals);
              return NK_ERR_MEMORY_ALLOCATION_FAILED;
            }
            intervals = grown;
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

  *out_intervals = intervals;
  *out_len = len;
  return NK_SUCCESS;
}
