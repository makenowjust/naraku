#include "test_support.h"

#include <naraku/internal/engine.h>
#include <naraku/internal/engine_check.h>
#include <naraku/internal/engine_nfa.h>

#include <string.h>

static const ink_nfa_state_t STATES[] = {
  {.op = INK_NFA_CODE, .arg = 'b', .next = 1},
  {.op = INK_NFA_MATCH, .arg = 0, .next = 0},
  {.op = INK_NFA_SPLIT, .arg = 3, .next = 0},
  {.op = INK_NFA_SET, .arg = 0, .next = 2},
};

static const uint32_t RANGES[] = {0, 0, 'b', 1, 'b' + 1, 2};

static const uint32_t ALL_CODES[] = {0, UINT32_MAX};
static const ink_code_set_t ALL_SETS[] = {{.num_ranges = 1, .ranges = ALL_CODES}};

static const uint8_t STRING[] = "xxb";
#define STRING_LEN 3

#define LIMIT ((size_t)1 << 20)

static uint32_t opcode(const char* name) {
  for (size_t op = 0; op < ink_insn_count(); op++) {
    if (strcmp(ink_insn_name(op), name) == 0) {
      return (uint32_t)op;
    }
  }
  CHECK(false, "no opcode %s", name);
  return 0;
}

static ink_program_t* new_program(ink_prefilter_t prefilter) {
  ink_insn_t insns[1];
  memset(insns, 0, sizeof(insns));
  insns[0].words[0] = opcode("fail");
  ink_program_desc_t desc = {
    .insns = insns,
    .num_insns = 1,
    .sets = ALL_SETS,
    .num_sets = 1,
    .nfa = {.states = STATES, .num_states = 4, .start = 0, .search_start = 2},
    .reverse_nfa = {.states = STATES, .num_states = 4, .start = 0, .search_start = 2},
    .alphabet = {.num_classes = 5, .invalid = 3, .end = 4, .final_newline = 0, .ranges = RANGES, .num_ranges = 3},
    .prefilter = prefilter,
  };
  ink_program_t* prog = NULL;
  CHECK_EQ(ink_program_new(&nk_encoding_utf_8, &desc, &prog), NK_SUCCESS, "the program");
  return prog;
}

static void search(const ink_program_t* prog, ink_dfa_t* forward, ink_dfa_t* reverse, const char* what) {
  ink_check_t check;
  memset(&check, 0, sizeof(check));
  ink_check_begin(&check, 0);
  size_t begin = SIZE_MAX;
  size_t end = SIZE_MAX;
  ink_dfa_result_t result;
  nk_error_t err =
    ink_dfa_search(prog, forward, reverse, &check, LIMIT, STRING, STRING_LEN, 0, 0, false, &begin, &end, &result);
  CHECK_EQ(err, NK_SUCCESS, "the search %s", what);
}

static void test_prefilter_at_same_address(const void* arg) {
  (void)arg;
  ink_program_t* prog = new_program((ink_prefilter_t){
    .kind = INK_PREFILTER_BEGIN_STRING,
    .max_to_end = INK_PREFILTER_NO_BOUND,
  });
  ink_program_t* once = new_program((ink_prefilter_t){
    .kind = INK_PREFILTER_NONE,
    .flags = INK_PREFILTER_ONCE,
    .max_to_end = INK_PREFILTER_NO_BOUND,
  });
  if (prog == NULL || once == NULL) {
    ink_program_free(prog);
    ink_program_free(once);
    return;
  }
  ink_program_t saved = *prog;
  ink_dfa_t forward;
  ink_dfa_t reverse;
  memset(&forward, 0, sizeof(forward));
  memset(&reverse, 0, sizeof(reverse));
  search(prog, &forward, &reverse, "with the prefilter");
  CHECK(forward.skips, "skips by the prefilter");
  *prog = *once;
  search(prog, &forward, &reverse, "tried once");
  CHECK(!forward.skips, "skips in a search tried once");
  *prog = saved;
  search(prog, &forward, &reverse, "with the prefilter again");
  CHECK(forward.skips, "skips by the prefilter again");
  ink_dfa_free(&forward);
  ink_dfa_free(&reverse);
  ink_program_free(prog);
  ink_program_free(once);
}

void engine_dfa_cache_register(test_add_fn_t add) {
  add("engine_dfa_cache/prefilter_at_same_address", test_prefilter_at_same_address, NULL);
}
