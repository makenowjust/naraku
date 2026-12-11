/**
 * The first matches of the DFA: read forward, the first end of a match, not the
 * end of the first match by the priorities of the NFA; read backward down to a
 * bound, the first beginning.
 */

#include "test_support.h"

#include <naraku/internal/engine.h>
#include <naraku/internal/engine_interrupt_point.h>
#include <naraku/internal/engine_nfa.h>

#include <stdlib.h>
#include <string.h>

// The NFA of `abc|b`, and from the state 6, a lazy loop over the characters before it.
static const ink_nfa_state_t FORWARD[] = {
  {.op = INK_NFA_SPLIT, .arg = 4, .next = 1},
  {.op = INK_NFA_CODE, .arg = 'a', .next = 2},
  {.op = INK_NFA_CODE, .arg = 'b', .next = 3},
  {.op = INK_NFA_CODE, .arg = 'c', .next = 5},
  {.op = INK_NFA_CODE, .arg = 'b', .next = 5},
  {.op = INK_NFA_MATCH, .arg = 0, .next = 0},
  {.op = INK_NFA_SPLIT, .arg = 7, .next = 0},
  {.op = INK_NFA_SET, .arg = 0, .next = 6},
};

static const ink_nfa_state_t REVERSE[] = {
  {.op = INK_NFA_SPLIT, .arg = 4, .next = 1},
  {.op = INK_NFA_CODE, .arg = 'c', .next = 2},
  {.op = INK_NFA_CODE, .arg = 'b', .next = 3},
  {.op = INK_NFA_CODE, .arg = 'a', .next = 5},
  {.op = INK_NFA_CODE, .arg = 'b', .next = 5},
  {.op = INK_NFA_MATCH, .arg = 0, .next = 0},
  {.op = INK_NFA_SPLIT, .arg = 7, .next = 0},
  {.op = INK_NFA_SET, .arg = 0, .next = 6},
};

static const uint32_t RANGES[] = {0, 0, 'a', 1, 'b', 2, 'c', 3, 'c' + 1, 4};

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

static nk_program_t* new_program_of(const ink_nfa_t* nfa, const ink_nfa_t* reverse_nfa, size_t limit) {
  ink_insn_t insns[1];
  memset(insns, 0, sizeof(insns));
  insns[0].words[0] = opcode("fail");
  nk_pattern_limits_t limits = nk_pattern_limits_default();
  limits.max_dfa_cache_size = limit;
  ink_program_desc_t desc = {
    .pattern_limits = &limits,
    .insns = insns,
    .num_insns = 1,
    .sets = ALL_SETS,
    .num_sets = 1,
    .nfa = *nfa,
    .reverse_nfa = *reverse_nfa,
    .alphabet = {.num_classes = 7, .invalid = 5, .end = 6, .final_newline = 0, .ranges = RANGES, .num_ranges = 5},
    .prefilter =
      {.kind = INK_PREFILTER_NONE, .max_to_end = INK_PREFILTER_NO_BOUND, .max_reach = INK_PREFILTER_NO_BOUND},
  };
  nk_program_t* prog = NULL;
  CHECK_EQ(ink_program_new(&nk_encoding_utf_8, &desc, &prog), NK_SUCCESS, "the program");
  return prog;
}

static nk_program_t* new_program(size_t limit) {
  ink_nfa_t nfa = {.states = FORWARD, .num_states = 8, .start = 0, .search_start = 6};
  ink_nfa_t reverse_nfa = {.states = REVERSE, .num_states = 8, .start = 0, .search_start = 6};
  return new_program_of(&nfa, &reverse_nfa, limit);
}

static ink_dfa_result_t first_in(
  const nk_program_t* program,
  nk_program_cache_t* cache,
  ink_interrupt_point_t* interrupt_point,
  const uint8_t* str,
  size_t len,
  bool reverse,
  uint32_t root,
  size_t pos,
  size_t bound,
  size_t* found
) {
  ink_dfa_work_t work;
  memset(&work, 0, sizeof(work));
  work.limit = SIZE_MAX;
  ink_dfa_result_t result;
  nk_error_t err = ink_dfa_first(
    program->body,
    &cache->dfas[reverse ? INK_DFA_REVERSE : INK_DFA_FORWARD],
    &work,
    interrupt_point,
    str,
    len,
    reverse,
    root,
    pos,
    bound,
    found,
    &result
  );
  ink_dfa_work_free(&work);
  CHECK_EQ(err, NK_SUCCESS, "the DFA from %zu (reverse %d, root %u)", pos, (int)reverse, root);
  return result;
}

