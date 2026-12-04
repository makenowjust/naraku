/**
 * Invariants of the case mapping of strings (`nk_encoding_case_map`), for the
 * charsets of every encoding, on random strings of the codes that change case
 * and of other valid codes:
 *
 * - All the input is read, and the output is within the bound; `modified`
 *   tells whether the output differs from the input.
 * - Mapping in pieces, with the state carried over, into outputs of random
 *   sizes gives the same output and the same `modified`: an output too small
 *   for the next character takes nothing (`no_room` for the first one), and
 *   the bound of a character is enough.
 * - Without a locale, the output is the concatenation of the mappings of
 *   the codes (`nk_encoding_case_map_code`; the first by the operation, the
 *   others by downcase for capitalize), where Σ of Unicode becomes the final ς
 *   by the definition of Final_Sigma; the strings with another code whose
 *   mapping depends on the codes around it are not compared.
 * - A string with an invalid character is read up to it, with
 *   `NK_ERR_INVALID_BYTE_SEQUENCE`, and the output is that of the text before
 *   it. An invalid locale reads nothing.
 *
 * And the simple mappings of the Unicode charset (`ink_unicode_case_simple_map`)
 * are the same as its case mapping (`ink_charset_unicode_case_map`) for every
 * code that has one, operation and locale that they are taken for.
 *
 * And a code without a Unicode character in the consistent charset of a
 * non-Unicode encoding has no case in either mode, which the case mapping
 * through Unicode of the consistent mode takes for granted (it leaves such a
 * code as it is): for every valid code of the scheme without one, neither
 * charset gives it a property of case, and no case mapping nor case folding
 * changes it. (So a code with case in the compat mode has a Unicode
 * character in the consistent mode.)
 */

#include "test_support.h"

#include <naraku/internal/charset.h>

#include "../../src/encoding/generated/case_info_unicode.gen.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static const char* const OP_NAMES[] = {"upcase", "downcase", "capitalize", "swapcase", "fold"};

// Code points around the conditional mappings and the locales, used when
// the codes are Unicode code points.
static const uint32_t UNICODE_CONTEXT_CODES[] = {
  0x0049, 0x0069, 0x004A, 0x006A, 0x0130, 0x0131, 0x012E, 0x00CC, 0x00CD, 0x0128, 0x03A3, 0x03C3,
  0x03C2, 0x0391, 0x0027, 0x0301, 0x0307, 0x0316, 0x0300, 0x00DF, 0x1E9E, 0x01C5, 0x1C90, 0x10D0,
};

#define POOL_MAX 96
// The lengths of the long strings of a few codes: of 64 bytes or more in every
// scheme (the case mapping keeps the mappings in such a text).
#define LONG_MIN_CODES 64
#define LONG_MAX_CODES 80

typedef struct {
  uint32_t codes[POOL_MAX];
  size_t count;
} code_pool_t;

static size_t
map_text(const charset_unit_t* unit, nk_case_map_op_t op, const uint8_t* src, size_t n, uint8_t* dst, size_t cap) {
  nk_case_map_t r =
    nk_encoding_case_map(unit->encoding, unit->mode, op, NK_CASE_MAP_LOCALE_NONE, NULL, src, n, dst, cap);
  return r.error == NK_SUCCESS && r.read == n ? r.written : (size_t)-1;
}

// Whether the downcase of `code` after "A" differs from the downcase of the
// code alone (Final_Sigma and the like).
static bool is_contextual(const charset_unit_t* unit, uint32_t code) {
  nk_scheme_t s = unit->encoding->scheme;
  uint8_t src[2 * NK_SCHEME_MAX_CHAR_LEN];
  size_t a_len = test_encode(s, 'A', src, sizeof(src));
  size_t c_len = test_encode(s, code, src + a_len, sizeof(src) - a_len);
  uint8_t together[64];
  uint8_t alone_a[64];
  uint8_t alone_c[64];
  size_t together_len = map_text(unit, NK_CASE_MAP_DOWNCASE, src, a_len + c_len, together, sizeof(together));
  size_t a_out = map_text(unit, NK_CASE_MAP_DOWNCASE, src, a_len, alone_a, sizeof(alone_a));
  size_t c_out = map_text(unit, NK_CASE_MAP_DOWNCASE, src + a_len, c_len, alone_c, sizeof(alone_c));
  if (together_len == (size_t)-1 || a_out == (size_t)-1 || c_out == (size_t)-1) {
    return true;
  }
  return together_len != a_out + c_out || memcmp(together, alone_a, a_out) != 0 ||
         memcmp(together + a_out, alone_c, c_out) != 0;
}

