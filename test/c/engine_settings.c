/**
 * The settings of a program of the matching (naraku/internal/engine.h): the
 * options of its matchings are kept (by default, those of
 * `nk_match_options_default`); a program that does not backtrack has an
 * NFA, and its matchings run by the Pike VM where they would run by the
 * virtual machine; `Regexp.linear_time?` is true of it, as of a program that
 * the compiler has memoized whole. The verifier rejects a program that does
 * not backtrack without an NFA, and a strategy of the memo table out of the
 * enumeration.
 * The errors of the settings written at the head of a pattern that the
 * compiler checks have their kinds and their messages.
 */

#include "test_support.h"

#include <naraku/error.h>
#include <naraku/internal/engine.h>

#include <string.h>

// The opcode of the name `name`.
static uint32_t opcode(const char* name) {
  for (size_t op = 0; op < ink_insn_count(); op++) {
    if (strcmp(ink_insn_name(op), name) == 0) {
      return (uint32_t)op;
    }
  }
  CHECK(false, "no opcode %s", name);
  return 0;
}

// The NFA of a program that matches the empty string: a match, and where a
// search begins, a lazy loop over the characters (of the set 0) before it.
static const ink_nfa_state_t MATCH_NFA[] = {
  {.op = INK_NFA_MATCH, .arg = 0, .next = 0, .alt = 0},
  {.op = INK_NFA_SPLIT, .arg = 0, .next = 0, .alt = 2},
  {.op = INK_NFA_SET, .arg = 0, .next = 1, .alt = 0},
};

// The set of all the codes.
static const uint32_t ALL_CODES[] = {0, UINT32_MAX};
static const ink_code_set_t ALL_SETS[] = {{.num_ranges = 1, .ranges = ALL_CODES}};

// Makes the program that matches the empty string (`MATCH`), with its NFA if
// `nfa`, and the other settings given: its error, and the program in `*out`.
static nk_error_t
new_program(bool nfa, bool memo_linear, bool no_backtrack, const nk_match_options_t* options, ink_program_t** out) {
  ink_insn_t insns[1];
  memset(insns, 0, sizeof(insns));
  insns[0].op = opcode("match");
  ink_program_desc_t desc = {
    .insns = insns,
    .num_insns = 1,
    .memo_linear = memo_linear,
    .no_backtrack = no_backtrack,
    .match_options = options,
    .prefilter = {.kind = INK_PREFILTER_NONE, .max_to_end = INK_PREFILTER_NO_BOUND},
  };
  if (nfa) {
    desc.sets = ALL_SETS;
    desc.num_sets = 1;
    desc.nfa = (ink_nfa_t){.states = MATCH_NFA, .num_states = 3, .start = 0, .search_start = 1};
  }
  *out = NULL;
  return ink_program_new(&nk_encoding_utf_8, &desc, out);
}

static ink_matching_state_t* new_state(void) {
  ink_matching_state_t* state = NULL;
  CHECK_EQ(ink_matching_state_new(&state), NK_SUCCESS, "ink_matching_state_new");
  return state;
}

static const uint8_t STRING[] = "abc";

// A search of `STRING` by `prog` with `state` (from a position if
// `match_at`), which matches: the engines that ran it.
static uint32_t engines_of(const ink_program_t* prog, ink_matching_state_t* state, bool match_at) {
  size_t captures[2];
  ink_match_t match = {.captures = captures, .tried_at = 0};
  bool matched = false;
  nk_error_t err = match_at ? ink_match_at(prog, state, STRING, 3, 1, 1, &match, &matched)
                            : ink_search(prog, state, STRING, 3, 1, 1, &match, &matched);
  CHECK_EQ(err, NK_SUCCESS, "the matching (match_at %d)", (int)match_at);
  CHECK(matched, "a match (match_at %d)", (int)match_at);
  CHECK_EQ(captures[0], 1u, "the beginning of the match (match_at %d)", (int)match_at);
  return ink_matching_state_engines_used(state);
}

#define BIT(engine) (UINT32_C(1) << (engine))

// The options of the program: the defaults without them, otherwise those
// given (copied).
static void test_match_options_of_the_program(const void* arg) {
  (void)arg;
  ink_program_t* prog;
  CHECK_EQ(new_program(false, false, false, NULL, &prog), NK_SUCCESS, "without options");
  CHECK_EQ(
    ink_program_match_options(prog)->memo_table,
    NK_DEFAULT_MEMO_TABLE_STRATEGY,
    "the default strategy of the memo table"
  );
  ink_program_free(prog);

  nk_match_options_t options = {.memo_table = NK_MEMO_TABLE_STRATEGY_EVICT};
  CHECK_EQ(new_program(false, false, false, &options, &prog), NK_SUCCESS, "with options");
  options.memo_table = NK_MEMO_TABLE_STRATEGY_NONE;
  CHECK_EQ(ink_program_match_options(prog)->memo_table, NK_MEMO_TABLE_STRATEGY_EVICT, "the strategy given, copied");
  ink_program_free(prog);
}

