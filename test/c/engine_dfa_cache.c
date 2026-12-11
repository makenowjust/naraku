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

static const ink_nfa_state_t MATCHES[] = {
  {.op = INK_NFA_MATCH},
  {.op = INK_NFA_MATCH},
  {.op = INK_NFA_MATCH},
  {.op = INK_NFA_MATCH},
  {.op = INK_NFA_MATCH},
};

static const ink_nfa_state_t LONG_NFA[] = {
  {.op = INK_NFA_MATCH},
  {.op = INK_NFA_CODE, .arg = 0, .next = 1},
  {.op = INK_NFA_CODE, .arg = 13, .next = 0},
  {.op = INK_NFA_CODE, .arg = 0, .next = 2},
  {.op = INK_NFA_CODE, .arg = 0, .next = 1},
  {.op = INK_NFA_BEGIN_STRING, .arg = 0, .next = 4},
  {.op = INK_NFA_SPLIT, .arg = 3, .next = 0},
  {.op = INK_NFA_CODE, .arg = 0, .next = 1},
  {.op = INK_NFA_CODE, .arg = 84, .next = 0},
};

static const ink_nfa_state_t LONG_REVERSE[] = {
  {.op = INK_NFA_MATCH},
  {.op = INK_NFA_CODE, .arg = 1, .next = 0},
  {.op = INK_NFA_CODE, .arg = 0, .next = 4},
  {.op = INK_NFA_SPLIT, .arg = 3, .next = 0},
  {.op = INK_NFA_CODE, .arg = 0, .next = 1},
  {.op = INK_NFA_CODE, .arg = 56, .next = 0},
};

static const ink_nfa_state_t REVERSE_OF_NINE_STATES[] = {
  {.op = INK_NFA_MATCH},
  {.op = INK_NFA_MATCH},
  {.op = INK_NFA_MATCH},
  {.op = INK_NFA_MATCH},
  {.op = INK_NFA_MATCH},
  {.op = INK_NFA_BEGIN_STRING, .arg = 0, .next = 0},
  {.op = INK_NFA_CODE, .arg = 3, .next = 4},
  {.op = INK_NFA_CODE, .arg = 2, .next = 0},
  {.op = INK_NFA_SAVE, .arg = 1, .next = 2},
};

static const uint32_t ONE_RANGE[] = {0, 0};
static const uint32_t TWO_RANGES[] = {0, 1, 5, 0};
static const uint32_t RANGES_FROM_ELEVEN[] = {0, 0, 11, 2};
static const uint32_t RANGES_OF_FOUR[] = {0, 3, 4, 0};
static const uint32_t ZERO_AND_ELEVEN[] = {0, 0, 11, 11};

static const ink_code_set_t ZERO_SET[] = {{.num_ranges = 1, .ranges = ONE_RANGE}};
static const ink_code_set_t EMPTY_SET[] = {{.num_ranges = 0, .ranges = ALL_CODES}};
static const ink_code_set_t EMPTY_AND_ELEVEN_SETS[] = {
  {.num_ranges = 0, .ranges = ALL_CODES},
  {.num_ranges = 2, .ranges = ZERO_AND_ELEVEN},
};

static const uint32_t FIELDS_AFTER_NFA[] = {0, 0, 0, 1, 0, 13, 0, 0, 0, 1, 0, 0, 0, 3, 1, 2, 0, 0, 0, 0, 0};
static const uint32_t FIELDS_AFTER_REVERSE[] = {0, 0, 1, 0, 0, 0, 3, 1, 2, 0, 0, 0, 0, 0};
static const uint32_t SPECIALS_OF_NINE_STATES[] = {13, 1, 8};

static const ink_bytes_t STRS_AFTER_NFA[] = {
  {.bytes = (const uint8_t*)FIELDS_AFTER_NFA, .len = sizeof(FIELDS_AFTER_NFA)},
};

static const ink_bytes_t STRS_AFTER_REVERSE[] = {
  {.bytes = (const uint8_t*)FIELDS_AFTER_REVERSE, .len = sizeof(FIELDS_AFTER_REVERSE)},
};

static const ink_bytes_t STRS_AFTER_SETS[] = {
  {.bytes = (const uint8_t*)SPECIALS_OF_NINE_STATES, .len = sizeof(SPECIALS_OF_NINE_STATES)},
};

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

