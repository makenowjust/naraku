// The Unicode charset, its table of the bits of the POSIX bracket classes and
// the like (the cprops 0..15, one lookup per code), and whether a code is
// uppercase or titlecase in the versions of Unicode: the part of the Unicode
// charset without the ranges of the properties and the case mapping (in
// src/encoding/charset/unicode.c), for a build that only asks about these (e.g. the
// profiles `prism` and `prism-minimal`, for the constant names).

#include <naraku_charset_internal.h>

#include "../../generated/ctype_unicode.gen.h"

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
  .max_code = 0x10FFFF,
};

// The codes 0x00..0x7F of the Unicode charset. Its codes are those of
// US-ASCII and ASCII-8BIT (ASCII-8BIT's 0x80..0xFF are bytes out of it).
const nk_charset_t nk_charset_unicode_ascii = {
  .format_version = NK_CHARSET_FORMAT_VERSION,
  .kind = NK_CHARSET_KIND_UNICODE,
  .unicode_codes = true,
  .scheme = NK_SCHEME_US_ASCII,
  .prop_count = 0,
  .props = NULL,
  .fold_count = 0,
  .folds = NULL,
  .unfold_count = 0,
  .unfolds = NULL,
  .max_code = 0x7F,
};

// The ctype cprops are 0..15 (a compile-time check).
typedef char
  nk_ctype_cprops_are_0_to_15[(NK_CPROP_NEWLINE == 0 && NK_CPROP_PUNCT == NK_CTYPE_CPROP_COUNT - 1) ? 1 : -1];

bool nk_charset_unicode_has_ctype(uint32_t code, nk_cprop_t cprop) {
  return code < 0x110000 && ((unicode_ctype_bits(code) >> cprop) & 1) != 0;
}

// ============================================================================
//
// Uppercase or titlecase in the versions of Unicode
//
// ============================================================================

#include "../../generated/upper_or_title_unicode.gen.h"

#define UNICODE_TITLECASE_RANGE_COUNT (sizeof(UNICODE_TITLECASE_RANGES) / sizeof(UNICODE_TITLECASE_RANGES[0]))
#define UNICODE_OLDER_VERSION_COUNT (sizeof(UNICODE_OLDER_VERSIONS) / sizeof(UNICODE_OLDER_VERSIONS[0]))
#define UNICODE_UPPER_OR_TITLE_DIFF_COUNT \
  (sizeof(UNICODE_UPPER_OR_TITLE_DIFFS) / sizeof(UNICODE_UPPER_OR_TITLE_DIFFS[0]))

// Whether `code` is a titlecase letter (Lt) of the latest version. They are a
// few codes in a narrow range, so most codes are out of it with two
// comparisons.
static bool unicode_is_titlecase_letter(uint32_t code) {
  if (code < UNICODE_TITLECASE_RANGES[0][0] || code > UNICODE_TITLECASE_RANGES[UNICODE_TITLECASE_RANGE_COUNT - 1][1]) {
    return false;
  }
  for (size_t i = 0; i < UNICODE_TITLECASE_RANGE_COUNT; i++) {
    if (code < UNICODE_TITLECASE_RANGES[i][0]) {
      return false;
    }
    if (code <= UNICODE_TITLECASE_RANGES[i][1]) {
      return true;
    }
  }
  return false;
}

// The answer of an older version than the latest: the answer of the latest
// version `latest`, unless `code` is one of the codes whose answer differs in
// some older version.
static bool unicode_upper_or_titlecase_in_older(uint32_t code, uint32_t unicode_version, bool latest) {
  // The newest of the older versions not newer than `unicode_version` (the
  // oldest one for a version older than all of them).
  size_t version_index = 0;
  while (version_index + 1 < UNICODE_OLDER_VERSION_COUNT &&
         UNICODE_OLDER_VERSIONS[version_index + 1] <= unicode_version) {
    version_index++;
  }

  // The first entry that does not end before `code`.
  size_t low = 0;
  size_t high = UNICODE_UPPER_OR_TITLE_DIFF_COUNT;
  while (low < high) {
    size_t mid = low + (high - low) / 2;
    if (UNICODE_UPPER_OR_TITLE_DIFFS[mid].to < code) {
      low = mid + 1;
    } else {
      high = mid;
    }
  }
  if (low < UNICODE_UPPER_OR_TITLE_DIFF_COUNT && UNICODE_UPPER_OR_TITLE_DIFFS[low].from <= code) {
    return ((UNICODE_UPPER_OR_TITLE_DIFFS[low].older_members >> version_index) & 1) != 0;
  }
  return latest;
}

bool nk_unicode_is_upper_or_titlecase(uint32_t code, uint32_t unicode_version) {
  if (code >= 0x110000) {
    return false;
  }
  bool result = ((unicode_ctype_bits(code) >> NK_CPROP_UPPER) & 1) != 0 || unicode_is_titlecase_letter(code);
  if (unicode_version < NK_UNICODE_VERSION) {
    result = unicode_upper_or_titlecase_in_older(code, unicode_version, result);
  }
  return result;
}
