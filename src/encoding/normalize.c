#include <internal/naraku_charset_internal.h>

#include <stdint.h>  // for SIZE_MAX
#include <stdlib.h>  // for malloc, free
#include <string.h>  // for memcpy, memcmp

#include "generated/normalization_unicode.gen.h"

// ============================================================================
//
// Unicode normalization
//
// The text is read as pieces cut at the boundaries where the normalization of
// the text after does not depend on the text before: before a character whose
// decomposition starts with a starter that does not combine with a character
// before it (for the composed forms). The normalization of a text is the
// normalization of its pieces, one after another.
//
// A scan reads the characters by the quick check properties of the UCD: a run
// of characters that are Yes, with the non-starters in the canonical order, is
// already normalized, and is copied as it is. At a character that may change
// (No or Maybe, or a non-starter out of the order), the piece from the last
// starter before it is decomposed, put in the canonical order, composed (NFC
// and NFKC) and encoded, and the scan continues after it.
//
// A non-Unicode encoding (the consistent mode, and GB18030) maps its codes to
// Unicode for the normalization, and the result back to its codes: a piece
// whose result has a character without a code stays as it is, and a code
// without a character of Unicode is a piece by itself.
//
// ============================================================================

#define HANGUL_S_BASE 0xAC00
#define HANGUL_L_BASE 0x1100
#define HANGUL_V_BASE 0x1161
#define HANGUL_T_BASE 0x11A7
#define HANGUL_L_COUNT 19
#define HANGUL_V_COUNT 21
#define HANGUL_T_COUNT 28
#define HANGUL_N_COUNT (HANGUL_V_COUNT * HANGUL_T_COUNT)
#define HANGUL_S_COUNT (HANGUL_L_COUNT * HANGUL_N_COUNT)

#define UNMAPPED INK_CHARSET_UNMAPPED

// The information of a code point (`NORMALIZATION_*` of the generated header).
static inline uint16_t info_of(uint32_t u) {
  return u < 0x110000 ? normalization_info(u) : 0;
}

// ----------------------------------------------------------------------------
// The forms
// ----------------------------------------------------------------------------

typedef struct {
  /** The bits of the information of the quick check values other than Yes. */
  uint16_t not_yes;
  /** The bit of Maybe (the characters that combine with a character before them; 0 for NFD and NFKD). */
  uint16_t maybe;
  /** The code points below it are starters with the quick check Yes. */
  uint32_t stable_below;
  bool compat;
  bool compose;
} form_t;

static const form_t FORMS[] = {
  [NK_NORMALIZATION_NFC] =
    {NORMALIZATION_NFC_NO | NORMALIZATION_NFC_MAYBE,
     NORMALIZATION_NFC_MAYBE,
     NORMALIZATION_NFC_STABLE_BELOW,
     false,
     true},
  [NK_NORMALIZATION_NFD] = {NORMALIZATION_NFD_NO, 0, NORMALIZATION_NFD_STABLE_BELOW, false, false},
  [NK_NORMALIZATION_NFKC] =
    {NORMALIZATION_NFKC_NO | NORMALIZATION_NFKC_MAYBE,
     NORMALIZATION_NFKC_MAYBE,
     NORMALIZATION_NFKC_STABLE_BELOW,
     true,
     true},
  [NK_NORMALIZATION_NFKD] = {NORMALIZATION_NFKD_NO, 0, NORMALIZATION_NFKD_STABLE_BELOW, true, false},
};

static bool form_valid(nk_normalization_form_t form) {
  switch (form) {
    case NK_NORMALIZATION_NFC:
    case NK_NORMALIZATION_NFD:
    case NK_NORMALIZATION_NFKC:
    case NK_NORMALIZATION_NFKD:
      return true;
  }
  return false;
}

// ----------------------------------------------------------------------------
// The buffer of a piece
// ----------------------------------------------------------------------------

/** A code point of a piece: `code` is the code point and its combining class in bits 24..31. */
typedef struct {
  uint32_t code;
  /** The code of the charset that the code point comes from (a mapped charset). */
  uint32_t source;
} item_t;

#define ITEM_CODE(item) ((item).code & 0x1FFFFF)
#define ITEM_CCC(item) ((item).code >> 24)

// The capacity on the stack: a piece longer than it (a character followed by
// many combining characters) is in an allocation.
#define STACK_ITEMS 48

typedef struct {
  item_t* items;
  /** For the sort of a long run of non-starters. */
  item_t* scratch;
  /** The encoded result of a piece. */
  uint8_t* bytes;
  size_t len;
  size_t cap;
  bool heap;
  item_t stack_items[STACK_ITEMS];
  item_t stack_scratch[STACK_ITEMS];
  uint8_t stack_bytes[STACK_ITEMS * NK_SCHEME_MAX_CHAR_LEN];
} work_t;

