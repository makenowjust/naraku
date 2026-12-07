// The virtual machine of the matching: a backtracking machine that runs a
// program from a position of a string.
//
// A choice is an instruction and a position to come back to, with the height
// of the trail when it was pushed. The trail logs the value before each change
// of the registers, so that coming back to a choice restores them. Each depth
// of the calls of subexpressions has a frame of registers; a call and a return
// are in the trail too.

#include <naraku/internal/allocator.h>
#include <naraku/internal/engine.h>
#include <naraku/internal/engine_memo.h>
#include <naraku/internal/engine_prefilter.h>
#include <naraku/internal/engine_read.h>
#include <naraku/internal/engine_state.h>
#include <naraku/scheme.h>

#include "generated/insns.h"

#include <string.h>

#if (defined(__GNUC__) || defined(__clang__)) && !defined(NARAKU_VM_SWITCH)
#define VM_THREADED 1
// The addresses of the labels are an extension of GCC and Clang.
#if defined(__clang__)
#pragma clang diagnostic ignored "-Wgnu-label-as-value"
#endif
#pragma GCC diagnostic ignored "-Wpedantic"
#else
#define VM_THREADED 0
#endif

// ============================================================================
//
// The registers
//
// ============================================================================

// The indices of the registers of the program, and in a frame.
typedef struct {
  size_t caps;
  size_t marks;
  size_t virt;
  size_t run;
  size_t frames;
  // In a frame:
  size_t ret;
  size_t starts;
  size_t counts;
  size_t loop_pos;
  size_t loop_trail;
  size_t atomics;
  size_t looks;
  size_t shortest_matches;
  // The ranges of the groups set at the depth, kept after its calls return.
  size_t levels;
  size_t frame_size;
  size_t total;
} reg_layout_t;

// The registers of a shortest match.
enum {
  SHORTEST_BEGAN,
  // The position X is read from.
  SHORTEST_FROM,
  // The nearest end of a match of X (`INK_UNSET` for none).
  SHORTEST_NEAREST,
  SHORTEST_HEIGHT,
  SHORTEST_REGS
};

static bool reg_layout(const ink_program_t* prog, reg_layout_t* layout) {
  size_t groups = prog->num_captures + 1;
  size_t reps = prog->num_repeats;
  if (
    groups == 0 || groups > SIZE_MAX / 32 || reps > SIZE_MAX / 32 || prog->num_atomics > SIZE_MAX / 32 ||
    prog->num_looks > SIZE_MAX / 32 || prog->num_shortest_matches > SIZE_MAX / 32
  ) {
    return false;
  }
  layout->caps = 0;
  layout->marks = 2 * groups;
  layout->virt = layout->marks + groups;
  layout->run = layout->virt + 2 * groups;
  layout->frames = layout->run + 2;
  layout->ret = 0;
  layout->starts = 1;
  layout->counts = layout->starts + groups;
  layout->loop_pos = layout->counts + reps;
  layout->loop_trail = layout->loop_pos + reps;
  layout->atomics = layout->loop_trail + reps;
  layout->looks = layout->atomics + 2 * prog->num_atomics;
  layout->shortest_matches = layout->looks + 3 * prog->num_looks;
  layout->levels = layout->shortest_matches + SHORTEST_REGS * prog->num_shortest_matches;
  layout->frame_size = layout->levels + 2 * groups;
  layout->total = layout->frames + layout->frame_size;
  return layout->total <= SIZE_MAX / sizeof(size_t);
}

// The registers of a frame before its depth is entered. The beginnings are
// unset so that the keys of the memo table tell them from those entered at a
// position; the heights are above the bottom choice so that no atomic group or
// lookaround takes it away.
static void init_frame(const ink_program_t* prog, const reg_layout_t* layout, size_t* frame) {
  memset(frame, 0, layout->frame_size * sizeof(size_t));
  for (size_t i = 0; i <= prog->num_captures; i++) {
    frame[layout->starts + i] = INK_UNSET;
  }
  for (size_t i = 0; i < prog->num_repeats; i++) {
    frame[layout->loop_pos + i] = INK_UNSET;
  }
  for (size_t i = 0; i < prog->num_atomics; i++) {
    frame[layout->atomics + 2 * i] = 1;
  }
  for (size_t i = 0; i < prog->num_looks; i++) {
    frame[layout->looks + 3 * i] = 1;
  }
  for (size_t i = 0; i < prog->num_shortest_matches; i++) {
    frame[layout->shortest_matches + SHORTEST_REGS * i + SHORTEST_NEAREST] = INK_UNSET;
    frame[layout->shortest_matches + SHORTEST_REGS * i + SHORTEST_HEIGHT] = 1;
  }
  for (size_t i = 0; i < 2 * (prog->num_captures + 1); i++) {
    frame[layout->levels + i] = INK_UNSET;
  }
}

// ============================================================================
//
// Characters
//
// ============================================================================

// Writes the case folding of `c` to `out`, and returns the number of its codes.
static inline size_t fold_code(const nk_encoding_t* enc, const ink_fold_t* fold, uint32_t c, uint32_t* out) {
  if (c < 0x80 && fold->ascii[c] != INK_FOLD_MULTI) {
    out[0] = fold->ascii[c];
    return 1;
  }
  size_t n = nk_encoding_fold(enc, fold->mode, fold->case_fold, c, out);
  if (n == 0) {
    // Not for the case foldings of a program (the verifier checks them).
    out[0] = c;
    n = 1;
  }
  return n;
}

static inline bool codes_equal(const uint32_t* a, const uint32_t* b, size_t n) {
  for (size_t i = 0; i < n; i++) {
    if (a[i] != b[i]) {
      return false;
    }
  }
  return true;
}

// Whether the codes `a` are those of `b` in the reverse order.
static inline bool codes_reversed(const uint32_t* a, const uint32_t* b, size_t n) {
  for (size_t i = 0; i < n; i++) {
    if (a[i] != b[n - 1 - i]) {
      return false;
    }
  }
  return true;
}

// The cache of the boundaries of the grapheme clusters by the charset of `m`,
// made at its first question in a matching.
static nk_error_t
grapheme_cache(ink_matching_state_t* st, nk_charset_mode_t m, size_t len, bool* ready, nk_grapheme_cache_t** out) {
  if (!ready[m]) {
    size_t words = len / 64 + 1;
    if (st->grapheme_bits_cap[m] < words) {
      if (words > SIZE_MAX / sizeof(uint64_t)) {
        return NK_ERR_MEMORY_ALLOCATION_FAILED;
      }
      uint64_t* bits = NARAKU_XREALLOC_SIZED(
        st->grapheme_bits[m],
        words * sizeof(uint64_t),
        st->grapheme_bits_cap[m] * sizeof(uint64_t)
      );
      if (bits == NULL) {
        return NK_ERR_MEMORY_ALLOCATION_FAILED;
      }
      st->grapheme_bits[m] = bits;
      st->grapheme_bits_cap[m] = words;
    }
    nk_grapheme_cache_init(&st->graphemes[m], st->grapheme_bits[m], st->grapheme_bits_cap[m]);
    ready[m] = true;
  }
  *out = &st->graphemes[m];
  return NK_SUCCESS;
}

// ============================================================================
//
// Back references
//
// ============================================================================

// The bytes that a failed comparison of `a` and `b` read: up to the end of the
// block of 64 bytes where they differ.
static size_t ref_compared(const uint8_t* a, const uint8_t* b, size_t m) {
  size_t done = 0;
  while (m - done > 64 && memcmp(a + done, b + done, 64) == 0) {
    done += 64;
  }
  return m - done > 64 ? done + 64 : m;
}

// Reads at `*pos` the string from `begin` to `end`; the bytes it compared are
// in `*read`. A group that ends before it begins is read as a long string,
// which is not there.
static inline bool read_ref(const uint8_t* str, size_t len, size_t begin, size_t end, size_t* pos, size_t* read) {
  size_t m = end - begin;
  if (len - *pos < m) {
    *read = 0;
    return false;
  }
  if (memcmp(str + *pos, str + begin, m) != 0) {
    *read = ref_compared(str + *pos, str + begin, m);
    return false;
  }
  *read = m;
  *pos += m;
  return true;
}

// The same, backward: the string that ends at `*pos`, from a boundary of the
// characters.
static inline bool read_ref_back(
  nk_scheme_t s,
  bool back_bytes_aligned,
  const uint8_t* str,
  size_t len,
  size_t begin,
  size_t end,
  size_t* pos,
  size_t* read
) {
  size_t m = end - begin;
  if (*pos < m) {
    *read = 0;
    return false;
  }
  if (memcmp(str + *pos - m, str + begin, m) != 0) {
    *read = ref_compared(str + *pos - m, str + begin, m);
    return false;
  }
  *read = m;
  if (m != 0 && !back_bytes_aligned && nk_scheme_char_head_inline(s, str, len, *pos - m) != *pos - m) {
    return false;
  }
  *pos -= m;
  return true;
}