static nk_program_t* program_of(ink_program_desc_t desc) {
  ink_insn_t insns[1];
  memset(insns, 0, sizeof(insns));
  insns[0].words[0] = opcode("fail");
  desc.insns = insns;
  desc.num_insns = 1;
  nk_program_t* prog = NULL;
  CHECK_EQ(ink_program_new(&nk_encoding_utf_8, &desc, &prog), NK_SUCCESS, "the program");
  return prog;
}

static nk_program_t* new_program(ink_prefilter_t prefilter) {
  return program_of((ink_program_desc_t){
    .sets = ALL_SETS,
    .num_sets = 1,
    .nfa = {.states = STATES, .num_states = 4, .start = 0, .search_start = 2},
    .reverse_nfa = {.states = STATES, .num_states = 4, .start = 0, .search_start = 2},
    .alphabet = {.num_classes = 5, .invalid = 3, .end = 4, .final_newline = 0, .ranges = RANGES, .num_ranges = 3},
    .prefilter = prefilter,
  });
}

static void search(const ink_program_body_t* prog, ink_dfa_t* forward, ink_dfa_t* reverse, const char* what) {
  ink_check_t check;
  memset(&check, 0, sizeof(check));
  ink_check_begin(&check, 0);
  size_t begin = SIZE_MAX;
  size_t end = SIZE_MAX;
  ink_dfa_result_t result;
  nk_error_t err = ink_dfa_search(
    prog,
    forward,
    reverse,
    &check,
    LIMIT,
    STRING,
    STRING_LEN,
    0,
    0,
    false,
    false,
    &begin,
    &end,
    &result
  );
  CHECK_EQ(err, NK_SUCCESS, "the search %s", what);
}

static void test_prefilter_at_same_address(const void* arg) {
  (void)arg;
  nk_program_t* prog = new_program((ink_prefilter_t){
    .kind = INK_PREFILTER_BEGIN_STRING,
    .max_to_end = INK_PREFILTER_NO_BOUND,
  });
  nk_program_t* once = new_program((ink_prefilter_t){
    .kind = INK_PREFILTER_NONE,
    .flags = INK_PREFILTER_ONCE,
    .max_to_end = INK_PREFILTER_NO_BOUND,
  });
  if (prog == NULL || once == NULL) {
    nk_program_free(prog);
    nk_program_free(once);
    return;
  }
  ink_program_body_t* body = prog->body;
  ink_program_body_t saved = *body;
  ink_dfa_t forward;
  ink_dfa_t reverse;
  memset(&forward, 0, sizeof(forward));
  memset(&reverse, 0, sizeof(reverse));
  search(body, &forward, &reverse, "with the prefilter");
  CHECK(forward.skips, "skips by the prefilter");
  *body = *once->body;
  search(body, &forward, &reverse, "tried once");
  CHECK(!forward.skips, "skips in a search tried once");
  *body = saved;
  search(body, &forward, &reverse, "with the prefilter again");
  CHECK(forward.skips, "skips by the prefilter again");
  ink_dfa_free(&forward);
  ink_dfa_free(&reverse);
  nk_program_free(prog);
  nk_program_free(once);
}

static void check_same_bytes_at_same_address(ink_program_desc_t first, ink_program_desc_t second, const char* what) {
  first.prefilter = second.prefilter = (ink_prefilter_t){
    .kind = INK_PREFILTER_NONE,
    .max_to_end = INK_PREFILTER_NO_BOUND,
  };
  nk_program_t* prog = program_of(first);
  nk_program_t* other = program_of(second);
  if (prog == NULL || other == NULL) {
    nk_program_free(prog);
    nk_program_free(other);
    return;
  }
  ink_program_body_t* body = prog->body;
  ink_program_body_t saved = *body;
  ink_dfa_t forward;
  ink_dfa_t reverse;
  memset(&forward, 0, sizeof(forward));
  memset(&reverse, 0, sizeof(reverse));
  search(body, &forward, &reverse, what);
  CHECK_EQ(forward.num_classes, first.alphabet.num_classes, "the classes of the first %s", what);
  *body = *other->body;
  search(body, &forward, &reverse, what);
  CHECK_EQ(forward.num_classes, second.alphabet.num_classes, "the classes of the second %s", what);
  *body = saved;
  ink_dfa_free(&forward);
  ink_dfa_free(&reverse);
  nk_program_free(prog);
  nk_program_free(other);
}

