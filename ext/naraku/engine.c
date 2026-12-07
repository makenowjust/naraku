#include "naraku_ext.h"

#include <naraku/internal/engine.h>

// ============================================================================
//
// `Naraku::Internal`: the matching (`naraku/internal/engine.h`).
//
// ============================================================================

#define SET(h, key, value) rb_hash_aset((h), ID2SYM(rb_intern(key)), (value))

// ----------------------------------------------------------------------------
// `Naraku::Internal::Program`: an `ink_program_t`
// ----------------------------------------------------------------------------

typedef struct {
  // `NULL` until the program is made (`program_new`, or the compiler).
  ink_program_t* prog;
} program_data_t;

static void program_data_free(void* ptr) {
  program_data_t* data = (program_data_t*)ptr;
  ink_program_free(data->prog);
  xfree(data);
}

static const rb_data_type_t program_type = {
  .wrap_struct_name = "Naraku::Internal::Program",
  .function = {.dmark = NULL, .dfree = program_data_free, .dsize = NULL},
  .flags = RUBY_TYPED_FREE_IMMEDIATELY,
};

static VALUE program_alloc(VALUE klass) {
  program_data_t* data;
  VALUE obj = TypedData_Make_Struct(klass, program_data_t, &program_type, data);
  data->prog = NULL;
  return obj;
}

// The program of a `Naraku::Internal::Program` that is made.
static const ink_program_t* program_get(VALUE obj) {
  program_data_t* data = (program_data_t*)rb_check_typeddata(obj, &program_type);
  if (data->prog == NULL) {
    rb_raise(rb_eArgError, "the program is not made");
  }
  return data->prog;
}

void naraku_internal_program_set(VALUE program, ink_program_t* prog) {
  program_data_t* data = (program_data_t*)rb_check_typeddata(program, &program_type);
  if (data->prog != NULL) {
    ink_program_free(prog);
    rb_raise(rb_eArgError, "the program is already made");
  }
  data->prog = prog;
}

// ----------------------------------------------------------------------------
// `Naraku::Internal::MatchingState`: an `ink_matching_state_t`
// ----------------------------------------------------------------------------

// A matching state, with the limits and the options of its matchings that it
// points to, the clock and the interrupt check (callables, or `nil`), and the
// exception that one of them raised in a matching (`Qnil` for none), which
// stops it.
typedef struct {
  ink_matching_state_t* state;
  nk_match_limits_t limits;
  nk_match_options_t options;
  VALUE clock;
  VALUE interrupt_check;
  VALUE raised;
  // What the clock and the interrupt check returned at their last calls.
  uint64_t now;
  bool interrupted;
} matching_state_data_t;

static void matching_state_data_mark(void* ptr) {
  matching_state_data_t* data = (matching_state_data_t*)ptr;
  rb_gc_mark(data->clock);
  rb_gc_mark(data->interrupt_check);
  rb_gc_mark(data->raised);
}

static void matching_state_data_free(void* ptr) {
  matching_state_data_t* data = (matching_state_data_t*)ptr;
  ink_matching_state_free(data->state);
  xfree(data);
}

static const rb_data_type_t matching_state_type = {
  .wrap_struct_name = "Naraku::Internal::MatchingState",
  .function = {.dmark = matching_state_data_mark, .dfree = matching_state_data_free, .dsize = NULL},
  .flags = RUBY_TYPED_FREE_IMMEDIATELY,
};

static VALUE c_cMatchingState;

// The state of a `Naraku::Internal::MatchingState` that `matching_state_new`
// made.
static matching_state_data_t* matching_state_get(VALUE obj) {
  matching_state_data_t* data = (matching_state_data_t*)rb_check_typeddata(obj, &matching_state_type);
  if (data->state == NULL) {
    rb_raise(rb_eArgError, "the matching state is not made");
  }
  return data;
}

// The calls of the clock and of the interrupt check, which keep what they
// return.
static VALUE call_clock(VALUE arg) {
  matching_state_data_t* data = (matching_state_data_t*)arg;
  data->now = NUM2ULL(rb_funcall(data->clock, rb_intern("call"), 0));
  return Qnil;
}

static VALUE call_interrupt_check(VALUE arg) {
  matching_state_data_t* data = (matching_state_data_t*)arg;
  data->interrupted = RTEST(rb_funcall(data->interrupt_check, rb_intern("call"), 0));
  return Qnil;
}

// Calls `call` of the state, and keeps the exception that it raises.
static bool call_protected(matching_state_data_t* data, VALUE (*call)(VALUE)) {
  int tag = 0;
  rb_protect(call, (VALUE)data, &tag);
  if (tag != 0) {
    data->raised = rb_errinfo();
    rb_set_errinfo(Qnil);
    return false;
  }
  return true;
}

// The clock of the matchings, which calls the clock of the state. After an
// exception, the time is 0 and then the largest one, so that the matching
// stops at its timeout soon.
static uint64_t clock_of_state(void* user_data) {
  matching_state_data_t* data = (matching_state_data_t*)user_data;
  if (!NIL_P(data->raised)) {
    return UINT64_MAX;
  }
  return call_protected(data, call_clock) ? data->now : 0;
}

// The interrupt check of the matchings, which calls the interrupt check of
// the state; an exception stops the matching.
static bool interrupt_check_of_state(void* user_data) {
  matching_state_data_t* data = (matching_state_data_t*)user_data;
  if (!NIL_P(data->raised)) {
    return true;
  }
  return !call_protected(data, call_interrupt_check) || data->interrupted;
}

// ----------------------------------------------------------------------------
// The description of a program
// ----------------------------------------------------------------------------

static uint32_t u32_of(VALUE v) {
  unsigned long long n = NUM2ULL(v);
  if (n > UINT32_MAX) {
    rb_raise(rb_eRangeError, "not a 32-bit unsigned integer: %llu", n);
  }
  return (uint32_t)n;
}

// An Array of `count` values in a row each.
static long rows_of(VALUE ary, long count, const char* name) {
  Check_Type(ary, T_ARRAY);
  if (RARRAY_LEN(ary) % count != 0) {
    rb_raise(rb_eArgError, "%s are cut", name);
  }
  return RARRAY_LEN(ary) / count;
}

// The 32-bit integers of an Array, in a String of the bytes that `keep`
// keeps alive.
static const uint32_t* u32s_of(VALUE ary, VALUE keep) {
  Check_Type(ary, T_ARRAY);
  VALUE buf = rb_str_new(NULL, (long)((size_t)RARRAY_LEN(ary) * sizeof(uint32_t)));
  rb_ary_push(keep, buf);
  uint32_t* values = (uint32_t*)(void*)RSTRING_PTR(buf);
  for (long i = 0; i < RARRAY_LEN(ary); i++) {
    values[i] = u32_of(RARRAY_AREF(ary, i));
  }
  return values;
}