// Reads at `*pos` the characters whose case foldings are those of the
// characters from `begin` to `end`. `want` keeps the codes of the group not
// yet compared: fewer than those of a character read, with those of one more
// of the group.
static inline bool read_ref_fold(
  const nk_encoding_t* enc,
  const ink_fold_t* fold,
  nk_scheme_t s,
  bool ascii,
  const uint8_t* str,
  size_t len,
  size_t at,
  size_t end,
  size_t* pos,
  size_t* read
) {
  size_t p = *pos;
  uint32_t want[2 * NK_MAX_FOLD_LEN];
  size_t wn = 0;
  while (wn > 0 || at < end) {
    *read = p - *pos;
    if (p >= len) {
      return false;
    }
    size_t clen;
    uint32_t got[NK_MAX_FOLD_LEN];
    size_t gn = fold_code(enc, fold, ink_read_char(s, ascii, str, len, p, &clen), got);
    while (wn < gn && at < end) {
      size_t glen;
      wn += fold_code(enc, fold, ink_read_char(s, ascii, str, len, at, &glen), want + wn);
      at += glen;
    }
    if (wn < gn || !codes_equal(want, got, gn)) {
      return false;
    }
    wn -= gn;
    memmove(want, want + gn, wn * sizeof(uint32_t));
    p += clen;
  }
  *read = p - *pos;
  *pos = p;
  return true;
}

// The same, backward: from the ends, with `want` in the reverse order.
static inline bool read_ref_fold_back(
  const nk_encoding_t* enc,
  const ink_fold_t* fold,
  nk_scheme_t s,
  bool ascii,
  const uint8_t* str,
  size_t len,
  size_t begin,
  size_t at,
  size_t* pos,
  size_t* read
) {
  size_t p = *pos;
  uint32_t want[2 * NK_MAX_FOLD_LEN];
  size_t wn = 0;
  while (wn > 0 || at > begin) {
    *read = *pos - p;
    if (p == 0) {
      return false;
    }
    size_t head;
    uint32_t got[NK_MAX_FOLD_LEN];
    size_t gn = fold_code(enc, fold, ink_char_before_at(s, ascii, str, len, p, &head), got);
    while (wn < gn && at > begin) {
      size_t ghead;
      uint32_t folded[NK_MAX_FOLD_LEN];
      size_t fn = fold_code(enc, fold, ink_char_before_at(s, ascii, str, len, at, &ghead), folded);
      for (size_t i = 0; i < fn; i++) {
        want[wn + i] = folded[fn - 1 - i];
      }
      wn += fn;
      at = ghead;
    }
    if (wn < gn || !codes_reversed(want, got, gn)) {
      return false;
    }
    wn -= gn;
    memmove(want, want + gn, wn * sizeof(uint32_t));
    p = head;
  }
  *read = *pos - p;
  *pos = p;
  return true;
}

// ============================================================================
//
// The machine
//
// ============================================================================

typedef enum {
  RUN_MATCH,
  RUN_NO_MATCH,
} run_result_t;

// Whether the records of the memo location `m` are only failures: out of the
// atomic groups and the lookarounds, without groups. Its keys are recorded
// when the matching reaches them, and wait for no choice.
static bool memo_failure_only(const ink_program_t* prog, uint32_t m) {
  uint32_t atomics;
  ink_memo_atomics(prog, m, 0, &atomics);
  return atomics == 0 && prog->memo_locations[m].look_end == INK_NO_MEMO && prog->memo_location_groups[m] == 0;
}

#define ARG(NAME, OPERAND) ink_insn_slot(pc, INK_ARG_##NAME##_##OPERAND)

#define INSN_UNITS(NAME, name, n, units, k0, k1, k2, s0, s1, s2) UNITS_##NAME = units,
enum { INK_INSNS(INSN_UNITS) };
#undef INSN_UNITS
// RUN_BACK goes on after the loop of a run, LOOP_SET or
// LOOP_BEFORE_SHORTEST_MATCH, by the units of either.
typedef char run_back_units_check_t[UNITS_LOOP_SET == UNITS_LOOP_BEFORE_SHORTEST_MATCH ? 1 : -1];

#define AFTER(NAME) ((uint32_t)(pc - insns) + UNITS_##NAME)