static void work_init(work_t* w) {
  w->items = w->stack_items;
  w->scratch = w->stack_scratch;
  w->bytes = w->stack_bytes;
  w->len = 0;
  w->cap = STACK_ITEMS;
  w->heap = false;
}

static void work_free(work_t* w) {
  if (w->heap) {
    free(w->items);
    free(w->scratch);
    free(w->bytes);
  }
}

static bool work_grow(work_t* w) {
  size_t cap = w->cap * 2;
  if (cap > SIZE_MAX / (sizeof(item_t) + NK_SCHEME_MAX_CHAR_LEN)) {
    return false;
  }
  item_t* items = malloc(cap * sizeof(item_t));
  item_t* scratch = malloc(cap * sizeof(item_t));
  uint8_t* bytes = malloc(cap * NK_SCHEME_MAX_CHAR_LEN);
  if (items == NULL || scratch == NULL || bytes == NULL) {
    free(items);
    free(scratch);
    free(bytes);
    return false;
  }
  memcpy(items, w->items, w->len * sizeof(item_t));
  work_free(w);
  w->items = items;
  w->scratch = scratch;
  w->bytes = bytes;
  w->cap = cap;
  w->heap = true;
  return true;
}

static inline bool push(work_t* w, uint32_t u, uint32_t source) {
  if (w->len == w->cap && !work_grow(w)) {
    return false;
  }
  item_t item = {u | ((uint32_t)(info_of(u) & NORMALIZATION_CCC_MASK) << 24), source};
  w->items[w->len++] = item;
  return true;
}

// ----------------------------------------------------------------------------
// Decomposition, ordering and composition
// ----------------------------------------------------------------------------

// Reads a code point of the units of a record.
static inline uint32_t record_code(const uint16_t** p) {
  uint32_t unit = *(*p)++;
  if (unit >= 0xD800 && unit < 0xDC00) {
    return 0x10000 + ((unit - 0xD800) << 10) + (*(*p)++ - 0xDC00);
  }
  return unit;
}

// The full decomposition of `u` in the form: its first code point, or `u`.
static uint32_t first_decomposed(uint32_t u, bool compat) {
  if (u - HANGUL_S_BASE < HANGUL_S_COUNT) {
    return HANGUL_L_BASE + (u - HANGUL_S_BASE) / HANGUL_N_COUNT;
  }
  uint16_t r = u < 0x110000 ? normalization_record(u) : 0;
  if (r == 0) {
    return u;
  }
  unsigned canonical_len = NORMALIZATION_DATA[r] & 7;
  unsigned compat_len = (NORMALIZATION_DATA[r] >> 3) & 31;
  const uint16_t* p = &NORMALIZATION_DATA[r + 2];
  if (compat && compat_len != 0) {
    for (unsigned i = 0; i < canonical_len; i++) {
      record_code(&p);
    }
  } else if (canonical_len == 0) {
    return u;
  }
  return record_code(&p);
}

// Appends the full decomposition of `u` in the form.
static bool push_decomposition(work_t* w, uint32_t u, bool compat, uint32_t source) {
  if (u - HANGUL_S_BASE < HANGUL_S_COUNT) {
    uint32_t index = u - HANGUL_S_BASE;
    uint32_t t = index % HANGUL_T_COUNT;
    if (
      !push(w, HANGUL_L_BASE + index / HANGUL_N_COUNT, source) ||
      !push(w, HANGUL_V_BASE + (index % HANGUL_N_COUNT) / HANGUL_T_COUNT, source)
    ) {
      return false;
    }
    return t == 0 || push(w, HANGUL_T_BASE + t, source);
  }
  uint16_t r = u < 0x110000 ? normalization_record(u) : 0;
  if (r != 0) {
    unsigned canonical_len = NORMALIZATION_DATA[r] & 7;
    unsigned compat_len = (NORMALIZATION_DATA[r] >> 3) & 31;
    const uint16_t* p = &NORMALIZATION_DATA[r + 2];
    unsigned count = canonical_len;
    if (compat && compat_len != 0) {
      for (unsigned i = 0; i < canonical_len; i++) {
        record_code(&p);
      }
      count = compat_len;
    }
    if (count != 0) {
      for (unsigned i = 0; i < count; i++) {
        if (!push(w, record_code(&p), source)) {
          return false;
        }
      }
      return true;
    }
  }
  return push(w, u, source);
}

