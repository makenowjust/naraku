// The matching state (naraku/internal/engine_state.h), and how its matchings
// run: by the virtual machine (vm.c), by the Pike VM on the NFA of the
// program (pike.c), or by its DFA (dfa.c), as the engine of the state says
// (`ink_engine_t`).

#include <naraku/internal/allocator.h>
#include <naraku/internal/engine.h>
#include <naraku/internal/engine_memo.h>
#include <naraku/internal/engine_nfa.h>
#include <naraku/internal/engine_state.h>

#include <string.h>

// ============================================================================
//
// The state
//
// ============================================================================

#define INITIAL_CAP 64

nk_error_t ink_matching_state_new(ink_matching_state_t** out) {
  ink_matching_state_t* state = NARAKU_XMALLOC(sizeof(ink_matching_state_t));
  if (state == NULL) {
    *out = NULL;
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  memset(state, 0, sizeof(*state));
  *out = state;
  return NK_SUCCESS;
}

void ink_matching_state_set_match_limits(ink_matching_state_t* state, const nk_match_limits_t* limits) {
  state->has_limits = limits != NULL;
  if (limits != NULL) {
    state->limits = *limits;
  }
}

void ink_matching_state_set_match_options(ink_matching_state_t* state, const nk_match_options_t* options) {
  state->has_options = options != NULL;
  if (options != NULL) {
    state->options = *options;
  }
}

void ink_matching_state_set_clock(ink_matching_state_t* state, nk_clock_t clock, void* user_data) {
  state->check.clock = clock;
  state->check.clock_data = user_data;
}

void ink_matching_state_set_interrupt_check(ink_matching_state_t* state, nk_interrupt_check_t check, void* user_data) {
  state->check.interrupt_check = check;
  state->check.interrupt_data = user_data;
}

// Begins a matching by `prog`: with the limits and the options of the state,
// or those of the program, and no deadline yet.
static void begin_matching(const ink_program_t* prog, ink_matching_state_t* state) {
  const nk_match_limits_t* limits = state->has_limits ? &state->limits : &prog->match_limits;
  state->stack_limit = limits->max_match_stack_size;
  state->memo.limit = limits->max_memo_table_size;
  state->dfa_limit = limits->max_dfa_cache_size;
  ink_check_begin(&state->check, limits->match_timeout_ns);
  const nk_match_options_t* options = state->has_options ? &state->options : &prog->match_options;
  switch (options->memo_table) {
    case NK_MEMO_TABLE_STRATEGY_KEEP_ALL:
      state->memo.keeps = true;
      state->memo.off = false;
      break;
    case NK_MEMO_TABLE_STRATEGY_EVICT:
      state->memo.keeps = false;
      state->memo.off = false;
      break;
    case NK_MEMO_TABLE_STRATEGY_NONE:
      state->memo.keeps = false;
      state->memo.off = true;
      break;
    case NK_MEMO_TABLE_STRATEGY_AUTO:
    default:
      state->memo.keeps = prog->memo_linear;
      state->memo.off = false;
      break;
  }
  state->engines_used = 0;
}

nk_error_t ink_check(ink_check_t* check) {
  if (check->interrupt_check != NULL && check->interrupt_check(check->interrupt_data)) {
    return NK_ERR_MATCH_INTERRUPTED;
  }
  if (check->clock == NULL || check->timeout_ns == 0) {
    return NK_SUCCESS;
  }
  uint64_t now = check->clock(check->clock_data);
  if (!check->has_deadline) {
    check->deadline = now > UINT64_MAX - check->timeout_ns ? UINT64_MAX : now + check->timeout_ns;
    check->has_deadline = true;
    return NK_SUCCESS;
  }
  return now > check->deadline ? NK_ERR_MATCH_TIMEOUT : NK_SUCCESS;
}

void ink_matching_state_set_memo_mode(ink_matching_state_t* state, ink_memo_mode_t mode) {
  state->memo.mode = mode;
}

size_t ink_matching_state_memo_visits(const ink_matching_state_t* state) {
  return state->memo.visits;
}

size_t ink_matching_state_absence_reads(const ink_matching_state_t* state) {
  return state->absences.reads;
}

void ink_matching_state_set_engine(ink_matching_state_t* state, ink_engine_t engine) {
  state->engine = engine;
}

uint32_t ink_matching_state_engines_used(const ink_matching_state_t* state) {
  return state->engines_used;
}

void ink_matching_state_free(ink_matching_state_t* state) {
  if (state == NULL) {
    return;
  }
  ink_memo_free(state);
  ink_absences_free(state);
  NARAKU_XFREE_SIZED(state->choices, state->choices_cap * sizeof(ink_choice_t));
  NARAKU_XFREE_SIZED(state->trail, state->trail_cap * sizeof(ink_trail_t));
  NARAKU_XFREE_SIZED(state->regs, state->regs_cap * sizeof(size_t));
  for (size_t m = 0; m < 2; m++) {
    NARAKU_XFREE_SIZED(state->grapheme_bits[m], state->grapheme_bits_cap[m] * sizeof(uint64_t));
  }
  NARAKU_XFREE_SIZED(state->head_bits, state->head_bits_cap * sizeof(uint64_t));
  ink_pike_buffers_free(&state->pike);
  ink_dfa_free(&state->dfas[0]);
  ink_dfa_free(&state->dfas[1]);
  NARAKU_XFREE_SIZED(state, sizeof(*state));
}

// The bytes of the stacks of a state (the registers with the frames).
static size_t stack_bytes(const ink_matching_state_t* state) {
  return state->choices_cap * sizeof(ink_choice_t) + state->trail_cap * sizeof(ink_trail_t) +
         state->regs_cap * sizeof(size_t) + state->memo.stack_cap * sizeof(ink_memo_entry_t);
}

nk_error_t ink_matching_state_grow(const ink_matching_state_t* state, void** items, size_t* cap, size_t size) {
  size_t new_cap = *cap == 0 ? INITIAL_CAP : *cap * 2;
  if (new_cap < *cap || new_cap > SIZE_MAX / size) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  // The other stack, and this one grown.
  size_t others = stack_bytes(state) - *cap * size;
  if (new_cap * size > state->stack_limit || others > state->stack_limit - new_cap * size) {
    return NK_ERR_MATCH_STACK_LIMIT_EXCEEDED;
  }
  void* grown = NARAKU_XREALLOC_SIZED(*items, new_cap * size, *cap * size);
  if (grown == NULL) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  *items = grown;
  *cap = new_cap;
  return NK_SUCCESS;
}

// ============================================================================
//
// The engines
//
// ============================================================================

// The bit of an engine in `engines_used` of the state.
#define ENGINE_BIT(engine) (UINT32_C(1) << (engine))

// Whether the matchings by the state run by the Pike VM.
static bool by_pike(const ink_program_t* prog, const ink_matching_state_t* state) {
  return state->engine == INK_ENGINE_PIKE && prog->nfa.num_states > 0;
}

// Whether the virtual machine runs what the DFA does not: otherwise, the Pike
// VM does, for a program that does not backtrack.
static bool by_vm(const ink_program_t* prog, const ink_matching_state_t* state) {
  return !prog->no_backtrack || state->engine == INK_ENGINE_BACKTRACK;
}

// Runs the program by the Pike VM (from `start` only, if `anchored`).
static nk_error_t pike_search(
  const ink_program_t* prog,
  ink_matching_state_t* state,
  const uint8_t* str,
  size_t len,
  size_t start,
  size_t begin_of_matching,
  bool anchored,
  ink_match_t* match,
  bool* matched
) {
  state->engines_used |= ENGINE_BIT(INK_ENGINE_PIKE);
  return ink_pike_search(
    prog,
    &state->pike,
    &state->check,
    state->stack_limit,
    str,
    len,
    start,
    begin_of_matching,
    anchored,
    match,
    matched
  );
}

// Runs the program by the virtual machine from `pos` only.
static nk_error_t vm_match_at(
  const ink_program_t* prog,
  ink_matching_state_t* state,
  const uint8_t* str,
  size_t len,
  size_t pos,
  size_t begin_of_matching,
  ink_match_t* match,
  bool* matched
) {
  state->engines_used |= ENGINE_BIT(INK_ENGINE_BACKTRACK);
  return ink_vm_match_at(prog, state, str, len, pos, begin_of_matching, match, matched);
}

// Whether the matchings by the state run by the DFA: the searches (from a
// position on), or the matchings at a position if `anchored`.
static bool by_dfa(const ink_program_t* prog, const ink_matching_state_t* state, bool anchored) {
  switch (state->engine) {
    case INK_ENGINE_AUTO:
      return anchored ? prog->auto_dfa_match : prog->auto_dfa_search;
    case INK_ENGINE_DFA:
      return prog->alphabet.num_classes > 0;
    default:
      return false;
  }
}

// Searches by the DFA (from `start` only, if `anchored`): the range of the
// match, then its groups by the virtual machine (or the Pike VM) from its
// beginning if the program records them. `*done` is false if the search gave
// up.
static nk_error_t dfa_search(
  const ink_program_t* prog,
  ink_matching_state_t* state,
  const uint8_t* str,
  size_t len,
  size_t start,
  size_t begin_of_matching,
  bool anchored,
  ink_match_t* match,
  bool* matched,
  bool* done
) {
  size_t begin;
  size_t end;
  ink_dfa_result_t result;
  state->engines_used |= ENGINE_BIT(INK_ENGINE_DFA);
  nk_error_t err = ink_dfa_search(
    prog,
    &state->dfas[0],
    &state->dfas[1],
    &state->check,
    state->dfa_limit,
    str,
    len,
    start,
    begin_of_matching,
    anchored,
    &begin,
    &end,
    &result
  );
  *done = err != NK_SUCCESS || result != INK_DFA_GAVE_UP;
  if (err != NK_SUCCESS || result != INK_DFA_MATCH) {
    return err;
  }
  if (prog->nfa_saves) {
    if (!by_vm(prog, state)) {
      return pike_search(prog, state, str, len, begin, begin_of_matching, true, match, matched);
    }
    return vm_match_at(prog, state, str, len, begin, begin_of_matching, match, matched);
  }
  // The groups that the NFA does not record (as in `x{0}`) are not set.
  match->captures[0] = begin;
  match->captures[1] = end;
  for (size_t i = 2; i < 2 * (prog->num_captures + 1); i++) {
    match->captures[i] = INK_UNSET;
  }
  match->tried_at = begin;
  *matched = true;
  return NK_SUCCESS;
}

nk_error_t ink_match_at(
  const ink_program_t* prog,
  ink_matching_state_t* state,
  const uint8_t* str,
  size_t len,
  size_t pos,
  size_t begin_of_matching,
  ink_match_t* match,
  bool* matched
) {
  *matched = false;
  if (pos > len) {
    return NK_SUCCESS;
  }
  begin_matching(prog, state);
  if (by_pike(prog, state)) {
    return pike_search(prog, state, str, len, pos, begin_of_matching, true, match, matched);
  }
  if (by_dfa(prog, state, true)) {
    bool done;
    nk_error_t err = dfa_search(prog, state, str, len, pos, begin_of_matching, true, match, matched, &done);
    if (done) {
      return err;
    }
  }
  if (!by_vm(prog, state)) {
    return pike_search(prog, state, str, len, pos, begin_of_matching, true, match, matched);
  }
  return vm_match_at(prog, state, str, len, pos, begin_of_matching, match, matched);
}

// Searches `str` from `start` (see `ink_search`), keeping the records of the
// memo table if `again` (see `ink_search_again`).
static nk_error_t search(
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
  if (by_pike(prog, state)) {
    return pike_search(prog, state, str, len, start, begin_of_matching, false, match, matched);
  }
  if (by_dfa(prog, state, false)) {
    bool done;
    nk_error_t err = dfa_search(prog, state, str, len, start, begin_of_matching, false, match, matched, &done);
    if (done) {
      return err;
    }
  }
  if (!by_vm(prog, state)) {
    return pike_search(prog, state, str, len, start, begin_of_matching, false, match, matched);
  }
  state->engines_used |= ENGINE_BIT(INK_ENGINE_BACKTRACK);
  return ink_vm_search(prog, state, str, len, start, begin_of_matching, again, match, matched);
}

nk_error_t ink_search(
  const ink_program_t* prog,
  ink_matching_state_t* state,
  const uint8_t* str,
  size_t len,
  size_t start,
  size_t begin_of_matching,
  ink_match_t* match,
  bool* matched
) {
  *matched = false;
  if (start > len) {
    return NK_SUCCESS;
  }
  begin_matching(prog, state);
  return search(prog, state, str, len, start, begin_of_matching, false, match, matched);
}

nk_error_t ink_search_again(
  const ink_program_t* prog,
  ink_matching_state_t* state,
  const uint8_t* str,
  size_t len,
  size_t start,
  size_t begin_of_matching,
  ink_match_t* match,
  bool* matched
) {
  *matched = false;
  if (start > len) {
    return NK_SUCCESS;
  }
  begin_matching(prog, state);
  return search(prog, state, str, len, start, begin_of_matching, true, match, matched);
}