// Final_Sigma (the Unicode Standard, 3.13, Table 3-17): preceded by a cased
// letter and case-ignorable ones, and not followed by case-ignorable ones and
// a cased letter.
static bool final_sigma(const nk_encoding_t* enc, const uint32_t* codes, size_t len, size_t index) {
#define CASED(c) nk_encoding_has(enc, NK_CHARSET_COMPAT, (c), NK_CHAR_PROP_CASED)
#define SKIPPED(c) (nk_encoding_has(enc, NK_CHARSET_COMPAT, (c), NK_CHAR_PROP_CASE_IGNORABLE) && !CASED(c))
  size_t before = index;
  while (before > 0 && SKIPPED(codes[before - 1])) {
    before--;
  }
  size_t after = index + 1;
  while (after < len && SKIPPED(codes[after])) {
    after++;
  }
  return before > 0 && CASED(codes[before - 1]) && !(after < len && CASED(codes[after]));
#undef CASED
#undef SKIPPED
}

static bool unicode_charset(const charset_unit_t* unit) {
  return (nk_scheme_info(unit->encoding->scheme)->flags & NK_SCHEME_FLAG_UNICODE_CODES) != 0;
}

static void make_pool(const charset_unit_t* unit, code_pool_t* pool, test_rng_t* rng) {
  const nk_encoding_t* enc = unit->encoding;
  nk_scheme_t s = enc->scheme;
  const test_codes_t* valid = test_valid_codes(s);
  pool->count = 0;
  if (nk_scheme_info(s)->flags & NK_SCHEME_FLAG_UNICODE_CODES) {
    for (size_t i = 0; i < sizeof(UNICODE_CONTEXT_CODES) / sizeof(UNICODE_CONTEXT_CODES[0]); i++) {
      pool->codes[pool->count++] = UNICODE_CONTEXT_CODES[i];
    }
  }
  // The codes that change case, found among random valid codes, and a few
  // codes at random.
  size_t changing_target = pool->count + 48;
  for (size_t tries = 0; tries < 200000 && pool->count < changing_target; tries++) {
    uint32_t code = valid->codes[test_rng_below(rng, (uint32_t)valid->count)];
    uint32_t up[NK_MAX_CASE_MAP_LEN];
    uint32_t down[NK_MAX_CASE_MAP_LEN];
    size_t up_n = nk_encoding_case_map_code(enc, unit->mode, NK_CASE_MAP_UPCASE, NK_CASE_MAP_LOCALE_NONE, code, up);
    size_t down_n =
      nk_encoding_case_map_code(enc, unit->mode, NK_CASE_MAP_DOWNCASE, NK_CASE_MAP_LOCALE_NONE, code, down);
    bool changes = !(up_n == 1 && up[0] == code) || !(down_n == 1 && down[0] == code);
    if (changes || tries % 64 == 0) {
      pool->codes[pool->count++] = code;
    }
  }
  while (pool->count < POOL_MAX) {
    pool->codes[pool->count++] = valid->codes[test_rng_below(rng, (uint32_t)valid->count)];
  }
}

// The codes of the valid characters of `p[0..n)` (at most `cap`); returns their number.
static size_t text_codes(nk_scheme_t s, const uint8_t* p, size_t n, uint32_t* out, size_t cap) {
  size_t count = 0;
  for (size_t i = 0; i < n;) {
    nk_char_t c = nk_scheme_next(s, p + i, n - i);
    if (c.status != NK_CHAR_VALID) {
      break;
    }
    if (count < cap) {
      out[count] = c.code;
    }
    count++;
    i += c.len;
  }
  return count;
}

// Whether the codes have a code whose mapping depends on the codes around it,
// other than Σ of Unicode (compared by the definition of Final_Sigma).
static bool has_contextual(const charset_unit_t* unit, const uint32_t* codes, size_t len) {
  uint32_t checked[16];
  size_t checked_count = 0;
  for (size_t i = 0; i < len; i++) {
    uint32_t code = codes[i];
    if (unicode_charset(unit) && code == 0x03A3) {
      continue;
    }
    bool seen = false;
    for (size_t k = 0; k < checked_count && !seen; k++) {
      seen = checked[k] == code;
    }
    if (seen) {
      continue;
    }
    if (is_contextual(unit, code)) {
      return true;
    }
    if (checked_count < sizeof(checked) / sizeof(checked[0])) {
      checked[checked_count++] = code;
    }
  }
  return false;
}

