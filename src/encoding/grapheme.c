#include <internal/naraku_charset_internal.h>

#include <stdint.h>  // for SIZE_MAX

#include "generated/grapheme_unicode.gen.h"

// ============================================================================
//
// Grapheme clusters
//
// The boundaries are found by an automaton made from the rules of UAX #29 at
// build time (tools/unicode/grapheme_rules.rb): it reads the class of each
// character, and a transition tells whether the position before the
// character is a boundary and gives the state after it. The state is what
// the rules need of the text before a position (the parity of a run of
// regional indicators, an emoji before Extend* ZWJ, an Indic consonant and
// its linker), so a scan forward needs no other memory.
//
// A unit of the text is a step of the scheme (a character, or an invalid unit
// of `nk_scheme_next`), read as one or more characters of the automaton:
//
// - Unicode codes: the character, or for an invalid unit the class
//   GRAPHEME_CLASS_ISOLATED (a control: a boundary before and after it).
// - The compat mode of the other encodings: CR, LF, or the isolated class (a
//   cluster is CR LF or one character).
// - The consistent mode of the other encodings: the characters of Unicode of
//   the code (several for a code mapped to a sequence), or the isolated class
//   for a code without one. The boundaries between the characters of a code
//   are dropped: the position before a unit takes the decision for its first
//   character, and the state after it is the state after its last character.
//
// ============================================================================

typedef enum {
  /** The extended grapheme clusters of the Unicode codes. */
  READ_UNICODE = 0,
  /** CR LF, or one character (the compat mode of the other encodings). */
  READ_CR_LF = 1,
  /** The Unicode charset limited to `max_code` (the codes above it have no character). */
  READ_LIMITED = 2,
  /** The characters of Unicode of a mapped charset. */
  READ_MAPPED = 3,
} read_kind_t;

typedef struct {
  nk_scheme_t scheme;
  read_kind_t kind;
  const ink_charset_t* cs;
} reader_t;

static reader_t reader_of(const nk_encoding_t* enc, nk_charset_mode_t m) {
  reader_t r = {enc->scheme, READ_CR_LF, NULL};
  if ((nk_scheme_info(enc->scheme)->flags & NK_SCHEME_FLAG_UNICODE_CODES) != 0) {
    r.kind = READ_UNICODE;
  } else if (m == NK_CHARSET_CONSISTENT) {
    r.cs = enc->consistent_charset;
    r.kind = r.cs->kind == INK_CHARSET_KIND_MAPPED ? READ_MAPPED : READ_LIMITED;
  }
  return r;
}

// The class of a character of Unicode.
static inline unsigned unicode_class(uint32_t u) {
  if (u < 0x80) {
    // The table has the same classes (tools/gen_grapheme.rb checks them).
    if (u >= 0x20 && u != 0x7F) {
      return GRAPHEME_CLASS_OTHER;
    }
    return u == 0x0D ? GRAPHEME_CLASS_CR : u == 0x0A ? GRAPHEME_CLASS_LF : GRAPHEME_CLASS_CONTROL;
  }
  return u <= 0x10FFFF ? grapheme_class(u) : GRAPHEME_CLASS_ISOLATED;
}

