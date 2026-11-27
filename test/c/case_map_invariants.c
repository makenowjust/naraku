/**
 * Invariants of the case mapping of strings (`nk_encoding_case_map`), for the
 * charsets of every encoding, on random strings of the codes that change case
 * and of other valid codes:
 *
 * - All the input is read, and the output is within the bound.
 * - Mapping in small pieces, with the state carried over, gives the same
 *   output and the same `modified`.
 * - Without a tailoring, the output is the concatenation of the mappings of
 *   the codes (`nk_encoding_case_map_code`; the first by the operation, the
 *   others by downcase for capitalize), where Σ of Unicode becomes the final ς
 *   by the definition of Final_Sigma; the strings with another code whose
 *   mapping depends on the codes around it are not compared.
 * - A string with an invalid character is read up to it, with
 *   `NK_ERR_INVALID_BYTE_SEQUENCE`.
 *
 * And the simple mappings of the Unicode charset (`ink_unicode_case_simple_map`)
 * are the same as its case mapping (`ink_charset_unicode_case_map`) for every
 * code that has one, operation and tailoring that they are taken for.
 */

#include "test_support.h"

#include <internal/naraku_charset_internal.h>

#include "../../src/encoding/generated/case_info_unicode.gen.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static const char* const OP_NAMES[] = {"upcase", "downcase", "capitalize", "swapcase", "fold"};

// Code points around the conditional mappings and the tailorings, used when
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
  bool contextual[POOL_MAX];
} code_pool_t;

static size_t
map_text(const charset_unit_t* unit, nk_casemap_op_t op, const uint8_t* src, size_t n, uint8_t* dst, size_t cap) {
  nk_casemap_t r =
    nk_encoding_case_map(unit->encoding, unit->mode, op, NK_CASEMAP_TAILORING_NONE, NULL, src, n, dst, cap);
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
  size_t together_len = map_text(unit, NK_CASEMAP_DOWNCASE, src, a_len + c_len, together, sizeof(together));
  size_t a_out = map_text(unit, NK_CASEMAP_DOWNCASE, src, a_len, alone_a, sizeof(alone_a));
  size_t c_out = map_text(unit, NK_CASEMAP_DOWNCASE, src + a_len, c_len, alone_c, sizeof(alone_c));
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
    uint32_t up[NK_MAX_CASEMAP_LEN];
    uint32_t down[NK_MAX_CASEMAP_LEN];
    size_t up_n = nk_encoding_case_map_code(enc, unit->mode, NK_CASEMAP_UPCASE, NK_CASEMAP_TAILORING_NONE, code, up);
    size_t down_n =
      nk_encoding_case_map_code(enc, unit->mode, NK_CASEMAP_DOWNCASE, NK_CASEMAP_TAILORING_NONE, code, down);
    bool changes = !(up_n == 1 && up[0] == code) || !(down_n == 1 && down[0] == code);
    if (changes || tries % 64 == 0) {
      pool->codes[pool->count++] = code;
    }
  }
  while (pool->count < POOL_MAX) {
    pool->codes[pool->count++] = valid->codes[test_rng_below(rng, (uint32_t)valid->count)];
  }
  for (size_t i = 0; i < pool->count; i++) {
    // Σ of Unicode is compared by the definition of Final_Sigma.
    pool->contextual[i] = !(unicode_charset(unit) && pool->codes[i] == 0x03A3) && is_contextual(unit, pool->codes[i]);
  }
}