// Room for `n` structs of `size` bytes in a String that `keep` keeps alive.
static void* room_of(size_t n, size_t size, VALUE keep) {
  VALUE buf = rb_str_new(NULL, (long)(n > 0 ? n * size : 1));
  rb_ary_push(keep, buf);
  memset(RSTRING_PTR(buf), 0, n > 0 ? n * size : 1);
  return RSTRING_PTR(buf);
}

// An `ink_nfa_t`, `{states:, start:, search_start:}`, its states in a row.
static ink_nfa_t nfa_get(VALUE value, VALUE keep) {
  VALUE hash = naraku_c_struct(value, 3);
  VALUE states = NARAKU_C_FIELD(hash, "states");
  long n = rows_of(states, 3, "the states of an NFA");
  ink_nfa_state_t* buf = room_of((size_t)n, sizeof(ink_nfa_state_t), keep);
  for (long i = 0; i < n; i++) {
    buf[i].op = u32_of(RARRAY_AREF(states, 3 * i));
    buf[i].arg = u32_of(RARRAY_AREF(states, 3 * i + 1));
    buf[i].next = u32_of(RARRAY_AREF(states, 3 * i + 2));
  }
  ink_nfa_t nfa = {
    .states = buf,
    .num_states = (size_t)n,
    .start = u32_of(NARAKU_C_FIELD(hash, "start")),
    .search_start = u32_of(NARAKU_C_FIELD(hash, "search_start")),
  };
  return nfa;
}

static VALUE nfa_new(const ink_nfa_t* nfa) {
  VALUE states = rb_ary_new_capa((long)(3 * nfa->num_states));
  for (size_t i = 0; i < nfa->num_states; i++) {
    rb_ary_push(states, UINT2NUM(nfa->states[i].op));
    rb_ary_push(states, UINT2NUM(nfa->states[i].arg));
    rb_ary_push(states, UINT2NUM(nfa->states[i].next));
  }
  VALUE h = rb_hash_new();
  SET(h, "states", states);
  SET(h, "start", UINT2NUM(nfa->start));
  SET(h, "search_start", UINT2NUM(nfa->search_start));
  return h;
}

// An `ink_alphabet_t`, `{num_classes:, invalid:, end:, final_newline:,
// ranges:}`, its ranges in a row.
static ink_alphabet_t alphabet_get(VALUE value, VALUE keep) {
  VALUE hash = naraku_c_struct(value, 5);
  VALUE ranges = NARAKU_C_FIELD(hash, "ranges");
  long n = rows_of(ranges, 2, "the ranges of an alphabet");
  ink_alphabet_t alphabet = {
    .num_classes = u32_of(NARAKU_C_FIELD(hash, "num_classes")),
    .invalid = u32_of(NARAKU_C_FIELD(hash, "invalid")),
    .end = u32_of(NARAKU_C_FIELD(hash, "end")),
    .final_newline = u32_of(NARAKU_C_FIELD(hash, "final_newline")),
    .ranges = u32s_of(ranges, keep),
    .num_ranges = (size_t)n,
  };
  return alphabet;
}

static VALUE alphabet_new(const ink_alphabet_t* alphabet) {
  VALUE ranges = rb_ary_new_capa((long)(2 * alphabet->num_ranges));
  for (size_t i = 0; i < 2 * alphabet->num_ranges; i++) {
    rb_ary_push(ranges, UINT2NUM(alphabet->ranges[i]));
  }
  VALUE h = rb_hash_new();
  SET(h, "num_classes", UINT2NUM(alphabet->num_classes));
  SET(h, "invalid", UINT2NUM(alphabet->invalid));
  SET(h, "end", UINT2NUM(alphabet->end));
  SET(h, "final_newline", UINT2NUM(alphabet->final_newline));
  SET(h, "ranges", ranges);
  return h;
}

// The fields of an `ink_prefilter_t`, by their names.
#define PREFILTER_FIELDS(X) \
  X(str)                    \
  X(offset)                 \
  X(offset2)                \
  X(min_distance)           \
  X(max_distance)           \
  X(flags)                  \
  X(head)                   \
  X(min_len)                \
  X(max_to_end)

static ink_prefilter_t prefilter_get(VALUE value) {
  VALUE hash = naraku_c_struct(value, 10);
  ink_prefilter_t prefilter = {.kind = (ink_prefilter_kind_t)u32_of(NARAKU_C_FIELD(hash, "kind"))};
#define GET_FIELD(name) prefilter.name = u32_of(NARAKU_C_FIELD(hash, #name));
  PREFILTER_FIELDS(GET_FIELD)
#undef GET_FIELD
  return prefilter;
}

static VALUE prefilter_new(const ink_prefilter_t* prefilter) {
  VALUE h = rb_hash_new();
  SET(h, "kind", UINT2NUM(prefilter->kind));
#define PUT_FIELD(name) SET(h, #name, UINT2NUM(prefilter->name));
  PREFILTER_FIELDS(PUT_FIELD)
#undef PUT_FIELD
  return h;
}