// Runs the program from `start`, and, with `cursor` (a search), from each
// position after it that the prefilter does not rule out, until a match.
//
// Each try begins with a bottom choice on the stack of the choices: coming
// back to it undoes all the changes of the registers of the try, so the next
// try begins with the registers as the first one, without setting them again.
// GCC hoists the computations that begin the instructions into the dispatch
// that they share, which then goes through one indirect jump whose targets
// are predicted badly. Both optimizations are turned off for the loop.
#if defined(__GNUC__) && !defined(__clang__) && __GNUC__ >= 7
#define VM_LOOP_ATTRIBUTES __attribute__((optimize("no-code-hoisting", "no-gcse")))
#else
#define VM_LOOP_ATTRIBUTES
#endif
VM_LOOP_ATTRIBUTES static nk_error_t run(
  const ink_program_t* prog,
  ink_matching_state_t* st,
  const reg_layout_t* layout,
  const uint8_t* str,
  size_t len,
  size_t start,
  size_t begin_of_matching,
  ink_prefilter_cursor_t* cursor,
  size_t* matched_at,
  run_result_t* result
) {
  const nk_encoding_t* enc = prog->enc;
  nk_scheme_t s = enc->scheme;
  uint32_t scheme_flags = nk_scheme_info(s)->flags;
  bool ascii = (scheme_flags & NK_SCHEME_FLAG_ASCII_COMPATIBLE) != 0;
  // Whether bytes of whole characters that end at a boundary of the characters
  // begin at a boundary too (not so in Shift_JIS).
  bool back_bytes_aligned = (scheme_flags & (NK_SCHEME_FLAG_SELF_SYNC | NK_SCHEME_FLAG_FIXED_WIDTH)) != 0;
  // Whether finding the head of a character may go back to the start of the
  // string: the heads of the characters of a run that RUN_BACK gives back
  // are then cached from where the run began.
  bool back_linear = (scheme_flags & NK_SCHEME_FLAG_BACK_LINEAR) != 0;
  nk_head_cache_t heads = {.bits = NULL, .bits_cap = 0, .filled_to = 0};
  size_t heads_from = SIZE_MAX;
  const ink_insn_t* insns = prog->insns;
  const ink_insn_t* pc = insns;
  const uint32_t bottom = (uint32_t)prog->num_insns + (cursor != NULL ? 0 : 1);
  const uint32_t run_back = (uint32_t)prog->num_insns + 2;
  size_t pos = start;
  // The frames below the depth `frames_ready` have been initialized.
  size_t frame = layout->frames;
  size_t depth = 0;
  size_t frames_ready = 1;
  // The registers are found from where they begin where they are used, so
  // that fewer locals live through the loop.
  size_t* regs;
  size_t* caps;
  size_t* fp;
#define REGS(name) (regs + layout->name)
#define FRAME(name) (fp + layout->name)
#define LOAD_REGS()             \
  do {                          \
    regs = st->regs;            \
    caps = regs + layout->caps; \
    LOAD_FRAME();               \
  } while (0)
#define LOAD_FRAME()   \
  do {                 \
    fp = regs + frame; \
  } while (0)
  LOAD_REGS();
  // The groups seen in the check of an empty iteration are those marked with
  // `mark`, a new value for each check.
  size_t mark = 0;
  // In locals, so that a store to a register or a stack cannot change them.
  ink_choice_t* choices = st->choices;
  size_t choices_cap = st->choices_cap;
  ink_trail_t* trail = st->trail;
  size_t trail_cap = st->trail_cap;
  size_t ctop = 0;
  size_t ttop = 0;
  size_t ticks_left = INK_CHECK_TICKS;
  nk_error_t err = NK_SUCCESS;
  // The visits of the memo locations count `memo_countdown` down; with
  // `INK_MEMO_AUTO`, the memo locations are memoized when it is over. While
  // they are, it is 0, so that each visit looks up the memo table.
  bool memo_on = false;
  bool memo_counting = false;
  size_t memo_countdown = SIZE_MAX;
  uint32_t visit_memo = INK_NO_MEMO;
  if (prog->memo_all_keys > 0 && !st->memo.off) {
    // A search again goes on with the memo table of the last one.
    if (st->memo.mode == INK_MEMO_ALWAYS || (st->memo.mode == INK_MEMO_AUTO && st->memo.active)) {
      bool on;
      if ((err = ink_memo_start(st, prog, len, &on)) != NK_SUCCESS) {
        return err;
      }
      memo_on = on;
      memo_countdown = on ? 0 : SIZE_MAX;
    } else if (st->memo.mode == INK_MEMO_AUTO) {
      memo_counting = true;
      memo_countdown = st->memo.countdown;
    }
  }
  bool grapheme_ready[2] = {false, false};
  nk_grapheme_cache_t* graphemes;

  for (size_t i = 0; i < 2 * (prog->num_captures + 1); i++) {
    caps[i] = INK_UNSET;
  }
  for (size_t i = 0; i <= prog->num_captures; i++) {
    REGS(marks)[i] = 0;
  }
  REGS(run)[0] = 0;
  REGS(run)[1] = 0;
  init_frame(prog, layout, regs + frame);

#define UNLIKELY(cond) (!NARAKU_LIKELY(!(cond)))
#define PUSH_CHOICE(target, at)                                                                              \
  do {                                                                                                       \
    if (UNLIKELY(ctop == choices_cap)) {                                                                     \
      if (                                                                                                   \
        (err = ink_matching_state_grow(st, (void**)&st->choices, &st->choices_cap, sizeof(ink_choice_t))) != \
        NK_SUCCESS                                                                                           \
      ) {                                                                                                    \
        goto error;                                                                                          \
      }                                                                                                      \
      choices = st->choices;                                                                                 \
      choices_cap = st->choices_cap;                                                                         \
    }                                                                                                        \
    choices[ctop].pc = (target);                                                                             \
    choices[ctop].pos = (at);                                                                                \
    choices[ctop].trail = ttop;                                                                              \
    ctop++;                                                                                                  \
  } while (0)

#define PUSH_TRAIL(k, i, va, vb, vc)                                                                               \
  do {                                                                                                             \
    if (UNLIKELY(ttop == trail_cap)) {                                                                             \
      if (                                                                                                         \
        (err = ink_matching_state_grow(st, (void**)&st->trail, &st->trail_cap, sizeof(ink_trail_t))) != NK_SUCCESS \
      ) {                                                                                                          \
        goto error;                                                                                                \
      }                                                                                                            \
      trail = st->trail;                                                                                           \
      trail_cap = st->trail_cap;                                                                                   \
    }                                                                                                              \
    trail[ttop].kind = (k);                                                                                        \
    trail[ttop].index = (i);                                                                                       \
    trail[ttop].a = (va);                                                                                          \
    trail[ttop].b = (vb);                                                                                          \
    trail[ttop].c = (vc);                                                                                          \
    ttop++;                                                                                                        \
  } while (0)

// The choices of the exit of the loop at the `exits` positions of a run where
// it may. One or two are a choice each; more are one choice of RUN_BACK.
#define PUSH_EXITS(NAME, exits, first, last, last_end)             \
  do {                                                             \
    if ((exits) > 2) {                                             \
      PUSH_TRAIL(INK_TRAIL_RUN, 0, REGS(run)[0], REGS(run)[1], 0); \
      REGS(run)[0] = (first);                                      \
      REGS(run)[1] = (size_t)(pc - insns);                         \
      PUSH_CHOICE(run_back, (last_end));                           \
    } else if ((exits) > 0) {                                      \
      if ((exits) == 2) {                                          \
        PUSH_CHOICE(AFTER(NAME), (first));                         \
      }                                                            \
      PUSH_CHOICE(AFTER(NAME), (last));                            \
    }                                                              \
  } while (0)

#if VM_THREADED
#define INSN_LABEL(NAME, name, n, units, k0, k1, k2, s0, s1, s2) &&L_##NAME,
  static const void* const labels[INK_OP_ALL_COUNT] = {INK_INSNS(INSN_LABEL)};
#undef INSN_LABEL
#define INSN(NAME) L_##NAME:
#define DISPATCH() goto* labels[ink_insn_op(pc)]
#define VM_BEGIN {
#define VM_END }
#else
#define INSN(NAME) case INK_OP_##NAME:
#define DISPATCH() goto dispatch
#define VM_BEGIN \
  dispatch:      \
  switch (ink_insn_op(pc)) {
#define VM_END \
  default:     \
    goto fail; \
    }
#endif
// A check point after `INK_CHECK_TICKS` ticks. Every loop of a program goes
// through a backtrack or a move to a label, which tick, and the other
// instructions take a time bounded by the program or by what they read, which
// ticks too; so a matching by any program reaches its check points.
#define TICK()                                           \
  do {                                                   \
    if (UNLIKELY(--ticks_left == 0)) {                   \
      if ((err = ink_check(&st->check)) != NK_SUCCESS) { \
        goto error;                                      \
      }                                                  \
      ticks_left = INK_CHECK_TICKS;                      \
    }                                                    \
  } while (0)
#define TICKS(n)                                         \
  do {                                                   \
    size_t n_ = (n);                                     \
    if (UNLIKELY(n_ >= ticks_left)) {                    \
      if ((err = ink_check(&st->check)) != NK_SUCCESS) { \
        goto error;                                      \
      }                                                  \
      ticks_left = INK_CHECK_TICKS;                      \
    } else {                                             \
      ticks_left -= n_;                                  \
    }                                                    \
  } while (0)
// The countdown of `INK_MEMO_AUTO` left, for a search again.
#define SAVE_COUNTDOWN()                   \
  do {                                     \
    if (memo_counting && !memo_on) {       \
      st->memo.countdown = memo_countdown; \
    }                                      \
  } while (0)
#define NEXT()  \
  do {          \
    pc++;       \
    DISPATCH(); \
  } while (0)
#define NEXT_OF(NAME)   \
  do {                  \
    pc += UNITS_##NAME; \
    DISPATCH();         \
  } while (0)
// At an instruction that may be a memo location: when the countdown is over
// or the memo table is used, the visit is done at `memo_visit`.
#define MEMO_VISIT(m)                      \
  do {                                     \
    if (UNLIKELY(memo_countdown-- == 0)) { \
      visit_memo = (m);                    \
      goto memo_visit;                     \
    }                                      \
  } while (0)
// Records the keys waiting above `height` on the stack of the memo table.
#define MEMO_SETTLE(height, ended)                                                                                    \
  do {                                                                                                                \
    if (UNLIKELY(memo_on) && ink_memo_settle(st, prog, (height), (ended), trail, ttop, caps, &err) == INK_MEMO_OFF) { \
      if (err != NK_SUCCESS) {                                                                                        \
        goto error;                                                                                                   \
      }                                                                                                               \
      memo_on = false;                                                                                                \
      memo_countdown = SIZE_MAX;                                                                                      \
      st->memo.top = 0;                                                                                               \
    }                                                                                                                 \
  } while (0)

  PUSH_CHOICE(bottom, start);
  DISPATCH();
  VM_BEGIN

  INSN(MATCH) {
    if (caps[0] == INK_UNSET) {
      caps[0] = start;
    }
    caps[1] = pos;
    *matched_at = start;
    *result = RUN_MATCH;
    SAVE_COUNTDOWN();
    return NK_SUCCESS;
  }

  INSN(FAIL) {
    goto fail;
  }

  INSN(JUMP) {
    TICK();
    pc = insns + ARG(JUMP, TARGET);
    DISPATCH();
  }

  INSN(PUSH) {
    PUSH_CHOICE(ARG(PUSH, TARGET), pos);
    NEXT();
  }

  // Reads the valid characters of the set in a row as a run, and pushes the
  // choices of the exit at its end. Reads an invalid character alone, and so
  // each character while the memo table is used and its records are not only
  // failures. A run visits the memo table at the positions it reads over, and
  // ends at one where the countdown is over.
  INSN(LOOP_SET) {
    MEMO_VISIT(ARG(LOOP_SET, MEMO));
    const uint8_t* table = ink_str_bytes(prog, ARG(LOOP_SET, PEEK));
    uint8_t ways = table[pos < len ? str[pos] : INK_PEEK_SIZE - 1];
    if ((ways & 1) != 0 && pos < len) {
      const ink_code_set_t* set = &prog->sets[ARG(LOOP_SET, SET)];
      size_t clen;
      bool valid;
      if (ink_set_has(set, ink_read_char_valid(s, ascii, str, len, pos, &clen, &valid))) {
        uint32_t m = UNLIKELY(memo_on) ? ARG(LOOP_SET, MEMO) : INK_NO_MEMO;
        if (valid && (m == INK_NO_MEMO || memo_failure_only(prog, m))) {
          // A tick for the move back to the instruction, and one for each
          // character of the run after the first.
          TICK();
          size_t end = pos + clen;
          size_t exits = (ways & 2) != 0;
          size_t first_exit = pos;
          size_t last_exit = pos;
          size_t last_exit_end = end;
          bool failed = false;
          while (end < len) {
            uint8_t next_ways = table[str[end]];
            if ((next_ways & 1) == 0) {
              break;
            }
            size_t next_len;
            bool next_valid;
            uint32_t c = ink_read_char_valid(s, ascii, str, len, end, &next_len, &next_valid);
            if (!next_valid || !ink_set_has(set, c)) {
              break;
            }
            if (UNLIKELY(memo_on)) {
              if (m != INK_NO_MEMO) {
                // As at `memo_visit`, for a key that waits for no choice.
                st->memo.visits++;
                uint64_t* w = ink_memo_plain_words(st, prog, m, end);
                ink_memo_result_t visited;
                if (w != NULL) {
                  uint64_t b = UINT64_C(1) << (end & 63);
                  size_t k = prog->memo_plain_keys[m];
                  visited = (w[k] & b) != 0 ? INK_MEMO_HIT : INK_MEMO_NEW;
                  w[k] |= b;
                } else {
                  uint32_t value;
                  visited = ink_memo_visit(
                    st,
                    prog,
                    m,
                    FRAME(counts),
                    FRAME(loop_pos),
                    caps,
                    FRAME(starts),
                    FRAME(shortest_matches) + SHORTEST_NEAREST,
                    SHORTEST_REGS,
                    end,
                    ctop,
                    ttop,
                    &value,
                    &err
                  );
                }
                if (visited == INK_MEMO_HIT) {
                  failed = true;
                  break;
                }
                if (visited == INK_MEMO_OFF) {
                  if (err != NK_SUCCESS) {
                    goto error;
                  }
                  memo_on = false;
                  memo_countdown = SIZE_MAX;
                  st->memo.top = 0;
                }
              }
            } else if (memo_countdown == 0) {
              break;
            } else {
              memo_countdown--;
            }
            TICK();
            if ((next_ways & 2) != 0) {
              first_exit = exits == 0 ? end : first_exit;
              last_exit = end;
              last_exit_end = end + next_len;
              exits++;
            }
            end += next_len;
          }
          PUSH_EXITS(LOOP_SET, exits, first_exit, last_exit, last_exit_end);
          pos = end;
          if (failed) {
            goto fail;
          }
          DISPATCH();
        }
        if (ways == 3) {
          PUSH_CHOICE(AFTER(LOOP_SET), pos);
        }
        TICK();
        pos += clen;
        DISPATCH();
      }
    }
    if ((ways & 2) != 0) {
      NEXT_OF(LOOP_SET);
    }
    goto fail;
  }

  INSN(SPLIT_PEEK) {
    const uint8_t* table = ink_str_bytes(prog, ARG(SPLIT_PEEK, PEEK));
    uint8_t ways = table[pos < len ? str[pos] : INK_PEEK_SIZE - 1];
    if (ways == 3) {
      PUSH_CHOICE(ARG(SPLIT_PEEK, TARGET), pos);
      NEXT();
    }
    if (ways == 1) {
      NEXT();
    }
    if (ways == 0) {
      goto fail;
    }
    TICK();
    pc = insns + ARG(SPLIT_PEEK, TARGET);
    DISPATCH();
  }

  // The head of a loop, after its body. Visits the memo table whichever way it
  // goes on.
  INSN(LOOP_PEEK) {
    MEMO_VISIT(ARG(LOOP_PEEK, MEMO));
    const uint8_t* table = ink_str_bytes(prog, ARG(LOOP_PEEK, PEEK));
    uint8_t ways = table[pos < len ? str[pos] : INK_PEEK_SIZE - 1];
    if (ways == 3) {
      PUSH_CHOICE(AFTER(LOOP_PEEK), pos);
    } else if (ways == 2) {
      NEXT_OF(LOOP_PEEK);
    } else if (ways == 0) {
      goto fail;
    }
    TICK();
    pc = insns + ARG(LOOP_PEEK, TARGET);
    DISPATCH();
  }

  INSN(MEMO) {
    MEMO_VISIT(ARG(MEMO, MEMO));
    NEXT();
  }

  INSN(STR) {
    // Not empty, as the verifier checks.
    const uint8_t* bytes = ink_str_bytes(prog, ARG(STR, STR));
    size_t n = prog->strs[ARG(STR, STR)].len;
    if (len - pos < n || str[pos] != bytes[0] || (n > 1 && memcmp(str + pos + 1, bytes + 1, n - 1) != 0)) {
      goto fail;
    }
    pos += n;
    NEXT();
  }

  INSN(SET) {
    if (pos >= len) {
      goto fail;
    }
    size_t clen;
    uint32_t c = ink_read_char(s, ascii, str, len, pos, &clen);
    if (!ink_set_has(&prog->sets[ARG(SET, SET)], c)) {
      goto fail;
    }
    pos += clen;
    NEXT();
  }

  INSN(ANY) {
    if (pos >= len) {
      goto fail;
    }
    size_t clen;
    ink_read_char(s, ascii, str, len, pos, &clen);
    pos += clen;
    NEXT();
  }

  INSN(ANY_BUT_NEWLINE) {
    if (pos >= len) {
      goto fail;
    }
    size_t clen;
    if (ink_read_char(s, ascii, str, len, pos, &clen) == INK_NEWLINE) {
      goto fail;
    }
    pos += clen;
    NEXT();
  }

  INSN(STR_FOLD) {
    const ink_codes_t* target = &prog->fold_strs[ARG(STR_FOLD, STR)];
    const ink_fold_t* fold = &prog->folds[ARG(STR_FOLD, FOLD)];
    size_t k = 0;
    do {
      if (pos >= len) {
        goto fail;
      }
      size_t clen;
      uint32_t folded[NK_MAX_FOLD_LEN];
      size_t n = fold_code(enc, fold, ink_read_char(s, ascii, str, len, pos, &clen), folded);
      if (n > target->len - k || !codes_equal(target->codes + k, folded, n)) {
        goto fail;
      }
      k += n;
      pos += clen;
    } while (k < target->len);
    NEXT();
  }

  INSN(GRAPHEME_CLUSTER) {
    if (pos >= len) {
      goto fail;
    }
    nk_charset_mode_t m = (nk_charset_mode_t)ARG(GRAPHEME_CLUSTER, MODE);
    if ((err = grapheme_cache(st, m, len, grapheme_ready, &graphemes)) != NK_SUCCESS) {
      goto error;
    }
    pos = nk_encoding_grapheme_next_boundary(enc, m, str, len, pos, graphemes);
    NEXT();
  }

  INSN(STR_BACK) {
    const uint8_t* bytes = ink_str_bytes(prog, ARG(STR_BACK, STR));
    size_t n = prog->strs[ARG(STR_BACK, STR)].len;
    if (
      pos < n || str[pos - n] != bytes[0] || (n > 1 && memcmp(str + pos - n + 1, bytes + 1, n - 1) != 0) ||
      (!back_bytes_aligned && nk_scheme_char_head_inline(s, str, len, pos - n) != pos - n)
    ) {
      goto fail;
    }
    pos -= n;
    NEXT();
  }

  INSN(STR_FOLD_BACK) {
    const ink_codes_t* target = &prog->fold_strs[ARG(STR_FOLD_BACK, STR)];
    const ink_fold_t* fold = &prog->folds[ARG(STR_FOLD_BACK, FOLD)];
    size_t k = target->len;
    do {
      if (pos == 0) {
        goto fail;
      }
      size_t head;
      uint32_t folded[NK_MAX_FOLD_LEN];
      size_t n = fold_code(enc, fold, ink_char_before_at(s, ascii, str, len, pos, &head), folded);
      if (n > k || !codes_equal(target->codes + k - n, folded, n)) {
        goto fail;
      }
      k -= n;
      pos = head;
    } while (k > 0);
    NEXT();
  }

  INSN(GRAPHEME_CLUSTER_BACK) {
    if (pos == 0) {
      goto fail;
    }
    nk_charset_mode_t m = (nk_charset_mode_t)ARG(GRAPHEME_CLUSTER_BACK, MODE);
    if ((err = grapheme_cache(st, m, len, grapheme_ready, &graphemes)) != NK_SUCCESS) {
      goto error;
    }
    pos = nk_encoding_grapheme_prev_boundary(enc, m, str, len, pos, graphemes);
    NEXT();
  }

  INSN(SET_BACK) {
    if (pos == 0) {
      goto fail;
    }
    size_t head;
    uint32_t c = ink_char_before_at(s, ascii, str, len, pos, &head);
    if (!ink_set_has(&prog->sets[ARG(SET_BACK, SET)], c)) {
      goto fail;
    }
    pos = head;
    NEXT();
  }

  INSN(ANY_BACK) {
    if (pos == 0) {
      goto fail;
    }
    pos = nk_scheme_char_head_inline(s, str, len, pos - 1);
    NEXT();
  }

  INSN(ANY_BUT_NEWLINE_BACK) {
    if (pos == 0) {
      goto fail;
    }
    size_t head;
    if (ink_char_before_at(s, ascii, str, len, pos, &head) == INK_NEWLINE) {
      goto fail;
    }
    pos = head;
    NEXT();
  }

  INSN(BEGIN_LINE) {
    // A newline that ends the string begins no line.
    if (pos != 0 && (pos == len || ink_char_before(s, ascii, str, len, pos) != INK_NEWLINE)) {
      goto fail;
    }
    NEXT();
  }

  INSN(END_LINE) {
    size_t clen;
    if (pos != len && ink_read_char(s, ascii, str, len, pos, &clen) != INK_NEWLINE) {
      goto fail;
    }
    NEXT();
  }

  INSN(BEGIN_STRING) {
    if (pos != 0) {
      goto fail;
    }
    NEXT();
  }

  INSN(END_STRING) {
    if (pos != len) {
      goto fail;
    }
    NEXT();
  }

  INSN(END_STRING_LOOSE) {
    if (pos != len) {
      size_t clen;
      if (ink_read_char(s, ascii, str, len, pos, &clen) != INK_NEWLINE || pos + clen != len) {
        goto fail;
      }
    }
    NEXT();
  }

  INSN(BEGIN_MATCHING) {
    if (pos != begin_of_matching) {
      goto fail;
    }
    NEXT();
  }

  INSN(PEEK) {
    const uint8_t* table = ink_str_bytes(prog, ARG(PEEK, PEEK));
    if ((table[pos < len ? str[pos] : INK_PEEK_SIZE - 1] & 1) == 0) {
      goto fail;
    }
    NEXT();
  }

  INSN(WORD_BOUNDARY) {
    if (!ink_word_boundary(&prog->sets[ARG(WORD_BOUNDARY, WORD)], s, ascii, str, len, pos)) {
      goto fail;
    }
    NEXT();
  }

  INSN(NOT_WORD_BOUNDARY) {
    if (ink_word_boundary(&prog->sets[ARG(NOT_WORD_BOUNDARY, WORD)], s, ascii, str, len, pos)) {
      goto fail;
    }
    NEXT();
  }

  INSN(GRAPHEME_BOUNDARY) {
    nk_charset_mode_t m = (nk_charset_mode_t)ARG(GRAPHEME_BOUNDARY, MODE);
    if ((err = grapheme_cache(st, m, len, grapheme_ready, &graphemes)) != NK_SUCCESS) {
      goto error;
    }
    if (!nk_encoding_grapheme_is_boundary(enc, m, str, len, pos, graphemes)) {
      goto fail;
    }
    NEXT();
  }

  INSN(NOT_GRAPHEME_BOUNDARY) {
    nk_charset_mode_t m = (nk_charset_mode_t)ARG(NOT_GRAPHEME_BOUNDARY, MODE);
    if ((err = grapheme_cache(st, m, len, grapheme_ready, &graphemes)) != NK_SUCCESS) {
      goto error;
    }
    if (nk_encoding_grapheme_is_boundary(enc, m, str, len, pos, graphemes)) {
      goto fail;
    }
    NEXT();
  }

  INSN(CAPTURE_BEGIN) {
    uint32_t n = ARG(CAPTURE_BEGIN, GROUP);
    PUSH_TRAIL(INK_TRAIL_CAPTURE_ENTER, n, caps[2 * n], caps[2 * n + 1], FRAME(starts)[n]);
    caps[2 * n] = INK_UNSET;
    caps[2 * n + 1] = INK_UNSET;
    FRAME(starts)[n] = pos;
    NEXT();
  }

  // A group set is also set at the depth, if a program reads the values
  // of the depths.
#define SET_LEVEL(n)                                                                         \
  do {                                                                                       \
    if (prog->has_levels) {                                                                  \
      PUSH_TRAIL(INK_TRAIL_LEVEL, n, FRAME(levels)[2 * (n)], FRAME(levels)[2 * (n) + 1], 0); \
      FRAME(levels)[2 * (n)] = caps[2 * (n)];                                                \
      FRAME(levels)[2 * (n) + 1] = caps[2 * (n) + 1];                                        \
    }                                                                                        \
  } while (0)

  INSN(CAPTURE_END) {
    uint32_t n = ARG(CAPTURE_END, GROUP);
    PUSH_TRAIL(INK_TRAIL_CAPTURE, n, caps[2 * n], caps[2 * n + 1], INK_TRAIL_SET_FORWARD);
    caps[2 * n] = FRAME(starts)[n];
    caps[2 * n + 1] = pos;
    SET_LEVEL(n);
    NEXT();
  }

  INSN(KEEP) {
    PUSH_TRAIL(INK_TRAIL_CAPTURE, 0, caps[0], caps[1], INK_TRAIL_SET_FORWARD);
    caps[0] = pos;
    NEXT();
  }

  INSN(CAPTURE_END_BACK) {
    uint32_t n = ARG(CAPTURE_END_BACK, GROUP);
    PUSH_TRAIL(INK_TRAIL_CAPTURE, n, caps[2 * n], caps[2 * n + 1], INK_TRAIL_SET_BACKWARD);
    caps[2 * n] = pos;
    caps[2 * n + 1] = FRAME(starts)[n];
    SET_LEVEL(n);
    NEXT();
  }
#undef SET_LEVEL

#define BACK_REF_INSN(NAME, READ)                                       \
  INSN(NAME) {                                                          \
    const ink_groups_t* groups = &prog->group_lists[ARG(NAME, GROUPS)]; \
    for (size_t i = 0; i < groups->len; i++) {                          \
      size_t* cap = &caps[2 * groups->nums[i]];                         \
      size_t next_ = pos;                                               \
      size_t read_ = 0;                                                 \
      bool found_ = cap[0] != INK_UNSET && (READ);                      \
      TICKS(read_);                                                     \
      if (found_) {                                                     \
        pos = next_;                                                    \
        NEXT();                                                         \
      }                                                                 \
    }                                                                   \
    goto fail;                                                          \
  }

  BACK_REF_INSN(BACK_REF, read_ref(str, len, cap[0], cap[1], &next_, &read_))
  BACK_REF_INSN(BACK_REF_BACK, read_ref_back(s, back_bytes_aligned, str, len, cap[0], cap[1], &next_, &read_))
  BACK_REF_INSN(
    BACK_REF_FOLD,
    read_ref_fold(enc, &prog->folds[ARG(BACK_REF_FOLD, FOLD)], s, ascii, str, len, cap[0], cap[1], &next_, &read_)
  )
  BACK_REF_INSN(
    BACK_REF_FOLD_BACK,
    read_ref_fold_back(
      enc,
      &prog->folds[ARG(BACK_REF_FOLD_BACK, FOLD)],
      s,
      ascii,
      str,
      len,
      cap[0],
      cap[1],
      &next_,
      &read_
    )
  )
#undef BACK_REF_INSN

  // The groups set at the depth `depth + level`, if the calls have gone as
  // deep.
#define LEVELS_AT(LEVEL)                                                                                         \
  (((int64_t)depth + (int32_t)(LEVEL) >= 0 && (int64_t)depth + (int32_t)(LEVEL) < (int64_t)frames_ready)         \
     ? regs + layout->frames + (size_t)((int64_t)depth + (int32_t)(LEVEL)) * layout->frame_size + layout->levels \
     : NULL)
#define BACK_REF_LEVEL_INSN(NAME, READ)                                 \
  INSN(NAME) {                                                          \
    const ink_groups_t* groups = &prog->group_lists[ARG(NAME, GROUPS)]; \
    size_t* at_level = LEVELS_AT(ARG(NAME, LEVEL));                     \
    for (size_t i = 0; at_level != NULL && i < groups->len; i++) {      \
      size_t* cap = &at_level[2 * groups->nums[i]];                     \
      size_t next_ = pos;                                               \
      size_t read_ = 0;                                                 \
      bool found_ = cap[0] != INK_UNSET && (READ);                      \
      TICKS(read_);                                                     \
      if (found_) {                                                     \
        pos = next_;                                                    \
        NEXT_OF(NAME);                                                  \
      }                                                                 \
    }                                                                   \
    goto fail;                                                          \
  }

  BACK_REF_LEVEL_INSN(BACK_REF_LEVEL, read_ref(str, len, cap[0], cap[1], &next_, &read_))
  BACK_REF_LEVEL_INSN(
    BACK_REF_LEVEL_BACK,
    read_ref_back(s, back_bytes_aligned, str, len, cap[0], cap[1], &next_, &read_)
  )
  BACK_REF_LEVEL_INSN(
    BACK_REF_LEVEL_FOLD,
    read_ref_fold(enc, &prog->folds[ARG(BACK_REF_LEVEL_FOLD, FOLD)], s, ascii, str, len, cap[0], cap[1], &next_, &read_)
  )
  BACK_REF_LEVEL_INSN(
    BACK_REF_LEVEL_FOLD_BACK,
    read_ref_fold_back(
      enc,
      &prog->folds[ARG(BACK_REF_LEVEL_FOLD_BACK, FOLD)],
      s,
      ascii,
      str,
      len,
      cap[0],
      cap[1],
      &next_,
      &read_
    )
  )
#undef BACK_REF_LEVEL_INSN

  INSN(JUMP_IF_SET_LEVEL) {
    size_t* at_level = LEVELS_AT(ARG(JUMP_IF_SET_LEVEL, LEVEL));
    if (at_level == NULL || at_level[2 * ARG(JUMP_IF_SET_LEVEL, GROUP)] == INK_UNSET) {
      NEXT_OF(JUMP_IF_SET_LEVEL);
    }
    TICK();
    pc = insns + ARG(JUMP_IF_SET_LEVEL, TARGET);
    DISPATCH();
  }
#undef LEVELS_AT

  // The shortest matches of `.*?X` of the absence operators. X is read from
  // each position in turn, every way; each match of X records its end if it
  // is the nearest so far, and fails. A match from a position ends there or
  // farther, so X is read only from the positions nearer than the nearest
  // end. The registers are not in the trail: they are read only until the
  // matching first leaves the shortest match and its ranges, and an absence
  // operator is not in its X.
#define SHORTEST_REGS_OF(NAME) (&FRAME(shortest_matches)[SHORTEST_REGS * ARG(NAME, SHORTEST_MATCH)])
#define SHORTEST_DISTANCE(a, p) ((p) >= (a)[SHORTEST_BEGAN] ? (p) - (a)[SHORTEST_BEGAN] : (a)[SHORTEST_BEGAN] - (p))
#define SHORTEST_NEARER(a, p) \
  ((a)[SHORTEST_NEAREST] == INK_UNSET || SHORTEST_DISTANCE(a, p) < SHORTEST_DISTANCE(a, (a)[SHORTEST_NEAREST]))

  // While the memo table is used, the nearest end from the position may be
  // known: then the shortest match is skipped.
  INSN(SHORTEST_MATCH_BEGIN) {
    size_t* a = SHORTEST_REGS_OF(SHORTEST_MATCH_BEGIN);
    a[SHORTEST_BEGAN] = pos;
    a[SHORTEST_FROM] = pos;
    a[SHORTEST_HEIGHT] = ctop;
    if (UNLIKELY(memo_on)) {
      size_t nearest;
      if (ink_absence_nearest(st, prog, ARG(SHORTEST_MATCH_BEGIN, SHORTEST_MATCH), str, len, pos, &nearest, &err)) {
        a[SHORTEST_NEAREST] = nearest;
        TICK();
        pc = insns + ARG(SHORTEST_MATCH_BEGIN, AFTER);
        DISPATCH();
      }
      if (err != NK_SUCCESS) {
        goto error;
      }
    }
    a[SHORTEST_NEAREST] = INK_UNSET;
    PUSH_CHOICE(ARG(SHORTEST_MATCH_BEGIN, AFTER), pos);
    NEXT();
  }

  INSN(SHORTEST_MATCH_FROM) {
    size_t* a = SHORTEST_REGS_OF(SHORTEST_MATCH_FROM);
    if (!SHORTEST_NEARER(a, pos)) {
      goto fail;
    }
    a[SHORTEST_FROM] = pos;
    NEXT();
  }

  INSN(SHORTEST_MATCH_END) {
    size_t* a = SHORTEST_REGS_OF(SHORTEST_MATCH_END);
    if (SHORTEST_NEARER(a, pos)) {
      a[SHORTEST_NEAREST] = pos;
    }
    if (pos == a[SHORTEST_FROM] && a[SHORTEST_HEIGHT] < ctop) {
      ctop = a[SHORTEST_HEIGHT] + 1;
    }
    goto fail;
  }

  // Where the shortest match began, the nearest end that it found is kept for
  // the position while the memo table is used.
  INSN(BEFORE_SHORTEST_MATCH) {
    size_t* a = SHORTEST_REGS_OF(BEFORE_SHORTEST_MATCH);
    if (UNLIKELY(memo_on) && pos == a[SHORTEST_BEGAN]) {
      err = ink_absence_keep(st, prog, ARG(BEFORE_SHORTEST_MATCH, SHORTEST_MATCH), pos, a[SHORTEST_NEAREST]);
      if (err != NK_SUCCESS) {
        goto error;
      }
    }
    if (!SHORTEST_NEARER(a, pos)) {
      goto fail;
    }
    NEXT();
  }

  // As LOOP_SET, for the characters that end nearer than the nearest end. A
  // memo location reads a character at a time while the memo table is used:
  // its keys depend on the nearest end.
  INSN(LOOP_BEFORE_SHORTEST_MATCH) {
    MEMO_VISIT(ARG(LOOP_BEFORE_SHORTEST_MATCH, MEMO));
    size_t* a = SHORTEST_REGS_OF(LOOP_BEFORE_SHORTEST_MATCH);
    const uint8_t* table = ink_str_bytes(prog, ARG(LOOP_BEFORE_SHORTEST_MATCH, PEEK));
    uint8_t ways = table[pos < len ? str[pos] : INK_PEEK_SIZE - 1];
    if ((ways & 1) != 0 && pos < len) {
      size_t clen;
      bool valid;
      ink_read_char_valid(s, ascii, str, len, pos, &clen, &valid);
      if (SHORTEST_NEARER(a, pos + clen)) {
        if (valid && (!UNLIKELY(memo_on) || ARG(LOOP_BEFORE_SHORTEST_MATCH, MEMO) == INK_NO_MEMO)) {
          TICK();
          size_t end = pos + clen;
          size_t exits = (ways & 2) != 0;
          size_t first_exit = pos;
          size_t last_exit = pos;
          size_t last_exit_end = end;
          while (end < len) {
            uint8_t next_ways = table[str[end]];
            if ((next_ways & 1) == 0) {
              break;
            }
            size_t next_len;
            bool next_valid;
            ink_read_char_valid(s, ascii, str, len, end, &next_len, &next_valid);
            if (!next_valid || !SHORTEST_NEARER(a, end + next_len)) {
              break;
            }
            if (!UNLIKELY(memo_on)) {
              if (memo_countdown == 0) {
                break;
              }
              memo_countdown--;
            }
            TICK();
            if ((next_ways & 2) != 0) {
              first_exit = exits == 0 ? end : first_exit;
              last_exit = end;
              last_exit_end = end + next_len;
              exits++;
            }
            end += next_len;
          }
          PUSH_EXITS(LOOP_BEFORE_SHORTEST_MATCH, exits, first_exit, last_exit, last_exit_end);
          pos = end;
          DISPATCH();
        }
        if (ways == 3) {
          PUSH_CHOICE(AFTER(LOOP_BEFORE_SHORTEST_MATCH), pos);
        }
        TICK();
        pos += clen;
        DISPATCH();
      }
    }
    if ((ways & 2) != 0) {
      NEXT_OF(LOOP_BEFORE_SHORTEST_MATCH);
    }
    goto fail;
  }
#undef SHORTEST_NEARER
#undef SHORTEST_DISTANCE
#undef SHORTEST_REGS_OF

  INSN(CALL) {
    TICK();
    size_t callee = frame + layout->frame_size;
    if (depth + 1 == frames_ready) {
      while (st->regs_cap - callee < layout->frame_size) {
        if ((err = ink_matching_state_grow(st, (void**)&st->regs, &st->regs_cap, sizeof(size_t))) != NK_SUCCESS) {
          goto error;
        }
      }
      regs = st->regs;
      init_frame(prog, layout, regs + callee);
      frames_ready++;
    }
    PUSH_TRAIL(INK_TRAIL_CALL, 0, st->regs[callee + layout->ret], frame, 0);
    frame = callee;
    depth++;
    LOAD_REGS();
    regs[frame + layout->ret] = (size_t)(pc - insns) + 1;
    pc = insns + ARG(CALL, TARGET);
    DISPATCH();
  }

  INSN(RETURN) {
    TICK();
    if (depth == 0) {
      // Not in the programs of the compiler.
      goto fail;
    }
    PUSH_TRAIL(INK_TRAIL_RETURN, 0, frame, 0, 0);
    pc = insns + regs[frame + layout->ret];
    frame -= layout->frame_size;
    depth--;
    LOAD_FRAME();
    DISPATCH();
  }

  INSN(JUMP_IF_SET) {
    if (caps[2 * ARG(JUMP_IF_SET, GROUP)] == INK_UNSET) {
      NEXT();
    }
    TICK();
    pc = insns + ARG(JUMP_IF_SET, TARGET);
    DISPATCH();
  }

  INSN(REPEAT_INIT) {
    uint32_t k = ARG(REPEAT_INIT, REPEAT);
    PUSH_TRAIL(INK_TRAIL_COUNT, k, FRAME(counts)[k], 0, 0);
    FRAME(counts)[k] = 0;
    if (prog->repeats[k].checks_empty) {
      // So that the check of an empty iteration does not read those of an
      // earlier run of the repetition.
      PUSH_TRAIL(INK_TRAIL_LOOP, k, FRAME(loop_pos)[k], FRAME(loop_trail)[k], 0);
      FRAME(loop_pos)[k] = INK_UNSET;
    }
    NEXT();
  }

  INSN(REPEAT_GREEDY) {
    uint32_t k = ARG(REPEAT_GREEDY, REPEAT);
    const ink_repeat_t* rep = &prog->repeats[k];
    if (FRAME(counts)[k] >= rep->min) {
      if (FRAME(counts)[k] >= rep->max) {
        TICK();
        pc = insns + rep->exit;
        DISPATCH();
      }
      MEMO_VISIT(ARG(REPEAT_GREEDY, MEMO));
      PUSH_CHOICE(rep->exit, pos);
    }
    // LOOP_ENTER, without moving to it.
    if (rep->checks_empty) {
      PUSH_TRAIL(INK_TRAIL_LOOP, k, FRAME(loop_pos)[k], FRAME(loop_trail)[k], 0);
      FRAME(loop_pos)[k] = pos;
      FRAME(loop_trail)[k] = ttop;
    }
    pc += 2;
    DISPATCH();
  }

  INSN(REPEAT_LAZY) {
    uint32_t k = ARG(REPEAT_LAZY, REPEAT);
    const ink_repeat_t* rep = &prog->repeats[k];
    if (FRAME(counts)[k] < rep->min) {
      NEXT();
    }
    if (FRAME(counts)[k] < rep->max) {
      MEMO_VISIT(ARG(REPEAT_LAZY, MEMO));
      PUSH_CHOICE(AFTER(REPEAT_LAZY), pos);
    }
    TICK();
    pc = insns + rep->exit;
    DISPATCH();
  }

  INSN(LOOP_ENTER) {
    uint32_t k = ARG(LOOP_ENTER, REPEAT);
    if (!prog->repeats[k].checks_empty) {
      NEXT();
    }
    PUSH_TRAIL(INK_TRAIL_LOOP, k, FRAME(loop_pos)[k], FRAME(loop_trail)[k], 0);
    FRAME(loop_pos)[k] = pos;
    FRAME(loop_trail)[k] = ttop;
    NEXT();
  }

  INSN(REPEAT_END) {
    TICK();
    uint32_t k = ARG(REPEAT_END, REPEAT);
    const ink_repeat_t* rep = &prog->repeats[k];
    if (rep->checks_empty && FRAME(counts)[k] >= rep->min && pos == FRAME(loop_pos)[k]) {
      // An optional iteration that ends where it began ends the repetition if
      // the captures are those of when an iteration of the repetition began
      // at the position, one after another up to this one.
      //
      // The trail is read back from its top. `virt` holds the value of each
      // group before the changes read, and `diffs` the number of the groups
      // whose value then is not the value now.
      if (++mark == 0) {
        for (size_t i = 0; i <= prog->num_captures; i++) {
          REGS(marks)[i] = 0;
        }
        mark = 1;
      }
      size_t diffs = 0;
      size_t i = ttop;
      size_t began = FRAME(loop_trail)[k] < ttop ? FRAME(loop_trail)[k] : ttop;
      for (;;) {
        while (i > began) {
          TICK();
          const ink_trail_t* e = &trail[--i];
          if ((e->kind != INK_TRAIL_CAPTURE && e->kind != INK_TRAIL_CAPTURE_ENTER) || e->index == 0) {
            continue;
          }
          size_t n = e->index;
          size_t* now = &caps[2 * n];
          bool was = REGS(marks)[n] == mark && (REGS(virt)[2 * n] != now[0] || REGS(virt)[2 * n + 1] != now[1]);
          bool is = e->a != now[0] || e->b != now[1];
          REGS(marks)[n] = mark;
          REGS(virt)[2 * n] = e->a;
          REGS(virt)[2 * n + 1] = e->b;
          diffs = diffs - was + is;
        }
        if (diffs == 0) {
          pc = insns + rep->exit;
          DISPATCH();
        }
        const ink_trail_t* e = began > 0 ? &trail[began - 1] : NULL;
        if (e == NULL || e->kind != INK_TRAIL_LOOP || e->index != k || e->a != pos) {
          break;
        }
        began = e->b < i ? e->b : i;
      }
    }
    if (rep->min != 0 || rep->max != INK_REPEAT_INFINITE) {
      PUSH_TRAIL(INK_TRAIL_COUNT, k, FRAME(counts)[k], 0, 0);
      FRAME(counts)[k]++;
    }
    pc = insns + ARG(REPEAT_END, HEAD);
    DISPATCH();
  }

  INSN(ATOMIC_BEGIN) {
    uint32_t k = ARG(ATOMIC_BEGIN, ATOMIC);
    FRAME(atomics)[2 * k] = ctop;
    FRAME(atomics)[2 * k + 1] = st->memo.top;
    NEXT();
  }

  INSN(ATOMIC_END) {
    uint32_t k = ARG(ATOMIC_END, ATOMIC);
    size_t height = FRAME(atomics)[2 * k];
    if (UNLIKELY(memo_on)) {
      ink_memo_commit(st, FRAME(atomics)[2 * k + 1], k, height);
    }
    if (height < ctop) {
      ctop = height;
    }
    NEXT();
  }

  INSN(LOOK_BEGIN) {
    uint32_t k = ARG(LOOK_BEGIN, LOOK);
    FRAME(looks)[3 * k] = ctop;
    FRAME(looks)[3 * k + 1] = pos;
    FRAME(looks)[3 * k + 2] = st->memo.top;
    NEXT();
  }

  INSN(LOOK_END) {
    uint32_t k = ARG(LOOK_END, LOOK);
    MEMO_SETTLE(FRAME(looks)[3 * k + 2], true);
    if (FRAME(looks)[3 * k] < ctop) {
      ctop = FRAME(looks)[3 * k];
    }
    pos = FRAME(looks)[3 * k + 1];
    NEXT();
  }

  INSN(NEG_LOOK_BEGIN) {
    uint32_t k = ARG(NEG_LOOK_BEGIN, LOOK);
    FRAME(looks)[3 * k] = ctop;
    FRAME(looks)[3 * k + 2] = st->memo.top;
    PUSH_CHOICE(ARG(NEG_LOOK_BEGIN, AFTER), pos);
    NEXT();
  }

  INSN(NEG_LOOK_END) {
    uint32_t k = ARG(NEG_LOOK_END, LOOK);
    MEMO_SETTLE(FRAME(looks)[3 * k + 2], true);
    size_t height = FRAME(looks)[3 * k];
    if (height < ctop) {
      ctop = height;
    }
    goto fail;
  }

  INSN(SEARCH_NEXT) {
    uint8_t next = prog->search_next;
    if (pos >= len) {
      goto search_end;
    }
    if (next == INK_SEARCH_NEXT_SKIP) {
      if ((prog->prefilter.flags & INK_PREFILTER_ONCE) != 0) {
        goto search_end;
      }
      pos = ink_next_line(prog, cursor, s, ascii, str, len, pos);
      if (pos == SIZE_MAX) {
        goto search_end;
      }
      next = INK_SEARCH_NEXT_PREFILTER;
    } else {
      size_t clen;
      ink_read_char(s, ascii, str, len, pos, &clen);
      pos += clen;
    }
    // The next position, unless the table of the prefilter lets it through
    // and the needle found last is still after it.
    if (
      next == INK_SEARCH_NEXT_PREFILTER || prog->prefilter_table[pos < len ? str[pos] : INK_PEEK_SIZE - 1] == 0 ||
      pos > cursor->needle_limit
    ) {
      pos = next == INK_SEARCH_NEXT_PREFILTER
              ? ink_prefilter_next(prog, s, ascii, str, len, pos, begin_of_matching, cursor)
              : ink_prefilter_next_table(prog, s, ascii, str, len, pos, cursor);
      if (pos == SIZE_MAX) {
        goto search_end;
      }
    }
    start = pos;
    if (memo_on && !prog->memo_backward) {
      ink_memo_release_below(st, start);
    }
    PUSH_CHOICE(bottom, start);
    pc = insns;
    DISPATCH();
  }

  INSN(NO_MATCH) {
    *result = RUN_NO_MATCH;
    SAVE_COUNTDOWN();
    return NK_SUCCESS;
  }

  // The characters of a run were read forward from where it began and are
  // valid, so the heads found in the bytes from there, as a string that begins
  // there, agree with the reading, even for a run that began in the middle of
  // a character.
  INSN(RUN_BACK) {
    size_t from = REGS(run)[0];
    const ink_insn_t* loop = insns + REGS(run)[1];
    ink_insn_slot_t peek =
      ink_insn_op(loop) == INK_OP_LOOP_SET ? INK_ARG_LOOP_SET_PEEK : INK_ARG_LOOP_BEFORE_SHORTEST_MATCH_PEEK;
    const uint8_t* table = ink_str_bytes(prog, ink_insn_slot(loop, peek));
    while (pos > from) {
      TICK();
      if (back_linear) {
        if (heads_from != from || pos - 1 - from >= heads.bits_cap * 64) {
          size_t words = (pos - 1 - from) / 64 + 1;
          if (st->head_bits_cap < words) {
            uint64_t* bits =
              NARAKU_XREALLOC_SIZED(st->head_bits, words * sizeof(uint64_t), st->head_bits_cap * sizeof(uint64_t));
            if (bits == NULL) {
              err = NK_ERR_MEMORY_ALLOCATION_FAILED;
              goto error;
            }
            st->head_bits = bits;
            st->head_bits_cap = words;
          }
          nk_head_cache_init(&heads, st->head_bits, words);
          heads_from = from;
        }
        pos = from + nk_scheme_char_head_cached(s, str + from, len - from, pos - 1 - from, &heads);
      } else if (ascii && (scheme_flags & NK_SCHEME_FLAG_SELF_SYNC) != 0 && str[pos - 1] < 0x80) {
        pos--;
      } else {
        pos = from + nk_scheme_char_head_inline(s, str + from, len - from, pos - 1 - from);
      }
      if ((table[str[pos]] & 2) != 0) {
        if (pos > from) {
          PUSH_CHOICE(run_back, pos);
        }
        pc = loop + UNITS_LOOP_SET;
        DISPATCH();
      }
    }
    goto fail;
  }

  VM_END

search_end:
  if (cursor != NULL && cursor->err != NK_SUCCESS) {
    err = cursor->err;
    goto error;
  }
  *result = RUN_NO_MATCH;
  SAVE_COUNTDOWN();
  return NK_SUCCESS;

  // If the matching reached the key before, it does as it did from there.
  // Otherwise the instruction runs again, without a visit.
memo_visit:
  if (!memo_on) {
    bool on;
    if ((err = ink_memo_start(st, prog, len, &on)) != NK_SUCCESS) {
      goto error;
    }
    memo_on = on;
    if (!on) {
      memo_countdown = SIZE_MAX;
      DISPATCH();
    }
  }
  {
    uint32_t m = visit_memo;
    memo_countdown = 1;
    if (m == INK_NO_MEMO) {
      DISPATCH();
    }
    st->memo.visits++;
    uint64_t* w = ink_memo_plain_words(st, prog, m, pos);
    if (w != NULL) {
      size_t k = prog->memo_plain_keys[m];
      uint64_t b = UINT64_C(1) << (pos & 63);
      if ((w[k] & b) != 0) {
        memo_countdown = 0;
        goto fail;
      }
      w[k] |= b;
      DISPATCH();
    }
    uint32_t v;
    const size_t* nearest = FRAME(shortest_matches) + SHORTEST_NEAREST;
    switch (ink_memo_visit(
      st,
      prog,
      m,
      FRAME(counts),
      FRAME(loop_pos),
      caps,
      FRAME(starts),
      nearest,
      SHORTEST_REGS,
      pos,
      ctop,
      ttop,
      &v,
      &err
    )) {
      case INK_MEMO_HIT:
      {
        memo_countdown = 0;
        const ink_memo_location_t* loc = &prog->memo_locations[m];
        uint32_t count;
        uint32_t atomic = ink_memo_atomics(prog, m, v, &count);
        if (atomic != INK_NO_MEMO) {
          // The keys waiting in the atomic group go to its end too.
          ink_memo_commit(st, FRAME(atomics)[2 * atomic + 1], atomic, FRAME(atomics)[2 * atomic]);
          if (FRAME(atomics)[2 * atomic] < ctop) {
            ctop = FRAME(atomics)[2 * atomic];
          }
        } else if (v == count + 2 && loc->look_end != INK_NO_MEMO) {
          if (loc->look_captures) {
            for (size_t i = 0; i < st->memo.replay_count; i++) {
              // A group entered at the depth of the key before the key begins
              // where it was entered, as at its end; the others get their
              // ranges, without being entered at the depth.
              const size_t* g = st->memo.values + st->memo.replay + 3 * i;
              uint32_t n = (uint32_t)(g[0] >> 2);
              if ((g[0] & 1) != 0) {
                bool backward = (g[0] & 2) != 0;
                size_t how = backward ? INK_TRAIL_SET_BACKWARD : INK_TRAIL_SET_FORWARD;
                PUSH_TRAIL(INK_TRAIL_CAPTURE, n, caps[2 * n], caps[2 * n + 1], how);
                caps[2 * n] = backward ? g[1] : FRAME(starts)[n];
                caps[2 * n + 1] = backward ? FRAME(starts)[n] : g[2];
              } else {
                PUSH_TRAIL(INK_TRAIL_CAPTURE, n, caps[2 * n], caps[2 * n + 1], INK_TRAIL_SET_REPLAYED);
                caps[2 * n] = g[1];
                caps[2 * n + 1] = g[2];
              }
            }
          }
          TICK();
          pc = insns + loc->look_end;
          DISPATCH();
        }
        goto fail;
      }
      case INK_MEMO_OFF:
        if (err != NK_SUCCESS) {
          goto error;
        }
        memo_on = false;
        memo_countdown = SIZE_MAX;
        st->memo.top = 0;
        DISPATCH();
      default:
        DISPATCH();
    }
  }

fail:
  // The bottom choice is never taken away: the heights of the atomic groups
  // and of the lookarounds are above it.
  TICK();
  {
    const ink_choice_t* c = &choices[--ctop];
    if (UNLIKELY(memo_on) && st->memo.top > 0 && st->memo.stack[st->memo.top - 1].height > ctop) {
      if (ink_memo_settle_failed(st, prog, ctop, &err) == INK_MEMO_OFF) {
        if (err != NK_SUCCESS) {
          goto error;
        }
        memo_on = false;
        memo_countdown = SIZE_MAX;
        st->memo.top = 0;
      }
    }
    while (ttop > c->trail) {
      const ink_trail_t* e = &trail[--ttop];
      switch ((ink_trail_kind_t)e->kind) {
        case INK_TRAIL_CAPTURE_ENTER:
          FRAME(starts)[e->index] = e->c;
          caps[2 * e->index] = e->a;
          caps[2 * e->index + 1] = e->b;
          break;
        case INK_TRAIL_CAPTURE:
          caps[2 * e->index] = e->a;
          caps[2 * e->index + 1] = e->b;
          break;
        case INK_TRAIL_LOOP:
          FRAME(loop_pos)[e->index] = e->a;
          FRAME(loop_trail)[e->index] = e->b;
          break;
        case INK_TRAIL_COUNT:
          FRAME(counts)[e->index] = e->a;
          break;
        case INK_TRAIL_LEVEL:
          FRAME(levels)[2 * e->index] = e->a;
          FRAME(levels)[2 * e->index + 1] = e->b;
          break;
        case INK_TRAIL_CALL:
          regs[frame + layout->ret] = e->a;
          frame = e->b;
          depth--;
          LOAD_FRAME();
          break;
        case INK_TRAIL_RETURN:
          frame = e->a;
          depth++;
          LOAD_FRAME();
          break;
        case INK_TRAIL_RUN:
          REGS(run)[0] = e->a;
          REGS(run)[1] = e->b;
          break;
      }
    }
    pos = c->pos;
    pc = insns + c->pc;
  }
  DISPATCH();

error:
  SAVE_COUNTDOWN();
  return err;

#undef UNLIKELY
#undef REGS
#undef FRAME
#undef LOAD_REGS
#undef LOAD_FRAME
#undef PUSH_CHOICE
#undef PUSH_TRAIL
#undef PUSH_EXITS
#undef INSN
#undef DISPATCH
#undef VM_BEGIN
#undef VM_END
#undef NEXT
#undef TICK
#undef TICKS
#undef MEMO_VISIT
#undef MEMO_SETTLE
}