// Sorts a run of non-starters by their combining classes (stably).
static void sort_run(item_t* run, size_t len, item_t* scratch) {
  if (len <= 16) {
    for (size_t i = 1; i < len; i++) {
      item_t item = run[i];
      size_t j = i;
      while (j > 0 && ITEM_CCC(run[j - 1]) > ITEM_CCC(item)) {
        run[j] = run[j - 1];
        j--;
      }
      run[j] = item;
    }
    return;
  }
  // A counting sort for a long run (linear in its length).
  size_t starts[256] = {0};
  for (size_t i = 0; i < len; i++) {
    starts[ITEM_CCC(run[i])]++;
  }
  size_t sum = 0;
  for (size_t c = 0; c < 256; c++) {
    size_t count = starts[c];
    starts[c] = sum;
    sum += count;
  }
  for (size_t i = 0; i < len; i++) {
    scratch[starts[ITEM_CCC(run[i])]++] = run[i];
  }
  memcpy(run, scratch, len * sizeof(item_t));
}

// Puts the non-starters of `w` in the canonical order.
static void reorder(work_t* w) {
  size_t i = 0;
  while (i < w->len) {
    if (ITEM_CCC(w->items[i]) == 0) {
      i++;
      continue;
    }
    size_t start = i;
    bool sorted = true;
    for (i++; i < w->len && ITEM_CCC(w->items[i]) != 0; i++) {
      sorted = sorted && ITEM_CCC(w->items[i - 1]) <= ITEM_CCC(w->items[i]);
    }
    if (!sorted) {
      sort_run(w->items + start, i - start, w->scratch);
    }
  }
}

// The primary composite of `first` and `second`, or 0.
static uint32_t compose_pair(uint32_t first, uint32_t second) {
  if (first - HANGUL_L_BASE < HANGUL_L_COUNT && second - HANGUL_V_BASE < HANGUL_V_COUNT) {
    return HANGUL_S_BASE + ((first - HANGUL_L_BASE) * HANGUL_V_COUNT + (second - HANGUL_V_BASE)) * HANGUL_T_COUNT;
  }
  if (
    first - HANGUL_S_BASE < HANGUL_S_COUNT && (first - HANGUL_S_BASE) % HANGUL_T_COUNT == 0 &&
    second - (HANGUL_T_BASE + 1) < HANGUL_T_COUNT - 1
  ) {
    return first + (second - HANGUL_T_BASE);
  }
  uint16_t r = first < 0x110000 ? normalization_record(first) : 0;
  if (r == 0) {
    return 0;
  }
  size_t lo = NORMALIZATION_DATA[r + 1];
  size_t hi = lo + (NORMALIZATION_DATA[r] >> 8);
  while (lo < hi) {
    size_t mid = lo + (hi - lo) / 2;
    uint32_t s = NORMALIZATION_COMPOSITIONS[2 * mid];
    if (s < second) {
      lo = mid + 1;
    } else if (s > second) {
      hi = mid;
    } else {
      return NORMALIZATION_COMPOSITIONS[2 * mid + 1];
    }
  }
  return 0;
}

// The canonical composition of `w` (in the canonical order). `maybe` is the
// bit of the characters that may combine with a character before them.
static void compose(work_t* w, uint16_t maybe) {
  size_t out = 0;
  size_t starter = SIZE_MAX;
  unsigned last_ccc = 0;
  for (size_t i = 0; i < w->len; i++) {
    item_t item = w->items[i];
    uint32_t u = ITEM_CODE(item);
    unsigned ccc = ITEM_CCC(item);
    // Not blocked from the starter: nothing between them, or the last
    // character between them is a non-starter of a lower class.
    if (starter != SIZE_MAX && (out == starter + 1 || (last_ccc != 0 && last_ccc < ccc)) && (info_of(u) & maybe) != 0) {
      uint32_t composite = compose_pair(ITEM_CODE(w->items[starter]), u);
      if (composite != 0) {
        // A primary composite is a starter (tools/gen_normalization.rb checks it).
        w->items[starter].code = composite;
        continue;
      }
    }
    if (ccc == 0) {
      starter = out;
    }
    last_ccc = ccc;
    w->items[out++] = item;
  }
  w->len = out;
}

// Whether the normalization in the form has a boundary before `u` (the first
// character of a code).
static bool boundary_before(const form_t* form, uint32_t u) {
  uint16_t info = info_of(u);
  if ((info & NORMALIZATION_CCC_MASK) != 0 || (info & form->maybe) != 0) {
    return false;
  }
  if ((info & form->not_yes) == 0) {
    // A starter with the quick check Yes (tools/gen_normalization.rb checks it).
    return true;
  }
  uint16_t first = info_of(first_decomposed(u, form->compat));
  return (first & NORMALIZATION_CCC_MASK) == 0 && (first & form->maybe) == 0;
}

