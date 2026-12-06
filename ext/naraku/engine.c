#include "naraku_ext.h"

#include <naraku/internal/engine.h>

// ============================================================================
//
// `Naraku::Program`: a program of the matching (naraku/internal/engine.h),
// which the compiler (`lib/naraku/compiler.rb`) makes: in Ruby, of the
// arguments of `Naraku::Program.new`, and in C (`Naraku::CompilerC.compile`,
// by `naraku_program_set`).
//
// ============================================================================

static VALUE naraku_cProgram;

// A program with its matching state, and for the tests: the limits and the
// options of the matchings of the state if it has its own (`has_limits`,
// `has_options`), a fake clock (the
// time `clock_now`, which goes on by `clock_step` at each of the
// `clock_calls`), an interrupt check that stops the matchings after
// `interrupt_after` of the `interrupt_calls`, and whether the last matching
// said that it matched and set its match, even if it failed with an error.
typedef struct {
  ink_program_t* prog;
  ink_matching_state_t* state;
  VALUE enc;
  nk_match_limits_t limits;
  bool has_limits;
  nk_match_options_t options;
  bool has_options;
  uint64_t clock_now;
  uint64_t clock_step;
  size_t clock_calls;
  size_t interrupt_after;
  size_t interrupt_calls;
  bool last_matched;
  bool last_match_set;
} program_t;

static void program_mark(void* ptr) {
  program_t* data = (program_t*)ptr;
  rb_gc_mark(data->enc);
}

static void program_free(void* ptr) {
  program_t* data = (program_t*)ptr;
  ink_program_free(data->prog);
  ink_matching_state_free(data->state);
  xfree(data);
}

static const rb_data_type_t program_type = {
  .wrap_struct_name = "Naraku::Program",
  .function = {.dmark = program_mark, .dfree = program_free, .dsize = NULL},
  .flags = RUBY_TYPED_FREE_IMMEDIATELY,
};

static VALUE program_alloc(VALUE klass) {
  program_t* data;
  VALUE obj = TypedData_Make_Struct(klass, program_t, &program_type, data);
  data->enc = Qnil;
  return obj;
}

static program_t* program_get(VALUE obj) {
  program_t* data = (program_t*)rb_check_typeddata(obj, &program_type);
  if (data->prog == NULL) {
    rb_raise(rb_eNarakuError, "uninitialized program");
  }
  return data;
}

// The guard of the tests against a matching that does not end (a bug, or a
// pattern whose loop never ends): by default, the matchings read a fake clock
// whose time goes on by `TEST_CLOCK_STEP_NS` at each call, and the programs
// have the timeout `TEST_TIMEOUT_NS`, so that a matching stops after as many
// check points whatever the speed.
#define TEST_CLOCK_STEP_NS UINT64_C(1000000)
#define TEST_TIMEOUT_NS UINT64_C(10000000000)

// The fake clock of the tests: the time goes on by the step at each call.
static uint64_t fake_clock(void* user_data) {
  program_t* data = (program_t*)user_data;
  data->clock_calls++;
  uint64_t now = data->clock_now;
  data->clock_now += data->clock_step;
  return now;
}

// The keys of the Hashes of the limits of the matchings, by their fields.
#define MATCH_LIMIT_FIELDS(X) \
  X(max_match_stack_size)     \
  X(max_memo_table_size)      \
  X(max_dfa_cache_size)

