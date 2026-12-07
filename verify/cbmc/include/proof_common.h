/**
 * Common definitions of the proof harnesses of the scheme API. A harness is
 * compiled once for each scheme `PROOF_SCHEME`, with the maximum length of the
 * bytes `PROOF_BOUND` for the harnesses that run over the whole bytes.
 */

#ifndef PROOF_COMMON_H
#define PROOF_COMMON_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>

// The size of the UTF-8 automaton before naraku/scheme.h, as in sources/scheme.c.
#ifndef PROOF_UTF_8_TRANS_ROWS
#error "define PROOF_UTF_8_TRANS_ROWS to the number of the rows of nk_scheme_utf_8_trans"
#endif
extern const int8_t nk_scheme_utf_8_trans[PROOF_UTF_8_TRANS_ROWS][256];

#include <naraku/scheme.h>

#ifndef PROOF_SCHEME
#error "define PROOF_SCHEME to a value of nk_scheme_t"
#endif

#ifndef PROOF_BOUND
#define PROOF_BOUND 8
#endif

size_t nondet_size_t(void);
uint8_t nondet_uint8_t(void);
uint32_t nondet_uint32_t(void);
bool nondet_bool(void);

#define PROOF_ASSERT(cond, description) __CPROVER_assert((cond), (description))

/** A separate object of exactly `size` bytes, so that any read beyond them is reported. */
static inline uint8_t* proof_bytes(size_t size) {
  uint8_t* p = malloc(size);
  __CPROVER_assume(p != NULL);
  return p;
}

/**
 * `n <= PROOF_BOUND` bytes inside an object of a fixed size, which CBMC decides
 * much faster than one of a symbolic size. The bytes are at the start or at the
 * end of the object, so the two cases together report any read outside
 * `p[0..n)`.
 */
static inline uint8_t* proof_bounded_bytes(size_t n) {
  uint8_t* object = proof_bytes(PROOF_BOUND);
  return nondet_bool() ? object : object + (PROOF_BOUND - n);
}

static inline const nk_scheme_info_t* proof_info(void) {
  return nk_scheme_info(PROOF_SCHEME);
}

static inline bool proof_has_flag(nk_scheme_flag_t flag) {
  return (proof_info()->flags & flag) != 0;
}

/**
 * The number of bytes that `nk_scheme_next` may need to decide the character:
 * the maximum length of a character, and 6 in WTF-8 (a high surrogate is
 * invalid when a low surrogate follows it, so the 3 bytes after it decide it).
 */
static inline size_t proof_lookahead(void) {
  return PROOF_SCHEME == NK_SCHEME_WTF_8 ? 6 : proof_info()->max_len;
}

static inline size_t proof_min(size_t a, size_t b) {
  return a < b ? a : b;
}

static inline bool proof_char_equal(nk_char_t a, nk_char_t b) {
  return a.code == b.code && a.len == b.len && a.status == b.status && a.missing == b.missing;
}

/** The bytes `p[0..len)` packed into an integer, big endian. */
static inline uint32_t proof_pack(const uint8_t* p, size_t len) {
  uint32_t code = 0;
  for (size_t i = 0; i < len; i++) {
    code = (code << 8) | p[i];
  }
  return code;
}

/** The forward scan of `p[0..n)` with `nk_scheme_next`. */
typedef struct {
  size_t count;
  size_t first_invalid;
  size_t offsets[PROOF_BOUND + 1];
  size_t heads[PROOF_BOUND + 1];
} proof_walk_t;

static inline void proof_walk(const uint8_t* p, size_t n, proof_walk_t* w) {
  w->count = 0;
  w->first_invalid = n;
  size_t i = 0;
  while (i < n) {
    nk_char_t r = nk_scheme_next(PROOF_SCHEME, p + i, n - i);
    w->offsets[w->count] = i;
    w->count++;
    if (r.status != NK_CHAR_VALID && w->first_invalid == n) {
      w->first_invalid = i;
    }
    for (size_t j = 0; j < r.len; j++) {
      w->heads[i + j] = i;
    }
    i += r.len;
  }
  w->heads[n] = n;
}

#endif  // PROOF_COMMON_H
