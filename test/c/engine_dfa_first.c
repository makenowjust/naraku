/**
 * The first matches of the DFA (`ink_dfa_first`, naraku/internal/engine_nfa.h),
 * by which the matching finds the nearest ends of the shortest matches of the
 * absence operators: read forward from a position, the first end of a match
 * (of one from the position, or, from a state that reads the characters
 * before one, from a position after it), not the end of the first match by
 * the priorities of the NFA; read backward down to a bound, the first
 * beginning. Without the cache of the DFA, it gives up.
 */

#include "test_support.h"

#include <naraku/internal/engine.h>
#include <naraku/internal/engine_check.h>
#include <naraku/internal/engine_nfa.h>

#include <string.h>

// The NFA of `abc|b` (the state 0), and where a search begins, a lazy loop
// over the characters (of the set 0) before it (the state 6).
static const ink_nfa_state_t FORWARD[] = {
  {.op = INK_NFA_SPLIT, .arg = 0, .next = 1, .alt = 4},
  {.op = INK_NFA_CODE, .arg = 'a', .next = 2, .alt = 0},
  {.op = INK_NFA_CODE, .arg = 'b', .next = 3, .alt = 0},
  {.op = INK_NFA_CODE, .arg = 'c', .next = 5, .alt = 0},
  {.op = INK_NFA_CODE, .arg = 'b', .next = 5, .alt = 0},
  {.op = INK_NFA_MATCH, .arg = 0, .next = 0, .alt = 0},
  {.op = INK_NFA_SPLIT, .arg = 0, .next = 0, .alt = 7},
  {.op = INK_NFA_SET, .arg = 0, .next = 6, .alt = 0},
};

// The same, read backward.
static const ink_nfa_state_t REVERSE[] = {
  {.op = INK_NFA_SPLIT, .arg = 0, .next = 1, .alt = 4},
  {.op = INK_NFA_CODE, .arg = 'c', .next = 2, .alt = 0},
  {.op = INK_NFA_CODE, .arg = 'b', .next = 3, .alt = 0},
  {.op = INK_NFA_CODE, .arg = 'a', .next = 5, .alt = 0},
  {.op = INK_NFA_CODE, .arg = 'b', .next = 5, .alt = 0},
  {.op = INK_NFA_MATCH, .arg = 0, .next = 0, .alt = 0},
  {.op = INK_NFA_SPLIT, .arg = 0, .next = 0, .alt = 7},
  {.op = INK_NFA_SET, .arg = 0, .next = 6, .alt = 0},
};

// The classes: the codes before `a` (with the newline), `a`, `b`, `c`, the
// codes after it, an invalid character and the end of the string.
static const uint32_t RANGES[] = {
  0,
  'a' - 1,
  0,
  'a',
  'a',
  1,
  'b',
  'b',
  2,
  'c',
  'c',
  3,
  'c' + 1,
  UINT32_MAX,
  4,
};

static const uint32_t ALL_CODES[] = {0, UINT32_MAX};
static const ink_code_set_t ALL_SETS[] = {{.num_ranges = 1, .ranges = ALL_CODES}};

static const uint8_t STRING[] = "xabcxb";
#define STRING_LEN 6

static uint32_t opcode(const char* name) {
  for (size_t op = 0; op < ink_insn_count(); op++) {
    if (strcmp(ink_insn_name(op), name) == 0) {
      return (uint32_t)op;
    }
  }
  CHECK(false, "no opcode %s", name);
  return 0;
}