// Sets the limit of the key `key` of a Hash to `value` in the limits `arg`.
static int set_match_limit(VALUE key, VALUE value, VALUE arg) {
  nk_match_limits_t* limits = (nk_match_limits_t*)arg;
  Check_Type(key, T_SYMBOL);
  ID id = SYM2ID(key);
#define SET_FIELD(name)              \
  if (id == rb_intern(#name)) {      \
    limits->name = NUM2SIZET(value); \
    return ST_CONTINUE;              \
  }
  MATCH_LIMIT_FIELDS(SET_FIELD)
#undef SET_FIELD
  if (id == rb_intern("match_timeout_ns")) {
    limits->match_timeout_ns = NUM2ULL(value);
    return ST_CONTINUE;
  }
  rb_raise(rb_eArgError, "unknown limit of the matchings: %" PRIsVALUE, key);
}

// The limits `*limits` with those of the Hash `hash` in their place.
static void merge_match_limits(nk_match_limits_t* limits, VALUE hash) {
  Check_Type(hash, T_HASH);
  rb_hash_foreach(hash, set_match_limit, (VALUE)limits);
}

// The limits as a Hash.
static VALUE match_limits_hash(const nk_match_limits_t* limits) {
  VALUE hash = rb_hash_new();
#define PUT_FIELD(name) rb_hash_aset(hash, ID2SYM(rb_intern(#name)), SIZET2NUM(limits->name));
  MATCH_LIMIT_FIELDS(PUT_FIELD)
#undef PUT_FIELD
  rb_hash_aset(hash, ID2SYM(rb_intern("match_timeout_ns")), ULL2NUM(limits->match_timeout_ns));
  return hash;
}

// The strategies of the memo table (`nk_memo_table_strategy_t`) by their names.
#define MEMO_TABLE_STRATEGIES(X)               \
  X(auto, NK_MEMO_TABLE_STRATEGY_AUTO)         \
  X(keep_all, NK_MEMO_TABLE_STRATEGY_KEEP_ALL) \
  X(evict, NK_MEMO_TABLE_STRATEGY_EVICT)       \
  X(none, NK_MEMO_TABLE_STRATEGY_NONE)

// Sets the option of the key `key` of a Hash to `value` in the options `arg`.
static int set_match_option(VALUE key, VALUE value, VALUE arg) {
  nk_match_options_t* options = (nk_match_options_t*)arg;
  Check_Type(key, T_SYMBOL);
  if (SYM2ID(key) != rb_intern("memo_table")) {
    rb_raise(rb_eArgError, "unknown option of the matchings: %" PRIsVALUE, key);
  }
  Check_Type(value, T_SYMBOL);
  ID id = SYM2ID(value);
#define SET_STRATEGY(name, strategy) \
  if (id == rb_intern(#name)) {      \
    options->memo_table = strategy;  \
    return ST_CONTINUE;              \
  }
  MEMO_TABLE_STRATEGIES(SET_STRATEGY)
#undef SET_STRATEGY
  rb_raise(rb_eArgError, "unknown strategy of the memo table: %" PRIsVALUE, value);
}

// The options `*options` with those of the Hash `hash` in their place.
static void merge_match_options(nk_match_options_t* options, VALUE hash) {
  Check_Type(hash, T_HASH);
  rb_hash_foreach(hash, set_match_option, (VALUE)options);
}

// The options as a Hash.
static VALUE match_options_hash(const nk_match_options_t* options) {
  VALUE hash = rb_hash_new();
  VALUE strategy = Qnil;
#define STRATEGY_NAME(name, value)       \
  if (options->memo_table == value) {    \
    strategy = ID2SYM(rb_intern(#name)); \
  }
  MEMO_TABLE_STRATEGIES(STRATEGY_NAME)
#undef STRATEGY_NAME
  rb_hash_aset(hash, ID2SYM(rb_intern("memo_table")), strategy);
  return hash;
}

// The limits of the matchings by a program by default in the tests:
// `nk_match_limits_default`, with the timeout `TEST_TIMEOUT_NS`.
static nk_match_limits_t test_match_limits_default(void) {
  nk_match_limits_t limits = nk_match_limits_default();
  limits.match_timeout_ns = TEST_TIMEOUT_NS;
  return limits;
}

void naraku_program_settings_get(VALUE settings, nk_match_limits_t* out_limits, nk_match_options_t* out_options) {
  // A matching that does not end (a bug, or a pattern whose loop never ends)
  // stops with an error: the stacks have their limit by default, and the
  // matchings their timeout by the fake clock.
  *out_limits = test_match_limits_default();
  *out_options = nk_match_options_default();
  if (NIL_P(settings)) {
    return;
  }
  Check_Type(settings, T_HASH);
  VALUE match_limits = rb_hash_lookup(settings, ID2SYM(rb_intern("match_limits")));
  VALUE match_options = rb_hash_lookup(settings, ID2SYM(rb_intern("match_options")));
  if (!NIL_P(match_limits)) {
    merge_match_limits(out_limits, match_limits);
  }
  if (!NIL_P(match_options)) {
    merge_match_options(out_options, match_options);
  }
}

// Makes `self` the program `prog` for `enc` with a matching state of its own,
// which reads the fake clock (freeing `prog` if it raises).
static void program_set(VALUE self, program_t* data, VALUE enc, ink_program_t* prog) {
  ink_matching_state_t* state;
  nk_error_t err = ink_matching_state_new(&state);
  if (err != NK_SUCCESS) {
    ink_program_free(prog);
    naraku_raise_error(err);
  }
  data->prog = prog;
  data->state = state;
  data->clock_step = TEST_CLOCK_STEP_NS;
  ink_matching_state_set_clock(state, fake_clock, data);
  RB_OBJ_WRITE(self, &data->enc, enc);
}

void naraku_program_set(VALUE program, VALUE enc, struct ink_program* prog) {
  program_t* data = (program_t*)rb_check_typeddata(program, &program_type);
  if (data->prog != NULL) {
    ink_program_free(prog);
    rb_raise(rb_eNarakuError, "already initialized");
  }
  program_set(program, data, enc, prog);
}

static uint32_t to_u32(VALUE v) {
  unsigned long n = NUM2ULONG(v);
  if (n > UINT32_MAX) {
    rb_raise(rb_eRangeError, "not a 32-bit unsigned integer: %lu", n);
  }
  return (uint32_t)n;
}

// Copies the 32-bit integers of the Arrays of `arys`, one after another, into
// a String, which `keep` keeps alive, and returns where they begin.
static const uint32_t* codes_of(VALUE arys, VALUE keep) {
  size_t n = 0;
  for (long i = 0; i < RARRAY_LEN(arys); i++) {
    VALUE ary = RARRAY_AREF(arys, i);
    Check_Type(ary, T_ARRAY);
    n += (size_t)RARRAY_LEN(ary);
  }
  VALUE buf = rb_str_new(NULL, (long)(n * sizeof(uint32_t)));
  rb_ary_push(keep, buf);
  uint32_t* codes = (uint32_t*)(void*)RSTRING_PTR(buf);
  size_t k = 0;
  for (long i = 0; i < RARRAY_LEN(arys); i++) {
    VALUE ary = RARRAY_AREF(arys, i);
    for (long j = 0; j < RARRAY_LEN(ary); j++) {
      codes[k++] = to_u32(RARRAY_AREF(ary, j));
    }
  }
  return codes;
}

// The states of an NFA from their kinds, arguments and next states in a row.
static void nfa_states_of(VALUE values, ink_nfa_state_t* states, size_t n) {
  for (size_t i = 0; i < n; i++) {
    states[i].op = to_u32(RARRAY_AREF(values, (long)(4 * i)));
    states[i].arg = to_u32(RARRAY_AREF(values, (long)(4 * i + 1)));
    states[i].next = to_u32(RARRAY_AREF(values, (long)(4 * i + 2)));
    states[i].alt = to_u32(RARRAY_AREF(values, (long)(4 * i + 3)));
  }
}

// `Naraku::Program.new(enc, insns, strs, fold_strs, folds, sets, group_lists,
// repeats, num_atomics, num_looks, num_shortest_matches, num_captures, memo,
// prefilter, nfa, settings)`: `insns` is the opcodes and the three operands of
// each instruction in a row, `strs` the strings
// (Strings), `fold_strs` the codes of the strings after the case folding
// (Arrays), `folds` the case foldings (`[charset mode, mode, locale]`, as the
// values of the C API), `sets` the ranges of each set (`[first, last, first,
// last, ...]`), `group_lists` the numbers of the groups of each list
// (Arrays), `repeats` the lower and the upper bounds of each repetition and
// whether its iterations are checked for emptiness, in a row (`nil` for no
// upper bound), `memo` the memo locations: `[locations, deps, linear,
// backward, absences]`, the instruction, the first dependency, the number of
// the dependencies, the end of the lookaround (`nil` for none) and whether
// the groups set are recorded of each location in a row, the kind, the index
// and the radix of each dependency in a row, whether the program is memoized
// so that `linear_time?` is true (`memo_linear`), whether a location is in a
// lookbehind, and the absence operators (`nil` for none): `[absences, states,
// reverse_states, alphabet]`, the fields of each (`ink_absence_t`) in a row,
// and the automata of their contents as those of `nfa` (an alphabet of `nil`
// for none), and `prefilter` the fields of the prefilter (`ink_prefilter_t`)
// in turn: `[kind, str, offset, offset2, min_distance, max_distance, flags,
// head, min_len, max_to_end]`, and `nfa` the NFA, the
// reverse NFA and their alphabet, or `nil` for none: `[states, start,
// search_start, reverse_states, reverse_start, alphabet]`, each state the
// kind, the argument, the next state and the other one in a row (no reverse
// states for none), and the alphabet `[num_classes, invalid, end,
// final_newline, ranges]` (the first and the last codes and the class of
// each range in a row), or `nil` for none. `settings` is a Hash (or `nil`
// for none) of the settings of the program that are not the defaults:
// `match_limits:` the limits of its matchings (those of `DEFAULT_MATCH_LIMITS`
// by default), a Hash by the names of the fields of `nk_match_limits_t`;
// `match_options:` the options of its matchings, a Hash by the names of the
// fields of `nk_match_options_t` (the strategy of the memo table by its name,
// `:auto`, `:keep_all`, `:evict` or `:none`); and `no_backtrack:` whether the
// program does not backtrack.
static VALUE program_init(
  VALUE self,
  VALUE enc,
  VALUE insns,
  VALUE strs,
  VALUE fold_strs,
  VALUE folds,
  VALUE sets,
  VALUE group_lists,
  VALUE repeats,
  VALUE num_atomics,
  VALUE num_looks,
  VALUE num_shortest_matches,
  VALUE num_captures,
  VALUE memo,
  VALUE prefilter,
  VALUE nfa,
  VALUE settings
) {
  program_t* data = (program_t*)rb_check_typeddata(self, &program_type);
  if (data->prog != NULL) {
    rb_raise(rb_eNarakuError, "already initialized");
  }
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  Check_Type(insns, T_ARRAY);
  Check_Type(strs, T_ARRAY);
  Check_Type(fold_strs, T_ARRAY);
  Check_Type(folds, T_ARRAY);
  Check_Type(sets, T_ARRAY);
  Check_Type(group_lists, T_ARRAY);
  Check_Type(repeats, T_ARRAY);
  Check_Type(memo, T_ARRAY);
  Check_Type(prefilter, T_ARRAY);
  VALUE nfa_states = Qnil;
  VALUE reverse_states = Qnil;
  VALUE alphabet = Qnil;
  VALUE alphabet_ranges = Qnil;
  if (!NIL_P(nfa)) {
    Check_Type(nfa, T_ARRAY);
    if (RARRAY_LEN(nfa) != 6) {
      rb_raise(rb_eArgError, "the NFA is [states, start, search_start, reverse_states, reverse_start, alphabet]");
    }
    nfa_states = RARRAY_AREF(nfa, 0);
    reverse_states = RARRAY_AREF(nfa, 3);
    Check_Type(nfa_states, T_ARRAY);
    Check_Type(reverse_states, T_ARRAY);
    if (RARRAY_LEN(nfa_states) % 4 != 0 || RARRAY_LEN(reverse_states) % 4 != 0) {
      rb_raise(rb_eArgError, "the states of the NFA are cut");
    }
    alphabet = RARRAY_AREF(nfa, 5);
    if (!NIL_P(alphabet)) {
      Check_Type(alphabet, T_ARRAY);
      if (RARRAY_LEN(alphabet) != 5) {
        rb_raise(rb_eArgError, "the alphabet is [num_classes, invalid, end, final_newline, ranges]");
      }
      alphabet_ranges = RARRAY_AREF(alphabet, 4);
      Check_Type(alphabet_ranges, T_ARRAY);
      if (RARRAY_LEN(alphabet_ranges) % 3 != 0) {
        rb_raise(rb_eArgError, "the ranges of the alphabet are cut");
      }
    }
  }
  if (RARRAY_LEN(prefilter) != 10) {
    rb_raise(
      rb_eArgError,
      "the prefilter is [kind, str, offset, offset2, min_distance, max_distance, flags, head, min_len, max_to_end]"
    );
  }
  if (RARRAY_LEN(memo) != 5) {
    rb_raise(rb_eArgError, "the memo locations are [locations, deps, linear, backward, absences]");
  }
  VALUE absences = RARRAY_AREF(memo, 4);
  VALUE absences_states = Qnil;
  VALUE absences_reverse_states = Qnil;
  VALUE absences_alphabet = Qnil;
  VALUE absences_ranges = Qnil;
  if (!NIL_P(absences)) {
    Check_Type(absences, T_ARRAY);
    if (RARRAY_LEN(absences) != 4) {
      rb_raise(rb_eArgError, "the absence operators are [absences, states, reverse_states, alphabet]");
    }
    VALUE fields = RARRAY_AREF(absences, 0);
    absences_states = RARRAY_AREF(absences, 1);
    absences_reverse_states = RARRAY_AREF(absences, 2);
    absences_alphabet = RARRAY_AREF(absences, 3);
    Check_Type(fields, T_ARRAY);
    Check_Type(absences_states, T_ARRAY);
    Check_Type(absences_reverse_states, T_ARRAY);
    if (
      (size_t)RARRAY_LEN(fields) != 3 * NUM2SIZET(num_shortest_matches) || RARRAY_LEN(absences_states) % 4 != 0 ||
      RARRAY_LEN(absences_reverse_states) % 4 != 0
    ) {
      rb_raise(rb_eArgError, "the absence operators are cut");
    }
    if (!NIL_P(absences_alphabet)) {
      Check_Type(absences_alphabet, T_ARRAY);
      if (RARRAY_LEN(absences_alphabet) != 5) {
        rb_raise(rb_eArgError, "the alphabet is [num_classes, invalid, end, final_newline, ranges]");
      }
      absences_ranges = RARRAY_AREF(absences_alphabet, 4);
      Check_Type(absences_ranges, T_ARRAY);
      if (RARRAY_LEN(absences_ranges) % 3 != 0) {
        rb_raise(rb_eArgError, "the ranges of the alphabet are cut");
      }
    }
  }
  nk_match_limits_t limits;
  nk_match_options_t options;
  naraku_program_settings_get(settings, &limits, &options);
  bool no_backtrack = !NIL_P(settings) && RTEST(rb_hash_lookup(settings, ID2SYM(rb_intern("no_backtrack"))));
  VALUE memo_locations = RARRAY_AREF(memo, 0);
  VALUE memo_deps = RARRAY_AREF(memo, 1);
  Check_Type(memo_locations, T_ARRAY);
  Check_Type(memo_deps, T_ARRAY);
  if (
    RARRAY_LEN(insns) % 4 != 0 || RARRAY_LEN(repeats) % 3 != 0 || RARRAY_LEN(memo_locations) % 5 != 0 ||
    RARRAY_LEN(memo_deps) % 3 != 0
  ) {
    rb_raise(rb_eArgError, "the instructions, the repetitions or the memo locations are cut");
  }

  size_t num_insns = (size_t)RARRAY_LEN(insns) / 4;
  size_t num_strs = (size_t)RARRAY_LEN(strs);
  size_t num_fold_strs = (size_t)RARRAY_LEN(fold_strs);
  size_t num_folds = (size_t)RARRAY_LEN(folds);
  size_t num_sets = (size_t)RARRAY_LEN(sets);
  size_t num_group_lists = (size_t)RARRAY_LEN(group_lists);
  size_t num_repeats = (size_t)RARRAY_LEN(repeats) / 3;
  size_t num_memo_locations = (size_t)RARRAY_LEN(memo_locations) / 5;
  size_t num_memo_deps = (size_t)RARRAY_LEN(memo_deps) / 3;
  VALUE insns_v, strs_v, fold_strs_v, folds_v, sets_v, group_lists_v, repeats_v, memo_locations_v, memo_deps_v;
  ink_insn_t* insn_buf = ALLOCV_N(ink_insn_t, insns_v, num_insns);
  ink_bytes_t* str_buf = ALLOCV_N(ink_bytes_t, strs_v, num_strs);
  ink_codes_t* fold_str_buf = ALLOCV_N(ink_codes_t, fold_strs_v, num_fold_strs);
  ink_fold_t* fold_buf = ALLOCV_N(ink_fold_t, folds_v, num_folds);
  ink_code_set_t* set_buf = ALLOCV_N(ink_code_set_t, sets_v, num_sets);
  ink_groups_t* group_list_buf = ALLOCV_N(ink_groups_t, group_lists_v, num_group_lists);
  ink_repeat_t* repeat_buf = ALLOCV_N(ink_repeat_t, repeats_v, num_repeats);
  ink_memo_location_t* memo_location_buf = ALLOCV_N(ink_memo_location_t, memo_locations_v, num_memo_locations);
  ink_memo_dep_t* memo_dep_buf = ALLOCV_N(ink_memo_dep_t, memo_deps_v, num_memo_deps);
  size_t num_nfa_states = NIL_P(nfa) ? 0 : (size_t)RARRAY_LEN(nfa_states) / 4;
  size_t num_reverse_states = NIL_P(nfa) ? 0 : (size_t)RARRAY_LEN(reverse_states) / 4;
  size_t num_alphabet_values = NIL_P(alphabet) ? 0 : (size_t)RARRAY_LEN(alphabet_ranges);
  VALUE nfa_v, reverse_v, alphabet_v;
  ink_nfa_state_t* nfa_buf = ALLOCV_N(ink_nfa_state_t, nfa_v, num_nfa_states);
  ink_nfa_state_t* reverse_buf = ALLOCV_N(ink_nfa_state_t, reverse_v, num_reverse_states);
  uint32_t* alphabet_buf = ALLOCV_N(uint32_t, alphabet_v, num_alphabet_values);
  size_t num_absences = NIL_P(absences) ? 0 : NUM2SIZET(num_shortest_matches);
  size_t num_absences_states = NIL_P(absences) ? 0 : (size_t)RARRAY_LEN(absences_states) / 4;
  size_t num_absences_reverse_states = NIL_P(absences) ? 0 : (size_t)RARRAY_LEN(absences_reverse_states) / 4;
  size_t num_absences_alphabet_values = NIL_P(absences_alphabet) ? 0 : (size_t)RARRAY_LEN(absences_ranges);
  VALUE absences_v, absences_nfa_v, absences_reverse_v, absences_alphabet_v;
  ink_absence_t* absence_buf = ALLOCV_N(ink_absence_t, absences_v, num_absences);
  ink_nfa_state_t* absences_nfa_buf = ALLOCV_N(ink_nfa_state_t, absences_nfa_v, num_absences_states);
  ink_nfa_state_t* absences_reverse_buf = ALLOCV_N(ink_nfa_state_t, absences_reverse_v, num_absences_reverse_states);
  uint32_t* absences_alphabet_buf = ALLOCV_N(uint32_t, absences_alphabet_v, num_absences_alphabet_values);
  // The codes of the strings after the case folding, the numbers of the
  // lists of groups and the ranges of the sets, in Strings kept alive on the
  // stack.
  VALUE ranges_strs = rb_ary_new_capa((long)num_sets);

  for (size_t i = 0; i < num_insns; i++) {
    insn_buf[i].op = to_u32(RARRAY_AREF(insns, (long)(4 * i)));
    for (size_t j = 0; j < 3; j++) {
      insn_buf[i].args[j] = to_u32(RARRAY_AREF(insns, (long)(4 * i + 1 + j)));
    }
  }
  for (size_t i = 0; i < num_strs; i++) {
    VALUE s = RARRAY_AREF(strs, (long)i);
    StringValue(s);
    str_buf[i].bytes = (const uint8_t*)RSTRING_PTR(s);
    str_buf[i].len = (size_t)RSTRING_LEN(s);
  }
  const uint32_t* codes = codes_of(fold_strs, ranges_strs);
  for (size_t i = 0; i < num_fold_strs; i++) {
    fold_str_buf[i].codes = codes;
    fold_str_buf[i].len = (size_t)RARRAY_LEN(RARRAY_AREF(fold_strs, (long)i));
    codes += fold_str_buf[i].len;
  }
  const uint32_t* nums = codes_of(group_lists, ranges_strs);
  for (size_t i = 0; i < num_group_lists; i++) {
    group_list_buf[i].nums = nums;
    group_list_buf[i].len = (size_t)RARRAY_LEN(RARRAY_AREF(group_lists, (long)i));
    nums += group_list_buf[i].len;
  }
  for (size_t i = 0; i < num_folds; i++) {
    VALUE fold = RARRAY_AREF(folds, (long)i);
    Check_Type(fold, T_ARRAY);
    if (RARRAY_LEN(fold) != 3) {
      rb_raise(rb_eArgError, "a case folding is [charset mode, mode, locale]");
    }
    fold_buf[i].mode = (nk_charset_mode_t)to_u32(RARRAY_AREF(fold, 0));
    fold_buf[i].case_fold.mode = (nk_case_fold_mode_t)to_u32(RARRAY_AREF(fold, 1));
    fold_buf[i].case_fold.locale = (nk_case_fold_locale_t)to_u32(RARRAY_AREF(fold, 2));
  }
  for (size_t i = 0; i < num_sets; i++) {
    VALUE ranges = RARRAY_AREF(sets, (long)i);
    Check_Type(ranges, T_ARRAY);
    long n = RARRAY_LEN(ranges);
    if (n % 2 != 0) {
      rb_raise(rb_eArgError, "a range of a set is cut");
    }
    VALUE buf = rb_str_new(NULL, (long)((size_t)n * sizeof(uint32_t)));
    rb_ary_push(ranges_strs, buf);
    uint32_t* codes = (uint32_t*)(void*)RSTRING_PTR(buf);
    for (long j = 0; j < n; j++) {
      codes[j] = to_u32(RARRAY_AREF(ranges, j));
    }
    set_buf[i].ranges = codes;
    set_buf[i].num_ranges = (size_t)n / 2;
  }
  for (size_t i = 0; i < num_repeats; i++) {
    repeat_buf[i].min = to_u32(RARRAY_AREF(repeats, (long)(3 * i)));
    VALUE max = RARRAY_AREF(repeats, (long)(3 * i + 1));
    repeat_buf[i].max = NIL_P(max) ? INK_REPEAT_INFINITE : to_u32(max);
    repeat_buf[i].checks_empty = RTEST(RARRAY_AREF(repeats, (long)(3 * i + 2)));
  }
  for (size_t i = 0; i < num_memo_locations; i++) {
    memo_location_buf[i].pc = to_u32(RARRAY_AREF(memo_locations, (long)(5 * i)));
    memo_location_buf[i].dep_begin = to_u32(RARRAY_AREF(memo_locations, (long)(5 * i + 1)));
    memo_location_buf[i].num_deps = to_u32(RARRAY_AREF(memo_locations, (long)(5 * i + 2)));
    VALUE look_end = RARRAY_AREF(memo_locations, (long)(5 * i + 3));
    memo_location_buf[i].look_end = NIL_P(look_end) ? INK_NO_MEMO : to_u32(look_end);
    memo_location_buf[i].look_captures = RTEST(RARRAY_AREF(memo_locations, (long)(5 * i + 4)));
  }
  for (size_t i = 0; i < num_memo_deps; i++) {
    memo_dep_buf[i].kind = to_u32(RARRAY_AREF(memo_deps, (long)(3 * i)));
    memo_dep_buf[i].index = to_u32(RARRAY_AREF(memo_deps, (long)(3 * i + 1)));
    memo_dep_buf[i].radix = to_u32(RARRAY_AREF(memo_deps, (long)(3 * i + 2)));
  }
  nfa_states_of(nfa_states, nfa_buf, num_nfa_states);
  nfa_states_of(reverse_states, reverse_buf, num_reverse_states);
  for (size_t i = 0; i < num_alphabet_values; i++) {
    alphabet_buf[i] = to_u32(RARRAY_AREF(alphabet_ranges, (long)i));
  }
  for (size_t i = 0; i < num_absences; i++) {
    VALUE fields = RARRAY_AREF(absences, 0);
    absence_buf[i].flags = to_u32(RARRAY_AREF(fields, (long)(3 * i)));
    absence_buf[i].search = to_u32(RARRAY_AREF(fields, (long)(3 * i + 1)));
    absence_buf[i].start = to_u32(RARRAY_AREF(fields, (long)(3 * i + 2)));
  }
  nfa_states_of(absences_states, absences_nfa_buf, num_absences_states);
  nfa_states_of(absences_reverse_states, absences_reverse_buf, num_absences_reverse_states);
  for (size_t i = 0; i < num_absences_alphabet_values; i++) {
    absences_alphabet_buf[i] = to_u32(RARRAY_AREF(absences_ranges, (long)i));
  }

  ink_program_desc_t desc = {
    .insns = insn_buf,
    .num_insns = num_insns,
    .strs = str_buf,
    .num_strs = num_strs,
    .fold_strs = fold_str_buf,
    .num_fold_strs = num_fold_strs,
    .folds = fold_buf,
    .num_folds = num_folds,
    .sets = set_buf,
    .num_sets = num_sets,
    .group_lists = group_list_buf,
    .num_group_lists = num_group_lists,
    .repeats = repeat_buf,
    .num_repeats = num_repeats,
    .num_atomics = NUM2SIZET(num_atomics),
    .num_looks = NUM2SIZET(num_looks),
    .num_shortest_matches = NUM2SIZET(num_shortest_matches),
    .num_captures = NUM2SIZET(num_captures),
    .memo_locations = memo_location_buf,
    .num_memo_locations = num_memo_locations,
    .memo_deps = memo_dep_buf,
    .num_memo_deps = num_memo_deps,
    .memo_linear = RTEST(RARRAY_AREF(memo, 2)),
    .memo_backward = RTEST(RARRAY_AREF(memo, 3)),
    .no_backtrack = no_backtrack,
    .prefilter =
      {
        .kind = (ink_prefilter_kind_t)to_u32(RARRAY_AREF(prefilter, 0)),
        .str = to_u32(RARRAY_AREF(prefilter, 1)),
        .offset = to_u32(RARRAY_AREF(prefilter, 2)),
        .offset2 = to_u32(RARRAY_AREF(prefilter, 3)),
        .min_distance = to_u32(RARRAY_AREF(prefilter, 4)),
        .max_distance = to_u32(RARRAY_AREF(prefilter, 5)),
        .flags = to_u32(RARRAY_AREF(prefilter, 6)),
        .head = to_u32(RARRAY_AREF(prefilter, 7)),
        .min_len = to_u32(RARRAY_AREF(prefilter, 8)),
        .max_to_end = to_u32(RARRAY_AREF(prefilter, 9)),
      },
    .nfa =
      {
        .states = nfa_buf,
        .num_states = num_nfa_states,
        .start = NIL_P(nfa) ? 0 : to_u32(RARRAY_AREF(nfa, 1)),
        .search_start = NIL_P(nfa) ? 0 : to_u32(RARRAY_AREF(nfa, 2)),
      },
    .reverse_nfa =
      {
        .states = reverse_buf,
        .num_states = num_reverse_states,
        .start = NIL_P(nfa) ? 0 : to_u32(RARRAY_AREF(nfa, 4)),
        .search_start = NIL_P(nfa) ? 0 : to_u32(RARRAY_AREF(nfa, 4)),
      },
    .alphabet =
      {
        .num_classes = NIL_P(alphabet) ? 0 : to_u32(RARRAY_AREF(alphabet, 0)),
        .invalid = NIL_P(alphabet) ? 0 : to_u32(RARRAY_AREF(alphabet, 1)),
        .end = NIL_P(alphabet) ? 0 : to_u32(RARRAY_AREF(alphabet, 2)),
        .final_newline = NIL_P(alphabet) ? 0 : to_u32(RARRAY_AREF(alphabet, 3)),
        .ranges = alphabet_buf,
        .num_ranges = num_alphabet_values / 3,
      },
    .absences = NIL_P(absences) ? NULL : absence_buf,
    .absences_nfa = {.states = absences_nfa_buf, .num_states = num_absences_states},
    .absences_reverse_nfa = {.states = absences_reverse_buf, .num_states = num_absences_reverse_states},
    .absences_alphabet =
      {
        .num_classes = NIL_P(absences_alphabet) ? 0 : to_u32(RARRAY_AREF(absences_alphabet, 0)),
        .invalid = NIL_P(absences_alphabet) ? 0 : to_u32(RARRAY_AREF(absences_alphabet, 1)),
        .end = NIL_P(absences_alphabet) ? 0 : to_u32(RARRAY_AREF(absences_alphabet, 2)),
        .final_newline = NIL_P(absences_alphabet) ? 0 : to_u32(RARRAY_AREF(absences_alphabet, 3)),
        .ranges = absences_alphabet_buf,
        .num_ranges = num_absences_alphabet_values / 3,
      },
    .match_limits = &limits,
    .match_options = &options,
  };
  ink_program_t* prog;
  nk_error_t err = ink_program_new(encoding, &desc, &prog);
  ALLOCV_END(insns_v);
  ALLOCV_END(strs_v);
  ALLOCV_END(fold_strs_v);
  ALLOCV_END(folds_v);
  ALLOCV_END(sets_v);
  ALLOCV_END(group_lists_v);
  ALLOCV_END(repeats_v);
  ALLOCV_END(memo_locations_v);
  ALLOCV_END(memo_deps_v);
  ALLOCV_END(nfa_v);
  ALLOCV_END(reverse_v);
  ALLOCV_END(alphabet_v);
  ALLOCV_END(absences_v);
  ALLOCV_END(absences_nfa_v);
  ALLOCV_END(absences_reverse_v);
  ALLOCV_END(absences_alphabet_v);
  RB_GC_GUARD(strs);
  RB_GC_GUARD(ranges_strs);
  if (err != NK_SUCCESS) {
    naraku_raise_error(err);
  }
  program_set(self, data, enc, prog);
  return self;
}

// `program_init` with its arguments in an array: a method takes at most 15
// of its own.
/* :nodoc: */
static VALUE program_initialize(int argc, VALUE* argv, VALUE self) {
  rb_check_arity(argc, 16, 16);
  return program_init(
    self,
    argv[0],
    argv[1],
    argv[2],
    argv[3],
    argv[4],
    argv[5],
    argv[6],
    argv[7],
    argv[8],
    argv[9],
    argv[10],
    argv[11],
    argv[12],
    argv[13],
    argv[14],
    argv[15]
  );
}

typedef nk_error_t (*matching_fn)(
  const ink_program_t*,
  ink_matching_state_t*,
  const uint8_t*,
  size_t,
  size_t,
  size_t,
  ink_match_t*,
  bool*
);

// A value of the match that no matching sets, to tell whether it set it.
#define NOT_SET (SIZE_MAX - 1)

// The match as `[[begin, end, begin, end or nil, ...], tried_at]`, or nil.
static VALUE run_matching(VALUE self, matching_fn fn, VALUE string, VALUE pos, VALUE begin_of_matching) {
  program_t* data = program_get(self);
  StringValue(string);
  size_t n = 2 * (ink_program_num_captures(data->prog) + 1);
  VALUE buf_v;
  size_t* captures = ALLOCV_N(size_t, buf_v, n);
  for (size_t i = 0; i < n; i++) {
    captures[i] = NOT_SET;
  }
  ink_match_t match = {.captures = captures, .tried_at = NOT_SET};
  bool matched;
  nk_error_t err = fn(
    data->prog,
    data->state,
    (const uint8_t*)RSTRING_PTR(string),
    (size_t)RSTRING_LEN(string),
    NUM2SIZET(pos),
    NUM2SIZET(begin_of_matching),
    &match,
    &matched
  );
  RB_GC_GUARD(string);
  data->last_matched = matched;
  data->last_match_set = match.tried_at != NOT_SET;
  for (size_t i = 0; i < n; i++) {
    data->last_match_set = data->last_match_set || captures[i] != NOT_SET;
  }
  if (err != NK_SUCCESS) {
    ALLOCV_END(buf_v);
    naraku_raise_error(err);
  }
  if (!matched) {
    ALLOCV_END(buf_v);
    return Qnil;
  }
  VALUE ranges = rb_ary_new_capa((long)n);
  for (size_t i = 0; i < n; i++) {
    rb_ary_push(ranges, captures[i] == INK_UNSET ? Qnil : SIZET2NUM(captures[i]));
  }
  ALLOCV_END(buf_v);
  return rb_assoc_new(ranges, SIZET2NUM(match.tried_at));
}

/*
 * call-seq:
 *   search(string, start, begin_of_matching) -> [ranges, tried_at] or nil
 *
 * Searches the bytes of `string` from the byte `start` to their end: the
 * match from the first position that matches, as `[ranges, tried_at]`, or
 * `nil`. `ranges` is `[begin, end, begin, end, ...]`, the range of the whole
 * match and then of each group (`nil` and `nil` for a group not set), in
 * bytes, and `tried_at` the position the matching was tried from. `\G`
 * matches at `begin_of_matching`. Raises `Naraku::Error` for an error of the
 * matching (e.g., of its limits).
 */
static VALUE program_search(VALUE self, VALUE string, VALUE start, VALUE begin_of_matching) {
  return run_matching(self, ink_search, string, start, begin_of_matching);
}

/*
 * call-seq:
 *   search_again(string, start, begin_of_matching) -> [ranges, tried_at] or nil
 *
 * The same as `search`, on the same string (unchanged) as the last search by
 * the program, keeping the records of its memo table.
 */
static VALUE program_search_again(VALUE self, VALUE string, VALUE start, VALUE begin_of_matching) {
  return run_matching(self, ink_search_again, string, start, begin_of_matching);
}

/*
 * call-seq:
 *   match_at(string, pos, begin_of_matching) -> [ranges, tried_at] or nil
 *
 * The match of the bytes of `string` from the byte `pos` exactly, as `search`
 * gives it, or `nil`.
 */
static VALUE program_match_at(VALUE self, VALUE string, VALUE pos, VALUE begin_of_matching) {
  return run_matching(self, ink_match_at, string, pos, begin_of_matching);
}

// `Naraku::Program#last_matched?`: whether the last matching by the program
// said that it matched, even if it failed with an error (for the tests).
/* :nodoc: */
static VALUE program_last_matched_p(VALUE self) {
  return program_get(self)->last_matched ? Qtrue : Qfalse;
}

// `Naraku::Program#last_match_set?`: whether the last matching by the program
// set any value of its match, even if it failed with an error (for the
// tests).
/* :nodoc: */
static VALUE program_last_match_set_p(VALUE self) {
  return program_get(self)->last_match_set ? Qtrue : Qfalse;
}

// `Naraku::Program#memo_mode = mode`: when the matchings use the memo table,
// `:auto` (by default), `:always` (for the tests) or `:never`.
/* :nodoc: */
static VALUE program_set_memo_mode(VALUE self, VALUE mode) {
  program_t* data = program_get(self);
  ID id = rb_sym2id(mode);
  if (id == rb_intern("auto")) {
    ink_matching_state_set_memo_mode(data->state, INK_MEMO_AUTO);
  } else if (id == rb_intern("always")) {
    ink_matching_state_set_memo_mode(data->state, INK_MEMO_ALWAYS);
  } else if (id == rb_intern("never")) {
    ink_matching_state_set_memo_mode(data->state, INK_MEMO_NEVER);
  } else {
    rb_raise(rb_eArgError, "unknown memo mode: %" PRIsVALUE, mode);
  }
  return mode;
}

// `Naraku::Program#engine = engine`: how the matchings run, `:auto` (by
// default), `:backtrack`, `:pike` or `:dfa` (for the tests; by the virtual
// machine if the program has no NFA or no DFA).
/* :nodoc: */
static VALUE program_set_engine(VALUE self, VALUE engine) {
  program_t* data = program_get(self);
  ID id = rb_sym2id(engine);
  if (id == rb_intern("auto")) {
    ink_matching_state_set_engine(data->state, INK_ENGINE_AUTO);
  } else if (id == rb_intern("backtrack")) {
    ink_matching_state_set_engine(data->state, INK_ENGINE_BACKTRACK);
  } else if (id == rb_intern("pike")) {
    ink_matching_state_set_engine(data->state, INK_ENGINE_PIKE);
  } else if (id == rb_intern("dfa")) {
    ink_matching_state_set_engine(data->state, INK_ENGINE_DFA);
  } else {
    rb_raise(rb_eArgError, "unknown engine: %" PRIsVALUE, engine);
  }
  return engine;
}

// The limits of the matchings by the program that the state has of its own,
// from those it has now (or those of the program).
static nk_match_limits_t* own_match_limits(program_t* data) {
  if (!data->has_limits) {
    data->limits = *ink_program_match_limits(data->prog);
    data->has_limits = true;
  }
  return &data->limits;
}

// `Naraku::Program#dfa_cache_size = bytes`: the limit of the memory of the
// states of each DFA (`max_dfa_cache_size`, for the tests).
/* :nodoc: */
static VALUE program_set_dfa_cache_size(VALUE self, VALUE bytes) {
  program_t* data = program_get(self);
  nk_match_limits_t* limits = own_match_limits(data);
  limits->max_dfa_cache_size = NUM2SIZET(bytes);
  ink_matching_state_set_match_limits(data->state, limits);
  return bytes;
}

// `Naraku::Program#match_limits = limits`: the limits of the matchings, those
// of the program with those of the Hash `limits` (as in `new`) in their
// place, or those of the program for `nil` (for the tests).
/* :nodoc: */
static VALUE program_set_match_limits(VALUE self, VALUE limits) {
  program_t* data = program_get(self);
  if (NIL_P(limits)) {
    data->has_limits = false;
    ink_matching_state_set_match_limits(data->state, NULL);
    return limits;
  }
  nk_match_limits_t merged = *ink_program_match_limits(data->prog);
  merge_match_limits(&merged, limits);
  data->limits = merged;
  data->has_limits = true;
  ink_matching_state_set_match_limits(data->state, &data->limits);
  return limits;
}

/*
 * call-seq:
 *   match_limits -> hash
 *
 * The limits of the matchings that the program keeps, as a Hash by the names
 * of the fields of `nk_match_limits_t`.
 */
static VALUE program_match_limits(VALUE self) {
  return match_limits_hash(ink_program_match_limits(program_get(self)->prog));
}

// `Naraku::Program#match_options = options`: the options of the matchings,
// those of the program with those of the Hash `options` (as in `new`) in
// their place, or those of the program for `nil` (for the tests).
/* :nodoc: */
static VALUE program_set_match_options(VALUE self, VALUE options) {
  program_t* data = program_get(self);
  if (NIL_P(options)) {
    data->has_options = false;
    ink_matching_state_set_match_options(data->state, NULL);
    return options;
  }
  nk_match_options_t merged = *ink_program_match_options(data->prog);
  merge_match_options(&merged, options);
  data->options = merged;
  data->has_options = true;
  ink_matching_state_set_match_options(data->state, &data->options);
  return options;
}

/*
 * call-seq:
 *   match_options -> hash
 *
 * The options of the matchings that the program keeps, as a Hash by the names
 * of the fields of `nk_match_options_t` (the strategy of the memo table by its
 * name, `:auto`, `:keep_all`, `:evict` or `:none`).
 */
static VALUE program_match_options(VALUE self) {
  return match_options_hash(ink_program_match_options(program_get(self)->prog));
}

// `Naraku::Program#engines_used`: the engines that ran the last matching by
// the program, of `:backtrack`, `:pike` and `:dfa` in this order (for the
// tests).
/* :nodoc: */
static VALUE program_engines_used(VALUE self) {
  uint32_t used = ink_matching_state_engines_used(program_get(self)->state);
  VALUE engines = rb_ary_new();
  if ((used & (UINT32_C(1) << INK_ENGINE_BACKTRACK)) != 0) {
    rb_ary_push(engines, ID2SYM(rb_intern("backtrack")));
  }
  if ((used & (UINT32_C(1) << INK_ENGINE_PIKE)) != 0) {
    rb_ary_push(engines, ID2SYM(rb_intern("pike")));
  }
  if ((used & (UINT32_C(1) << INK_ENGINE_DFA)) != 0) {
    rb_ary_push(engines, ID2SYM(rb_intern("dfa")));
  }
  return engines;
}

// `Naraku::Program#clock_step = ns`: the matchings read a fake clock whose
// time goes on by `ns` nanoseconds at each call (`TEST_CLOCK_STEP_NS` by
// default), so that a timeout comes after a number of the check points,
// whatever the speed; no clock for `nil`. The calls are counted from 0 again
// (for the tests).
/* :nodoc: */
static VALUE program_set_clock_step(VALUE self, VALUE ns) {
  program_t* data = program_get(self);
  data->clock_calls = 0;
  if (NIL_P(ns)) {
    ink_matching_state_set_clock(data->state, NULL, NULL);
    return ns;
  }
  data->clock_step = NUM2ULL(ns);
  ink_matching_state_set_clock(data->state, fake_clock, data);
  return ns;
}

// `Naraku::Program#clock_calls`: the calls of the fake clock since its step
// was set.
/* :nodoc: */
static VALUE program_clock_calls(VALUE self) {
  return SIZET2NUM(program_get(self)->clock_calls);
}

// The interrupt check of the tests: stops the matchings after a number of the
// calls.
static bool counted_interrupt(void* user_data) {
  program_t* data = (program_t*)user_data;
  return ++data->interrupt_calls > data->interrupt_after;
}

// `Naraku::Program#interrupt_after = n`: the matchings call an interrupt
// check that stops them at each of its calls after the first `n` (counted
// from 0 again); none for `nil` (for the tests).
/* :nodoc: */
static VALUE program_set_interrupt_after(VALUE self, VALUE n) {
  program_t* data = program_get(self);
  data->interrupt_calls = 0;
  if (NIL_P(n)) {
    ink_matching_state_set_interrupt_check(data->state, NULL, NULL);
    return n;
  }
  data->interrupt_after = NUM2SIZET(n);
  ink_matching_state_set_interrupt_check(data->state, counted_interrupt, data);
  return n;
}

// `Naraku::Program#interrupt_calls`: the calls of the interrupt check since
// it was set.
/* :nodoc: */
static VALUE program_interrupt_calls(VALUE self) {
  return SIZET2NUM(program_get(self)->interrupt_calls);
}

/* Whether the program has an NFA, which the Pike VM and the DFA run. */
static VALUE program_nfa_p(VALUE self) {
  return ink_program_has_nfa(program_get(self)->prog) ? Qtrue : Qfalse;
}

/* Whether the program has a DFA of its NFA (an alphabet for it). */
static VALUE program_dfa_p(VALUE self) {
  return ink_program_has_dfa(program_get(self)->prog) ? Qtrue : Qfalse;
}

/* The number of the capture groups of the program. */
static VALUE program_num_captures(VALUE self) {
  return SIZET2NUM(ink_program_num_captures(program_get(self)->prog));
}

// `Naraku::Program#repeats`: the bounds of the repetitions, `[min, max]`
// each (`max` nil for none), as the program keeps them (for the tests).
/* :nodoc: */
static VALUE program_repeats(VALUE self) {
  const ink_program_t* prog = program_get(self)->prog;
  VALUE repeats = rb_ary_new_capa((long)prog->num_repeats);
  for (size_t i = 0; i < prog->num_repeats; i++) {
    const ink_repeat_t* rep = &prog->repeats[i];
    VALUE max = rep->max == INK_REPEAT_INFINITE ? Qnil : ULL2NUM(rep->max);
    rb_ary_push(repeats, rb_assoc_new(UINT2NUM(rep->min), max));
  }
  return repeats;
}

/*
 * Whether the compiler has memoized the whole program, or the program does
 * not backtrack (`(**no_backtrack)`), as `Naraku::Regexp#linear_time?` tells.
 */
static VALUE program_linear_time_p(VALUE self) {
  return ink_program_linear_time(program_get(self)->prog) ? Qtrue : Qfalse;
}

// `Naraku::Program#memo_countdown_keys`: the keys of each position that the
// countdown of `:auto` counts before the matchings use the memo table (for
// the tests).
/* :nodoc: */
static VALUE program_memo_countdown_keys(VALUE self) {
  return SIZET2NUM(program_get(self)->prog->memo_countdown_keys);
}

// `Naraku::Program#memo_keys`: the keys of each position of the memo
// locations without groups, in the bits of the memo table (for the tests).
/* :nodoc: */
static VALUE program_memo_keys(VALUE self) {
  return SIZET2NUM(program_get(self)->prog->memo_keys);
}

// `Naraku::Program#memo_all_keys`: the keys of each position of all the
// memo locations (for the tests).
/* :nodoc: */
static VALUE program_memo_all_keys(VALUE self) {
  return SIZET2NUM(program_get(self)->prog->memo_all_keys);
}

// `Naraku::Program#memo_visits`: the visits of the memo locations by the
// last search while it used the memo table, with those of the searches
// again after it (for the tests).
/* :nodoc: */
static VALUE program_memo_visits(VALUE self) {
  return SIZET2NUM(ink_matching_state_memo_visits(program_get(self)->state));
}

// `Naraku::Program#absence_reads`: the bytes that the DFAs of the absence
// operators read to find the nearest ends of their shortest matches, by the
// last search and the searches again after it (for the tests).
/* :nodoc: */
static VALUE program_absence_reads(VALUE self) {
  return SIZET2NUM(ink_matching_state_absence_reads(program_get(self)->state));
}

/* The encoding of the program (a `Naraku::Encoding`). */
static VALUE program_encoding(VALUE self) {
  return program_get(self)->enc;
}

// The names of the kinds of the states of an NFA (`ink_nfa_op_t`).
static VALUE nfa_ops_table(void) {
  VALUE table = rb_ary_new_capa(INK_NFA_OP_COUNT);
  for (size_t op = 0; op < INK_NFA_OP_COUNT; op++) {
    rb_ary_push(table, ID2SYM(rb_intern(ink_nfa_op_name(op))));
  }
  return rb_ary_freeze(table);
}

// `[[name, [kind, ...]], ...]` by the opcodes.
static VALUE insns_table(void) {
  size_t count = ink_insn_count();
  VALUE table = rb_ary_new_capa((long)count);
  for (size_t op = 0; op < count; op++) {
    size_t n = ink_insn_num_operands(op);
    VALUE kinds = rb_ary_new_capa((long)n);
    for (size_t i = 0; i < n; i++) {
      rb_ary_push(kinds, ID2SYM(rb_intern(ink_insn_operand_kind(op, i))));
    }
    rb_ary_push(table, rb_assoc_new(ID2SYM(rb_intern(ink_insn_name(op))), rb_ary_freeze(kinds)));
  }
  return rb_ary_freeze(table);
}

void Init_naraku_engine(void) {
  /*
   * A program of the matching, which the compiler makes of a pattern for an
   * encoding (`Naraku::Compiler.compile`). Its matchings run on the bytes of a
   * string by the virtual machine, which backtracks, or, when the program has
   * an NFA, by the Pike VM and the DFA of the NFA.
   */
  naraku_cProgram = rb_define_class_under(rb_mNaraku, "Program", rb_cObject);
  rb_define_alloc_func(naraku_cProgram, program_alloc);
  rb_define_method(naraku_cProgram, "initialize", program_initialize, -1);
  rb_define_method(naraku_cProgram, "memo_mode=", program_set_memo_mode, 1);
  rb_define_method(naraku_cProgram, "search", program_search, 3);
  rb_define_method(naraku_cProgram, "search_again", program_search_again, 3);
  rb_define_method(naraku_cProgram, "match_at", program_match_at, 3);
  rb_define_method(naraku_cProgram, "last_matched?", program_last_matched_p, 0);
  rb_define_method(naraku_cProgram, "last_match_set?", program_last_match_set_p, 0);
  rb_define_method(naraku_cProgram, "engine=", program_set_engine, 1);
  rb_define_method(naraku_cProgram, "dfa_cache_size=", program_set_dfa_cache_size, 1);
  rb_define_method(naraku_cProgram, "match_limits=", program_set_match_limits, 1);
  rb_define_method(naraku_cProgram, "match_limits", program_match_limits, 0);
  rb_define_method(naraku_cProgram, "match_options=", program_set_match_options, 1);
  rb_define_method(naraku_cProgram, "match_options", program_match_options, 0);
  rb_define_method(naraku_cProgram, "engines_used", program_engines_used, 0);
  rb_define_method(naraku_cProgram, "clock_step=", program_set_clock_step, 1);
  rb_define_method(naraku_cProgram, "clock_calls", program_clock_calls, 0);
  rb_define_method(naraku_cProgram, "interrupt_after=", program_set_interrupt_after, 1);
  rb_define_method(naraku_cProgram, "interrupt_calls", program_interrupt_calls, 0);
  rb_define_method(naraku_cProgram, "nfa?", program_nfa_p, 0);
  rb_define_method(naraku_cProgram, "dfa?", program_dfa_p, 0);
  rb_define_method(naraku_cProgram, "num_captures", program_num_captures, 0);
  rb_define_method(naraku_cProgram, "repeats", program_repeats, 0);
  rb_define_method(naraku_cProgram, "linear_time?", program_linear_time_p, 0);
  rb_define_method(naraku_cProgram, "memo_countdown_keys", program_memo_countdown_keys, 0);
  rb_define_method(naraku_cProgram, "memo_keys", program_memo_keys, 0);
  rb_define_method(naraku_cProgram, "memo_all_keys", program_memo_all_keys, 0);
  rb_define_method(naraku_cProgram, "memo_visits", program_memo_visits, 0);
  rb_define_method(naraku_cProgram, "absence_reads", program_absence_reads, 0);
  rb_define_method(naraku_cProgram, "encoding", program_encoding, 0);
  // The limits of the matchings by a program by default (in the tests, with
  // the timeout `TEST_TIMEOUT_NS`), as a Hash; and the bytes of each state
  // of the NFA (the limit of its size is the parser's, `max_nfa_size_limit`).
  nk_match_limits_t default_limits = test_match_limits_default();
  /* :nodoc: */
  rb_define_const(naraku_cProgram, "DEFAULT_MATCH_LIMITS", rb_hash_freeze(match_limits_hash(&default_limits)));
  /* :nodoc: */
  rb_define_const(naraku_cProgram, "NFA_STATE_SIZE", SIZET2NUM(sizeof(ink_nfa_state_t)));
  /* :nodoc: */
  rb_define_const(naraku_cProgram, "INSNS", insns_table());
  /* :nodoc: */
  rb_define_const(naraku_cProgram, "NFA_OPS", nfa_ops_table());
  // The kinds of the prefilters (`ink_prefilter_kind_t`).
  /* :nodoc: */
  rb_define_const(naraku_cProgram, "PREFILTER_NONE", UINT2NUM(INK_PREFILTER_NONE));
  /* :nodoc: */
  rb_define_const(naraku_cProgram, "PREFILTER_BEGIN_STRING", UINT2NUM(INK_PREFILTER_BEGIN_STRING));
  /* :nodoc: */
  rb_define_const(naraku_cProgram, "PREFILTER_BEGIN_MATCHING", UINT2NUM(INK_PREFILTER_BEGIN_MATCHING));
  /* :nodoc: */
  rb_define_const(naraku_cProgram, "PREFILTER_LITERAL", UINT2NUM(INK_PREFILTER_LITERAL));
  /* :nodoc: */
  rb_define_const(naraku_cProgram, "PREFILTER_SETS", UINT2NUM(INK_PREFILTER_SETS));
  /* :nodoc: */
  rb_define_const(naraku_cProgram, "PREFILTER_LITERALS", UINT2NUM(INK_PREFILTER_LITERALS));
  // The flags of the prefilters (`ink_prefilter_flag_t`), and no bound.
  /* :nodoc: */
  rb_define_const(naraku_cProgram, "PREFILTER_HEAD", UINT2NUM(INK_PREFILTER_HEAD));
  /* :nodoc: */
  rb_define_const(naraku_cProgram, "PREFILTER_LINE_HEAD", UINT2NUM(INK_PREFILTER_LINE_HEAD));
  /* :nodoc: */
  rb_define_const(naraku_cProgram, "PREFILTER_NEXT_LINE", UINT2NUM(INK_PREFILTER_NEXT_LINE));
  /* :nodoc: */
  rb_define_const(naraku_cProgram, "PREFILTER_ONCE", UINT2NUM(INK_PREFILTER_ONCE));
  /* :nodoc: */
  rb_define_const(naraku_cProgram, "PREFILTER_LOOP_BEFORE_NEEDLE", UINT2NUM(INK_PREFILTER_LOOP_BEFORE_NEEDLE));
  /* :nodoc: */
  rb_define_const(naraku_cProgram, "PREFILTER_NO_BOUND", UINT2NUM(INK_PREFILTER_NO_BOUND));
}