// A struct of the description, whose Strings `keep` keeps alive.
static ink_program_desc_t
program_desc_get(VALUE value, VALUE keep, nk_match_limits_t* limits, nk_match_options_t* options) {
  VALUE hash = naraku_c_struct(value, 26);
  ink_program_desc_t desc = {0};

  // The opcode and the three operands of each instruction, in its units.
  VALUE insns = NARAKU_C_FIELD(hash, "insns");
  long num_insns = rows_of(insns, 4, "the instructions");
  for (long i = 0; i < num_insns; i++) {
    size_t units = ink_insn_units(u32_of(RARRAY_AREF(insns, 4 * i)));
    if (units == 0) {
      rb_raise(rb_eArgError, "invalid opcode");
    }
    desc.num_insns += units;
  }
  ink_insn_t* insn_buf = room_of(desc.num_insns, sizeof(ink_insn_t), keep);
  ink_insn_t* unit = insn_buf;
  for (long i = 0; i < num_insns; i++) {
    uint32_t op = u32_of(RARRAY_AREF(insns, 4 * i));
    uint32_t operands[3];
    for (long j = 0; j < 3; j++) {
      operands[j] = u32_of(RARRAY_AREF(insns, 4 * i + 1 + j));
    }
    if (!ink_insn_encode(op, operands, unit)) {
      rb_raise(rb_eArgError, "an operand of an instruction does not fit its slot");
    }
    unit += ink_insn_units(op);
  }
  desc.insns = insn_buf;

  VALUE strs = NARAKU_C_FIELD(hash, "strs");
  desc.num_strs = (size_t)rows_of(strs, 1, "the strings");
  ink_bytes_t* str_buf = room_of(desc.num_strs, sizeof(ink_bytes_t), keep);
  for (size_t i = 0; i < desc.num_strs; i++) {
    VALUE str = RARRAY_AREF(strs, (long)i);
    StringValue(str);
    // A copy, which `keep` keeps alive.
    str = rb_str_new(RSTRING_PTR(str), RSTRING_LEN(str));
    rb_ary_push(keep, str);
    str_buf[i].bytes = NARAKU_BYTES_PTR(str);
    str_buf[i].len = NARAKU_BYTES_LEN(str);
  }
  desc.strs = str_buf;

  VALUE fold_strs = NARAKU_C_FIELD(hash, "fold_strs");
  desc.num_fold_strs = (size_t)rows_of(fold_strs, 1, "the folded strings");
  ink_codes_t* fold_str_buf = room_of(desc.num_fold_strs, sizeof(ink_codes_t), keep);
  for (size_t i = 0; i < desc.num_fold_strs; i++) {
    VALUE codes = RARRAY_AREF(fold_strs, (long)i);
    fold_str_buf[i].codes = u32s_of(codes, keep);
    fold_str_buf[i].len = (size_t)RARRAY_LEN(codes);
  }
  desc.fold_strs = fold_str_buf;

  VALUE folds = NARAKU_C_FIELD(hash, "folds");
  desc.num_folds = (size_t)rows_of(folds, 3, "the case foldings");
  ink_fold_t* fold_buf = room_of(desc.num_folds, sizeof(ink_fold_t), keep);
  for (size_t i = 0; i < desc.num_folds; i++) {
    fold_buf[i].mode = (nk_charset_mode_t)u32_of(RARRAY_AREF(folds, (long)(3 * i)));
    fold_buf[i].case_fold.kind = (nk_case_fold_kind_t)u32_of(RARRAY_AREF(folds, (long)(3 * i + 1)));
    fold_buf[i].case_fold.locale = (nk_case_fold_locale_t)u32_of(RARRAY_AREF(folds, (long)(3 * i + 2)));
  }
  desc.folds = fold_buf;

  VALUE sets = NARAKU_C_FIELD(hash, "sets");
  desc.num_sets = (size_t)rows_of(sets, 1, "the sets");
  ink_code_set_t* set_buf = room_of(desc.num_sets, sizeof(ink_code_set_t), keep);
  for (size_t i = 0; i < desc.num_sets; i++) {
    VALUE ranges = RARRAY_AREF(sets, (long)i);
    set_buf[i].num_ranges = (size_t)rows_of(ranges, 2, "the ranges of a set");
    set_buf[i].ranges = u32s_of(ranges, keep);
  }
  desc.sets = set_buf;

  VALUE group_lists = NARAKU_C_FIELD(hash, "group_lists");
  desc.num_group_lists = (size_t)rows_of(group_lists, 1, "the lists of groups");
  ink_groups_t* group_list_buf = room_of(desc.num_group_lists, sizeof(ink_groups_t), keep);
  for (size_t i = 0; i < desc.num_group_lists; i++) {
    VALUE nums = RARRAY_AREF(group_lists, (long)i);
    group_list_buf[i].nums = u32s_of(nums, keep);
    group_list_buf[i].len = (size_t)RARRAY_LEN(nums);
  }
  desc.group_lists = group_list_buf;

  VALUE repeats = NARAKU_C_FIELD(hash, "repeats");
  desc.num_repeats = (size_t)rows_of(repeats, 4, "the repetitions");
  ink_repeat_t* repeat_buf = room_of(desc.num_repeats, sizeof(ink_repeat_t), keep);
  for (size_t i = 0; i < desc.num_repeats; i++) {
    repeat_buf[i].min = u32_of(RARRAY_AREF(repeats, (long)(4 * i)));
    VALUE max = RARRAY_AREF(repeats, (long)(4 * i + 1));
    repeat_buf[i].max = NIL_P(max) ? INK_REPEAT_INFINITE : u32_of(max);
    repeat_buf[i].checks_empty = RTEST(RARRAY_AREF(repeats, (long)(4 * i + 2)));
    repeat_buf[i].exit = u32_of(RARRAY_AREF(repeats, (long)(4 * i + 3)));
  }
  desc.repeats = repeat_buf;

  desc.num_atomics = NUM2SIZET(NARAKU_C_FIELD(hash, "num_atomics"));
  desc.num_looks = NUM2SIZET(NARAKU_C_FIELD(hash, "num_looks"));
  desc.num_shortest_matches = NUM2SIZET(NARAKU_C_FIELD(hash, "num_shortest_matches"));
  desc.num_captures = NUM2SIZET(NARAKU_C_FIELD(hash, "num_captures"));

  VALUE memo_locations = NARAKU_C_FIELD(hash, "memo_locations");
  desc.num_memo_locations = (size_t)rows_of(memo_locations, 4, "the memo locations");
  ink_memo_location_t* memo_location_buf = room_of(desc.num_memo_locations, sizeof(ink_memo_location_t), keep);
  for (size_t i = 0; i < desc.num_memo_locations; i++) {
    memo_location_buf[i].dep_begin = u32_of(RARRAY_AREF(memo_locations, (long)(4 * i)));
    memo_location_buf[i].num_deps = u32_of(RARRAY_AREF(memo_locations, (long)(4 * i + 1)));
    VALUE look_end = RARRAY_AREF(memo_locations, (long)(4 * i + 2));
    memo_location_buf[i].look_end = NIL_P(look_end) ? INK_NO_MEMO : u32_of(look_end);
    memo_location_buf[i].look_captures = RTEST(RARRAY_AREF(memo_locations, (long)(4 * i + 3)));
  }
  desc.memo_locations = memo_location_buf;

  VALUE memo_deps = NARAKU_C_FIELD(hash, "memo_deps");
  desc.num_memo_deps = (size_t)rows_of(memo_deps, 3, "the dependencies of the memo locations");
  ink_memo_dep_t* memo_dep_buf = room_of(desc.num_memo_deps, sizeof(ink_memo_dep_t), keep);
  for (size_t i = 0; i < desc.num_memo_deps; i++) {
    memo_dep_buf[i].kind = u32_of(RARRAY_AREF(memo_deps, (long)(3 * i)));
    memo_dep_buf[i].index = u32_of(RARRAY_AREF(memo_deps, (long)(3 * i + 1)));
    memo_dep_buf[i].radix = u32_of(RARRAY_AREF(memo_deps, (long)(3 * i + 2)));
  }
  desc.memo_deps = memo_dep_buf;

  desc.memo_linear = RTEST(NARAKU_C_FIELD(hash, "memo_linear"));
  desc.memo_backward = RTEST(NARAKU_C_FIELD(hash, "memo_backward"));
  desc.no_backtrack = RTEST(NARAKU_C_FIELD(hash, "no_backtrack"));
  desc.prefilter = prefilter_get(NARAKU_C_FIELD(hash, "prefilter"));
  desc.nfa = nfa_get(NARAKU_C_FIELD(hash, "nfa"), keep);
  desc.reverse_nfa = nfa_get(NARAKU_C_FIELD(hash, "reverse_nfa"), keep);
  desc.alphabet = alphabet_get(NARAKU_C_FIELD(hash, "alphabet"), keep);

  VALUE absences = NARAKU_C_FIELD(hash, "absences");
  if (!NIL_P(absences)) {
    long n = rows_of(absences, 3, "the absence operators");
    if ((size_t)n != desc.num_shortest_matches) {
      rb_raise(rb_eArgError, "an absence operator is not of a shortest match");
    }
    ink_absence_t* absence_buf = room_of((size_t)n, sizeof(ink_absence_t), keep);
    for (long i = 0; i < n; i++) {
      absence_buf[i].flags = u32_of(RARRAY_AREF(absences, 3 * i));
      absence_buf[i].search = u32_of(RARRAY_AREF(absences, 3 * i + 1));
      absence_buf[i].start = u32_of(RARRAY_AREF(absences, 3 * i + 2));
    }
    desc.absences = absence_buf;
  }
  desc.absences_nfa = nfa_get(NARAKU_C_FIELD(hash, "absences_nfa"), keep);
  desc.absences_reverse_nfa = nfa_get(NARAKU_C_FIELD(hash, "absences_reverse_nfa"), keep);
  desc.absences_alphabet = alphabet_get(NARAKU_C_FIELD(hash, "absences_alphabet"), keep);

  VALUE match_limits = NARAKU_C_FIELD(hash, "match_limits");
  if (!NIL_P(match_limits)) {
    *limits = naraku_c_match_limits_get(match_limits);
    desc.match_limits = limits;
  }
  VALUE match_options = NARAKU_C_FIELD(hash, "match_options");
  if (!NIL_P(match_options)) {
    *options = naraku_c_match_options_get(match_options);
    desc.match_options = options;
  }
  return desc;
}

