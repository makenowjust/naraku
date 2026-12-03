#include <internal/naraku_charset_internal.h>
#include <internal/naraku_name_hash_internal.h>

#include <string.h>  // for memcmp, memcpy, memset, strlen

#include "generated/char_names_unicode.gen.h"

// ============================================================================
//
// The names of the characters: a name is normalized to its key by the loose
// matching of UAX #44 for the names of characters (UAX44-LM2), and the key is
// a name derived by rule (a Hangul syllable, or a prefix and a code) or the
// key of a name of the table of tools/gen_char_names.rb (the names of
// UnicodeData.txt, the aliases and the named sequences), which is found by
// the perfect hash and compared with the name of its slot.
//
// ============================================================================

#if CHAR_NAME_SEQUENCE_MAX_CODES > NK_MAX_CHAR_NAME_CODES
#error "a named sequence longer than NK_MAX_CHAR_NAME_CODES"
#endif

static inline bool is_alnum(uint8_t c) {
  return (c >= '0' && c <= '9') || (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z');
}

static inline uint8_t to_lower(uint8_t c) {
  return (uint8_t)(c >= 'A' && c <= 'Z' ? c + ('a' - 'A') : c);
}

// Normalizes the name `name[0..n)` to its key in `key` (CHAR_NAME_MAX_BYTES
// bytes and 8 bytes of zeros after the key, for its hash). The key is the name
// without white space and `_`, without the medial hyphens, in lowercase
// (UAX44-LM2: "ignore case, whitespace, underscore ('_'), and all medial
// hyphens except the hyphen in U+1180 HANGUL JUNGSEONG O-E"). A medial hyphen
// is a hyphen between two letters or digits of the name as it is written,
// not after white space is removed. The white space is the characters of ASCII
// with White_Space (UAX #44 defines white space as the property White_Space,
// and the name is ASCII bytes): U+0009..U+000D and U+0020.
//
// The hyphen of U+1180 is kept when the name is written as the name of
// U+1180 with a medial hyphen at its place. Returns false for a name that no
// key may be (a byte other than these, or a key longer than the longest).
static bool normalize(const uint8_t* name, size_t n, uint8_t* key, size_t* out_len) {
  size_t len = 0;
  bool hyphen_at_kept = false;
  for (size_t i = 0; i < n; i++) {
    uint8_t c = name[i];
    if (c == ' ' || c == '_' || (c >= '\t' && c <= '\r')) {
      continue;
    }
    if (c == '-' && i > 0 && i + 1 < n && is_alnum(name[i - 1]) && is_alnum(name[i + 1])) {
      hyphen_at_kept = hyphen_at_kept || len == CHAR_NAME_HYPHEN_KEPT_AT;
      continue;
    }
    if (!is_alnum(c) && c != '-') {
      return false;
    }
    if (len == CHAR_NAME_MAX_BYTES) {
      return false;
    }
    key[len++] = to_lower(c);
  }
  static const char hyphen_kept_loose_key[] = CHAR_NAME_HYPHEN_KEPT_LOOSE_KEY;
  if (hyphen_at_kept && len == sizeof(hyphen_kept_loose_key) - 1 && memcmp(key, hyphen_kept_loose_key, len) == 0) {
    memmove(key + CHAR_NAME_HYPHEN_KEPT_AT + 1, key + CHAR_NAME_HYPHEN_KEPT_AT, len - CHAR_NAME_HYPHEN_KEPT_AT);
    key[CHAR_NAME_HYPHEN_KEPT_AT] = '-';
    len++;
  }
  memset(key + len, 0, 8);
  *out_len = len;
  return true;
}

// ----------------------------------------------------------------------------
// The names derived by rule
// ----------------------------------------------------------------------------

// Whether `key[0..len)` begins with the string `prefix`; sets `*rest` after it.
static bool starts_with(const uint8_t* key, size_t len, const char* prefix, size_t* rest) {
  // Most of the prefixes differ from the key at the first byte.
  if (prefix[0] != '\0' && (len == 0 || key[0] != (uint8_t)prefix[0])) {
    return false;
  }
  size_t k = strlen(prefix);
  if (k > len || memcmp(key, prefix, k) != 0) {
    return false;
  }
  *rest = k;
  return true;
}

// The code of a Hangul syllable whose key after the prefix is `key[0..len)`
// (the short names of its jamos L, V and T), or false.
static bool hangul_code(const uint8_t* key, size_t len, uint32_t* out_code) {
  for (uint32_t l = 0; l < sizeof(CHAR_NAME_JAMO_L) / sizeof(CHAR_NAME_JAMO_L[0]); l++) {
    size_t at_v;
    if (!starts_with(key, len, CHAR_NAME_JAMO_L[l], &at_v)) {
      continue;
    }
    for (uint32_t v = 0; v < sizeof(CHAR_NAME_JAMO_V) / sizeof(CHAR_NAME_JAMO_V[0]); v++) {
      size_t at_t;
      if (!starts_with(key + at_v, len - at_v, CHAR_NAME_JAMO_V[v], &at_t)) {
        continue;
      }
      at_t += at_v;
      for (uint32_t t = 0; t < sizeof(CHAR_NAME_JAMO_T) / sizeof(CHAR_NAME_JAMO_T[0]); t++) {
        size_t t_len = strlen(CHAR_NAME_JAMO_T[t]);
        if (t_len == len - at_t && memcmp(key + at_t, CHAR_NAME_JAMO_T[t], t_len) == 0) {
          // The Unicode Standard, 3.12: SBase + (LIndex * VCount + VIndex) * TCount + TIndex.
          *out_code = 0xAC00 + (l * 21 + v) * 28 + t;
          return true;
        }
      }
    }
  }
  return false;
}

// The code of `key[0..len)` as the 4 to 6 digits of lowercase hexadecimal of
// a name derived from the code (without more zeros), or false.
static bool hex_code(const uint8_t* key, size_t len, uint32_t* out_code) {
  if (len < 4 || len > 6 || (len > 4 && key[0] == '0')) {
    return false;
  }
  uint32_t code = 0;
  for (size_t i = 0; i < len; i++) {
    uint8_t c = key[i];
    uint32_t digit;
    if (c >= '0' && c <= '9') {
      digit = (uint32_t)(c - '0');
    } else if (c >= 'a' && c <= 'f') {
      digit = (uint32_t)(c - 'a' + 10);
    } else {
      return false;
    }
    code = code * 16 + digit;
  }
  *out_code = code;
  return true;
}

// The code of a name derived by rule, or false.
static bool derived_code(const uint8_t* key, size_t len, uint32_t* out_code) {
  size_t rest;
  if (starts_with(key, len, CHAR_NAME_HANGUL_KEY, &rest) && hangul_code(key + rest, len - rest, out_code)) {
    return true;
  }
  for (size_t p = 0; p < CHAR_NAME_PATTERN_COUNT; p++) {
    uint32_t code;
    if (!starts_with(key, len, CHAR_NAME_PATTERN_KEYS[p], &rest) || !hex_code(key + rest, len - rest, &code)) {
      continue;
    }
    for (size_t r = CHAR_NAME_PATTERN_RANGE_STARTS[p]; r < CHAR_NAME_PATTERN_RANGE_STARTS[p + 1]; r++) {
      if (code >= CHAR_NAME_PATTERN_RANGES[2 * r] && code <= CHAR_NAME_PATTERN_RANGES[2 * r + 1]) {
        *out_code = code;
        return true;
      }
    }
  }
  return false;
}

// ----------------------------------------------------------------------------
// The table
// ----------------------------------------------------------------------------

// The phrase of `record`: the number of its bytes, then the numbers of its words.
static const uint8_t* record_phrase(uint32_t record) {
  const uint8_t* phrase = CHAR_NAME_PHRASES + CHAR_NAME_RECORD_BLOCKS[record / CHAR_NAME_RECORD_BLOCK];
  for (uint32_t i = record % CHAR_NAME_RECORD_BLOCK; i > 0; i--) {
    phrase += 1 + phrase[0];
  }
  return phrase;
}

// The word `id` of the lexicon (its last byte has the high bit).
static const uint8_t* lexicon_word(uint32_t id) {
  const uint8_t* word = CHAR_NAME_LEXICON + CHAR_NAME_WORD_BLOCKS[id / CHAR_NAME_WORD_BLOCK];
  for (uint32_t i = id % CHAR_NAME_WORD_BLOCK; i > 0; i--) {
    while ((*word++ & 0x80) == 0) {}
  }
  return word;
}

// Whether the key of the name of `record` is `key[0..len)`: the words of the
// phrase, without the medial hyphens (but the hyphen of U+1180), in
// lowercase. The words are separated by one space in the name, so a hyphen at
// an end of a word is not medial.
static bool record_has_key(uint32_t record, const uint8_t* key, size_t len) {
  const uint8_t* phrase = record_phrase(record);
  const uint8_t* end = phrase + 1 + phrase[0];
  bool keep_hyphens = record == CHAR_NAME_HYPHEN_KEPT_RECORD;
  size_t k = 0;
  for (const uint8_t* p = phrase + 1; p < end;) {
    uint32_t id = *p++;
    if (id >= CHAR_NAME_ONE_BYTE_WORDS) {
      id = CHAR_NAME_ONE_BYTE_WORDS + (((id - CHAR_NAME_ONE_BYTE_WORDS) << 8) | *p++);
    }
    const uint8_t* word = lexicon_word(id);
    uint8_t previous = 0;
    for (bool last = false; !last; word++) {
      uint8_t c = *word & 0x7F;
      last = (*word & 0x80) != 0;
      bool medial = c == '-' && !last && is_alnum(previous) && is_alnum(word[1] & 0x7F);
      previous = c;
      if (medial && !keep_hyphens) {
        continue;
      }
      if (k == len || key[k] != to_lower(c)) {
        return false;
      }
      k++;
    }
  }
  return k == len;
}

// The code of the name of `record` (of UnicodeData.txt): by the run of
// consecutive codes that has the record.
static uint32_t name_code(uint32_t record) {
  size_t lo = 0;
  size_t hi = CHAR_NAME_RUN_COUNT;
  while (hi - lo > 1) {
    size_t mid = lo + (hi - lo) / 2;
    if (CHAR_NAME_RUN_RECORDS[mid] <= record) {
      lo = mid;
    } else {
      hi = mid;
    }
  }
  return CHAR_NAME_RUN_CODES[lo] + (record - CHAR_NAME_RUN_RECORDS[lo]);
}

// Looks up `name` in Unicode: writes its code points to `out_codes`
// (CHAR_NAME_SEQUENCE_MAX_CODES) and their number to `out_count`, and
// whether it is a named sequence to `out_sequence`.
static bool lookup_unicode(const uint8_t* name, size_t n, uint32_t* out_codes, size_t* out_count, bool* out_sequence) {
  uint8_t key[CHAR_NAME_MAX_BYTES + 8];
  size_t len;
  if (!normalize(name, n, key, &len) || len == 0) {
    return false;
  }
  *out_sequence = false;
  *out_count = 1;
  if (derived_code(key, len, &out_codes[0])) {
    return true;
  }
  uint32_t slot =
    ink_name_hash_slot(ink_name_hash(key, len), CHAR_NAME_DISPLACEMENTS, CHAR_NAME_BUCKET_COUNT, CHAR_NAME_SLOT_COUNT);
  uint32_t record = CHAR_NAME_SLOTS[slot];
  if (record == CHAR_NAME_EMPTY_SLOT || !record_has_key(record, key, len)) {
    return false;
  }
  if (record < CHAR_NAME_NAME_COUNT) {
    out_codes[0] = name_code(record);
  } else if (record < CHAR_NAME_NAME_COUNT + CHAR_NAME_ALIAS_COUNT) {
    out_codes[0] = CHAR_NAME_ALIAS_CODES[record - CHAR_NAME_NAME_COUNT];
  } else {
    const uint32_t* string =
      CHAR_NAME_SEQUENCE_CODES + CHAR_NAME_SEQUENCE_STARTS[record - CHAR_NAME_NAME_COUNT - CHAR_NAME_ALIAS_COUNT];
    *out_sequence = true;
    *out_count = string[0];
    memcpy(out_codes, string + 1, string[0] * sizeof(uint32_t));
  }
  return true;
}

nk_error_t nk_encoding_char_name_lookup(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  const uint8_t* name,
  size_t n,
  nk_char_name_t* out_char_name
) {
  bool unicode_codes = (nk_scheme_info(enc->scheme)->flags & NK_SCHEME_FLAG_UNICODE_CODES) != 0;
  // A compat charset has no mapping to Unicode.
  if (!unicode_codes && m == NK_CHARSET_COMPAT) {
    return NK_ERR_UNSUPPORTED_ENCODING;
  }
  uint32_t codes[CHAR_NAME_SEQUENCE_MAX_CODES];
  size_t count;
  bool sequence;
  if (!lookup_unicode(name, n, codes, &count, &sequence)) {
    return NK_ERR_INVALID_CHAR_NAME;
  }
  if (!unicode_codes) {
    // The consistent charset: the Unicode charset limited to ASCII (US-ASCII
    // and ASCII-8BIT), or a mapped charset.
    const ink_charset_t* cs = enc->consistent_charset;
    for (size_t i = 0; i < count; i++) {
      uint32_t code = INK_CHARSET_UNMAPPED;
      if (cs->kind == INK_CHARSET_KIND_UNICODE) {
        code = codes[i] <= cs->max_code ? codes[i] : INK_CHARSET_UNMAPPED;
      } else if (cs->kind == INK_CHARSET_KIND_MAPPED) {
        code = ink_charset_mapped_from_unicode(cs, codes[i]);
      }
      if (code == INK_CHARSET_UNMAPPED) {
        return NK_ERR_CHAR_NAME_NOT_IN_ENCODING;
      }
      codes[i] = code;
    }
  }
  out_char_name->kind = sequence ? NK_CHAR_NAME_SEQUENCE : NK_CHAR_NAME_CHAR;
  out_char_name->string[0] = (uint32_t)count;
  memcpy(out_char_name->string + 1, codes, count * sizeof(uint32_t));
  return NK_SUCCESS;
}