static void test_strings(const void* arg) {
  const charset_unit_t* unit = arg;
  const nk_encoding_t* enc = unit->encoding;
  nk_charset_mode_t m = unit->mode;
  nk_scheme_t s = enc->scheme;
  const char* name = unit->name;
  size_t max_len = nk_scheme_info(s)->max_len;
  uint64_t seed = 0x6361;
  for (const char* c = name; *c != '\0'; c++) {
    seed = seed * 31 + (uint8_t)*c;
  }
  test_rng_t rng = test_rng_new(seed);
  code_pool_t pool;
  make_pool(unit, &pool, &rng);

  test_buf_t whole = {NULL, 0, 0};
  test_buf_t pieces = {NULL, 0, 0};
  test_buf_t expected = {NULL, 0, 0};
  size_t strings = test_by_depth(100, 300, 3000);
  for (size_t si = 0; si < strings; si++) {
    // A string of 1..12 codes from the pool, or (every other string) of
    // LONG_MIN_CODES..LONG_MAX_CODES codes from three codes of the pool, long enough for
    // the case mapping to keep the mappings it has found in a call and to find
    // them again.
    bool few = si % 2 == 1;
    size_t len = few ? test_rng_range(&rng, LONG_MIN_CODES, LONG_MAX_CODES) : test_rng_range(&rng, 1, 12);
    uint32_t codes[LONG_MAX_CODES];
    bool contextual = false;
    uint8_t src_buf[LONG_MAX_CODES * NK_SCHEME_MAX_CHAR_LEN];
    size_t n = 0;
    size_t picks[3];
    for (size_t i = 0; i < 3; i++) {
      picks[i] = test_rng_below(&rng, (uint32_t)pool.count);
    }
    for (size_t i = 0; i < len; i++) {
      size_t k = few ? picks[test_rng_below(&rng, 3)] : test_rng_below(&rng, (uint32_t)pool.count);
      codes[i] = pool.codes[k];
      contextual = contextual || pool.contextual[k];
      n += test_encode(s, codes[i], src_buf + n, sizeof(src_buf) - n);
    }
    uint8_t* src = test_xmalloc(n);
    memcpy(src, src_buf, n);
    const char* hex = test_hex(src, n);

    for (int op = 0; op <= NK_CASEMAP_FOLD; op++) {
      for (int tailoring = 0; tailoring <= NK_CASEMAP_TAILORING_LITHUANIAN; tailoring++) {
        nk_casemap_op_t o = (nk_casemap_op_t)op;
        nk_casemap_tailoring_t t = (nk_casemap_tailoring_t)tailoring;
        size_t bound = nk_encoding_case_map_bound(enc, o, n);

        // The whole string at once.
        whole.len = 0;
        test_buf_reserve(&whole, bound);
        nk_casemap_t r = nk_encoding_case_map(enc, m, o, t, NULL, src, n, whole.bytes, bound);
        if (!CHECK(
              r.error == NK_SUCCESS && r.read == n && r.written <= bound,
              "%s: %s/%d of %s: read %zu, written %zu, error %d",
              name,
              OP_NAMES[op],
              tailoring,
              hex,
              r.read,
              r.written,
              (int)r.error
            )) {
          continue;
        }
        whole.len = r.written;

        // In pieces, with the state.
        pieces.len = 0;
        nk_casemap_state_t state = NK_CASEMAP_STATE_INIT;
        bool modified = false;
        size_t offset = 0;
        bool ok = true;
        while (offset < n && ok) {
          size_t cap = nk_encoding_case_map_bound(enc, o, max_len) + test_rng_below(&rng, 7);
          test_buf_reserve(&pieces, cap);
          nk_casemap_t p =
            nk_encoding_case_map(enc, m, o, t, &state, src + offset, n - offset, pieces.bytes + pieces.len, cap);
          ok = CHECK(
            p.error == NK_SUCCESS && p.read > 0 && p.written <= cap,
            "%s: %s/%d of %s: a piece at %zu: read %zu, error %d",
            name,
            OP_NAMES[op],
            tailoring,
            hex,
            offset,
            p.read,
            (int)p.error
          );
          offset += p.read;
          pieces.len += p.written;
          modified = modified || p.modified;
        }
        if (ok) {
          CHECK(
            pieces.len == whole.len && memcmp(pieces.bytes, whole.bytes, whole.len) == 0 && modified == r.modified,
            "%s: %s/%d of %s: in pieces %s, at once %s",
            name,
            OP_NAMES[op],
            tailoring,
            hex,
            test_hex(pieces.bytes, pieces.len),
            test_hex(whole.bytes, whole.len)
          );
        }

        // Without a tailoring and without contextual codes: the concatenation
        // of the mappings of the codes.
        if (t != NK_CASEMAP_TAILORING_NONE || contextual) {
          continue;
        }
        expected.len = 0;
        bool changed = false;
        for (size_t i = 0; i < len; i++) {
          nk_casemap_op_t code_op = o == NK_CASEMAP_CAPITALIZE && i > 0 ? NK_CASEMAP_DOWNCASE : o;
          uint32_t out[NK_MAX_CASEMAP_LEN];
          size_t out_n;
          if (
            unicode_charset(unit) && codes[i] == 0x03A3 &&
            (code_op == NK_CASEMAP_DOWNCASE || code_op == NK_CASEMAP_SWAPCASE)
          ) {
            out[0] = final_sigma(enc, codes, len, i) ? 0x03C2 : 0x03C3;
            out_n = 1;
          } else {
            out_n = nk_encoding_case_map_code(enc, m, code_op, t, codes[i], out);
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
    }

    // With an invalid character after the string: read up to it.
    uint8_t broken_buf[sizeof(src_buf) + 4];
    memcpy(broken_buf, src, n);
    size_t broken_n = n;
    for (int tries = 0; tries < 16; tries++) {
      uint8_t tail[4];
      size_t tail_n = test_rng_range(&rng, 1, 4);
      for (size_t i = 0; i < tail_n; i++) {
        tail[i] = (uint8_t)test_rng_below(&rng, 256);
      }
      if (nk_scheme_next(s, tail, tail_n).status != NK_CHAR_VALID) {
        memcpy(broken_buf + n, tail, tail_n);
        broken_n = n + tail_n;
        break;
      }
    }
    if (broken_n > n) {
      uint8_t* broken = test_xmalloc(broken_n);
      memcpy(broken, broken_buf, broken_n);
      nk_scan_t scan = nk_scheme_scan(s, broken, broken_n);
      size_t bound = nk_encoding_case_map_bound(enc, NK_CASEMAP_UPCASE, broken_n);
      whole.len = 0;
      test_buf_reserve(&whole, bound);
      nk_casemap_t r = nk_encoding_case_map(
        enc,
        m,
        NK_CASEMAP_UPCASE,
        NK_CASEMAP_TAILORING_NONE,
        NULL,
        broken,
        broken_n,
        whole.bytes,
        bound
      );
      CHECK(
        r.error == NK_ERR_INVALID_BYTE_SEQUENCE && r.read == scan.first_invalid,
        "%s: upcase of %s: read %zu, error %d, the first invalid at %zu",
        name,
        test_hex(broken, broken_n),
        r.read,
        (int)r.error,
        scan.first_invalid
      );
      free(broken);
    }
    free(src);
  }
  test_buf_free(&whole);
  test_buf_free(&pieces);
  test_buf_free(&expected);
}

static void test_unicode_simple_mappings(const void* arg) {
  (void)arg;
  static const nk_casemap_op_t ops[] = {NK_CASEMAP_UPCASE, NK_CASEMAP_DOWNCASE, NK_CASEMAP_SWAPCASE, NK_CASEMAP_FOLD};
  static const nk_casemap_tailoring_t tailorings[] = {
    NK_CASEMAP_TAILORING_NONE,
    NK_CASEMAP_TAILORING_TURKIC,
    NK_CASEMAP_TAILORING_LITHUANIAN,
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
      for (size_t j = 0; j < sizeof(tailorings) / sizeof(tailorings[0]); j++) {
        uint32_t expected[NK_MAX_CASEMAP_LEN];
        size_t count =
          ink_charset_unicode_case_map(ops[i], tailorings[j], code, INK_CASE_CONDITIONS_ISOLATED, expected);
        uint32_t simple = ink_unicode_case_simple_map(info, ops[i], code);
        CHECK(
          count == 1 && expected[0] == simple,
          "U+%04X by %s with the tailoring %d: simple U+%04X, the mapping of %zu codes from U+%04X",
          code,
          OP_NAMES[ops[i]],
          (int)tailorings[j],
          simple,
          count,
          expected[0]
        );
      }
    }
  }
  CHECK(simple_codes > 2000, "only %zu codes have simple mappings", simple_codes);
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
}