VALUE naraku_internal_program_desc_new(const ink_program_desc_t* desc) {
  // The opcode and the three operands of each instruction (0 for those it
  // does not have).
  VALUE insns = rb_ary_new();
  for (size_t pc = 0; pc < desc->num_insns; pc += ink_insn_units(ink_insn_op(&desc->insns[pc]))) {
    uint32_t op = ink_insn_op(&desc->insns[pc]);
    rb_ary_push(insns, UINT2NUM(op));
    for (size_t j = 0; j < 3; j++) {
      rb_ary_push(insns, UINT2NUM(ink_insn_operand(&desc->insns[pc], j)));
    }
  }
  VALUE strs = rb_ary_new_capa((long)desc->num_strs);
  for (size_t i = 0; i < desc->num_strs; i++) {
    rb_ary_push(strs, rb_str_new((const char*)desc->strs[i].bytes, (long)desc->strs[i].len));
  }
  VALUE fold_strs = rb_ary_new_capa((long)desc->num_fold_strs);
  for (size_t i = 0; i < desc->num_fold_strs; i++) {
    rb_ary_push(fold_strs, naraku_c_codes_new(desc->fold_strs[i].codes, desc->fold_strs[i].len));
  }
  VALUE folds = rb_ary_new_capa((long)(3 * desc->num_folds));
  for (size_t i = 0; i < desc->num_folds; i++) {
    rb_ary_push(folds, INT2NUM(desc->folds[i].mode));
    rb_ary_push(folds, INT2NUM(desc->folds[i].case_fold.kind));
    rb_ary_push(folds, INT2NUM(desc->folds[i].case_fold.locale));
  }
  VALUE sets = rb_ary_new_capa((long)desc->num_sets);
  for (size_t i = 0; i < desc->num_sets; i++) {
    rb_ary_push(sets, naraku_c_codes_new(desc->sets[i].ranges, 2 * desc->sets[i].num_ranges));
  }
  VALUE group_lists = rb_ary_new_capa((long)desc->num_group_lists);
  for (size_t i = 0; i < desc->num_group_lists; i++) {
    rb_ary_push(group_lists, naraku_c_codes_new(desc->group_lists[i].nums, desc->group_lists[i].len));
  }
  VALUE repeats = rb_ary_new_capa((long)(4 * desc->num_repeats));
  for (size_t i = 0; i < desc->num_repeats; i++) {
    const ink_repeat_t* repeat = &desc->repeats[i];
    rb_ary_push(repeats, UINT2NUM(repeat->min));
    rb_ary_push(repeats, repeat->max == INK_REPEAT_INFINITE ? Qnil : ULL2NUM(repeat->max));
    rb_ary_push(repeats, NK_RBOOL(repeat->checks_empty));
    rb_ary_push(repeats, UINT2NUM(repeat->exit));
  }
  VALUE memo_locations = rb_ary_new_capa((long)(4 * desc->num_memo_locations));
  for (size_t i = 0; i < desc->num_memo_locations; i++) {
    const ink_memo_location_t* location = &desc->memo_locations[i];
    rb_ary_push(memo_locations, UINT2NUM(location->dep_begin));
    rb_ary_push(memo_locations, UINT2NUM(location->num_deps));
    rb_ary_push(memo_locations, location->look_end == INK_NO_MEMO ? Qnil : UINT2NUM(location->look_end));
    rb_ary_push(memo_locations, NK_RBOOL(location->look_captures));
  }
  VALUE memo_deps = rb_ary_new_capa((long)(3 * desc->num_memo_deps));
  for (size_t i = 0; i < desc->num_memo_deps; i++) {
    rb_ary_push(memo_deps, UINT2NUM(desc->memo_deps[i].kind));
    rb_ary_push(memo_deps, UINT2NUM(desc->memo_deps[i].index));
    rb_ary_push(memo_deps, UINT2NUM(desc->memo_deps[i].radix));
  }
  VALUE absences = Qnil;
  if (desc->absences != NULL) {
    absences = rb_ary_new_capa((long)(3 * desc->num_shortest_matches));
    for (size_t i = 0; i < desc->num_shortest_matches; i++) {
      rb_ary_push(absences, UINT2NUM(desc->absences[i].flags));
      rb_ary_push(absences, UINT2NUM(desc->absences[i].search));
      rb_ary_push(absences, UINT2NUM(desc->absences[i].start));
    }
  }
  VALUE h = rb_hash_new();
  SET(h, "insns", insns);
  SET(h, "strs", strs);
  SET(h, "fold_strs", fold_strs);
  SET(h, "folds", folds);
  SET(h, "sets", sets);
  SET(h, "group_lists", group_lists);
  SET(h, "repeats", repeats);
  SET(h, "num_atomics", SIZET2NUM(desc->num_atomics));
  SET(h, "num_looks", SIZET2NUM(desc->num_looks));
  SET(h, "num_shortest_matches", SIZET2NUM(desc->num_shortest_matches));
  SET(h, "num_captures", SIZET2NUM(desc->num_captures));
  SET(h, "memo_locations", memo_locations);
  SET(h, "memo_deps", memo_deps);
  SET(h, "memo_linear", NK_RBOOL(desc->memo_linear));
  SET(h, "memo_backward", NK_RBOOL(desc->memo_backward));
  SET(h, "no_backtrack", NK_RBOOL(desc->no_backtrack));
  SET(h, "prefilter", prefilter_new(&desc->prefilter));
  SET(h, "nfa", nfa_new(&desc->nfa));
  SET(h, "reverse_nfa", nfa_new(&desc->reverse_nfa));
  SET(h, "alphabet", alphabet_new(&desc->alphabet));
  SET(h, "absences", absences);
  SET(h, "absences_nfa", nfa_new(&desc->absences_nfa));
  SET(h, "absences_reverse_nfa", nfa_new(&desc->absences_reverse_nfa));
  SET(h, "absences_alphabet", alphabet_new(&desc->absences_alphabet));
  SET(h, "match_limits", desc->match_limits != NULL ? naraku_c_match_limits_new(desc->match_limits) : Qnil);
  SET(h, "match_options", desc->match_options != NULL ? naraku_c_match_options_new(desc->match_options) : Qnil);
  return h;
}