static ink_program_t* new_program(void) {
  ink_insn_t insns[1];
  memset(insns, 0, sizeof(insns));
  insns[0].op = opcode("fail");
  ink_program_desc_t desc = {
    .insns = insns,
    .num_insns = 1,
    .sets = ALL_SETS,
    .num_sets = 1,
    .nfa = {.states = FORWARD, .num_states = 8, .start = 0, .search_start = 6},
    .reverse_nfa = {.states = REVERSE, .num_states = 8, .start = 0, .search_start = 6},
    .alphabet = {.num_classes = 7, .invalid = 5, .end = 6, .final_newline = 0, .ranges = RANGES, .num_ranges = 5},
    .prefilter = {.kind = INK_PREFILTER_NONE, .max_to_end = INK_PREFILTER_NO_BOUND},
  };
  ink_program_t* prog = NULL;
  CHECK_EQ(ink_program_new(&nk_encoding_utf_8, &desc, &prog), NK_SUCCESS, "the program");
  return prog;
}

// The first match from `pos` (down to `bound` backward) from the state
// `root`, with a cache of `limit` bytes: its position, or `SIZE_MAX` for
// none, and `SIZE_MAX - 1` if the DFA gave up.
static size_t
first(const ink_program_t* prog, ink_dfa_t* dfa, size_t limit, bool reverse, uint32_t root, size_t pos, size_t bound) {
  ink_check_t check;
  memset(&check, 0, sizeof(check));
  ink_check_begin(&check, 0);
  size_t found = 0;
  ink_dfa_result_t result;
  nk_error_t err =
    ink_dfa_first(prog, dfa, &check, limit, STRING, STRING_LEN, reverse, root, pos, bound, &found, &result);
  CHECK_EQ(err, NK_SUCCESS, "the DFA from %zu (reverse %d, root %u)", pos, (int)reverse, root);
  switch (result) {
    case INK_DFA_MATCH:
      return found;
    case INK_DFA_NO_MATCH:
      return SIZE_MAX;
    default:
      return SIZE_MAX - 1;
  }
}

#define LIMIT ((size_t)1 << 20)

static void test_first_matches(const void* arg) {
  (void)arg;
  ink_program_t* prog = new_program();
  if (prog == NULL) {
    return;
  }
  ink_dfa_t forward;
  ink_dfa_t reverse;
  memset(&forward, 0, sizeof(forward));
  memset(&reverse, 0, sizeof(reverse));
  const struct {
    bool reverse;
    uint32_t root;
    size_t pos;
    size_t bound;
    size_t expected;
  } cases[] = {
    // The first end of a match from a position after it: `b` from 2 ends
    // before `abc` from 1 does.
    {false, 6, 0, 0, 3},
    {false, 6, 3, 3, 6},
    {false, 6, 6, 6, SIZE_MAX},
    // From the position only.
    {false, 0, 2, 2, 3},
    {false, 0, 1, 1, 4},
    {false, 0, 0, 0, SIZE_MAX},
    // Backward: the beginning of a match that ends at the position nearest
    // to it, down to the bound.
    {true, 0, 3, 0, 2},
    {true, 0, 4, 0, 1},
    {true, 0, 4, 2, SIZE_MAX},
    // Backward from the positions before it: `b` read back from 3 ends at
    // 2, before `abc` read back from 4 does.
    {true, 6, 6, 0, 5},
    {true, 6, 5, 0, 2},
    {true, 6, 1, 0, SIZE_MAX},
  };
  for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
    ink_dfa_t* dfa = cases[i].reverse ? &reverse : &forward;
    size_t found = first(prog, dfa, LIMIT, cases[i].reverse, cases[i].root, cases[i].pos, cases[i].bound);
    CHECK_EQ(found, cases[i].expected, "case %zu", i);
  }
  ink_dfa_free(&forward);
  ink_dfa_free(&reverse);
  // Without a cache, the DFA gives up.
  ink_dfa_t none;
  memset(&none, 0, sizeof(none));
  CHECK_EQ(first(prog, &none, 0, false, 6, 0, 0), SIZE_MAX - 1, "without a cache");
  ink_dfa_free(&none);
  ink_program_free(prog);
}

void engine_dfa_first_register(test_add_fn_t add) {
  add("engine_dfa_first/first_matches", test_first_matches, NULL);
}
