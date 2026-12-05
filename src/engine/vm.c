// The virtual machine of the matching: a backtracking machine that runs a
// program (naraku/internal/engine.h) from a position of a string.
//
// It keeps the current position, the registers, the stack of the choices to
// come back to, and the trail. A choice is an instruction and a position to
// come back to, with the height of the trail when it was pushed. The trail
// logs the changes of the registers: each change pushes the value before it,
// and coming back to a choice undoes the changes logged after it, so that the
// registers are again as they were when the choice was pushed.
//
// The registers of the program:
//
// - the ranges of the groups (`INK_UNSET` for a group that is not set), the
//   whole match first, whose beginning is set by `\K` (unset for where the
//   matching was tried from);
// - of each group, a mark and a value, for the check of an empty iteration
//   (not undone by the trail).
//
// The registers of each depth of the calls of subexpressions, in a frame (one
// after another from the depth 0, as deep as the calls have gone):
//
// - the instruction the call returns to;
// - the position where each group was entered (for the range it gets when
//   it is left);
// - of each repetition, the number of its iterations, and where its current
//   iteration began (the position, and the height of the trail);
// - of each atomic group, the height of the stack of the choices when it was
//   entered;
// - of each lookaround, the height of the stack of the choices and the
//   position when it was entered;
// - of each absence operator, the position where it was entered, the
//   position X is read from and the one before it, the nearest end of a match
//   of X, and the height of the stack of the choices when it was entered;
// - the ranges of the groups set at the depth, for the back references with
//   a level (kept after the calls of the depth return).
//
// The changes of the registers of a frame are undone in the frame: a call
// and a return are in the trail too.
//
// The instructions are dispatched by the addresses of their labels (token
// threading) with GCC and Clang, and by a `switch` otherwise (or with
// NARAKU_VM_SWITCH).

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

// The layout of the registers of a program: the indices of the registers
// of the program, and in a frame.
typedef struct {
  size_t caps;
  size_t marks;
  // Two for each group: a value of the group.
  size_t virt;
  // The frame of the depth 0.
  size_t frames;
  // In a frame:
  size_t ret;
  size_t starts;
  size_t counts;
  size_t loop_pos;
  size_t loop_trail;
  size_t atomics;
  // Two for each lookaround: the height of the stack of the choices, and the
  // position.
  size_t looks;
  // `ABSENCE_REGS` for each absence operator (`ABSENCE_*`).
  size_t absences;
  // Two for each group: its range.
  size_t levels;
  size_t frame_size;
  // With the frame of the depth 0.
  size_t total;
} reg_layout_t;

// The registers of an absence operator.
enum {
  // The position where it was entered (in the trail).
  ABSENCE_ENTERED,
  // The position X is read from, and the one before it.
  ABSENCE_FROM,
  ABSENCE_PREV,
  // The nearest end of a match of X (`INK_UNSET` for none).
  ABSENCE_NEAREST,
  // The height of the stack of the choices when it was entered.
  ABSENCE_HEIGHT,
  // Whether the nearest end is found by the earliest ends of the matches of
  // X kept for the search (`ABSENCE_BEGIN_CACHED`).
  ABSENCE_CACHED,
  ABSENCE_REGS
};

static bool reg_layout(const ink_program_t* prog, reg_layout_t* layout) {
  size_t groups = prog->num_captures + 1;
  size_t reps = prog->num_repeats;
  if (
    groups == 0 || groups > SIZE_MAX / 32 || reps > SIZE_MAX / 32 || prog->num_atomics > SIZE_MAX / 32 ||
    prog->num_looks > SIZE_MAX / 32 || prog->num_absences > SIZE_MAX / 32
  ) {
    return false;
  }
  layout->caps = 0;
  layout->marks = 2 * groups;
  layout->virt = layout->marks + groups;
  layout->frames = layout->virt + 2 * groups;
  layout->ret = 0;
  layout->starts = 1;
  layout->counts = layout->starts + groups;
  layout->loop_pos = layout->counts + reps;
  layout->loop_trail = layout->loop_pos + reps;
  layout->atomics = layout->loop_trail + reps;
  layout->looks = layout->atomics + 2 * prog->num_atomics;
  layout->absences = layout->looks + 3 * prog->num_looks;
  layout->levels = layout->absences + ABSENCE_REGS * prog->num_absences;
  layout->frame_size = layout->levels + 2 * groups;
  layout->total = layout->frames + layout->frame_size;
  return layout->total <= SIZE_MAX / sizeof(size_t);
}