// ----------------------------------------------------------------------------
// The programs
// ----------------------------------------------------------------------------

/*
 * call-seq:
 *   program_new(enc, desc, program) -> nil
 *
 * `ink_program_new`: makes `program` (`out`: a `Naraku::Internal::Program`, as
 * `allocate` makes it) the program of `desc` for the encoding `enc`. `desc` is
 * an `ink_program_desc_t`, a Hash by the names of all its fields, whose arrays
 * of structs are the values of their fields in a row: `insns`, the opcode and
 * the three operands of each instruction; `folds`, the charset mode, the mode
 * and the locale of each case folding; `repeats`, the lower and the upper
 * bounds of each repetition (`nil` for `INK_REPEAT_INFINITE`) and
 * `checks_empty`; `memo_locations`, the fields of each memo location
 * (`look_end` `nil` for `INK_NO_MEMO`); `memo_deps`, the kind, the index and
 * the radix of each dependency; and `absences`, the fields of each absence
 * operator (`nil` for `NULL`). A set (of `sets`) is its ranges in a row, and
 * the strings (`strs`), the folded strings (`fold_strs`) and the lists of
 * groups (`group_lists`) are Strings and Arrays. `prefilter` is an
 * `ink_prefilter_t`, an NFA (`nfa`, `reverse_nfa`, `absences_nfa`,
 * `absences_reverse_nfa`) an `ink_nfa_t` `{states:, start:, search_start:}`
 * with its states in a row (the kind, the argument, the next state and the
 * other one of each), an alphabet (`alphabet`, `absences_alphabet`) an
 * `ink_alphabet_t` with its ranges in a row, and `match_limits` and
 * `match_options` an `nk_match_limits_t` and an `nk_match_options_t`, or `nil`
 * for the defaults.
 */
static VALUE c_internal_program_new(VALUE self, VALUE enc, VALUE desc, VALUE program) {
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  program_data_t* data = (program_data_t*)rb_check_typeddata(program, &program_type);
  if (data->prog != NULL) {
    rb_raise(rb_eArgError, "the program is already made");
  }
  VALUE keep = rb_ary_new();
  nk_match_limits_t limits;
  nk_match_options_t options;
  ink_program_desc_t d = program_desc_get(desc, keep, &limits, &options);
  ink_program_t* prog = NULL;
  nk_error_t err = ink_program_new(encoding, &d, &prog);
  RB_GC_GUARD(keep);
  naraku_c_check_error(err);
  data->prog = prog;
  return Qnil;
}

/*
 * call-seq:
 *   program_num_captures(program) -> integer
 *
 * `ink_program_num_captures`: the number of the capture groups of `program`.
 */
static VALUE c_internal_program_num_captures(VALUE self, VALUE program) {
  return SIZET2NUM(ink_program_num_captures(program_get(program)));
}

/*
 * call-seq:
 *   program_linear_time(program) -> true or false
 *
 * `ink_program_linear_time`: whether the compiler memoized the whole
 * `program`, or it does not backtrack.
 */
static VALUE c_internal_program_linear_time(VALUE self, VALUE program) {
  return NK_RBOOL(ink_program_linear_time(program_get(program)));
}

/*
 * call-seq:
 *   program_match_limits(program) -> limits
 *
 * `ink_program_match_limits`: the limits of the matchings that `program`
 * keeps, an `nk_match_limits_t`.
 */
static VALUE c_internal_program_match_limits(VALUE self, VALUE program) {
  return naraku_c_match_limits_new(ink_program_match_limits(program_get(program)));
}

/*
 * call-seq:
 *   program_match_options(program) -> options
 *
 * `ink_program_match_options`: the options of the matchings that `program`
 * keeps, an `nk_match_options_t`.
 */
static VALUE c_internal_program_match_options(VALUE self, VALUE program) {
  return naraku_c_match_options_new(ink_program_match_options(program_get(program)));
}

/*
 * call-seq:
 *   program_has_nfa(program) -> true or false
 *
 * `ink_program_has_nfa`: whether `program` has an NFA, which the Pike VM and
 * the DFA run.
 */
static VALUE c_internal_program_has_nfa(VALUE self, VALUE program) {
  return NK_RBOOL(ink_program_has_nfa(program_get(program)));
}

/*
 * call-seq:
 *   program_has_dfa(program) -> true or false
 *
 * `ink_program_has_dfa`: whether `program` has a DFA of its NFA (an alphabet
 * for it).
 */
static VALUE c_internal_program_has_dfa(VALUE self, VALUE program) {
  return NK_RBOOL(ink_program_has_dfa(program_get(program)));
}

/*
 * call-seq:
 *   program_t(program) -> {repeats:, memo_keys:, memo_all_keys:, memo_countdown_keys:}
 *
 * A part of the fields of the `ink_program_t` of `program`, by their names:
 * `repeats`, the bounds of the repetitions, `[min, max]` each (`max` `nil`
 * for `INK_REPEAT_INFINITE`); `memo_keys`, `memo_all_keys` and
 * `memo_countdown_keys`.
 */