// ----------------------------------------------------------------------------
// The reading of the text
// ----------------------------------------------------------------------------

typedef enum {
  /** The codes are the Unicode characters. */
  READ_UNICODE = 0,
  /** A mapped charset: the codes map to the Unicode characters. */
  READ_MAPPED = 1,
} read_kind_t;

typedef struct {
  read_kind_t kind;
  const ink_charset_t* cs;
  const form_t* form;
  /** Whether a byte below 0x80 is the ASCII character (an ASCII-compatible scheme). */
  bool ascii_fast;
  /** Whether only to tell whether the text is normalized (no output). */
  bool check_only;
  /** Whether to normalize every piece, without the quick check (for the tests). */
  bool without_quick_check;
} params_t;

// A code read as Unicode characters: one (`u`), the characters of a code
// mapped to a sequence (`sequence`), or none (`u` is UNMAPPED).
typedef struct {
  uint32_t u;
  const uint32_t* sequence;
} chars_t;

static inline chars_t chars_of(const params_t* params, uint32_t code) {
  chars_t chars = {code, NULL};
  if (params->kind == READ_MAPPED) {
    const ink_charset_t* cs = params->cs;
    if (cs->sequence_count > 0 && code >= cs->sequence_codes[0] && code <= cs->sequence_codes[cs->sequence_count - 1]) {
      chars.sequence = ink_charset_mapped_sequence_chars(cs, code);
      if (chars.sequence != NULL) {
        chars.u = chars.sequence[0];
        return chars;
      }
    }
    chars.u = ink_charset_mapped_to_unicode(cs, code);
  }
  return chars;
}

static inline unsigned sequence_count(const uint32_t* sequence) {
  unsigned count = 1;
  while (count < INK_CHARSET_SEQUENCE_MAX_CHARS && sequence[count] != 0) {
    count++;
  }
  return count;
}

// Appends the decompositions of the characters of a code.
static bool push_chars(work_t* w, const form_t* form, chars_t chars, uint32_t code) {
  if (chars.sequence == NULL) {
    return push_decomposition(w, chars.u, form->compat, code);
  }
  unsigned count = sequence_count(chars.sequence);
  for (unsigned i = 0; i < count; i++) {
    if (!push_decomposition(w, chars.sequence[i], form->compat, code)) {
      return false;
    }
  }
  return true;
}

// The result of the normalization of a piece.
typedef enum {
  /** `w->bytes[0..len)` is the normalization of the piece. */
  PIECE_ENCODED,
  /** The piece stays as it is (a code without a character, or a result without codes). */
  PIECE_AS_IS,
  /** An allocation failed. */
  PIECE_NO_MEMORY,
} piece_status_t;

typedef struct {
  piece_status_t status;
  /** The end of the piece in the input. */
  size_t end;
  /** The length of the encoded result. */
  size_t len;
} piece_t;

// Encodes the items of `w` as the codes of a mapped charset: a code point of a
// code whose characters are the next code points is that code; another is
// the code of its character in the area of the code it comes from, or the
// code that the encoding gives. Returns false if a character has no code.
static bool encode_mapped(nk_scheme_t scheme, const ink_charset_t* cs, work_t* w, size_t* out_len) {
  size_t len = 0;
  for (size_t i = 0; i < w->len;) {
    uint32_t u = ITEM_CODE(w->items[i]);
    uint32_t source = w->items[i].source;
    uint32_t code = UNMAPPED;
    size_t step = 1;
    const uint32_t* sequence = ink_charset_mapped_sequence_chars(cs, source);
    if (sequence != NULL) {
      unsigned count = sequence_count(sequence);
      bool same = i + count <= w->len;
      for (unsigned k = 0; k < count && same; k++) {
        same = ITEM_CODE(w->items[i + k]) == sequence[k] && w->items[i + k].source == source;
      }
      if (same) {
        code = source;
        step = count;
      }
    } else if (ink_charset_mapped_to_unicode(cs, source) == u) {
      code = source;
    }
    if (code == UNMAPPED) {
      code = ink_charset_mapped_from_unicode_near(cs, u, source);
      if (code == UNMAPPED) {
        return false;
      }
    }
    nk_encode_t e = nk_scheme_encode(scheme, code, w->bytes + len, NK_SCHEME_MAX_CHAR_LEN);
    if (e.status != NK_ENCODE_OK) {
      return false;
    }
    len += e.len;
    i += step;
  }
  *out_len = len;
  return true;
}