// The registers of a frame before its depth is entered: the groups unset at
// the depth, and the heights above the bottom choice (an atomic group or a
// lookaround of any program never takes it away).
static void init_frame(const ink_program_t* prog, const reg_layout_t* layout, size_t* frame) {
  memset(frame, 0, layout->frame_size * sizeof(size_t));
  for (size_t i = 0; i < prog->num_repeats; i++) {
    frame[layout->loop_pos + i] = INK_UNSET;
  }
  for (size_t i = 0; i < prog->num_atomics; i++) {
    frame[layout->atomics + 2 * i] = 1;
  }
  for (size_t i = 0; i < prog->num_looks; i++) {
    frame[layout->looks + 3 * i] = 1;
  }
  for (size_t i = 0; i < prog->num_absences; i++) {
    frame[layout->absences + ABSENCE_REGS * i + ABSENCE_NEAREST] = INK_UNSET;
    frame[layout->absences + ABSENCE_REGS * i + ABSENCE_HEIGHT] = 1;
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

// Writes the case folding of `c` by `fold` to `out` (`NK_MAX_FOLD_LEN`
// codes), and returns the number of its codes.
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

// The cache of the boundaries of the grapheme clusters of the string of `len`
// bytes by the charset of `m`, made at its first question in a matching
// (`ready`): with the storage for all the positions of the string.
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

// Reads at `*pos` the string from `begin` to `end` (a group), and moves
// `*pos` after it; returns whether it is there. In any program, a group may
// end before it begins: then it is read as a long string, which is not there.
static inline bool read_ref(const uint8_t* str, size_t len, size_t begin, size_t end, size_t* pos) {
  size_t m = end - begin;
  if (len - *pos < m || memcmp(str + *pos, str + begin, m) != 0) {
    return false;
  }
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
  size_t* pos
) {
  size_t m = end - begin;
  if (
    *pos < m || memcmp(str + *pos - m, str + begin, m) != 0 ||
    (m != 0 && !back_bytes_aligned && nk_scheme_char_head_inline(s, str, len, *pos - m) != *pos - m)
  ) {
    return false;
  }
  *pos -= m;
  return true;
}

// Reads at `*pos` the characters whose case foldings are those of the
// characters from `begin` to `end`: as many codes of the group as the case
// folding of each character read must be those of the character. `want`
// keeps the codes of the group not yet compared: fewer than those of a
// character read, with those of one more of the group.
static inline bool read_ref_fold(
  const nk_encoding_t* enc,
  const ink_fold_t* fold,
  nk_scheme_t s,
  bool ascii,
  const uint8_t* str,
  size_t len,
  size_t at,
  size_t end,
  size_t* pos
) {
  size_t p = *pos;
  uint32_t want[2 * NK_MAX_FOLD_LEN];
  size_t wn = 0;
  while (wn > 0 || at < end) {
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
  size_t* pos
) {
  size_t p = *pos;
  uint32_t want[2 * NK_MAX_FOLD_LEN];
  size_t wn = 0;
  while (wn > 0 || at > begin) {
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

#define ARG(NAME, OPERAND) (pc->args[INK_ARG_##NAME##_##OPERAND])

// Runs the program from `start`, and, with `cursor` (a search, where it is
// in the prefilter), from each boundary of the characters after it that the
// prefilter of the program does not rule out (`ink_prefilter_next`), until a
// match. On a match, the registers of the
// groups hold the match, and `*matched_at` is the position it was tried
// from.
//
// Each try begins with a bottom choice (SEARCH_NEXT or NO_MATCH, after the
// instructions of the program) on the stack of the choices: coming back to
// it undoes all the changes of the registers of the try, so the next try
// begins with the registers as the first one, without setting them again.
// The registers are only read after they are set in the programs of the
// compiler; in any other program, a register read before it is set holds its
// first value, whatever the position of the try.
// GCC hoists the computations that begin the instructions into the dispatch
// that they share (code hoisting, and the partial redundancy elimination of
// GCSE), which is then too large to be copied back into each instruction:
// all of them go through one indirect jump, whose targets are predicted
// badly. Both are turned off for the loop of the virtual machine (code
// hoisting is from GCC 7).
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
  // Whether bytes that end at a boundary of the characters and are those of
  // whole characters begin at a boundary too (not so where a byte of a
  // character can be the last byte of another, as in Shift_JIS).
  bool back_bytes_aligned = (scheme_flags & (NK_SCHEME_FLAG_SELF_SYNC | NK_SCHEME_FLAG_FIXED_WIDTH)) != 0;
  const ink_insn_t* insns = prog->insns;
  const ink_insn_t* pc = insns;
  const uint32_t bottom = (uint32_t)prog->num_insns + (cursor != NULL ? 0 : 1);
  size_t pos = start;
  // The registers, and those of the current frame: the frame of the depth
  // `depth` at `frame`. The frames up to the depth `frames_ready` (not
  // included) have been initialized.
  size_t frame = layout->frames;
  size_t depth = 0;
  size_t frames_ready = 1;
  // The registers but the captures, and those of the frame (`fp`), are
  // found from where they begin where they are used, so that fewer locals
  // live through the loop.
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
  // The groups seen in the check of an empty iteration: those marked with
  // `mark`, a new value for each check.
  size_t mark = 0;
  // The stacks, in locals: a store to a register or a stack cannot change
  // them.
  ink_choice_t* choices = st->choices;
  size_t choices_cap = st->choices_cap;
  ink_trail_t* trail = st->trail;
  size_t trail_cap = st->trail_cap;
  size_t ctop = 0;
  size_t ttop = 0;
  size_t steps_left = st->step_limit;
  nk_error_t err = NK_SUCCESS;
  // Whether the memo points are memoized. The visits of the instructions
  // that may be memo points count `memo_countdown` down: with
  // `INK_MEMO_AUTO`, the memo points are memoized after the visits of the
  // countdown of the state (`ink_matching_state_t`); and while they are, it
  // is 0, so that each visit looks up the memo table.
  bool memo_on = false;
  bool memo_counting = false;
  size_t memo_countdown = SIZE_MAX;
  if (prog->memo_all_keys > 0) {
    // A search again goes on with the memo table of the last one, if it was
    // used.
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
  // Whether the cache of the boundaries of the grapheme clusters by each
  // mode is made for the string.
  bool grapheme_ready[2] = {false, false};
  nk_grapheme_cache_t* graphemes;

  for (size_t i = 0; i < 2 * (prog->num_captures + 1); i++) {
    caps[i] = INK_UNSET;
  }
  for (size_t i = 0; i <= prog->num_captures; i++) {
    REGS(marks)[i] = 0;
  }
  init_frame(prog, layout, regs + frame);

#define UNLIKELY(cond) (!NARAKU_LIKELY(!(cond)))
#define PUSH_BOTTOM(target, at)                                                                              \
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

// Each choice pushed is a step: a backtrack comes back to one. The bottom
// choice of a try is not (the tries of a search are as many as the
// positions).
#define PUSH_CHOICE(target, at)  \
  do {                           \
    STEP();                      \
    PUSH_BOTTOM((target), (at)); \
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

#if VM_THREADED
#define INSN_LABEL(NAME, name, n, k0, k1, k2) &&L_##NAME,
  static const void* const labels[INK_OP_ALL_COUNT] = {INK_INSNS(INSN_LABEL)};
#undef INSN_LABEL
#define INSN(NAME) L_##NAME:
#define DISPATCH() goto* labels[pc->op]
#define VM_BEGIN {
#define VM_END }
#else
#define INSN(NAME) case INK_OP_##NAME:
#define DISPATCH() goto dispatch
#define VM_BEGIN \
  dispatch:      \
  switch (pc->op) {
#define VM_END \
  default:     \
    goto fail; \
    }
#endif
// A step: a push of a choice, or a move to a label (which may be backward).
#define STEP()                         \
  do {                                 \
    if (UNLIKELY(steps_left-- == 0)) { \
      goto step_limit;                 \
    }                                  \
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
// At an instruction that may be a memo point, before its choice: when the
// countdown is over or the memo table is used (`memo_countdown` is 0), the
// visit is done at `memo_visit`.
#define MEMO_VISIT()                       \
  do {                                     \
    if (UNLIKELY(memo_countdown-- == 0)) { \
      goto memo_visit;                     \
    }                                      \
  } while (0)
// The keys waiting above `height` on the stack of the memo table are
// recorded: their matching failed, or went to the end of the lookaround
// (`ended`).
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

  PUSH_BOTTOM(bottom, start);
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
    STEP();
    pc = insns + ARG(JUMP, TARGET);
    DISPATCH();
  }

  INSN(PUSH) {
    MEMO_VISIT();
    PUSH_CHOICE(ARG(PUSH, TARGET), pos);
    NEXT();
  }

  // Visits the memo table at each iteration, as the head of the loop.
  INSN(LOOP_SET) {
    MEMO_VISIT();
    const uint8_t* table = prog->strs[ARG(LOOP_SET, PEEK)].bytes;
    uint8_t ways = table[pos < len ? str[pos] : INK_PEEK_SIZE - 1];
    if ((ways & 1) != 0 && pos < len) {
      size_t clen;
      uint32_t c = ink_read_char(s, ascii, str, len, pos, &clen);
      if (ink_set_has(&prog->sets[ARG(LOOP_SET, SET)], c)) {
        if (ways == 3) {
          PUSH_CHOICE((uint32_t)(pc - insns) + 1, pos);
        } else {
          STEP();
        }
        pos += clen;
        DISPATCH();
      }
    }
    if ((ways & 2) != 0) {
      NEXT();
    }
    goto fail;
  }

  // Visits the memo table whichever way it goes on: a loop whose head goes
  // on one way is still reached at each position once.
  INSN(SPLIT_PEEK) {
    MEMO_VISIT();
    const uint8_t* table = prog->strs[ARG(SPLIT_PEEK, PEEK)].bytes;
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
    STEP();
    pc = insns + ARG(SPLIT_PEEK, TARGET);
    DISPATCH();
  }

  // As SPLIT_PEEK: the head of a loop, after its body.
  INSN(LOOP_PEEK) {
    MEMO_VISIT();
    const uint8_t* table = prog->strs[ARG(LOOP_PEEK, PEEK)].bytes;
    uint8_t ways = table[pos < len ? str[pos] : INK_PEEK_SIZE - 1];
    if (ways == 3) {
      PUSH_CHOICE((uint32_t)(pc - insns) + 1, pos);
    } else if (ways == 2) {
      NEXT();
    } else if (ways == 0) {
      goto fail;
    } else {
      STEP();
    }
    pc = insns + ARG(LOOP_PEEK, TARGET);
    DISPATCH();
  }

  INSN(STR) {
    // Not empty (the verifier says so): the first byte before the call.
    const ink_bytes_t* bytes = &prog->strs[ARG(STR, STR)];
    size_t n = bytes->len;
    if (
      len - pos < n || str[pos] != bytes->bytes[0] || (n > 1 && memcmp(str + pos + 1, bytes->bytes + 1, n - 1) != 0)
    ) {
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

  // The characters are read one by one, and the case folding of each must be
  // the next codes of the string.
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
    const ink_bytes_t* bytes = &prog->strs[ARG(STR_BACK, STR)];
    size_t n = bytes->len;
    if (
      pos < n || str[pos - n] != bytes->bytes[0] ||
      (n > 1 && memcmp(str + pos - n + 1, bytes->bytes + 1, n - 1) != 0) ||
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
    // The codes of the string left to read, from its end.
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
    const uint8_t* table = prog->strs[ARG(PEEK, PEEK)].bytes;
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
    PUSH_TRAIL(INK_TRAIL_CAPTURE, n, caps[2 * n], caps[2 * n + 1], 0);
    caps[2 * n] = FRAME(starts)[n];
    caps[2 * n + 1] = pos;
    SET_LEVEL(n);
    NEXT();
  }

  INSN(KEEP) {
    PUSH_TRAIL(INK_TRAIL_CAPTURE, 0, caps[0], caps[1], 0);
    caps[0] = pos;
    NEXT();
  }

  INSN(CAPTURE_END_BACK) {
    uint32_t n = ARG(CAPTURE_END_BACK, GROUP);
    PUSH_TRAIL(INK_TRAIL_CAPTURE, n, caps[2 * n], caps[2 * n + 1], 1);
    caps[2 * n] = pos;
    caps[2 * n + 1] = FRAME(starts)[n];
    SET_LEVEL(n);
    NEXT();
  }
#undef SET_LEVEL

  // The back references: each group of the list in turn, until one is set
  // and its string is read.
#define BACK_REF_INSN(NAME, READ)                                       \
  INSN(NAME) {                                                          \
    const ink_groups_t* groups = &prog->group_lists[ARG(NAME, GROUPS)]; \
    for (size_t i = 0; i < groups->len; i++) {                          \
      size_t* cap = &caps[2 * groups->nums[i]];                         \
      size_t next_ = pos;                                               \
      if (cap[0] != INK_UNSET && (READ)) {                              \
        pos = next_;                                                    \
        NEXT();                                                         \
      }                                                                 \
    }                                                                   \
    goto fail;                                                          \
  }

  BACK_REF_INSN(BACK_REF, read_ref(str, len, cap[0], cap[1], &next_))
  BACK_REF_INSN(BACK_REF_BACK, read_ref_back(s, back_bytes_aligned, str, len, cap[0], cap[1], &next_))
  BACK_REF_INSN(
    BACK_REF_FOLD,
    read_ref_fold(enc, &prog->folds[ARG(BACK_REF_FOLD, FOLD)], s, ascii, str, len, cap[0], cap[1], &next_)
  )
  BACK_REF_INSN(
    BACK_REF_FOLD_BACK,
    read_ref_fold_back(enc, &prog->folds[ARG(BACK_REF_FOLD_BACK, FOLD)], s, ascii, str, len, cap[0], cap[1], &next_)
  )
#undef BACK_REF_INSN

  // The back references with a level: the groups set at the depth `depth +
  // level`, if the calls have gone as deep.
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
      if (cap[0] != INK_UNSET && (READ)) {                              \
        pos = next_;                                                    \
        NEXT();                                                         \
      }                                                                 \
    }                                                                   \
    goto fail;                                                          \
  }

  BACK_REF_LEVEL_INSN(BACK_REF_LEVEL, read_ref(str, len, cap[0], cap[1], &next_))
  BACK_REF_LEVEL_INSN(BACK_REF_LEVEL_BACK, read_ref_back(s, back_bytes_aligned, str, len, cap[0], cap[1], &next_))
  BACK_REF_LEVEL_INSN(
    BACK_REF_LEVEL_FOLD,
    read_ref_fold(enc, &prog->folds[ARG(BACK_REF_LEVEL_FOLD, FOLD)], s, ascii, str, len, cap[0], cap[1], &next_)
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
      &next_
    )
  )
#undef BACK_REF_LEVEL_INSN

  INSN(JUMP_IF_SET_LEVEL) {
    size_t* at_level = LEVELS_AT(ARG(JUMP_IF_SET_LEVEL, LEVEL));
    if (at_level == NULL || at_level[2 * ARG(JUMP_IF_SET_LEVEL, GROUP)] == INK_UNSET) {
      NEXT();
    }
    STEP();
    pc = insns + ARG(JUMP_IF_SET_LEVEL, TARGET);
    DISPATCH();
  }
#undef LEVELS_AT

  // The absence operators. Each position X is read from (forward, from the
  // position where the operator was entered) is a step: X is read from it
  // every way, and the nearest end of its matches is kept. A match from a
  // later position ends at that position or after it, so the steps end at
  // the nearest end. The registers but the position where it was entered
  // are not in the trail: they are read only while X is read, and an
  // absence operator is not in its X (a call enters another frame).
  INSN(ABSENCE_BEGIN) {
    size_t* a = &FRAME(absences)[ABSENCE_REGS * ARG(ABSENCE_BEGIN, ABSENCE)];
    PUSH_TRAIL(INK_TRAIL_ABSENCE, ARG(ABSENCE_BEGIN, ABSENCE), a[ABSENCE_ENTERED], 0, 0);
    a[ABSENCE_ENTERED] = pos;
    a[ABSENCE_FROM] = pos;
    a[ABSENCE_PREV] = pos;
    a[ABSENCE_NEAREST] = INK_UNSET;
    a[ABSENCE_HEIGHT] = ctop;
    a[ABSENCE_CACHED] = 0;
    PUSH_CHOICE((uint32_t)(pc - insns) + 1, pos);
    pc = insns + ARG(ABSENCE_BEGIN, BODY);
    DISPATCH();
  }

  // The same, by the earliest ends of the matches of X kept for the search
  // if the matchings use the memo table (at `absence_cached`, with the
  // step).
  INSN(ABSENCE_BEGIN_CACHED) {
    size_t* a = &FRAME(absences)[ABSENCE_REGS * ARG(ABSENCE_BEGIN_CACHED, ABSENCE)];
    PUSH_TRAIL(INK_TRAIL_ABSENCE, ARG(ABSENCE_BEGIN_CACHED, ABSENCE), a[ABSENCE_ENTERED], 0, 0);
    a[ABSENCE_ENTERED] = pos;
    a[ABSENCE_CACHED] = st->memo.mode != INK_MEMO_NEVER;
    pc++;
    goto absence_cached;
  }

  // X matched. A match that ends where X began is the nearest from there:
  // the other ways from there are not tried.
#define ABSENCE_MATCHED_INSN(NAME, NEARER)                           \
  INSN(NAME) {                                                       \
    size_t* a = &FRAME(absences)[ABSENCE_REGS * ARG(NAME, ABSENCE)]; \
    if (a[ABSENCE_NEAREST] == INK_UNSET || (NEARER)) {               \
      a[ABSENCE_NEAREST] = pos;                                      \
    }                                                                \
    if (pos == a[ABSENCE_FROM] && a[ABSENCE_HEIGHT] < ctop) {        \
      ctop = a[ABSENCE_HEIGHT] + 1;                                  \
    }                                                                \
    goto fail;                                                       \
  }

  ABSENCE_MATCHED_INSN(ABSENCE_MATCHED, pos < a[ABSENCE_NEAREST])
  ABSENCE_MATCHED_INSN(ABSENCE_MATCHED_BACK, pos > a[ABSENCE_NEAREST])
#undef ABSENCE_MATCHED_INSN

  // X was read every way from a position. The next position is read from
  // if a match from it may end nearer. Otherwise, the ranges that contain no
  // match end before the nearest end (`end` the longest one): it fails if
  // the nearest end is where the operator was entered.
#define ABSENCE_STEP_INSN(NAME, MORE, NEXT_POS, NEARER, CACHED)      \
  INSN(NAME) {                                                       \
    STEP();                                                          \
    size_t* a = &FRAME(absences)[ABSENCE_REGS * ARG(NAME, ABSENCE)]; \
    size_t from = a[ABSENCE_FROM];                                   \
    size_t nearest = a[ABSENCE_NEAREST];                             \
    CACHED                                                           \
    if (nearest != from && (MORE)) {                                 \
      size_t next = (NEXT_POS);                                      \
      if (nearest == INK_UNSET || (NEARER)) {                        \
        a[ABSENCE_PREV] = from;                                      \
        a[ABSENCE_FROM] = next;                                      \
        PUSH_CHOICE((uint32_t)(pc - insns), pos);                    \
        pos = next;                                                  \
        pc = insns + ARG(NAME, BODY);                                \
        DISPATCH();                                                  \
      }                                                              \
    }                                                                \
    size_t end = from;                                               \
    if (nearest == from) {                                           \
      if (from == a[ABSENCE_ENTERED]) {                              \
        goto fail;                                                   \
      }                                                              \
      end = a[ABSENCE_PREV];                                         \
    }                                                                \
    if (end != a[ABSENCE_ENTERED]) {                                 \
      PUSH_CHOICE((uint32_t)(pc - insns) + 1, end);                  \
    }                                                                \
    pos = end;                                                       \
    pc += 2;                                                         \
    DISPATCH();                                                      \
  }

  // With the cache, the earliest end from the position is recorded, and
  // the step goes on at `absence_cached`.
  ABSENCE_STEP_INSN(
    ABSENCE_STEP,
    from < len,
    ink_char_end(s, ascii, str, len, from),
    next < nearest,
    if (a[ABSENCE_CACHED]) {
      size_t after = from < len ? ink_char_end(s, ascii, str, len, from) : len + 1;
      if ((err = ink_absence_record(st, prog, ARG(ABSENCE_STEP, ABSENCE), from, nearest, after)) != NK_SUCCESS) {
        goto error;
      }
      goto absence_cached;
    }
  )
  ABSENCE_STEP_INSN(
    ABSENCE_STEP_BACK,
    from > 0 && from <= len,
    nk_scheme_char_head_inline(s, str, len, from - 1),
    next > nearest,
  )
#undef ABSENCE_STEP_INSN

  // The absence operator of the step at `pc`, entered at `ABSENCE_ENTERED`:
  // reads X from where the cache says (or from the position where it was
  // entered, without the cache), with a choice of the step; or goes on as
  // the step does with the nearest end from the cache.
absence_cached:
  {
    uint32_t k = ARG(ABSENCE_STEP, ABSENCE);
    size_t* a = &FRAME(absences)[ABSENCE_REGS * k];
    size_t entered = a[ABSENCE_ENTERED];
    size_t at = entered;
    size_t nearest = INK_UNSET;
    ink_absence_result_t found = INK_ABSENCE_OFF;
    if (a[ABSENCE_CACHED]) {
      found = ink_absence_resolve(st, prog, k, len, entered, &at, &nearest, &err);
      if (found == INK_ABSENCE_OFF) {
        if (err != NK_SUCCESS) {
          goto error;
        }
        a[ABSENCE_CACHED] = 0;
        at = entered;
      }
    }
    if (found != INK_ABSENCE_END) {
      a[ABSENCE_FROM] = at;
      a[ABSENCE_PREV] = at;
      a[ABSENCE_NEAREST] = INK_UNSET;
      a[ABSENCE_HEIGHT] = ctop;
      PUSH_CHOICE((uint32_t)(pc - insns), pos);
      pos = at;
      pc = insns + ARG(ABSENCE_STEP, BODY);
      DISPATCH();
    }
    if (nearest == entered) {
      goto fail;
    }
    size_t end = nearest == INK_UNSET ? len : ink_absence_last_before(st, k, entered, nearest);
    if (end != entered) {
      PUSH_CHOICE((uint32_t)(pc - insns) + 1, end);
    }
    pos = end;
    pc += 2;
    DISPATCH();
  }

  INSN(ABSENCE_SHORTER) {
    size_t entered = FRAME(absences)[ABSENCE_REGS * ARG(ABSENCE_SHORTER, ABSENCE) + ABSENCE_ENTERED];
    if (pos <= entered) {
      // Not in the programs of the compiler.
      goto fail;
    }
    size_t end = nk_scheme_char_head_inline(s, str, len, pos - 1);
    if (end < entered) {
      end = entered;
    }
    if (end != entered) {
      PUSH_CHOICE((uint32_t)(pc - insns), end);
    }
    pos = end;
    NEXT();
  }

  INSN(ABSENCE_SHORTER_BACK) {
    size_t entered = FRAME(absences)[ABSENCE_REGS * ARG(ABSENCE_SHORTER_BACK, ABSENCE) + ABSENCE_ENTERED];
    if (pos >= entered || pos >= len) {
      // Not in the programs of the compiler.
      goto fail;
    }
    size_t end = ink_char_end(s, ascii, str, len, pos);
    if (end > entered) {
      end = entered;
    }
    if (end != entered) {
      PUSH_CHOICE((uint32_t)(pc - insns), end);
    }
    pos = end;
    NEXT();
  }

  // A call enters a frame one deeper: initialized the first time it is
  // entered, and grown with the stacks.
  INSN(CALL) {
    STEP();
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
    STEP();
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
    STEP();
    pc = insns + ARG(JUMP_IF_SET, TARGET);
    DISPATCH();
  }

  // The repetitions that check their iterations for emptiness record where
  // each iteration began; the others do not.
  INSN(REPEAT_INIT) {
    uint32_t k = ARG(REPEAT_INIT, REPEAT);
    PUSH_TRAIL(INK_TRAIL_COUNT, k, FRAME(counts)[k], 0, 0);
    FRAME(counts)[k] = 0;
    if (prog->repeats[k].checks_empty) {
      // No iteration before: the check of an empty iteration does not read
      // those of an earlier run of the repetition.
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
        STEP();
        pc = insns + ARG(REPEAT_GREEDY, EXIT);
        DISPATCH();
      }
      MEMO_VISIT();
      PUSH_CHOICE(ARG(REPEAT_GREEDY, EXIT), pos);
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
      MEMO_VISIT();
      PUSH_CHOICE((uint32_t)(pc - insns) + 1, pos);
    }
    STEP();
    pc = insns + ARG(REPEAT_LAZY, EXIT);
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
    STEP();
    uint32_t k = ARG(REPEAT_END, REPEAT);
    const ink_repeat_t* rep = &prog->repeats[k];
    if (rep->checks_empty && FRAME(counts)[k] >= rep->min && pos == FRAME(loop_pos)[k]) {
      // An optional iteration that ends where it began: it is taken and
      // ends the repetition if the captures (the groups but the group 0) are
      // those of when an iteration of the repetition began at the position,
      // one after another up to this one.
      //
      // The trail is read back from its top. `virt` holds the value of each
      // group before the changes read (for the groups marked with `mark`),
      // and `diffs` the number of the groups whose value then is not the
      // value now. Each iteration began after its INK_TRAIL_LOOP entry, which
      // holds where the one before it began.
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
          // Each entry read is a step, so that a limit bounds the time.
          STEP();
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
          pc = insns + ARG(REPEAT_END, EXIT);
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

  // An atomic group and a lookaround hold the heights of the stack of the
  // choices and of the stack of the memo table where they began (and a
  // lookaround, the position).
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
      pos = ink_next_line(prog, s, ascii, str, len, pos);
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
    // (it is a boundary), and the needle found last is still after it. A
    // position after the last one that a match fits (`cursor->last`) fails,
    // and the prefilter stops at it.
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
    PUSH_BOTTOM(bottom, start);
    pc = insns;
    DISPATCH();
  }

  INSN(NO_MATCH) {
    *result = RUN_NO_MATCH;
    SAVE_COUNTDOWN();
    return NK_SUCCESS;
  }

  VM_END

  // The end of a search, after the last position that it may try.
search_end:
  *result = RUN_NO_MATCH;
  SAVE_COUNTDOWN();
  return NK_SUCCESS;

  // The visit of an instruction that may be a memo point (`MEMO_VISIT`):
  // the matching uses the memo table from the first one after the countdown
  // of `INK_MEMO_AUTO`. If the matching reached the key before, it does as it
  // did from there (fails, fails below an atomic group, or goes to the end of
  // the lookaround, setting the groups it set). Otherwise the instruction
  // runs again, without a visit (`memo_countdown` is 1, then 0 after it).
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
    uint32_t m = prog->memo_of_pc[pc - insns];
    memo_countdown = 1;
    if (m == INK_NO_MEMO) {
      DISPATCH();
    }
    uint64_t* w = ink_memo_plain_words(st, prog, m, pos);
    if (w != NULL) {
      // A key of a bit, in a chunk made: failed if it is recorded.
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
    switch (
      ink_memo_visit(st, prog, m, FRAME(counts), FRAME(loop_pos), caps, FRAME(starts), pos, ctop, ttop, &v, &err)) {
      case INK_MEMO_HIT:
      {
        memo_countdown = 0;
        const ink_memo_point_t* point = &prog->memo_points[m];
        uint32_t count;
        uint32_t atomic = ink_memo_atomics(prog, m, v, &count);
        if (atomic != INK_NO_MEMO) {
          // The keys waiting in the atomic group go to its end too.
          ink_memo_commit(st, FRAME(atomics)[2 * atomic + 1], atomic, FRAME(atomics)[2 * atomic]);
          if (FRAME(atomics)[2 * atomic] < ctop) {
            ctop = FRAME(atomics)[2 * atomic];
          }
        } else if (v == count + 2 && point->look_end != INK_NO_MEMO) {
          if (point->look_captures) {
            for (size_t i = 0; i < st->memo.replay_count; i++) {
              // A group not entered after the key begins (or ends, backward)
              // where it was entered; the trail tells it to the keys around.
              const size_t* g = st->memo.values + st->memo.replay + 3 * i;
              uint32_t n = (uint32_t)(g[0] >> 2);
              if ((g[0] & 1) != 0) {
                size_t backward = (g[0] >> 1) & 1;
                PUSH_TRAIL(INK_TRAIL_CAPTURE, n, caps[2 * n], caps[2 * n + 1], backward);
                caps[2 * n] = backward ? g[1] : FRAME(starts)[n];
                caps[2 * n + 1] = backward ? FRAME(starts)[n] : g[2];
              } else {
                PUSH_TRAIL(INK_TRAIL_CAPTURE_ENTER, n, caps[2 * n], caps[2 * n + 1], FRAME(starts)[n]);
                caps[2 * n] = g[1];
                caps[2 * n + 1] = g[2];
              }
            }
          }
          pc = insns + point->look_end;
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
  // and of the lookarounds are above it. A backtrack is not a step: the push
  // of the choice was.
  {
    const ink_choice_t* c = &choices[--ctop];
    if (UNLIKELY(memo_on) && st->memo.top > 0 && st->memo.stack[st->memo.top - 1].height > ctop) {
      // The keys reached after the choice: their matching failed.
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
        case INK_TRAIL_ABSENCE:
          FRAME(absences)[ABSENCE_REGS * e->index + ABSENCE_ENTERED] = e->a;
          break;
      }
    }
    pos = c->pos;
    pc = insns + c->pc;
  }
  DISPATCH();

step_limit:
  err = NK_ERR_MATCH_STEP_LIMIT_EXCEEDED;
error:
  SAVE_COUNTDOWN();
  return err;

#undef UNLIKELY
#undef REGS
#undef FRAME
#undef LOAD_REGS
#undef LOAD_FRAME
#undef PUSH_CHOICE
#undef PUSH_BOTTOM
#undef PUSH_TRAIL
#undef INSN
#undef DISPATCH
#undef VM_BEGIN
#undef VM_END
#undef NEXT
#undef STEP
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
  if (ink_prefilter_begin(prog, len, &cursor)) {
    first = ink_prefilter_next(prog, s, ascii, str, len, start, begin_of_matching, &cursor);
  }
  run_result_t result = RUN_NO_MATCH;
  size_t at;
  if (first != SIZE_MAX) {
    err = run(prog, state, &layout, str, len, first, begin_of_matching, &cursor, &at, &result);
  }
  if (err == NK_SUCCESS && result == RUN_MATCH) {
    fill_match(prog, state, at, match);
    *matched = true;
  }
  ink_memo_end_search(state, err, *matched, match);
  return err;
}