static size_t
first(const nk_program_t* program, nk_program_cache_t* cache, bool reverse, uint32_t root, size_t pos, size_t bound) {
  ink_interrupt_point_t interrupt_point;
  memset(&interrupt_point, 0, sizeof(interrupt_point));
  ink_interrupt_point_begin(&interrupt_point);
  size_t found = 0;
  switch (first_in(program, cache, &interrupt_point, STRING, STRING_LEN, reverse, root, pos, bound, &found)) {
    case INK_DFA_MATCH:
      return found;
    case INK_DFA_NO_MATCH:
      return SIZE_MAX;
    default:
      return SIZE_MAX - 1;
  }
}

#define LIMIT ((size_t)1 << 20)

static nk_program_cache_t* new_cache(const nk_program_t* prog) {
  nk_program_cache_t* cache = NULL;
  CHECK_EQ(nk_program_cache_new(prog, &cache), NK_SUCCESS, "the program cache");
  return cache;
}

static void test_first_matches(const void* arg) {
  (void)arg;
  nk_program_t* prog = new_program(LIMIT);
  nk_program_cache_t* cache = prog != NULL ? new_cache(prog) : NULL;
  if (cache == NULL) {
    nk_program_free(prog);
    return;
  }
  const struct {
    bool reverse;
    uint32_t root;
    size_t pos;
    size_t bound;
    size_t expected;
  } cases[] = {
    {false, 6, 0, 0, 3},
    {false, 6, 3, 3, 6},
    {false, 6, 6, 6, SIZE_MAX},
    {false, 0, 2, 2, 3},
    {false, 0, 1, 1, 4},
    {false, 0, 0, 0, SIZE_MAX},
    {true, 0, 3, 0, 2},
    {true, 0, 4, 0, 1},
    {true, 0, 4, 2, SIZE_MAX},
    {true, 6, 6, 0, 5},
    {true, 6, 5, 0, 2},
    {true, 6, 1, 0, SIZE_MAX},
  };
  for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
    size_t found = first(prog, cache, cases[i].reverse, cases[i].root, cases[i].pos, cases[i].bound);
    CHECK_EQ(found, cases[i].expected, "case %zu", i);
  }
  nk_program_cache_free(cache);
  nk_program_free(prog);
  prog = new_program(0);
  cache = prog != NULL ? new_cache(prog) : NULL;
  if (cache != NULL) {
    CHECK_EQ(first(prog, cache, false, 6, 0, 0), SIZE_MAX - 1, "without room in the cache");
  }
  nk_program_cache_free(cache);
  nk_program_free(prog);
}

#define CHAIN ((size_t)1 << 17)
#define TAIL 4
#define CHAIN_STATES (CHAIN + TAIL + 5)

static ink_nfa_state_t* chain_states(void) {
  ink_nfa_state_t* states = malloc(CHAIN_STATES * sizeof(ink_nfa_state_t));
  if (states == NULL) {
    return NULL;
  }
  uint32_t a = (uint32_t)(2 + CHAIN);
  states[0] = (ink_nfa_state_t){.op = INK_NFA_SPLIT, .arg = 1, .next = 2};
  states[1] = (ink_nfa_state_t){.op = INK_NFA_SET, .arg = 0, .next = 0};
  for (uint32_t i = 2; i < a; i++) {
    states[i] = (ink_nfa_state_t){.op = INK_NFA_SAVE, .arg = 0, .next = i + 1};
  }
  states[a] = (ink_nfa_state_t){.op = INK_NFA_CODE, .arg = 'a', .next = a + 1};
  for (uint32_t i = a + 1; i <= a + TAIL; i++) {
    states[i] = (ink_nfa_state_t){.op = INK_NFA_SET, .arg = 0, .next = i + 1};
  }
  states[a + TAIL + 1] = (ink_nfa_state_t){.op = INK_NFA_CODE, .arg = 'c', .next = a + TAIL + 2};
  states[a + TAIL + 2] = (ink_nfa_state_t){.op = INK_NFA_MATCH, .arg = 0, .next = 0};
  return states;
}