void test_check_case_map_text(
  const charset_unit_t* unit,
  nk_case_map_op_t op,
  nk_case_map_locale_t locale,
  const uint8_t* src,
  size_t n,
  uint64_t seed
) {
  const nk_encoding_t* enc = unit->encoding;
  nk_charset_mode_t m = unit->mode;
  nk_scheme_t s = enc->scheme;
  const char* name = unit->name;
  const char* hex = test_hex(src, n);
  size_t max_len = nk_scheme_info(s)->max_len;
  size_t bound = nk_encoding_case_map_bound(enc, op, n);
  test_buf_t whole = {NULL, 0, 0};
  test_buf_t pieces = {NULL, 0, 0};
  test_buf_t expected = {NULL, 0, 0};
  uint32_t* codes = NULL;

  // An invalid locale: nothing is read or written.
  if ((unsigned)locale > NK_CASE_MAP_LOCALE_ASCII) {
    uint8_t dst[8];
    nk_case_map_t r = nk_encoding_case_map(enc, m, op, locale, NULL, src, n, dst, sizeof(dst));
    CHECK(
      r.error == NK_ERR_INVALID_CASE_MAP_LOCALE && r.read == 0 && r.written == 0 && !r.modified,
      "%s: %s with the locale %d: error %d",
      name,
      OP_NAMES[op],
      (int)locale,
      (int)r.error
    );
    return;
  }

  // The whole text at once: read up to the first invalid character, within the bound.
  size_t valid_n = nk_scheme_scan(s, src, n).first_invalid;
  test_buf_reserve(&whole, bound + 1);
  nk_case_map_t r = nk_encoding_case_map(enc, m, op, locale, NULL, src, n, whole.bytes, bound);
  if (!CHECK(
        r.error == (valid_n < n ? NK_ERR_INVALID_BYTE_SEQUENCE : NK_SUCCESS) && r.read == valid_n &&
          r.written <= bound && !r.no_room,
        "%s: %s/%d of %s: read %zu, written %zu, error %d, no_room %d (the first invalid at %zu)",
        name,
        OP_NAMES[op],
        (int)locale,
        hex,
        r.read,
        r.written,
        (int)r.error,
        (int)r.no_room,
        valid_n
      )) {
    goto done;
  }
  whole.len = r.written;
  bool same = whole.len == valid_n && memcmp(whole.bytes, src, valid_n) == 0;
  CHECK(
    r.modified == !same,
    "%s: %s/%d of %s: modified %d, but %s",
    name,
    OP_NAMES[op],
    (int)locale,
    hex,
    (int)r.modified,
    test_hex(whole.bytes, whole.len)
  );

  // The text before an invalid character maps to the same.
  if (valid_n < n) {
    uint8_t* prefix = test_xmalloc(valid_n);
    memcpy(prefix, src, valid_n);
    test_buf_reserve(&expected, bound + 1);
    nk_case_map_t before = nk_encoding_case_map(enc, m, op, locale, NULL, prefix, valid_n, expected.bytes, bound);
    CHECK(
      before.error == NK_SUCCESS && before.read == valid_n && before.written == whole.len &&
        memcmp(expected.bytes, whole.bytes, whole.len) == 0 && before.modified == r.modified,
      "%s: %s/%d of %s: the text before the invalid character at %zu maps to %s",
      name,
      OP_NAMES[op],
      (int)locale,
      hex,
      valid_n,
      test_hex(expected.bytes, before.written <= bound ? before.written : 0)
    );
    free(prefix);
  }

  // In pieces, with the state carried over: outputs of random sizes (from none
  // to more than a character needs). When the next character does not fit,
  // nothing is read or written (`no_room` for the first one), and the output
  // grown to the bound of a character takes it.
  {
    test_rng_t rng = test_rng_new(seed);
    nk_case_map_state_t state = NK_CASE_MAP_STATE_INIT;
    size_t char_bound = nk_encoding_case_map_bound(enc, op, max_len);
    bool modified = false;
    size_t offset = 0;
    while (offset < valid_n) {
      uint32_t kind = test_rng_below(&rng, 4);
      size_t cap = kind == 0   ? test_rng_below(&rng, 4)
                   : kind == 1 ? char_bound + test_rng_below(&rng, 7)
                               : test_rng_below(&rng, (uint32_t)(2 * char_bound + 1));
      test_buf_reserve(&pieces, cap + 1);
      nk_case_map_t p =
        nk_encoding_case_map(enc, m, op, locale, &state, src + offset, n - offset, pieces.bytes + pieces.len, cap);
      if (p.no_room) {
        if (!CHECK(
              p.error == NK_SUCCESS && p.read == 0 && p.written == 0,
              "%s: %s/%d of %s: no room at %zu with %zu bytes, but read %zu, written %zu, error %d",
              name,
              OP_NAMES[op],
              (int)locale,
              hex,
              offset,
              cap,
              p.read,
              p.written,
              (int)p.error
            )) {
          goto done;
        }
        cap = char_bound;
        test_buf_reserve(&pieces, cap + 1);
        p = nk_encoding_case_map(enc, m, op, locale, &state, src + offset, n - offset, pieces.bytes + pieces.len, cap);
      }
      bool at_invalid = offset + p.read == valid_n && valid_n < n;
      if (!CHECK(
            p.read > 0 && p.written <= cap && !p.no_room &&
              p.error == (at_invalid ? NK_ERR_INVALID_BYTE_SEQUENCE : NK_SUCCESS),
            "%s: %s/%d of %s: a piece at %zu with %zu bytes: read %zu, written %zu, error %d, no_room %d",
            name,
            OP_NAMES[op],
            (int)locale,
            hex,
            offset,
            cap,
            p.read,
            p.written,
            (int)p.error,
            (int)p.no_room
          )) {
        goto done;
      }
      offset += p.read;
      pieces.len += p.written;
      modified = modified || p.modified;
    }
    CHECK(
      pieces.len == whole.len && memcmp(pieces.bytes, whole.bytes, whole.len) == 0 && modified == r.modified,
      "%s: %s/%d of %s: in pieces %s, at once %s",
      name,
      OP_NAMES[op],
      (int)locale,
      hex,
      test_hex(pieces.bytes, pieces.len),
      test_hex(whole.bytes, whole.len)
    );
  }

  // Without a locale and without contextual codes: the concatenation of the
  // mappings of the codes (the first by the operation, the others by downcase
  // for capitalize).
  if (locale == NK_CASE_MAP_LOCALE_NONE) {
    size_t len = text_codes(s, src, valid_n, NULL, 0);
    codes = test_xmalloc((len + 1) * sizeof(uint32_t));
    text_codes(s, src, valid_n, codes, len);
    if (has_contextual(unit, codes, len)) {
      goto done;
    }
    expected.len = 0;
    bool changed = false;
    for (size_t i = 0; i < len; i++) {
      nk_case_map_op_t code_op = op == NK_CASE_MAP_CAPITALIZE && i > 0 ? NK_CASE_MAP_DOWNCASE : op;
      uint32_t out[NK_MAX_CASE_MAP_LEN];
      size_t out_n;
      if (
        unicode_charset(unit) && codes[i] == 0x03A3 &&
        (code_op == NK_CASE_MAP_DOWNCASE || code_op == NK_CASE_MAP_SWAPCASE)
      ) {
        out[0] = final_sigma(enc, codes, len, i) ? 0x03C2 : 0x03C3;
        out_n = 1;
      } else {
        out_n = nk_encoding_case_map_code(enc, m, code_op, locale, codes[i], out);
      }
      changed = changed || !(out_n == 1 && out[0] == codes[i]);
      for (size_t k = 0; k < out_n; k++) {
        uint8_t buf[NK_SCHEME_MAX_CHAR_LEN];
        size_t blen = test_encode(s, out[k], buf, sizeof(buf));
        test_buf_append(&expected, buf, blen);
      }
    }
    CHECK(
      expected.len == whole.len && memcmp(expected.bytes, whole.bytes, whole.len) == 0 && changed == r.modified,
      "%s: %s of %s: %s, expected %s",
      name,
      OP_NAMES[op],
      hex,
      test_hex(whole.bytes, whole.len),
      test_hex(expected.bytes, expected.len)
    );
  }

done:
  test_buf_free(&whole);
  test_buf_free(&pieces);
  test_buf_free(&expected);
  free(codes);
}