// ============================================================================
//
// Searching
//
// ============================================================================

static nk_error_t prepare(const ink_program_t* prog, ink_matching_state_t* state, reg_layout_t* layout) {
  if (!reg_layout(prog, layout)) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  if (state->regs_cap < layout->total) {
    size_t* regs = NARAKU_XREALLOC_SIZED(state->regs, layout->total * sizeof(size_t), state->regs_cap * sizeof(size_t));
    if (regs == NULL) {
      return NK_ERR_MEMORY_ALLOCATION_FAILED;
    }
    state->regs = regs;
    state->regs_cap = layout->total;
  }
  return NK_SUCCESS;
}

static void fill_match(const ink_program_t* prog, const ink_matching_state_t* state, size_t at, ink_match_t* match) {
  memcpy(match->captures, state->regs, 2 * (prog->num_captures + 1) * sizeof(size_t));
  match->tried_at = at;
}

nk_error_t ink_vm_match_at(
  const ink_program_t* prog,
  ink_matching_state_t* state,
  const uint8_t* str,
  size_t len,
  size_t pos,
  size_t begin_of_matching,
  ink_match_t* match,
  bool* matched
) {
  reg_layout_t layout;
  nk_error_t err = prepare(prog, state, &layout);
  if (err != NK_SUCCESS) {
    return err;
  }
  ink_memo_begin_search(state, prog, str, len, pos, begin_of_matching, false);
  if (prog->num_shortest_matches > 0) {
    ink_absences_begin_search(state, prog, str, len, pos, false);
  }
  run_result_t result;
  size_t at;
  err = run(prog, state, &layout, str, len, pos, begin_of_matching, NULL, &at, &result);
  if (err == NK_SUCCESS && result == RUN_MATCH) {
    fill_match(prog, state, at, match);
    *matched = true;
  }
  ink_memo_end_search(state, err, *matched, match);
  return err;
}