// The verifier rejects a program that does not backtrack without an NFA, and
// a strategy out of the enumeration.
static void test_verifier(const void* arg) {
  (void)arg;
  ink_program_t* prog;
  CHECK_EQ(new_program(false, false, true, NULL, &prog), NK_ERR_INVALID_PROGRAM, "no backtracking without an NFA");
  CHECK(prog == NULL, "no program");
  nk_match_options_t options = {.memo_table = (nk_memo_table_strategy_t)(NK_MEMO_TABLE_STRATEGY_NONE + 1)};
  CHECK_EQ(new_program(false, false, false, &options, &prog), NK_ERR_INVALID_PROGRAM, "an unknown strategy");
  CHECK(prog == NULL, "no program");
}

// `Regexp.linear_time?` is true of a program that the compiler has memoized
// whole (`memo_linear`), or that does not backtrack.
static void test_linear_time(const void* arg) {
  (void)arg;
  const struct {
    bool memo_linear;
    bool no_backtrack;
    bool linear;
  } cases[] = {{false, false, false}, {true, false, true}, {false, true, true}, {true, true, true}};
  for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
    ink_program_t* prog;
    nk_error_t err = new_program(true, cases[i].memo_linear, cases[i].no_backtrack, NULL, &prog);
    if (!CHECK_EQ(err, NK_SUCCESS, "case %zu", i)) {
      continue;
    }
    CHECK_EQ(ink_program_linear_time(prog), cases[i].linear, "case %zu", i);
    ink_program_free(prog);
  }
}

// The matchings by a program that does not backtrack run by the Pike VM
// where they would run by the virtual machine (this program has no DFA):
// by the engine of the state `INK_ENGINE_AUTO` or `INK_ENGINE_DFA`, but not
// `INK_ENGINE_BACKTRACK`, which is for the tests.
static void test_no_backtrack(const void* arg) {
  (void)arg;
  const struct {
    bool no_backtrack;
    ink_engine_t engine;
    uint32_t engines;
  } cases[] = {
    {false, INK_ENGINE_AUTO, BIT(INK_ENGINE_BACKTRACK)},
    {true, INK_ENGINE_AUTO, BIT(INK_ENGINE_PIKE)},
    {false, INK_ENGINE_DFA, BIT(INK_ENGINE_BACKTRACK)},
    {true, INK_ENGINE_DFA, BIT(INK_ENGINE_PIKE)},
    {false, INK_ENGINE_PIKE, BIT(INK_ENGINE_PIKE)},
    {true, INK_ENGINE_BACKTRACK, BIT(INK_ENGINE_BACKTRACK)},
  };
  ink_matching_state_t* state = new_state();
  for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
    ink_program_t* prog;
    if (!CHECK_EQ(new_program(true, false, cases[i].no_backtrack, NULL, &prog), NK_SUCCESS, "case %zu", i)) {
      continue;
    }
    ink_matching_state_set_engine(state, cases[i].engine);
    for (int match_at = 0; match_at < 2; match_at++) {
      CHECK_EQ(engines_of(prog, state, match_at != 0), cases[i].engines, "case %zu, match_at %d", i, match_at);
    }
    ink_program_free(prog);
  }
  ink_matching_state_free(state);
}

// The errors of the settings written at the head of a pattern that the
// compiler checks: their kinds and their messages.
static void test_errors(const void* arg) {
  (void)arg;
  const struct {
    nk_error_t err;
    nk_error_category_t category;
    const char* message;
  } cases[] = {
    {NK_ERR_BACKTRACKING_REQUIRED,
     NK_ERROR_CATEGORY_PATTERN,
     "the pattern needs backtracking, which (**no_backtrack) forbids"},
    {NK_ERR_NOT_MEMOIZABLE,
     NK_ERROR_CATEGORY_PATTERN,
     "the pattern cannot be memoized so that linear_time? is true, as (**must_be_memoizable) requires"},
    {NK_ERR_NFA_SIZE_LIMIT_EXCEEDED, NK_ERROR_CATEGORY_LIMIT, "NFA size limit exceeded under (**no_backtrack)"},
  };
  for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
    CHECK_EQ(nk_error_category(cases[i].err), cases[i].category, "the category of %d", (int)cases[i].err);
    const uint8_t* message = nk_error_message(cases[i].err);
    CHECK(
      message != NULL && strcmp((const char*)message, cases[i].message) == 0,
      "the message of %d: %s",
      (int)cases[i].err,
      message != NULL ? (const char*)message : "(none)"
    );
  }
}

void engine_settings_register(test_add_fn_t add) {
  add("engine_settings/match_options_of_the_program", test_match_options_of_the_program, NULL);
  add("engine_settings/verifier", test_verifier, NULL);
  add("engine_settings/linear_time", test_linear_time, NULL);
  add("engine_settings/no_backtrack", test_no_backtrack, NULL);
  add("engine_settings/errors", test_errors, NULL);
}