static void test_strings(const void* arg) {
  const charset_unit_t* unit = arg;
  nk_scheme_t s = unit->encoding->scheme;
  uint64_t seed = 0x6361;
  for (const char* c = unit->name; *c != '\0'; c++) {
    seed = seed * 31 + (uint8_t)*c;
  }
  test_rng_t rng = test_rng_new(seed);
  code_pool_t pool;
  make_pool(unit, &pool, &rng);

  size_t strings = test_by_depth(100, 300, 3000);
  for (size_t si = 0; si < strings; si++) {
    // A string of 1..12 codes from the pool, or (every other string) of
    // LONG_MIN_CODES..LONG_MAX_CODES codes from three codes of the pool, long enough for
    // the case mapping to keep the mappings it has found in a call and to find
    // them again; and with an invalid character after it.
    bool few = si % 2 == 1;
    size_t len = few ? test_rng_range(&rng, LONG_MIN_CODES, LONG_MAX_CODES) : test_rng_range(&rng, 1, 12);
    uint8_t src_buf[LONG_MAX_CODES * NK_SCHEME_MAX_CHAR_LEN + 4];
    size_t n = 0;
    size_t picks[3];
    for (size_t i = 0; i < 3; i++) {
      picks[i] = test_rng_below(&rng, (uint32_t)pool.count);
    }
    for (size_t i = 0; i < len; i++) {
      size_t k = few ? picks[test_rng_below(&rng, 3)] : test_rng_below(&rng, (uint32_t)pool.count);
      n += test_encode(s, pool.codes[k], src_buf + n, sizeof(src_buf) - n);
    }
    size_t broken_n = n;
    for (int tries = 0; tries < 16; tries++) {
      uint8_t tail[4];
      size_t tail_n = test_rng_range(&rng, 1, 4);
      for (size_t i = 0; i < tail_n; i++) {
        tail[i] = (uint8_t)test_rng_below(&rng, 256);
      }
      if (nk_scheme_next(s, tail, tail_n).status != NK_CHAR_VALID) {
        memcpy(src_buf + n, tail, tail_n);
        broken_n = n + tail_n;
        break;
      }
    }
    // Each in its own allocation of its exact size.
    uint8_t* src = test_xmalloc(n);
    memcpy(src, src_buf, n);
    for (int op = 0; op <= NK_CASE_MAP_FOLD; op++) {
      for (int locale = 0; locale <= NK_CASE_MAP_LOCALE_ASCII; locale++) {
        test_check_case_map_text(unit, (nk_case_map_op_t)op, (nk_case_map_locale_t)locale, src, n, test_rng_next(&rng));
      }
    }
    free(src);
    if (broken_n > n) {
      uint8_t* broken = test_xmalloc(broken_n);
      memcpy(broken, src_buf, broken_n);
      test_check_case_map_text(
        unit,
        NK_CASE_MAP_UPCASE,
        NK_CASE_MAP_LOCALE_NONE,
        broken,
        broken_n,
        test_rng_next(&rng)
      );
      free(broken);
    }
  }
}