static size_t chain_end(const uint8_t* str, size_t len) {
  for (size_t i = 0; i + TAIL + 1 < len; i++) {
    if (str[i] == 'a' && str[i + TAIL + 1] == 'c') {
      return i + TAIL + 2;
    }
  }
  return SIZE_MAX;
}

typedef struct {
  const nk_program_t* program;
  nk_program_cache_t* cache;
  test_rng_t rng;
  size_t calls;
  size_t wrong;
} chain_nested_t;

static bool search_in_the_transition(void* user_data) {
  chain_nested_t* n = (chain_nested_t*)user_data;
  uint8_t str[48];
  for (size_t j = 0; j < sizeof(str); j++) {
    str[j] = test_rng_below(&n->rng, 2) == 0 ? 'a' : 'b';
  }
  ink_interrupt_point_t interrupt_point;
  memset(&interrupt_point, 0, sizeof(interrupt_point));
  size_t found = SIZE_MAX;
  ink_dfa_result_t result = first_in(n->program, n->cache, &interrupt_point, str, sizeof(str), false, 0, 0, 0, &found);
  if (result != INK_DFA_GAVE_UP && (result == INK_DFA_MATCH ? found : SIZE_MAX) != chain_end(str, sizeof(str))) {
    n->wrong++;
  }
  n->calls++;
  return false;
}

static void test_nested_in_a_transition(const void* arg) {
  (void)arg;
  ink_nfa_state_t* states = chain_states();
  static const size_t limits[] = {LIMIT, 1200};
  static const uint8_t str[] = "bbbbbbbbbbabbbbc";
  for (size_t l = 0; l < 2 && states != NULL; l++) {
    ink_nfa_t nfa = {.states = states, .num_states = CHAIN_STATES, .start = 0, .search_start = 0};
    ink_nfa_t none = {.states = NULL, .num_states = 0, .start = 0, .search_start = 0};
    nk_program_t* prog = new_program_of(&nfa, &none, limits[l]);
    nk_program_cache_t* cache = prog != NULL ? new_cache(prog) : NULL;
    if (cache != NULL) {
      chain_nested_t nested = {.program = prog, .cache = cache, .rng = test_rng_new(l + 1), .calls = 0, .wrong = 0};
      nk_match_settings_t settings = {.interrupt_check = search_in_the_transition, .interrupt_data = &nested};
      ink_interrupt_point_t interrupt_point;
      memset(&interrupt_point, 0, sizeof(interrupt_point));
      interrupt_point.settings = &settings;
      size_t found = SIZE_MAX;
      ink_dfa_result_t result = first_in(prog, cache, &interrupt_point, str, sizeof(str) - 1, false, 0, 0, 0, &found);
      CHECK(result == INK_DFA_MATCH && found == 16, "within %zu bytes: the outer match", limits[l]);
      CHECK(nested.calls > 0, "within %zu bytes: the nested matchings", limits[l]);
      CHECK_EQ(nested.wrong, 0, "within %zu bytes: the wrong nested matches", limits[l]);
      const ink_dfa_t* dfa = &cache->dfas[INK_DFA_FORWARD];
      CHECK(dfa->bytes <= limits[l], "within %zu bytes: the DFA within its limit", limits[l]);
      if (limits[l] != LIMIT) {
        CHECK(dfa->drops > 0, "within %zu bytes: dropped", limits[l]);
      }
    }
    nk_program_cache_free(cache);
    nk_program_free(prog);
  }
  free(states);
}

void engine_dfa_first_register(test_add_fn_t add) {
  add("engine_dfa_first/first_matches", test_first_matches, NULL);
  add("engine_dfa_first/nested_in_a_transition", test_nested_in_a_transition, NULL);
}