// Encodes the code point `u` (a character of a piece of the text, not a
// surrogate in UTF-8, UTF-16 and UTF-32) into `buf` (NK_SCHEME_MAX_CHAR_LEN
// bytes): inline for the common schemes. Returns the length (0 if the scheme
// cannot encode it).
NARAKU_INLINE size_t encode_unicode(nk_scheme_t scheme, uint32_t u, uint8_t* buf) {
  switch (scheme) {
    case NK_SCHEME_UTF_8:
      if (u < 0x80) {
        buf[0] = (uint8_t)u;
        return 1;
      }
      if (u < 0x800) {
        buf[0] = (uint8_t)(0xC0 | (u >> 6));
        buf[1] = (uint8_t)(0x80 | (u & 0x3F));
        return 2;
      }
      if (u < 0x10000) {
        buf[0] = (uint8_t)(0xE0 | (u >> 12));
        buf[1] = (uint8_t)(0x80 | ((u >> 6) & 0x3F));
        buf[2] = (uint8_t)(0x80 | (u & 0x3F));
        return 3;
      }
      buf[0] = (uint8_t)(0xF0 | (u >> 18));
      buf[1] = (uint8_t)(0x80 | ((u >> 12) & 0x3F));
      buf[2] = (uint8_t)(0x80 | ((u >> 6) & 0x3F));
      buf[3] = (uint8_t)(0x80 | (u & 0x3F));
      return 4;
    case NK_SCHEME_UTF_16LE:
    case NK_SCHEME_UTF_16BE:
    {
      bool be = scheme == NK_SCHEME_UTF_16BE;
      uint32_t units[2] = {u, 0};
      size_t count = 1;
      if (u >= 0x10000) {
        units[0] = 0xD800 + ((u - 0x10000) >> 10);
        units[1] = 0xDC00 + ((u - 0x10000) & 0x3FF);
        count = 2;
      }
      for (size_t i = 0; i < count; i++) {
        buf[2 * i + (be ? 1 : 0)] = (uint8_t)units[i];
        buf[2 * i + (be ? 0 : 1)] = (uint8_t)(units[i] >> 8);
      }
      return 2 * count;
    }
    case NK_SCHEME_UTF_32LE:
    case NK_SCHEME_UTF_32BE:
      for (size_t i = 0; i < 4; i++) {
        buf[scheme == NK_SCHEME_UTF_32BE ? 3 - i : i] = (uint8_t)(u >> (8 * i));
      }
      return 4;
    default:
    {
      nk_encode_t e = nk_scheme_encode(scheme, u, buf, NK_SCHEME_MAX_CHAR_LEN);
      return e.status == NK_ENCODE_OK ? e.len : 0;
    }
  }
}

// Normalizes the piece that starts at `start` (a boundary): to the first
// boundary after its first character, an invalid character, or a code
// without a character of Unicode.
NARAKU_INLINE piece_t
normalize_piece(nk_scheme_t scheme, const params_t* params, work_t* w, const uint8_t* src, size_t n, size_t start) {
  piece_t piece = {PIECE_AS_IS, start, 0};
  const form_t* form = params->form;
  w->len = 0;
  size_t pos = start;
  while (pos < n) {
    nk_char_t c = nk_scheme_next_inline(scheme, src + pos, n - pos);
    if (c.status != NK_CHAR_VALID) {
      break;
    }
    chars_t chars = chars_of(params, c.code);
    if (chars.u == UNMAPPED) {
      // A code without a character of Unicode is a piece by itself.
      if (pos == start) {
        piece.end = pos + c.len;
        return piece;
      }
      break;
    }
    if (pos > start && boundary_before(form, chars.u)) {
      break;
    }
    if (!push_chars(w, form, chars, c.code)) {
      piece.status = PIECE_NO_MEMORY;
      return piece;
    }
    pos += c.len;
  }
  piece.end = pos;

  reorder(w);
  if (form->compose) {
    compose(w, form->maybe);
  }

  if (params->kind == READ_MAPPED) {
    if (!encode_mapped(scheme, params->cs, w, &piece.len)) {
      return piece;
    }
  } else {
    size_t len = 0;
    for (size_t i = 0; i < w->len; i++) {
      size_t k = encode_unicode(scheme, ITEM_CODE(w->items[i]), w->bytes + len);
      if (k == 0) {
        return piece;
      }
      len += k;
    }
    piece.len = len;
  }
  piece.status = PIECE_ENCODED;
  return piece;
}