static void test_unicode_simple_mappings(const void* arg) {
  (void)arg;
  static const nk_case_map_op_t ops[] =
    {NK_CASE_MAP_UPCASE, NK_CASE_MAP_DOWNCASE, NK_CASE_MAP_SWAPCASE, NK_CASE_MAP_FOLD};
  static const nk_case_map_locale_t locales[] = {
    NK_CASE_MAP_LOCALE_NONE,
    NK_CASE_MAP_LOCALE_TURKIC,
    NK_CASE_MAP_LOCALE_LITHUANIAN,
  };
  size_t simple_codes = 0;
  for (uint32_t code = 0; code < 0x110000; code++) {
    const struct ink_unicode_case_info* info = ink_unicode_case_info(code);
    if (info->simple == 0) {
      continue;
    }
    simple_codes++;
    CHECK(
      code >= 0x80 && (info->classes & INK_CASE_INFO_CONDITIONAL) == 0,
      "U+%04X has a simple mapping, but is ASCII or has conditional mappings",
      code
    );
    for (size_t i = 0; i < sizeof(ops) / sizeof(ops[0]); i++) {
      for (size_t j = 0; j < sizeof(locales) / sizeof(locales[0]); j++) {
        uint32_t expected[NK_MAX_CASE_MAP_LEN];
        size_t count = ink_charset_unicode_case_map(ops[i], locales[j], code, INK_CASE_CONDITIONS_ISOLATED, expected);
        uint32_t simple = ink_unicode_case_simple_map(info, ops[i], code);
        CHECK(
          count == 1 && expected[0] == simple,
          "U+%04X by %s with the locale %d: simple U+%04X, the mapping of %zu codes from U+%04X",
          code,
          OP_NAMES[ops[i]],
          (int)locales[j],
          simple,
          count,
          expected[0]
        );
      }
    }
  }
  CHECK(simple_codes > 2000, "only %zu codes have simple mappings", simple_codes);
}