static VALUE c_internal_program_t(VALUE self, VALUE program) {
  const ink_program_t* prog = program_get(program);
  VALUE repeats = rb_ary_new_capa((long)prog->num_repeats);
  for (size_t i = 0; i < prog->num_repeats; i++) {
    const ink_repeat_t* repeat = &prog->repeats[i];
    VALUE max = repeat->max == INK_REPEAT_INFINITE ? Qnil : ULL2NUM(repeat->max);
    rb_ary_push(repeats, rb_assoc_new(UINT2NUM(repeat->min), max));
  }
  VALUE h = rb_hash_new();
  SET(h, "repeats", repeats);
  SET(h, "memo_keys", SIZET2NUM(prog->memo_keys));
  SET(h, "memo_all_keys", SIZET2NUM(prog->memo_all_keys));
  SET(h, "memo_countdown_keys", SIZET2NUM(prog->memo_countdown_keys));
  RB_GC_GUARD(program);
  return h;
}

// ----------------------------------------------------------------------------
// The instructions and the states of an NFA
// ----------------------------------------------------------------------------

/*
 * call-seq:
 *   insn_count -> integer
 *
 * `ink_insn_count`: the number of the instructions of the virtual machine.
 */
static VALUE c_internal_insn_count(VALUE self) {
  return SIZET2NUM(ink_insn_count());
}

// An opcode, below `ink_insn_count()`.
static size_t opcode_of(VALUE op) {
  size_t n = NUM2SIZET(op);
  if (n >= ink_insn_count()) {
    rb_raise(rb_eArgError, "invalid opcode");
  }
  return n;
}

/*
 * call-seq:
 *   insn_name(op) -> string
 *
 * `ink_insn_name`: the name of the instruction of the opcode `op`.
 */
static VALUE c_internal_insn_name(VALUE self, VALUE op) {
  return rb_str_new_cstr(ink_insn_name(opcode_of(op)));
}

/*
 * call-seq:
 *   insn_num_operands(op) -> integer
 *
 * `ink_insn_num_operands`: the number of the operands of the instruction of
 * the opcode `op`.
 */
static VALUE c_internal_insn_num_operands(VALUE self, VALUE op) {
  return SIZET2NUM(ink_insn_num_operands(opcode_of(op)));
}

/*
 * call-seq:
 *   insn_units(op) -> integer
 *
 * `ink_insn_units`: the number of the units of the instructions of the
 * opcode `op`.
 */
static VALUE c_internal_insn_units(VALUE self, VALUE op) {
  return SIZET2NUM(ink_insn_units(opcode_of(op)));
}

/*
 * call-seq:
 *   insn_operand_kind(op, i) -> string
 *
 * `ink_insn_operand_kind`: the kind of the operand `i` of the instruction of
 * the opcode `op`.
 */
static VALUE c_internal_insn_operand_kind(VALUE self, VALUE op, VALUE i) {
  size_t opcode = opcode_of(op);
  size_t index = NUM2SIZET(i);
  if (index >= ink_insn_num_operands(opcode)) {
    rb_raise(rb_eArgError, "invalid operand");
  }
  return rb_str_new_cstr(ink_insn_operand_kind(opcode, index));
}

/*
 * call-seq:
 *   nfa_op_name(op) -> string or nil
 *
 * `ink_nfa_op_name`: the name of the kind `op` of the states of an NFA, or
 * `nil`.
 */
static VALUE c_internal_nfa_op_name(VALUE self, VALUE op) {
  const char* name = ink_nfa_op_name(NUM2SIZET(op));
  return name != NULL ? rb_str_new_cstr(name) : Qnil;
}

// ----------------------------------------------------------------------------
// The matching states
// ----------------------------------------------------------------------------

/*
 * call-seq:
 *   matching_state_new -> state
 *
 * `ink_matching_state_new`: a new matching state (`out`: a
 * `Naraku::Internal::MatchingState`), freed with its object.
 */
static VALUE c_internal_matching_state_new(VALUE self) {
  matching_state_data_t* data;
  VALUE obj = TypedData_Make_Struct(c_cMatchingState, matching_state_data_t, &matching_state_type, data);
  data->clock = Qnil;
  data->interrupt_check = Qnil;
  data->raised = Qnil;
  naraku_c_check_error(ink_matching_state_new(&data->state));
  return obj;
}

/*
 * call-seq:
 *   matching_state_set_match_limits(state, limits) -> nil
 *
 * `ink_matching_state_set_match_limits`: the limits of the matchings by
 * `state`, an `nk_match_limits_t` (which the state keeps), or `nil` for those
 * of the programs.
 */
static VALUE c_internal_matching_state_set_match_limits(VALUE self, VALUE state, VALUE limits) {
  matching_state_data_t* data = matching_state_get(state);
  if (NIL_P(limits)) {
    ink_matching_state_set_match_limits(data->state, NULL);
    return Qnil;
  }
  data->limits = naraku_c_match_limits_get(limits);
  ink_matching_state_set_match_limits(data->state, &data->limits);
  return Qnil;
}

/*
 * call-seq:
 *   matching_state_set_match_options(state, options) -> nil
 *
 * `ink_matching_state_set_match_options`: the options of the matchings by
 * `state`, an `nk_match_options_t` (which the state keeps), or `nil` for
 * those of the programs.
 */
static VALUE c_internal_matching_state_set_match_options(VALUE self, VALUE state, VALUE options) {
  matching_state_data_t* data = matching_state_get(state);
  if (NIL_P(options)) {
    ink_matching_state_set_match_options(data->state, NULL);
    return Qnil;
  }
  data->options = naraku_c_match_options_get(options);
  ink_matching_state_set_match_options(data->state, &data->options);
  return Qnil;
}

/*
 * call-seq:
 *   matching_state_set_clock(state, clock) -> nil
 *
 * `ink_matching_state_set_clock`: the clock of the matchings by `state`, an
 * object whose `call` returns the time in nanoseconds (an Integer), or `nil`
 * for none. An exception that it raises stops the matching, which raises it.
 */
static VALUE c_internal_matching_state_set_clock(VALUE self, VALUE state, VALUE clock) {
  matching_state_data_t* data = matching_state_get(state);
  RB_OBJ_WRITE(state, &data->clock, clock);
  if (NIL_P(clock)) {
    ink_matching_state_set_clock(data->state, NULL, NULL);
  } else {
    ink_matching_state_set_clock(data->state, clock_of_state, data);
  }
  return Qnil;
}

/*
 * call-seq:
 *   matching_state_set_interrupt_check(state, check) -> nil
 *
 * `ink_matching_state_set_interrupt_check`: the interrupt check of the
 * matchings by `state`, an object whose `call` returns whether to stop the
 * matching, or `nil` for none. An exception that it raises stops the
 * matching, which raises it.
 */
static VALUE c_internal_matching_state_set_interrupt_check(VALUE self, VALUE state, VALUE check) {
  matching_state_data_t* data = matching_state_get(state);
  RB_OBJ_WRITE(state, &data->interrupt_check, check);
  if (NIL_P(check)) {
    ink_matching_state_set_interrupt_check(data->state, NULL, NULL);
  } else {
    ink_matching_state_set_interrupt_check(data->state, interrupt_check_of_state, data);
  }
  return Qnil;
}