// The class of a code for the scan: whether it is a starter with the quick
// check Yes (a boundary before it), a non-starter with the quick check Yes
// (its combining class), or may change.
#define SCAN_MAY_CHANGE 0x100

static inline unsigned scan_class(const params_t* params, uint32_t code) {
  if (params->without_quick_check) {
    return SCAN_MAY_CHANGE;
  }
  uint32_t u = code;
  if (params->kind == READ_MAPPED) {
    chars_t chars = chars_of(params, code);
    if (chars.sequence != NULL) {
      return SCAN_MAY_CHANGE;
    }
    if (chars.u == UNMAPPED) {
      // A piece by itself, as it is.
      return 0;
    }
    u = chars.u;
  }
  if (u < params->form->stable_below) {
    return 0;
  }
  uint16_t info = info_of(u);
  return (info & params->form->not_yes) != 0 ? SCAN_MAY_CHANGE : (info & NORMALIZATION_CCC_MASK);
}

// The last boundary in `src[from..limit]`, a run that the scan found
// unchanged from the boundary `from`: the last position at or before `limit`
// before a starter (or `from`).
static size_t
last_boundary(nk_scheme_t scheme, const params_t* params, const uint8_t* src, size_t n, size_t from, size_t limit) {
  size_t found = from;
  for (size_t pos = from; pos <= limit && pos < n;) {
    nk_char_t c = nk_scheme_next_inline(scheme, src + pos, n - pos);
    if (scan_class(params, c.code) == 0) {
      found = pos;
    }
    pos += c.len;
  }
  return found;
}

// Copies the run `src[span..end)` (unchanged by the normalization) to
// `dst[*written..cap)`, or as much of it as fits up to a boundary. Returns the
// end of what is copied.
NARAKU_INLINE size_t copy_run(
  nk_scheme_t scheme,
  const params_t* params,
  const uint8_t* src,
  size_t n,
  size_t span,
  size_t end,
  uint8_t* dst,
  size_t cap,
  size_t* written
) {
  if (end - span > cap - *written) {
    end = last_boundary(scheme, params, src, n, span, span + (cap - *written));
  }
  memcpy(dst + *written, src + span, end - span);
  *written += end - span;
  return end;
}

// The normalization of `src[0..n)`, with the scheme as a constant at each
// call in `normalize_any`, so that the reading of a character is inline.
NARAKU_INLINE nk_normalize_t normalize_run(
  nk_scheme_t scheme,
  const params_t* params,
  work_t* w,
  const uint8_t* src,
  size_t n,
  uint8_t* dst,
  size_t cap
) {
  nk_normalize_t result = {.read = 0, .written = 0, .error = NK_SUCCESS, .modified = false};
  const form_t* form = params->form;
  bool ascii_fast = params->ascii_fast;
  bool check_only = params->check_only;
  // The scan: `span` is the start of the run not written yet (a boundary),
  // `starter` the last boundary of the run before `pos`, and `last_ccc` the
  // combining class of the character before `pos` in the run.
  size_t span = 0;
  size_t starter = 0;
  unsigned last_ccc = 0;
  size_t pos = 0;
  size_t written = 0;
  while (pos < n) {
    if (ascii_fast && src[pos] < 0x80) {
      starter = pos;
      last_ccc = 0;
      pos++;
      continue;
    }
    nk_char_t c = nk_scheme_next_inline(scheme, src + pos, n - pos);
    if (c.status != NK_CHAR_VALID) {
      result.error = NK_ERR_INVALID_BYTE_SEQUENCE;
      break;
    }
    unsigned cls = scan_class(params, c.code);
    if (cls == 0) {
      starter = pos;
      last_ccc = 0;
      pos += c.len;
      continue;
    }
    if (cls != SCAN_MAY_CHANGE && cls >= last_ccc) {
      last_ccc = cls;
      pos += c.len;
      continue;
    }

    // The piece from the last starter, or from this character when the
    // normalization has a boundary before it.
    if (cls == SCAN_MAY_CHANGE && boundary_before(form, chars_of(params, c.code).u)) {
      starter = pos;
    }
    if (!check_only) {
      size_t end = copy_run(scheme, params, src, n, span, starter, dst, cap, &written);
      if (end != starter) {
        result.read = end;
        result.written = written;
        return result;
      }
    }
    span = starter;
    piece_t piece = normalize_piece(scheme, params, w, src, n, starter);
    if (piece.status == PIECE_NO_MEMORY) {
      result.error = NK_ERR_MEMORY_ALLOCATION_FAILED;
      result.read = span;
      result.written = written;
      return result;
    }
    const uint8_t* out = src + starter;
    size_t out_len = piece.end - starter;
    if (piece.status == PIECE_ENCODED && (piece.len != out_len || memcmp(w->bytes, out, out_len) != 0)) {
      out = w->bytes;
      out_len = piece.len;
      result.modified = true;
      if (check_only) {
        result.read = piece.end;
        return result;
      }
    }
    if (!check_only) {
      if (out_len > cap - written) {
        result.read = span;
        result.written = written;
        return result;
      }
      memcpy(dst + written, out, out_len);
      written += out_len;
    }
    span = starter = pos = piece.end;
    last_ccc = 0;
  }

  // The run up to the end, or up to an invalid character, is unchanged.
  if (!check_only) {
    size_t end = copy_run(scheme, params, src, n, span, pos, dst, cap, &written);
    if (end != pos) {
      // The output is full before the invalid character: it is reported when
      // the normalization continues up to it.
      result.error = NK_SUCCESS;
    }
    pos = end;
  }
  result.read = pos;
  result.written = written;
  return result;
}