// Whether `code` has a Unicode character (or a sequence) in the consistent
// charset `cs` of a non-Unicode encoding (a mapped charset, or the Unicode
// charset limited to a range).
static bool has_unicode_character(const ink_charset_t* cs, uint32_t code) {
  if (cs->kind == INK_CHARSET_KIND_UNICODE) {
    return code <= cs->max_code;
  }
  return ink_charset_mapped_to_unicode(cs, code) != INK_CHARSET_UNMAPPED;
}

static void test_unmapped_codes(const void* arg) {
  const test_encoding_t* te = arg;
  const nk_encoding_t* enc = te->encoding;
  static const nk_char_prop_t case_props[] = {
    NK_CHAR_PROP_UPPER,
    NK_CHAR_PROP_LOWER,
    NK_CHAR_PROP_UPPERCASE,
    NK_CHAR_PROP_LOWERCASE,
    NK_CHAR_PROP_CASED,
    NK_CHAR_PROP_GENERAL_CATEGORY_CASED_LETTER,
    NK_CHAR_PROP_CHANGES_WHEN_CASEMAPPED,
  };
  static const nk_case_map_locale_t locales[] = {NK_CASE_MAP_LOCALE_NONE, NK_CASE_MAP_LOCALE_TURKIC};
  const test_codes_t* valid = test_valid_codes(enc->scheme);
  for (size_t i = 0; i < valid->count; i++) {
    uint32_t code = valid->codes[i];
    if (has_unicode_character(enc->consistent_charset, code)) {
      continue;
    }
    for (int m = NK_CHARSET_COMPAT; m <= NK_CHARSET_CONSISTENT; m++) {
      for (size_t p = 0; p < sizeof(case_props) / sizeof(case_props[0]); p++) {
        if (!CHECK(
              !nk_encoding_has(enc, (nk_charset_mode_t)m, code, case_props[p]),
              "%s: 0x%X without a Unicode character has the property %d of case (mode %d)",
              te->name,
              code,
              (int)case_props[p],
              m
            )) {
          return;
        }
      }
      uint32_t codes[NK_MAX_CASE_MAP_LEN + NK_MAX_FOLD_LEN];
      size_t len = nk_encoding_fold(enc, (nk_charset_mode_t)m, nk_case_fold_default(), code, codes);
      if (!CHECK(
            len == 1 && codes[0] == code,
            "%s: 0x%X without a Unicode character folds (mode %d)",
            te->name,
            code,
            m
          )) {
        return;
      }
      for (int op = 0; op <= NK_CASE_MAP_FOLD; op++) {
        for (size_t l = 0; l < sizeof(locales) / sizeof(locales[0]); l++) {
          len = nk_encoding_case_map_code(enc, (nk_charset_mode_t)m, (nk_case_map_op_t)op, locales[l], code, codes);
          if (!CHECK(
                len == 1 && codes[0] == code,
                "%s: 0x%X without a Unicode character changes by %s (mode %d, locale %d)",
                te->name,
                code,
                OP_NAMES[op],
                m,
                (int)locales[l]
              )) {
            return;
          }
        }
      }
    }
  }
}

void case_map_invariants_register(test_add_fn_t add) {
  const charset_unit_t* units;
  size_t count = test_charset_units(&units);
  char name[160];
  for (size_t i = 0; i < count; i++) {
    snprintf(name, sizeof(name), "case_map/strings/%.96s", units[i].name);
    add(name, test_strings, &units[i]);
  }
  add("case_map/unicode_simple_mappings", test_unicode_simple_mappings, NULL);
  for (size_t i = 0; i < test_encoding_count; i++) {
    const ink_charset_t* consistent = test_encodings[i].encoding->consistent_charset;
    // The encodings whose consistent charset maps the codes to Unicode.
    if (
      consistent->kind == INK_CHARSET_KIND_MAPPED ||
      (consistent->kind == INK_CHARSET_KIND_UNICODE && INK_CHARSET_UNICODE_IS_LIMITED(consistent))
    ) {
      snprintf(name, sizeof(name), "case_map/unmapped_codes/%.96s", test_encodings[i].name);
      add(name, test_unmapped_codes, &test_encodings[i]);
    }
  }
}