/*
 * call-seq:
 *   matching_state_set_memo_mode(state, mode) -> nil
 *
 * `ink_matching_state_set_memo_mode`: when the matchings by `state` use the
 * memo table, a `MEMO_*`.
 */
static VALUE c_internal_matching_state_set_memo_mode(VALUE self, VALUE state, VALUE mode) {
  matching_state_data_t* data = matching_state_get(state);
  int m = NUM2INT(mode);
  if (m != INK_MEMO_AUTO && m != INK_MEMO_ALWAYS && m != INK_MEMO_NEVER) {
    rb_raise(rb_eArgError, "invalid memo mode");
  }
  ink_matching_state_set_memo_mode(data->state, (ink_memo_mode_t)m);
  return Qnil;
}

/*
 * call-seq:
 *   matching_state_memo_visits(state) -> integer
 *
 * `ink_matching_state_memo_visits`: the visits of the memo locations by the
 * last search by `state` while it used the memo table, with those of the
 * searches again after it.
 */
static VALUE c_internal_matching_state_memo_visits(VALUE self, VALUE state) {
  return SIZET2NUM(ink_matching_state_memo_visits(matching_state_get(state)->state));
}

/*
 * call-seq:
 *   matching_state_absence_reads(state) -> integer
 *
 * `ink_matching_state_absence_reads`: the bytes that the DFAs of the absence
 * operators read to find the nearest ends of their shortest matches, by the
 * last search by `state` and the searches again after it.
 */
static VALUE c_internal_matching_state_absence_reads(VALUE self, VALUE state) {
  return SIZET2NUM(ink_matching_state_absence_reads(matching_state_get(state)->state));
}

/*
 * call-seq:
 *   matching_state_set_engine(state, engine) -> nil
 *
 * `ink_matching_state_set_engine`: how the matchings by `state` run, an
 * `ENGINE_*`.
 */
static VALUE c_internal_matching_state_set_engine(VALUE self, VALUE state, VALUE engine) {
  matching_state_data_t* data = matching_state_get(state);
  int e = NUM2INT(engine);
  if (e != INK_ENGINE_AUTO && e != INK_ENGINE_BACKTRACK && e != INK_ENGINE_PIKE && e != INK_ENGINE_DFA) {
    rb_raise(rb_eArgError, "invalid engine");
  }
  ink_matching_state_set_engine(data->state, (ink_engine_t)e);
  return Qnil;
}

/*
 * call-seq:
 *   matching_state_engines_used(state) -> integer
 *
 * `ink_matching_state_engines_used`: the engines that ran the last matching
 * by `state`, as the bits `1 << ENGINE_*`.
 */
static VALUE c_internal_matching_state_engines_used(VALUE self, VALUE state) {
  return UINT2NUM(ink_matching_state_engines_used(matching_state_get(state)->state));
}

// ----------------------------------------------------------------------------
// The matchings
// ----------------------------------------------------------------------------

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

// A value of the match that no matching writes, to tell what it wrote.
#define NOT_WRITTEN (SIZE_MAX - 1)

static VALUE written_value(size_t value) {
  return value == NOT_WRITTEN ? Qnil : SIZET2NUM(value);
}

// `[{captures:, tried_at:}, matched]` of a matching.
static VALUE run_matching(matching_fn fn, VALUE program, VALUE state, VALUE str, VALUE pos, VALUE begin_of_matching) {
  const ink_program_t* prog = program_get(program);
  matching_state_data_t* data = matching_state_get(state);
  StringValue(str);
  size_t p = naraku_c_position(str, pos);
  size_t b = NUM2SIZET(begin_of_matching);
  size_t n = 2 * (ink_program_num_captures(prog) + 1);
  VALUE buf_v;
  size_t* captures = ALLOCV_N(size_t, buf_v, n);
  for (size_t i = 0; i < n; i++) {
    captures[i] = NOT_WRITTEN;
  }
  ink_match_t match = {.captures = captures, .tried_at = NOT_WRITTEN};
  bool matched = false;
  data->raised = Qnil;
  nk_error_t err = fn(prog, data->state, NARAKU_BYTES_PTR(str), NARAKU_BYTES_LEN(str), p, b, &match, &matched);
  RB_GC_GUARD(str);
  VALUE values = rb_ary_new_capa((long)n);
  for (size_t i = 0; i < n; i++) {
    rb_ary_push(values, written_value(captures[i]));
  }
  ALLOCV_END(buf_v);
  VALUE raised = data->raised;
  if (!NIL_P(raised)) {
    data->raised = Qnil;
    rb_exc_raise(raised);
  }
  naraku_c_check_error(err);
  VALUE h = rb_hash_new();
  SET(h, "captures", values);
  SET(h, "tried_at", written_value(match.tried_at));
  RB_GC_GUARD(program);
  RB_GC_GUARD(state);
  return rb_ary_new_from_args(2, h, NK_RBOOL(matched));
}

/*
 * call-seq:
 *   search(prog, state, str, start, begin_of_matching) -> [match, matched]
 *
 * `ink_search`: searches the bytes of `str` from the byte `start` to their
 * end by the program `prog` with the matching state `state`, and returns the
 * match (`match`: an `ink_match_t`, `{captures:, tried_at:}`, whose
 * `captures` has `2 * (program_num_captures(prog) + 1)` values; each
 * value that the search did not write is `nil`, and `UNSET` is
 * `INK_UNSET`), and whether it matched (`matched`). An exception of the clock
 * or of the interrupt check of the state is raised.
 */
static VALUE c_internal_search(VALUE self, VALUE prog, VALUE state, VALUE str, VALUE start, VALUE begin_of_matching) {
  return run_matching(ink_search, prog, state, str, start, begin_of_matching);
}

/*
 * call-seq:
 *   search_again(prog, state, str, start, begin_of_matching) -> [match, matched]
 *
 * `ink_search_again`: `search` on the same string (unchanged) as the last
 * search by `state` with `prog`, keeping the records of its memo table.
 */
static VALUE
c_internal_search_again(VALUE self, VALUE prog, VALUE state, VALUE str, VALUE start, VALUE begin_of_matching) {
  return run_matching(ink_search_again, prog, state, str, start, begin_of_matching);
}

/*
 * call-seq:
 *   match_at(prog, state, str, pos, begin_of_matching) -> [match, matched]
 *
 * `ink_match_at`: `search` only from the byte `pos`.
 */
static VALUE c_internal_match_at(VALUE self, VALUE prog, VALUE state, VALUE str, VALUE pos, VALUE begin_of_matching) {
  return run_matching(ink_match_at, prog, state, str, pos, begin_of_matching);
}

// ============================================================================
//
// Init
//
// ============================================================================

/*
 * Defines the constant of `Naraku::Internal` of a value of
 * `naraku/internal/engine.h`, by its name without `INK_`.
 */