// ----------------------------------------------------------------------------
// The public functions
// ----------------------------------------------------------------------------

typedef enum {
  /** Normalize through the reading of `params`. */
  ROUTE_NORMALIZE,
  /** The text as it is (US-ASCII in the compat mode, as Ruby). */
  ROUTE_AS_IS,
  /** Valid ASCII characters, or other codes without a character, as they are (a limited Unicode charset). */
  ROUTE_LIMITED,
  ROUTE_UNSUPPORTED,
} route_t;

static route_t route_of(const nk_encoding_t* enc, nk_charset_mode_t m, params_t* params) {
  nk_scheme_t s = enc->scheme;
  const nk_scheme_info_t* info = nk_scheme_info(s);
  params->kind = READ_UNICODE;
  params->cs = NULL;
  params->ascii_fast = (info->flags & NK_SCHEME_FLAG_ASCII_COMPATIBLE) != 0 && !params->without_quick_check;
  if ((info->flags & NK_SCHEME_FLAG_UNICODE_CODES) != 0) {
    return ROUTE_NORMALIZE;
  }
  if (m == NK_CHARSET_COMPAT && s != NK_SCHEME_GB18030) {
    return s == NK_SCHEME_US_ASCII ? ROUTE_AS_IS : ROUTE_UNSUPPORTED;
  }
  // GB18030 (in both modes) and the consistent mode of the others: through
  // the mapping to Unicode of the consistent charset.
  const ink_charset_t* cs = enc->consistent_charset;
  if (cs->kind != INK_CHARSET_KIND_MAPPED) {
    // A limited Unicode charset (US-ASCII and ASCII-8BIT): its characters
    // are ASCII, which no normalization changes.
    return ROUTE_LIMITED;
  }
  params->kind = READ_MAPPED;
  params->cs = cs;
  params->ascii_fast = params->ascii_fast && cs->ascii_identity;
  return ROUTE_NORMALIZE;
}

static nk_normalize_t normalize_any(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_normalization_form_t form,
  bool check_only,
  bool without_quick_check,
  const uint8_t* src,
  size_t n,
  uint8_t* dst,
  size_t cap
) {
  nk_normalize_t result = {.read = 0, .written = 0, .error = NK_SUCCESS, .modified = false};
  if (!form_valid(form)) {
    result.error = NK_ERR_INVALID_NORMALIZATION_FORM;
    return result;
  }
  params_t params;
  params.form = &FORMS[form];
  params.check_only = check_only;
  params.without_quick_check = without_quick_check;
  route_t route = route_of(enc, m, &params);
  switch (route) {
    case ROUTE_UNSUPPORTED:
      result.error = NK_ERR_UNSUPPORTED_ENCODING;
      return result;
    case ROUTE_AS_IS:
    case ROUTE_LIMITED:
    {
      size_t end = n;
      if (route == ROUTE_LIMITED && enc->scheme == NK_SCHEME_US_ASCII) {
        end = nk_scheme_scan(enc->scheme, src, n).first_invalid;
        if (end < n) {
          result.error = NK_ERR_INVALID_BYTE_SEQUENCE;
        }
      }
      if (!check_only) {
        if (end > cap) {
          end = cap;
          result.error = NK_SUCCESS;
        }
        memcpy(dst, src, end);
        result.written = end;
      }
      result.read = end;
      return result;
    }
    case ROUTE_NORMALIZE:
      break;
  }

  work_t w;
  work_init(&w);
  switch (enc->scheme) {
    case NK_SCHEME_UTF_8:
      result = normalize_run(NK_SCHEME_UTF_8, &params, &w, src, n, dst, cap);
      break;
    case NK_SCHEME_UTF_16LE:
      result = normalize_run(NK_SCHEME_UTF_16LE, &params, &w, src, n, dst, cap);
      break;
    case NK_SCHEME_UTF_16BE:
      result = normalize_run(NK_SCHEME_UTF_16BE, &params, &w, src, n, dst, cap);
      break;
    default:
      result = normalize_run(enc->scheme, &params, &w, src, n, dst, cap);
      break;
  }
  work_free(&w);
  return result;
}