// The characters of the code `code` mapped to a sequence in a mapped charset,
// or NULL.
static const uint32_t* sequence_chars(const ink_charset_t* cs, uint32_t code) {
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

// A unit of the text read as characters: its class (`count` 1), or the
// characters of a code mapped to a sequence (`count` more than 1, `chars`).
typedef struct {
  size_t len;
  unsigned cls;
  unsigned count;
  const uint32_t* chars;
} unit_t;

NARAKU_INLINE unit_t read_unit(read_kind_t kind, nk_scheme_t s, const ink_charset_t* cs, const uint8_t* p, size_t n) {
  nk_char_t c = nk_scheme_next_inline(s, p, n);
  unit_t u = {c.len, GRAPHEME_CLASS_ISOLATED, 1, NULL};
  if (c.status != NK_CHAR_VALID) {
    return u;
  }
  switch (kind) {
    case READ_UNICODE:
      u.cls = unicode_class(c.code);
      break;
    case READ_CR_LF:
      u.cls = c.code == 0x0D ? GRAPHEME_CLASS_CR : c.code == 0x0A ? GRAPHEME_CLASS_LF : GRAPHEME_CLASS_ISOLATED;
      break;
    case READ_LIMITED:
      if (c.code <= cs->max_code) {
        u.cls = unicode_class(c.code);
      }
      break;
    case READ_MAPPED:
    {
      const uint32_t* chars = sequence_chars(cs, c.code);
      if (chars != NULL) {
        unsigned count = 1;
        while (count < INK_CHARSET_SEQUENCE_MAX_CHARS && chars[count] != 0) {
          count++;
        }
        u.cls = unicode_class(chars[0]);
        u.count = count;
        u.chars = chars;
        break;
      }
      uint32_t ch = ink_charset_mapped_to_unicode(cs, c.code);
      if (ch != INK_CHARSET_UNMAPPED) {
        u.cls = unicode_class(ch);
      }
      break;
    }
  }
  return u;
}

// The transition of a unit from `state`: the decision for the position before
// it (bit 7) and the state after it (the bits below).
static inline unsigned unit_transition(const unit_t* u, unsigned state) {
  unsigned t = GRAPHEME_TRANSITIONS[state][u->cls];
  for (unsigned i = 1; i < u->count; i++) {
    t = (t & 0x80) | GRAPHEME_TRANSITIONS[t & 0x7F][unicode_class(u->chars[i])];
  }
  return t;
}

// The class of the last character of a unit.
static inline unsigned unit_last_class(const unit_t* u) {
  return u->count > 1 ? unicode_class(u->chars[u->count - 1]) : u->cls;
}

// Returns the boundary after the cluster at `pos` (less than `n`), a
// boundary whose state is `*state`, and sets `*state` to the state there.
NARAKU_INLINE size_t cluster_end_of(
  read_kind_t kind,
  nk_scheme_t s,
  const ink_charset_t* cs,
  unsigned* state,
  const uint8_t* p,
  size_t n,
  size_t pos
) {
  // The position before the first unit is a boundary.
  unit_t u = read_unit(kind, s, cs, p + pos, n - pos);
  unsigned st = unit_transition(&u, *state) & 0x7F;
  pos += u.len;
  while (pos < n) {
    u = read_unit(kind, s, cs, p + pos, n - pos);
    unsigned t = unit_transition(&u, st);
    if ((t & 0x80) != 0) {
      break;
    }
    st = t;
    pos += u.len;
  }
  *state = st;
  return pos;
}

static size_t cluster_end(const reader_t* r, unsigned* state, const uint8_t* p, size_t n, size_t pos) {
  switch (r->kind) {
    case READ_UNICODE:
      // The common schemes with the scheme as a constant, for the inline decoder.
      switch (r->scheme) {
        case NK_SCHEME_UTF_8:
          return cluster_end_of(READ_UNICODE, NK_SCHEME_UTF_8, NULL, state, p, n, pos);
        case NK_SCHEME_UTF_16LE:
          return cluster_end_of(READ_UNICODE, NK_SCHEME_UTF_16LE, NULL, state, p, n, pos);
        case NK_SCHEME_UTF_16BE:
          return cluster_end_of(READ_UNICODE, NK_SCHEME_UTF_16BE, NULL, state, p, n, pos);
        default:
          return cluster_end_of(READ_UNICODE, r->scheme, NULL, state, p, n, pos);
      }
    case READ_CR_LF:
      return cluster_end_of(READ_CR_LF, r->scheme, NULL, state, p, n, pos);
    case READ_LIMITED:
      return cluster_end_of(READ_LIMITED, r->scheme, r->cs, state, p, n, pos);
    case READ_MAPPED:
      return cluster_end_of(READ_MAPPED, r->scheme, r->cs, state, p, n, pos);
  }
  return n;
}

// ----------------------------------------------------------------------------
// Going back to a boundary that does not depend on the text before it
// ----------------------------------------------------------------------------

// Returns a position at or before `from` where a unit of the scan forward from
// the start of the text begins. `nk_scheme_char_head` finds one in the schemes
// whose units are at most two bytes or self-synchronizing (a first byte and
// what follows it are read as the scan forward reads them). In the schemes of
// longer units, it follows what a first byte declares, which may differ from
// the units of the scan forward in broken bytes (in GB18030, "81 38 BC 94" is
// an invalid unit of one byte, then "38", then "BC 94"): a byte that cannot be
// a byte other than the first byte of a unit begins a unit there.
static size_t unit_head_at_or_before(nk_scheme_t s, const uint8_t* p, size_t n, size_t from) {
  switch (s) {
    case NK_SCHEME_CESU_8:
    case NK_SCHEME_EUC_JP:
    case NK_SCHEME_EUC_TW:
    case NK_SCHEME_GB18030:
    case NK_SCHEME_EMACS_MULE:
      while (from > 0 && nk_scheme_can_be_non_first_byte(s, p[from])) {
        from--;
      }
      return from;
    default:
      return nk_scheme_char_head(s, p, n, from);
  }
}

// Returns a boundary at or before `pos` (less than `n`) that does not depend
// on the text before it, and sets `*out_state` to the state there.
//
// The start of the text is one. Another position is one when the character
// before it has a class with a state of its own (GRAPHEME_SYNC_STATES: the
// state after it is the same after any text), and the transition from that
// state to the character after the position is a boundary. The generator
// finds these classes from the rules of UAX #29: the rules that look further
// back than one character (GB9c, GB11, GB12 and GB13) look back only over the
// classes of their runs (InCB Extend and Linker; Extend and ZWJ; Regional
// Indicator), so a character of any other class cuts them, and the state
// after it is decided by its class alone. E.g. after an Other the state is
// the state at the start of the text, and the position after it is a boundary
// unless the next character extends it (GB9, GB9a). The scan forward from
// such a position, with its state, finds the same boundaries as a scan from
// the start of the text.
//
// The search goes back by windows of doubling sizes (the boundary may be far
// back: a run of regional indicators has none), each read forward from the
// head of a unit (`unit_head_at_or_before`).
static size_t
back_to_independent_boundary(const reader_t* r, const uint8_t* p, size_t n, size_t pos, unsigned* out_state) {
  size_t window = 64;
  for (;;) {
    size_t from = pos > window ? pos - window : 0;
    size_t q = from == 0 ? 0 : unit_head_at_or_before(r->scheme, p, n, from);
    size_t found = SIZE_MAX;
    unsigned found_state = 0;
    if (q == 0) {
      found = 0;
    }
    // The state after the unit before `q` when it has a class with a state
    // of its own (0xFF otherwise, and before the first unit read).
    unsigned before = 0xFF;
    while (q <= pos && q < n) {
      unit_t u = read_unit(r->kind, r->scheme, r->cs, p + q, n - q);
      if (before != 0xFF && (GRAPHEME_TRANSITIONS[before][u.cls] & 0x80) != 0) {
        found = q;
        found_state = before;
      }
      before = GRAPHEME_SYNC_STATES[unit_last_class(&u)];
      q += u.len;
    }
    if (found != SIZE_MAX) {
      *out_state = found_state;
      return found;
    }
    window *= 2;
  }
}

// ----------------------------------------------------------------------------
// The public functions
// ----------------------------------------------------------------------------

size_t nk_encoding_grapheme_next(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_grapheme_state_t* state,
  const uint8_t* p,
  size_t n
) {
  if (n == 0) {
    return 0;
  }
  // A printable ASCII character followed by an ASCII byte (or the end) in an
  // ASCII-compatible scheme of Unicode codes, or in the compat mode of the
  // other schemes (all ASCII-compatible): a cluster by itself, without a
  // reader. Its class is Other (the state after it is the state after Other,
  // the state 0) or the isolated class, and no class of ASCII continues a
  // cluster after it.
  if (p[0] >= 0x20 && p[0] < 0x7F && (n == 1 || p[1] < 0x80)) {
    nk_scheme_t s = enc->scheme;
    bool unicode_ascii = s == NK_SCHEME_UTF_8 || s == NK_SCHEME_WTF_8 || s == NK_SCHEME_CESU_8;
    bool wide_unicode = s == NK_SCHEME_UTF_16LE || s == NK_SCHEME_UTF_16BE || s == NK_SCHEME_WTF_16LE ||
                        s == NK_SCHEME_WTF_16BE || s == NK_SCHEME_UTF_32LE || s == NK_SCHEME_UTF_32BE;
    if (unicode_ascii || (m == NK_CHARSET_COMPAT && !wide_unicode)) {
      if (state != NULL) {
        state->value = unicode_ascii ? 0 : GRAPHEME_TRANSITIONS[0][GRAPHEME_CLASS_ISOLATED] & 0x7F;
      }
      return 1;
    }
  }
  reader_t r = reader_of(enc, m);
  if (r.kind == READ_CR_LF) {
    // CR LF or one unit, without the automaton: the state before a boundary
    // does not change the cluster after it (only CR LF is joined), and the
    // byte 0x0A is always LF in these schemes (all ASCII-compatible).
    nk_char_t c = nk_scheme_next(r.scheme, p, n);
    size_t len = c.len;
    unsigned cls = GRAPHEME_CLASS_ISOLATED;
    if (c.status == NK_CHAR_VALID && c.code == 0x0D) {
      cls = GRAPHEME_CLASS_CR;
      if (len < n && p[len] == 0x0A) {
        len++;
        cls = GRAPHEME_CLASS_LF;
      }
    } else if (c.status == NK_CHAR_VALID && c.code == 0x0A) {
      cls = GRAPHEME_CLASS_LF;
    }
    if (state != NULL) {
      state->value = GRAPHEME_TRANSITIONS[0][cls] & 0x7F;
    }
    return len;
  }
  unsigned st = state != NULL && state->value < GRAPHEME_STATE_COUNT ? state->value : 0;
  size_t len = cluster_end(&r, &st, p, n, 0);
  if (state != NULL) {
    state->value = st;
  }
  return len;
}

void nk_grapheme_cache_init(nk_grapheme_cache_t* cache, uint64_t* bits, size_t bits_cap) {
  cache->bits = bits;
  cache->bits_cap = bits != NULL ? bits_cap : 0;
  cache->origin = SIZE_MAX;
  cache->scanned_to = 0;
  cache->state.value = 0;
}

// The number of the positions the storage of `cache` records.
static inline size_t cache_limit(const nk_grapheme_cache_t* cache) {
  return cache->bits_cap * 64;
}

// Records the boundary `b` (after `scanned_to`) in `cache`, clearing the words
// of the storage up to it (the storage is cleared as the scan reaches it).
static void cache_record(nk_grapheme_cache_t* cache, size_t b) {
  size_t i = b - cache->origin;
  if (i >= cache_limit(cache)) {
    return;
  }
  size_t word = (cache->scanned_to - cache->origin) / 64;
  for (size_t w = word + 1; w <= i / 64; w++) {
    cache->bits[w] = 0;
  }
  cache->bits[i / 64] |= (uint64_t)1 << (i % 64);
}

// Starts `cache` at the first question, about `pos` (less than `n`): it goes
// back once to a boundary that does not depend on the text before it.
static void cache_start(nk_grapheme_cache_t* cache, const reader_t* r, const uint8_t* p, size_t n, size_t pos) {
  if (cache->origin != SIZE_MAX) {
    return;
  }
  unsigned st;
  cache->origin = back_to_independent_boundary(r, p, n, pos, &st);
  cache->scanned_to = cache->origin;
  cache->state.value = st;
  if (cache->bits_cap > 0) {
    cache->bits[0] = 1;
  }
}

// Scans `cache` forward until `scanned_to` is at least `target` (or the end
// of the text). Returns the boundary before `scanned_to` found by this call,
// or SIZE_MAX if the scan did not move.
static size_t cache_scan(nk_grapheme_cache_t* cache, const reader_t* r, const uint8_t* p, size_t n, size_t target) {
  size_t previous = SIZE_MAX;
  unsigned st = cache->state.value;
  while (cache->scanned_to < target && cache->scanned_to < n) {
    size_t b = cluster_end(r, &st, p, n, cache->scanned_to);
    cache_record(cache, b);
    previous = cache->scanned_to;
    cache->scanned_to = b;
  }
  cache->state.value = st;
  return previous;
}

// Whether the storage of `cache` has the position `pos` (recorded: from
// `origin` to `scanned_to`).
static inline bool cache_covers(const nk_grapheme_cache_t* cache, size_t pos) {
  return cache->origin != SIZE_MAX && pos >= cache->origin && pos <= cache->scanned_to &&
         pos - cache->origin < cache_limit(cache);
}

static inline bool cache_bit(const nk_grapheme_cache_t* cache, size_t pos) {
  size_t i = pos - cache->origin;
  return (cache->bits[i / 64] >> (i % 64) & 1) != 0;
}

bool nk_encoding_grapheme_is_boundary(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  const uint8_t* p,
  size_t n,
  size_t pos,
  nk_grapheme_cache_t* cache
) {
  if (pos == 0 || pos >= n) {
    return true;
  }
  reader_t r = reader_of(enc, m);
  if (cache != NULL) {
    cache_start(cache, &r, p, n, pos);
    if (pos >= cache->origin) {
      cache_scan(cache, &r, p, n, pos);
      if (pos == cache->scanned_to) {
        return true;
      }
      if (cache_covers(cache, pos)) {
        return cache_bit(cache, pos);
      }
    }
  }
  unsigned st;
  size_t q = back_to_independent_boundary(&r, p, n, pos, &st);
  while (q < pos) {
    q = cluster_end(&r, &st, p, n, q);
  }
  return q == pos;
}

size_t nk_encoding_grapheme_next_boundary(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  const uint8_t* p,
  size_t n,
  size_t pos,
  nk_grapheme_cache_t* cache
) {
  if (pos >= n) {
    return n;
  }
  reader_t r = reader_of(enc, m);
  if (cache != NULL) {
    cache_start(cache, &r, p, n, pos);
    if (pos >= cache->origin) {
      if (cache_scan(cache, &r, p, n, pos + 1) != SIZE_MAX) {
        // The scan passed `pos` in this call: the boundary after it is the last one.
        return cache->scanned_to;
      }
      // The first boundary after `pos` is at most `scanned_to`.
      for (size_t q = pos + 1; cache_covers(cache, q); q++) {
        if (q == cache->scanned_to || cache_bit(cache, q)) {
          return q;
        }
      }
    }
  }
  unsigned st;
  size_t q = back_to_independent_boundary(&r, p, n, pos, &st);
  while (q <= pos) {
    q = cluster_end(&r, &st, p, n, q);
  }
  return q;
}

size_t nk_encoding_grapheme_prev_boundary(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  const uint8_t* p,
  size_t n,
  size_t pos,
  nk_grapheme_cache_t* cache
) {
  if (pos == 0) {
    return 0;
  }
  if (pos > n) {
    pos = n;
  }
  reader_t r = reader_of(enc, m);
  if (cache != NULL) {
    cache_start(cache, &r, p, n, pos - 1);
    if (pos > cache->origin) {
      size_t previous = cache_scan(cache, &r, p, n, pos);
      if (previous != SIZE_MAX) {
        // The scan reached `pos` in this call: the boundary before it was the one before the last.
        return previous;
      }
      for (size_t q = pos - 1; cache_covers(cache, q); q--) {
        if (cache_bit(cache, q)) {
          return q;
        }
      }
    }
  }
  unsigned st;
  size_t q = back_to_independent_boundary(&r, p, n, pos - 1, &st);
  for (;;) {
    size_t next = cluster_end(&r, &st, p, n, q);
    if (next >= pos) {
      return q;
    }
    q = next;
  }
}
