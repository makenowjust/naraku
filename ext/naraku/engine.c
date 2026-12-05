#include "naraku_ext.h"

#include <naraku/internal/engine.h>

// ============================================================================
//
// `Naraku::Program`: a program of the matching (naraku/internal/engine.h),
// which the compiler in Ruby (`lib/naraku/compiler.rb`) assembles.
//
// ============================================================================

static VALUE naraku_cProgram;

typedef struct {
  ink_program_t* prog;
  ink_matching_state_t* state;
  VALUE enc;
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

// The limit of the steps of a search by a program.
#define STEP_LIMIT ((size_t)100000000)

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
// prefilter, nfa)`: `insns` is the opcodes and the three operands of each
// instruction in a row, `strs` the strings
// (Strings), `fold_strs` the codes of the strings after the case folding
// (Arrays), `folds` the case foldings (`[charset mode, mode, locale]`, as the
// values of the C API), `sets` the ranges of each set (`[first, last, first,
// last, ...]`), `group_lists` the numbers of the groups of each list
// (Arrays), `repeats` the lower and the upper bounds of each repetition and
// whether its iterations are checked for emptiness, in a row (`nil` for no
// upper bound), `memo` the memo locations: `[locations, deps, keeps,
// backward]`, the instruction, the first dependency, the number of the
// dependencies, the end of the lookaround (`nil` for none) and whether the
// groups set are recorded of each location in a row, the kind, the index
// and the radix of each dependency in a row, whether the memo table is
// kept, and whether a location is in a lookbehind, and `prefilter` the
// fields of the prefilter (`ink_prefilter_t`) in turn: `[kind, str, offset,
// offset2, min_distance, max_distance, flags, head, min_len, max_to_end]`,
// and `nfa` the NFA, the
// reverse NFA and their alphabet, or `nil` for none: `[states, start,
// search_start, reverse_states, reverse_start, alphabet]`, each state the
// kind, the argument, the next state and the other one in a row (no reverse
// states for none), and the alphabet `[num_classes, invalid, end,
// final_newline, ranges]` (the first and the last codes and the class of
// each range in a row), or `nil` for none.
static VALUE program_initialize(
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
  VALUE nfa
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
  if (RARRAY_LEN(memo) != 4) {
    rb_raise(rb_eArgError, "the memo locations are [locations, deps, keeps, backward]");
  }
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
    .memo_keeps = RTEST(RARRAY_AREF(memo, 2)),
    .memo_backward = RTEST(RARRAY_AREF(memo, 3)),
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
  RB_GC_GUARD(strs);
  RB_GC_GUARD(ranges_strs);
  if (err != NK_SUCCESS) {
    naraku_raise_error(err);
  }
  ink_matching_state_t* state;
  err = ink_matching_state_new(&state);
  if (err != NK_SUCCESS) {
    ink_program_free(prog);
    naraku_raise_error(err);
  }
  // A matching that does not end (a bug, or a pattern whose loop never ends)
  // stops with an error: the stacks have their limit by default.
  nk_pattern_limits_t limits = nk_pattern_limits_default();
  limits.max_match_steps = STEP_LIMIT;
  ink_matching_state_set_limits(state, &limits);
  data->prog = prog;
  data->state = state;
  RB_OBJ_WRITE(self, &data->enc, enc);
  return self;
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

// The match as `[[begin, end, begin, end or nil, ...], tried_at]`, or nil.
static VALUE run_matching(VALUE self, matching_fn fn, VALUE string, VALUE pos, VALUE begin_of_matching) {
  program_t* data = program_get(self);
  StringValue(string);
  size_t n = 2 * (ink_program_num_captures(data->prog) + 1);
  VALUE buf_v;
  size_t* captures = ALLOCV_N(size_t, buf_v, n);
  ink_match_t match = {.captures = captures, .tried_at = 0};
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

// `Naraku::Program#dfa_cache_size = bytes`: the limit of the memory of the
// states of each DFA (`max_dfa_cache_size`, for the tests).
/* :nodoc: */
static VALUE program_set_dfa_cache_size(VALUE self, VALUE bytes) {
  nk_pattern_limits_t limits = nk_pattern_limits_default();
  limits.max_match_steps = STEP_LIMIT;
  limits.max_dfa_cache_size = NUM2SIZET(bytes);
  ink_matching_state_set_limits(program_get(self)->state, &limits);
  return bytes;
}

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
  rb_define_method(naraku_cProgram, "initialize", program_initialize, 15);
  rb_define_method(naraku_cProgram, "memo_mode=", program_set_memo_mode, 1);
  rb_define_method(naraku_cProgram, "search", program_search, 3);
  rb_define_method(naraku_cProgram, "search_again", program_search_again, 3);
  rb_define_method(naraku_cProgram, "match_at", program_match_at, 3);
  rb_define_method(naraku_cProgram, "engine=", program_set_engine, 1);
  rb_define_method(naraku_cProgram, "dfa_cache_size=", program_set_dfa_cache_size, 1);
  rb_define_method(naraku_cProgram, "nfa?", program_nfa_p, 0);
  rb_define_method(naraku_cProgram, "dfa?", program_dfa_p, 0);
  rb_define_method(naraku_cProgram, "num_captures", program_num_captures, 0);
  rb_define_method(naraku_cProgram, "linear_time?", program_linear_time_p, 0);
  rb_define_method(naraku_cProgram, "memo_countdown_keys", program_memo_countdown_keys, 0);
  rb_define_method(naraku_cProgram, "memo_keys", program_memo_keys, 0);
  rb_define_method(naraku_cProgram, "memo_all_keys", program_memo_all_keys, 0);
  rb_define_method(naraku_cProgram, "memo_visits", program_memo_visits, 0);
  rb_define_method(naraku_cProgram, "encoding", program_encoding, 0);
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