nk_normalize_t nk_encoding_normalize(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_normalization_form_t form,
  const uint8_t* src,
  size_t n,
  uint8_t* dst,
  size_t cap
) {
  nk_normalize_t result = normalize_any(enc, m, form, false, false, src, n, dst, cap);
  // The normalization stops without an error only when the next piece does
  // not fit in `dst`; when not even the first one fits, the caller must know
  // that a larger buffer is needed.
  if (result.error == NK_SUCCESS && result.read == 0 && n > 0) {
    result.error = NK_ERR_NO_ROOM;
  }
  return result;
}

nk_normalize_t ink_encoding_normalize_without_quick_check(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_normalization_form_t form,
  const uint8_t* src,
  size_t n,
  uint8_t* dst,
  size_t cap
) {
  nk_normalize_t result = normalize_any(enc, m, form, false, true, src, n, dst, cap);
  if (result.error == NK_SUCCESS && result.read == 0 && n > 0) {
    result.error = NK_ERR_NO_ROOM;
  }
  return result;
}

nk_error_t nk_encoding_is_normalized(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_normalization_form_t form,
  const uint8_t* src,
  size_t n,
  bool* out_normalized
) {
  nk_normalize_t result = normalize_any(enc, m, form, true, false, src, n, NULL, 0);
  if (result.error != NK_SUCCESS) {
    return result.error;
  }
  if (result.modified && nk_scheme_scan(enc->scheme, src + result.read, n - result.read).kind == NK_RANGE_BROKEN) {
    // An invalid character after the piece that is not normalized.
    return NK_ERR_INVALID_BYTE_SEQUENCE;
  }
  *out_normalized = !result.modified;
  return NK_SUCCESS;
}

// `n * factor`, or SIZE_MAX when it does not fit.
static size_t saturating_multiply(size_t n, size_t factor) {
  return n > SIZE_MAX / factor ? SIZE_MAX : n * factor;
}

size_t nk_encoding_normalize_bound(const nk_encoding_t* enc, nk_normalization_form_t form, size_t n) {
  // An invalid form gives the bound of the compatibility forms (the largest).
  bool compat = form != NK_NORMALIZATION_NFC && form != NK_NORMALIZATION_NFD;
  switch (enc->scheme) {
    case NK_SCHEME_UTF_8:
    case NK_SCHEME_WTF_8:
      return saturating_multiply(n, compat ? NORMALIZATION_UTF_8_COMPAT_FACTOR : NORMALIZATION_UTF_8_CANONICAL_FACTOR);
    case NK_SCHEME_CESU_8:
      return saturating_multiply(
        n,
        compat ? NORMALIZATION_CESU_8_COMPAT_FACTOR : NORMALIZATION_CESU_8_CANONICAL_FACTOR
      );
    case NK_SCHEME_UTF_16LE:
    case NK_SCHEME_UTF_16BE:
    case NK_SCHEME_WTF_16LE:
    case NK_SCHEME_WTF_16BE:
      return saturating_multiply(
        n,
        compat ? NORMALIZATION_UTF_16_COMPAT_FACTOR : NORMALIZATION_UTF_16_CANONICAL_FACTOR
      );
    case NK_SCHEME_UTF_32LE:
    case NK_SCHEME_UTF_32BE:
      return saturating_multiply(
        n,
        compat ? NORMALIZATION_UTF_32_COMPAT_FACTOR : NORMALIZATION_UTF_32_CANONICAL_FACTOR
      );
    default:
      break;
  }
  const ink_charset_t* cs = enc->consistent_charset;
  if (cs->kind != INK_CHARSET_KIND_MAPPED) {
    return n;
  }
  // A code of at least one byte maps to its characters (several for a code
  // mapped to a sequence), each of which decomposes to code points of codes
  // of at most the longest character of the scheme.
  size_t factor = (size_t)(compat ? NORMALIZATION_MAX_COMPAT_LEN : NORMALIZATION_MAX_CANONICAL_LEN) *
                  nk_scheme_info(enc->scheme)->max_len * (cs->sequence_count > 0 ? INK_CHARSET_SEQUENCE_MAX_CHARS : 1);
  return saturating_multiply(n, factor);
}