#define DEFINE_CONSTANT(name) rb_define_const(mInternal, &(#name)[sizeof("INK_") - 1], UINT2NUM(name))

void Init_naraku_engine(void) {
  VALUE mNaraku = rb_define_module("Naraku");
  /* :nodoc: */
  VALUE mInternal = rb_define_module_under(mNaraku, "Internal");

  VALUE cProgram = rb_define_class_under(mInternal, "Program", rb_cObject);
  rb_define_alloc_func(cProgram, program_alloc);

  c_cMatchingState = rb_define_class_under(mInternal, "MatchingState", rb_cObject);
  rb_undef_alloc_func(c_cMatchingState);

  rb_define_module_function(mInternal, "program_new", c_internal_program_new, 3);
  rb_define_module_function(mInternal, "program_num_captures", c_internal_program_num_captures, 1);
  rb_define_module_function(mInternal, "program_linear_time", c_internal_program_linear_time, 1);
  rb_define_module_function(mInternal, "program_match_limits", c_internal_program_match_limits, 1);
  rb_define_module_function(mInternal, "program_match_options", c_internal_program_match_options, 1);
  rb_define_module_function(mInternal, "program_has_nfa", c_internal_program_has_nfa, 1);
  rb_define_module_function(mInternal, "program_has_dfa", c_internal_program_has_dfa, 1);
  rb_define_module_function(mInternal, "program_t", c_internal_program_t, 1);
  rb_define_module_function(mInternal, "insn_count", c_internal_insn_count, 0);
  rb_define_module_function(mInternal, "insn_name", c_internal_insn_name, 1);
  rb_define_module_function(mInternal, "insn_num_operands", c_internal_insn_num_operands, 1);
  rb_define_module_function(mInternal, "insn_units", c_internal_insn_units, 1);
  rb_define_module_function(mInternal, "insn_operand_kind", c_internal_insn_operand_kind, 2);
  rb_define_module_function(mInternal, "nfa_op_name", c_internal_nfa_op_name, 1);
  rb_define_module_function(mInternal, "matching_state_new", c_internal_matching_state_new, 0);
  rb_define_module_function(
    mInternal,
    "matching_state_set_match_limits",
    c_internal_matching_state_set_match_limits,
    2
  );
  rb_define_module_function(
    mInternal,
    "matching_state_set_match_options",
    c_internal_matching_state_set_match_options,
    2
  );
  rb_define_module_function(mInternal, "matching_state_set_clock", c_internal_matching_state_set_clock, 2);
  rb_define_module_function(
    mInternal,
    "matching_state_set_interrupt_check",
    c_internal_matching_state_set_interrupt_check,
    2
  );
  rb_define_module_function(mInternal, "matching_state_set_memo_mode", c_internal_matching_state_set_memo_mode, 2);
  rb_define_module_function(mInternal, "matching_state_memo_visits", c_internal_matching_state_memo_visits, 1);
  rb_define_module_function(mInternal, "matching_state_absence_reads", c_internal_matching_state_absence_reads, 1);
  rb_define_module_function(mInternal, "matching_state_set_engine", c_internal_matching_state_set_engine, 2);
  rb_define_module_function(mInternal, "matching_state_engines_used", c_internal_matching_state_engines_used, 1);
  rb_define_module_function(mInternal, "search", c_internal_search, 5);
  rb_define_module_function(mInternal, "search_again", c_internal_search_again, 5);
  rb_define_module_function(mInternal, "match_at", c_internal_match_at, 5);

  /* The value of an end of a group that is not set (`INK_UNSET`). */
  rb_define_const(mInternal, "UNSET", SIZET2NUM(INK_UNSET));
  // The kinds of the states of an NFA (`ink_nfa_op_t`).
  DEFINE_CONSTANT(INK_NFA_CODE);
  DEFINE_CONSTANT(INK_NFA_SET);
  DEFINE_CONSTANT(INK_NFA_SPLIT);
  DEFINE_CONSTANT(INK_NFA_BEGIN_LINE);
  DEFINE_CONSTANT(INK_NFA_END_LINE);
  DEFINE_CONSTANT(INK_NFA_BEGIN_STRING);
  DEFINE_CONSTANT(INK_NFA_END_STRING);
  DEFINE_CONSTANT(INK_NFA_END_STRING_LOOSE);
  DEFINE_CONSTANT(INK_NFA_BEGIN_MATCHING);
  DEFINE_CONSTANT(INK_NFA_WORD_BOUNDARY);
  DEFINE_CONSTANT(INK_NFA_NOT_WORD_BOUNDARY);
  DEFINE_CONSTANT(INK_NFA_PEEK);
  DEFINE_CONSTANT(INK_NFA_SAVE);
  DEFINE_CONSTANT(INK_NFA_MATCH);
  DEFINE_CONSTANT(INK_NFA_FAIL);
  DEFINE_CONSTANT(INK_NFA_OP_COUNT);
  DEFINE_CONSTANT(INK_NFA_STATE_SIZE);

  /* When the matchings use the memo table (`ink_memo_mode_t`). */
  DEFINE_CONSTANT(INK_MEMO_AUTO);
  DEFINE_CONSTANT(INK_MEMO_ALWAYS);
  DEFINE_CONSTANT(INK_MEMO_NEVER);

  /* How the matchings run (`ink_engine_t`). */
  DEFINE_CONSTANT(INK_ENGINE_AUTO);
  DEFINE_CONSTANT(INK_ENGINE_BACKTRACK);
  DEFINE_CONSTANT(INK_ENGINE_PIKE);
  DEFINE_CONSTANT(INK_ENGINE_DFA);

  /* The kinds of the prefilters (`ink_prefilter_kind_t`). */
  DEFINE_CONSTANT(INK_PREFILTER_NONE);
  DEFINE_CONSTANT(INK_PREFILTER_BEGIN_STRING);
  DEFINE_CONSTANT(INK_PREFILTER_BEGIN_MATCHING);
  DEFINE_CONSTANT(INK_PREFILTER_LITERAL);
  DEFINE_CONSTANT(INK_PREFILTER_SETS);
  DEFINE_CONSTANT(INK_PREFILTER_LITERALS);

  /* The flags of the prefilters (`ink_prefilter_flag_t`), and no bound (`INK_PREFILTER_NO_BOUND`). */
  DEFINE_CONSTANT(INK_PREFILTER_HEAD);
  DEFINE_CONSTANT(INK_PREFILTER_LINE_HEAD);
  DEFINE_CONSTANT(INK_PREFILTER_NEXT_LINE);
  DEFINE_CONSTANT(INK_PREFILTER_ONCE);
  DEFINE_CONSTANT(INK_PREFILTER_LOOP_BEFORE_NEEDLE);
  DEFINE_CONSTANT(INK_PREFILTER_NO_BOUND);
}