nk_error_t ink_vm_search(
  const ink_program_t* prog,
  ink_matching_state_t* state,
  const uint8_t* str,
  size_t len,
  size_t start,
  size_t begin_of_matching,
  bool again,
  ink_match_t* match,
  bool* matched
) {
  reg_layout_t layout;
  nk_error_t err = prepare(prog, state, &layout);
  if (err != NK_SUCCESS) {
    return err;
  }
  ink_memo_begin_search(state, prog, str, len, start, begin_of_matching, again);
  nk_scheme_t s = prog->enc->scheme;
  bool ascii = (nk_scheme_info(s)->flags & NK_SCHEME_FLAG_ASCII_COMPATIBLE) != 0;
  ink_prefilter_cursor_t cursor;
  size_t first = SIZE_MAX;
  if (ink_prefilter_begin(prog, len, &state->check, &cursor)) {
    first = ink_prefilter_next(prog, s, ascii, str, len, start, begin_of_matching, &cursor);
  }
  run_result_t result = RUN_NO_MATCH;
  size_t at;
  if (first != SIZE_MAX) {
    if (prog->num_shortest_matches > 0) {
      ink_absences_begin_search(state, prog, str, len, first, again);
    }
    err = run(prog, state, &layout, str, len, first, begin_of_matching, &cursor, &at, &result);
  } else {
    err = cursor.err;
  }
  if (err == NK_SUCCESS && result == RUN_MATCH) {
    fill_match(prog, state, at, match);
    *matched = true;
  }
  ink_memo_end_search(state, err, *matched, match);
  return err;
}