static void test_lengths_at_same_address(const void* arg) {
  (void)arg;
  check_same_bytes_at_same_address(
    (ink_program_desc_t){
      .strs = STRS_AFTER_NFA,
      .num_strs = 1,
      .nfa = {.states = MATCHES, .num_states = 1},
      .reverse_nfa = {.states = MATCHES, .num_states = 1},
      .alphabet = {.num_classes = 4, .invalid = 2, .end = 3, .final_newline = 0, .ranges = TWO_RANGES, .num_ranges = 2},
    },
    (ink_program_desc_t){
      .nfa = {.states = LONG_NFA, .num_states = 9},
      .reverse_nfa = {.states = MATCHES, .num_states = 1},
      .alphabet = {.num_classes = 3, .invalid = 1, .end = 2, .final_newline = 0, .ranges = ONE_RANGE, .num_ranges = 1},
    },
    "with the NFA of another length"
  );
  check_same_bytes_at_same_address(
    (ink_program_desc_t){
      .strs = STRS_AFTER_REVERSE,
      .num_strs = 1,
      .nfa = {.states = MATCHES, .num_states = 1},
      .reverse_nfa = {.states = MATCHES, .num_states = 1},
      .alphabet = {.num_classes = 4, .invalid = 2, .end = 3, .final_newline = 0, .ranges = ONE_RANGE, .num_ranges = 1},
    },
    (ink_program_desc_t){
      .nfa = {.states = MATCHES, .num_states = 1},
      .reverse_nfa = {.states = LONG_REVERSE, .num_states = 6},
      .alphabet = {.num_classes = 3, .invalid = 1, .end = 2, .final_newline = 0, .ranges = ONE_RANGE, .num_ranges = 1},
    },
    "with the reverse NFA of another length"
  );
  check_same_bytes_at_same_address(
    (ink_program_desc_t){
      .sets = ZERO_SET,
      .num_sets = 1,
      .nfa = {.states = MATCHES, .num_states = 1},
      .reverse_nfa = {.states = MATCHES, .num_states = 1},
      .alphabet = {.num_classes = 11, .invalid = 2, .end = 4, .final_newline = 3, .ranges = ONE_RANGE, .num_ranges = 1},
    },
    (ink_program_desc_t){
      .sets = EMPTY_SET,
      .num_sets = 1,
      .nfa = {.states = MATCHES, .num_states = 1},
      .reverse_nfa = {.states = MATCHES, .num_states = 1},
      .alphabet =
        {.num_classes = 4, .invalid = 3, .end = 1, .final_newline = 0, .ranges = RANGES_FROM_ELEVEN, .num_ranges = 2},
    },
    "with the alphabet of another length"
  );
  check_same_bytes_at_same_address(
    (ink_program_desc_t){
      .nfa = {.states = MATCHES, .num_states = 1},
      .reverse_nfa = {.states = REVERSE_OF_NINE_STATES, .num_states = 9},
      .alphabet =
        {.num_classes = 13, .invalid = 1, .end = 8, .final_newline = 12, .ranges = ZERO_AND_ELEVEN, .num_ranges = 2},
    },
    (ink_program_desc_t){
      .strs = STRS_AFTER_SETS,
      .num_strs = 1,
      .sets = EMPTY_AND_ELEVEN_SETS,
      .num_sets = 2,
      .nfa = {.states = MATCHES, .num_states = 1},
      .reverse_nfa = {.states = MATCHES, .num_states = 5},
      .alphabet =
        {.num_classes = 12, .invalid = 1, .end = 2, .final_newline = 9, .ranges = RANGES_OF_FOUR, .num_ranges = 2},
    },
    "with the reverse NFAs of nine and five states"
  );
}

void engine_dfa_cache_register(test_add_fn_t add) {
  add("engine_dfa_cache/prefilter_at_same_address", test_prefilter_at_same_address, NULL);
  add("engine_dfa_cache/lengths_at_same_address", test_lengths_at_same_address, NULL);
}
