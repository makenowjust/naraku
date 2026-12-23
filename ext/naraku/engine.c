#include "naraku_ext.h"

#include <naraku/engine.h>
#include <naraku/internal/compiler/compile.h>
#include <naraku/internal/engine/engine.h>
#include <naraku/internal/engine/state.h>

// ============================================================================
//
// `Naraku::C`: the engine (`naraku/engine.h`); `Naraku::Internal::Engine`: the
// matching (`naraku/internal/engine/engine.h`).
//
// ============================================================================

#define SET(h, key, value) rb_hash_aset((h), ID2SYM(rb_intern(key)), (value))

nk_program_t** naraku_internal_program_slot(VALUE program) {
  nk_program_t** slot = naraku_c_program_slot(program);
  if (*slot != NULL) {
    rb_raise(rb_eArgError, "the program is already made");
  }
  return slot;
}

void naraku_c_settings_mark(settings_data_t* data) {
  rb_gc_mark(data->clock);
  rb_gc_mark(data->interrupt_check);
}

static VALUE call_clock(VALUE arg) {
  settings_data_t* data = (settings_data_t*)arg;
  data->now = NUM2ULL(rb_funcall(data->clock, rb_intern("call"), 0));
  return Qnil;
}

static VALUE call_interrupt_check(VALUE arg) {
  settings_data_t* data = (settings_data_t*)arg;
  data->interrupted = RTEST(rb_funcall(data->interrupt_check, rb_intern("call"), 0));
  return Qnil;
}

static bool call_protected(settings_data_t* data, VALUE (*call)(VALUE)) {
  rb_protect(call, (VALUE)data, &data->state);
  return data->state == 0;
}

// After a non-local jump, the time is 0 and then the largest one, so that the
// matching stops at its timeout soon.
static uint64_t clock_of_settings(void* user_data) {
  settings_data_t* data = (settings_data_t*)user_data;
  if (data->state != 0) {
    return UINT64_MAX;
  }
  return call_protected(data, call_clock) ? data->now : 0;
}

static bool interrupt_check_of_settings(void* user_data) {
  settings_data_t* data = (settings_data_t*)user_data;
  if (data->state != 0) {
    return true;
  }
  return !call_protected(data, call_interrupt_check) || data->interrupted;
}

const nk_match_settings_t* naraku_c_settings_bind(VALUE value, settings_data_t* data) {
  if (NIL_P(value)) {
    return NULL;
  }
  VALUE hash = naraku_c_struct(value, 4);
  VALUE limits = NARAKU_C_FIELD(hash, "match_limits");
  if (!NIL_P(limits)) {
    data->limits = naraku_c_match_limits_get(limits);
    data->settings.match_limits = &data->limits;
  }
  VALUE options = NARAKU_C_FIELD(hash, "match_options");
  if (!NIL_P(options)) {
    data->options = naraku_c_match_options_get(options);
    data->settings.match_options = &data->options;
  }
  data->clock = NARAKU_C_FIELD(hash, "clock");
  data->interrupt_check = NARAKU_C_FIELD(hash, "interrupt_check");
  if (!NIL_P(data->clock)) {
    data->settings.clock = clock_of_settings;
    data->settings.clock_data = data;
  }
  if (!NIL_P(data->interrupt_check)) {
    data->settings.interrupt_check = interrupt_check_of_settings;
    data->settings.interrupt_data = data;
  }
  return &data->settings;
}

// ----------------------------------------------------------------------------
// The patterns and the programs
// ----------------------------------------------------------------------------

// An error of the pattern is in the result, with `nil` for the object; the
// others raise.
void naraku_c_check_pattern_error(nk_error_t err, const nk_parser_error_t* error) {
  if (error->error == NK_SUCCESS) {
    naraku_c_check_error(err);
  }
}

static VALUE made_or_error(nk_error_t err, const nk_parser_error_t* error, VALUE obj) {
  VALUE h = rb_hash_new();
  SET(h, "error", INT2FIX(error->error));
  SET(h, "offset", SIZET2NUM(error->offset));
  SET(h, "length", SIZET2NUM(error->length));
  if (error->error != NK_SUCCESS) {
    return rb_assoc_new(h, Qnil);
  }
  naraku_c_check_error(err);
  return rb_assoc_new(h, obj);
}

typedef struct {
  const nk_parse_result_t* result;
  nk_parser_error_t error;
} pattern_error_data_t;

static VALUE detailed_pattern_error(VALUE arg) {
  const pattern_error_data_t* data = (const pattern_error_data_t*)arg;
  VALUE result = made_or_error(data->error.error, &data->error, Qnil);
  VALUE h = rb_ary_entry(result, 0);
  // Nothing is read of a pattern whose parsing did not begin.
  size_t num_warnings = 0;
  const nk_parser_warning_t* warnings = NULL;
  nk_execution_settings_t settings = {0};
  nk_pattern_limits_t limits = {0};
  if (data->result != NULL) {
    warnings = nk_parse_result_warnings(data->result, &num_warnings);
    settings = *nk_parse_result_execution_settings(data->result);
    limits = *nk_parse_result_limits(data->result);
  }
  SET(h, "warnings", naraku_c_parser_warnings_new(warnings, num_warnings));
  SET(h, "execution_settings", naraku_c_execution_settings_new(&settings));
  SET(h, "limits", naraku_c_pattern_limits_new(&limits));
  return result;
}

static VALUE free_pattern_parse_result(VALUE arg) {
  nk_parse_result_free((nk_parse_result_t*)arg);
  return Qnil;
}

// A parse error carries details from the temporary parse result. It must
// be freed even if building the Ruby error raises.
static VALUE pattern_result(
  nk_error_t err,
  const nk_parser_error_t* error,
  nk_parse_result_t* parsed,
  VALUE pattern,
  VALUE program
) {
  if (error->error != NK_SUCCESS) {
    pattern_error_data_t failure = {.result = parsed, .error = *error};
    VALUE result = rb_ensure(detailed_pattern_error, (VALUE)&failure, free_pattern_parse_result, (VALUE)parsed);
    rb_ary_push(result, Qnil);
    return result;
  }
  nk_parse_result_free(parsed);
  VALUE result = made_or_error(err, error, pattern);
  rb_ary_push(result, *naraku_c_program_slot(program) != NULL ? program : Qnil);
  return result;
}

size_t naraku_c_pattern_capture_slots(const nk_pattern_t* pattern) {
  size_t names = 0;
  nk_pattern_group_names(pattern, &names);
  return names == 0 ? 0 : nk_pattern_num_captures(pattern) + 1;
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

static long rows_of(VALUE ary, long count, const char* name) {
  Check_Type(ary, T_ARRAY);
  if (RARRAY_LEN(ary) % count != 0) {
    rb_raise(rb_eArgError, "%s are cut", name);
  }
  return RARRAY_LEN(ary) / count;
}

// `keep` keeps the String of the integers alive.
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

// `keep` keeps the String of the structs alive.
static void* room_of(size_t n, size_t size, VALUE keep) {
  VALUE buf = rb_str_new(NULL, (long)(n > 0 ? n * size : 1));
  rb_ary_push(keep, buf);
  memset(RSTRING_PTR(buf), 0, n > 0 ? n * size : 1);
  return RSTRING_PTR(buf);
}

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
    .unanchored_start = u32_of(NARAKU_C_FIELD(hash, "unanchored_start")),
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
  SET(h, "unanchored_start", UINT2NUM(nfa->unanchored_start));
  return h;
}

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

static ink_prefilter_t prefilter_get(VALUE value);
static VALUE prefilter_new(const ink_prefilter_t* value);

// `keep` keeps the Strings of the description alive.
static ink_program_desc_t program_desc_get(
  VALUE value,
  VALUE keep,
  nk_pattern_limits_t* pattern_limits,
  nk_match_limits_t* limits,
  nk_match_options_t* options
) {
  VALUE hash = naraku_c_struct(value, 27);
  ink_program_desc_t desc = {0};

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
      absence_buf[i].flags = (ink_absence_flag_t)u32_of(RARRAY_AREF(absences, 3 * i));
      absence_buf[i].unanchored_start = u32_of(RARRAY_AREF(absences, 3 * i + 1));
      absence_buf[i].start = u32_of(RARRAY_AREF(absences, 3 * i + 2));
    }
    desc.absences = absence_buf;
  }
  desc.absences_nfa = nfa_get(NARAKU_C_FIELD(hash, "absences_nfa"), keep);
  desc.absences_reverse_nfa = nfa_get(NARAKU_C_FIELD(hash, "absences_reverse_nfa"), keep);
  desc.absences_alphabet = alphabet_get(NARAKU_C_FIELD(hash, "absences_alphabet"), keep);

  VALUE limits_of_pattern = NARAKU_C_FIELD(hash, "pattern_limits");
  if (!NIL_P(limits_of_pattern)) {
    *pattern_limits = naraku_c_pattern_limits_get(limits_of_pattern);
    desc.pattern_limits = pattern_limits;
  }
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

// ----------------------------------------------------------------------------
// The programs
// ----------------------------------------------------------------------------

// Those of the body of the full compile once the program is upgraded.
static const ink_program_body_t* program_body_get(VALUE program) {
  return ink_program_body(naraku_c_program_get(program));
}

static const ink_nfa_t no_nfa = {.num_states = 0};
static const ink_alphabet_t no_alphabet = {.num_classes = 0};

// The parts of the body as a desc of `Internal::Engine.program_new`, with its keys.
static VALUE body_fields(const ink_program_body_t* prog) {
  VALUE insns = rb_ary_new();
  for (size_t pc = 0; pc < prog->num_insns; pc += ink_insn_units(ink_insn_op(&prog->insns[pc]))) {
    rb_ary_push(insns, UINT2NUM(ink_insn_op(&prog->insns[pc])));
    for (size_t j = 0; j < 3; j++) {
      rb_ary_push(insns, UINT2NUM(ink_insn_operand(&prog->insns[pc], j)));
    }
  }
  VALUE strs = rb_ary_new_capa((long)prog->num_strs);
  for (size_t i = 0; i < prog->num_strs; i++) {
    rb_ary_push(strs, rb_str_new((const char*)ink_str_bytes(prog, i), (long)prog->strs[i].len));
  }
  VALUE fold_strs = rb_ary_new_capa((long)prog->num_fold_strs);
  for (size_t i = 0; i < prog->num_fold_strs; i++) {
    rb_ary_push(fold_strs, naraku_c_codes_new(prog->fold_strs[i].codes, prog->fold_strs[i].len));
  }
  VALUE folds = rb_ary_new_capa((long)(3 * prog->num_folds));
  for (size_t i = 0; i < prog->num_folds; i++) {
    rb_ary_push(folds, INT2NUM(prog->folds[i].mode));
    rb_ary_push(folds, INT2NUM(prog->folds[i].case_fold.kind));
    rb_ary_push(folds, INT2NUM(prog->folds[i].case_fold.locale));
  }
  VALUE sets = rb_ary_new_capa((long)prog->num_sets);
  for (size_t i = 0; i < prog->num_sets; i++) {
    rb_ary_push(sets, naraku_c_codes_new(prog->sets[i].ranges, 2 * prog->sets[i].num_ranges));
  }
  VALUE group_lists = rb_ary_new_capa((long)prog->num_group_lists);
  for (size_t i = 0; i < prog->num_group_lists; i++) {
    rb_ary_push(group_lists, naraku_c_codes_new(prog->group_lists[i].nums, prog->group_lists[i].len));
  }
  VALUE repeats = rb_ary_new_capa((long)(4 * prog->num_repeats));
  for (size_t i = 0; i < prog->num_repeats; i++) {
    const ink_repeat_t* repeat = &prog->repeats[i];
    rb_ary_push(repeats, UINT2NUM(repeat->min));
    rb_ary_push(repeats, repeat->max == INK_REPEAT_INFINITE ? Qnil : ULL2NUM(repeat->max));
    rb_ary_push(repeats, NK_RBOOL(repeat->checks_empty));
    rb_ary_push(repeats, UINT2NUM(repeat->exit));
  }
  VALUE memo_locations = rb_ary_new_capa((long)(4 * prog->num_memo_locations));
  for (size_t i = 0; i < prog->num_memo_locations; i++) {
    const ink_memo_location_t* location = &prog->memo_locations[i];
    rb_ary_push(memo_locations, UINT2NUM(location->dep_begin));
    rb_ary_push(memo_locations, UINT2NUM(location->num_deps));
    rb_ary_push(memo_locations, location->look_end == INK_NO_MEMO ? Qnil : UINT2NUM(location->look_end));
    rb_ary_push(memo_locations, NK_RBOOL(location->look_captures));
  }
  VALUE memo_deps = rb_ary_new_capa((long)(3 * prog->num_memo_deps));
  for (size_t i = 0; i < prog->num_memo_deps; i++) {
    rb_ary_push(memo_deps, UINT2NUM(prog->memo_deps[i].kind));
    rb_ary_push(memo_deps, UINT2NUM(prog->memo_deps[i].index));
    rb_ary_push(memo_deps, UINT2NUM(prog->memo_deps[i].radix));
  }
  VALUE absences = Qnil;
  if (prog->num_shortest_matches > 0) {
    absences = rb_ary_new_capa((long)(3 * prog->num_shortest_matches));
    for (size_t i = 0; i < prog->num_shortest_matches; i++) {
      rb_ary_push(absences, UINT2NUM(prog->absences[i].flags));
      rb_ary_push(absences, UINT2NUM(prog->absences[i].unanchored_start));
      rb_ary_push(absences, UINT2NUM(prog->absences[i].start));
    }
  }
  const ink_program_body_t* automata = prog->absences_data;
  VALUE h = rb_hash_new();
  SET(h, "insns", insns);
  SET(h, "strs", strs);
  SET(h, "fold_strs", fold_strs);
  SET(h, "folds", folds);
  SET(h, "sets", sets);
  SET(h, "group_lists", group_lists);
  SET(h, "repeats", repeats);
  SET(h, "num_atomics", SIZET2NUM(prog->num_atomics));
  SET(h, "num_looks", SIZET2NUM(prog->num_looks));
  SET(h, "num_shortest_matches", SIZET2NUM(prog->num_shortest_matches));
  SET(h, "num_captures", SIZET2NUM(prog->num_captures));
  SET(h, "num_places", SIZET2NUM(prog->fast_compile ? prog->memo_countdown_keys : 0));
  SET(h, "memo_locations", memo_locations);
  SET(h, "memo_deps", memo_deps);
  SET(h, "memo_linear", NK_RBOOL(prog->memo_linear));
  SET(h, "memo_backward", NK_RBOOL(prog->memo_backward));
  SET(h, "no_backtrack", NK_RBOOL(prog->no_backtrack));
  SET(h, "prefilter", prefilter_new(&prog->prefilter));
  SET(h, "nfa", nfa_new(&prog->nfa));
  SET(h, "reverse_nfa", nfa_new(&prog->reverse_nfa));
  SET(h, "alphabet", alphabet_new(&prog->alphabet));
  SET(h, "absences", absences);
  SET(h, "absences_nfa", nfa_new(automata != NULL ? &automata->nfa : &no_nfa));
  SET(h, "absences_reverse_nfa", nfa_new(automata != NULL ? &automata->reverse_nfa : &no_nfa));
  SET(h, "absences_alphabet", alphabet_new(automata != NULL ? &automata->alphabet : &no_alphabet));
  SET(h, "memo_keys", SIZET2NUM(prog->memo_keys));
  SET(h, "memo_all_keys", SIZET2NUM(prog->memo_all_keys));
  SET(h, "memo_countdown_keys", SIZET2NUM(prog->memo_countdown_keys));
  SET(h, "fast_compile", NK_RBOOL(prog->fast_compile));
  return h;
}

// ----------------------------------------------------------------------------
// The instructions and the states of an NFA
// ----------------------------------------------------------------------------

static size_t opcode_of(VALUE op) {
  size_t n = NUM2SIZET(op);
  if (n >= ink_insn_count()) {
    rb_raise(rb_eArgError, "invalid opcode");
  }
  return n;
}

static ink_opcode_t opcode_from_symbol(VALUE op) {
  const char* name = rb_id2name(SYM2ID(op));
  for (size_t code = 0; code < ink_insn_count(); code++) {
    if (strcmp(ink_insn_name(code), name) == 0) {
      return (ink_opcode_t)code;
    }
  }
  rb_raise(rb_eArgError, "unknown opcode: %s", name);
}

// ----------------------------------------------------------------------------
// The match states
// ----------------------------------------------------------------------------

size_t naraku_c_match_capture_count(VALUE program) {
  return nk_program_num_captures(naraku_c_program_get(program)) + 1;
}

static ink_memo_mode_t memo_mode_get(VALUE mode) {
  int m = NUM2INT(mode);
  if (m != INK_MEMO_AUTO && m != INK_MEMO_ALWAYS && m != INK_MEMO_NEVER) {
    rb_raise(rb_eArgError, "invalid memo mode");
  }
  return (ink_memo_mode_t)m;
}

static ink_engine_t engine_get(VALUE engine) {
  int e = NUM2INT(engine);
  if (e != INK_ENGINE_AUTO && e != INK_ENGINE_BACKTRACK && e != INK_ENGINE_PIKE && e != INK_ENGINE_DFA) {
    rb_raise(rb_eArgError, "invalid engine");
  }
  return (ink_engine_t)e;
}

static VALUE internal_match_state_class;

typedef struct {
  ink_match_state_t state;
  VALUE program;
  settings_data_t settings;
  bool initialized;
} internal_match_state_t;

static void internal_match_state_mark(void* ptr) {
  internal_match_state_t* data = ptr;
  rb_gc_mark(data->program);
  naraku_c_settings_mark(&data->settings);
}

static void internal_match_state_free(void* ptr) {
  internal_match_state_t* data = ptr;
  if (data->initialized) {
    ink_match_state_destroy(&data->state);
  }
  xfree(data);
}

static size_t internal_match_state_size(const void* ptr) {
  return sizeof(internal_match_state_t);
}

static const rb_data_type_t internal_match_state_type = {
  .wrap_struct_name = "Naraku::Internal::Engine::MatchState",
  .function =
    {.dmark = internal_match_state_mark, .dfree = internal_match_state_free, .dsize = internal_match_state_size},
  .flags = RUBY_TYPED_FREE_IMMEDIATELY,
};

static internal_match_state_t* internal_match_state_data(VALUE obj) {
  internal_match_state_t* data = rb_check_typeddata(obj, &internal_match_state_type);
  if (!data->initialized) {
    rb_raise(rb_eArgError, "uninitialized MatchState");
  }
  return data;
}

ink_match_state_t* naraku_internal_match_state_get(VALUE obj) {
  if (rb_typeddata_is_kind_of(obj, &internal_match_state_type)) {
    return &internal_match_state_data(obj)->state;
  }
  nk_match_iter_t* iter = naraku_c_match_iter_get(obj);
  naraku_c_program_get(naraku_c_match_iter_retained_program(obj));
  return ink_match_iter_state(iter);
}

settings_data_t* naraku_internal_match_state_settings(VALUE obj) {
  return &internal_match_state_data(obj)->settings;
}

size_t naraku_internal_match_state_capture_count(VALUE obj) {
  return naraku_c_match_capture_count(internal_match_state_data(obj)->program);
}

static VALUE c_internal_match_state_init(VALUE self, VALUE program, VALUE settings) {
  internal_match_state_t* data;
  VALUE obj =
    TypedData_Make_Struct(internal_match_state_class, internal_match_state_t, &internal_match_state_type, data);
  data->program = program;
  const nk_match_settings_t* bound = naraku_c_settings_bind(settings, &data->settings);
  ink_match_state_init(&data->state, naraku_c_program_get(program), bound);
  data->initialized = true;
  return obj;
}

// ----------------------------------------------------------------------------
// The matchings
// ----------------------------------------------------------------------------

// A value of the match that no matching writes.
#define NOT_WRITTEN (SIZE_MAX - 1)

void naraku_c_matching_begin(
  naraku_c_matching_t* m,
  settings_data_t* settings,
  VALUE encoding_cache,
  VALUE str,
  size_t n
) {
  m->settings = settings;
  m->cache = naraku_c_encoding_cache_or_null(encoding_cache);
  m->str = NIL_P(str) ? NULL : NARAKU_BYTES_PTR(str);
  m->len = NIL_P(str) ? 0 : NARAKU_BYTES_LEN(str);
  m->matched = false;
  m->n = n;
  if (n == 0) {
    return;
  }
  nk_span_t* captures = ALLOC_N(nk_span_t, m->n);
  for (size_t i = 0; i < m->n; i++) {
    captures[i] = (nk_span_t){NOT_WRITTEN, NOT_WRITTEN};
  }
  m->match = (nk_match_t){.captures = captures, .tried_at = NOT_WRITTEN};
}

static void matching_check_error(settings_data_t* data, nk_error_t err) {
  if (data->state != 0) {
    int tag = data->state;
    data->state = 0;
    rb_jump_tag(tag);
  }
  naraku_c_check_error(err);
}

// `[match, matched]`, where `match` is `nil` without the match; a value that the
// matching did not write is `nil`.
VALUE naraku_c_matching_end(naraku_c_matching_t* m, nk_error_t err) {
  if (m->n == 0) {
    matching_check_error(m->settings, err);
    return rb_assoc_new(Qnil, NK_RBOOL(m->matched));
  }
  if (m->settings->state != 0 || err != NK_SUCCESS) {
    xfree(m->match.captures);
    matching_check_error(m->settings, err);
  }
  VALUE values = rb_ary_new_capa((long)m->n);
  for (size_t i = 0; i < m->n; i++) {
    nk_span_t span = m->match.captures[i];
    rb_ary_push(values, span.begin == NOT_WRITTEN ? Qnil : naraku_c_span_new(&span));
  }
  xfree(m->match.captures);
  VALUE h = rb_hash_new();
  SET(h, "captures", values);
  SET(h, "tried_at", m->match.tried_at == NOT_WRITTEN ? Qnil : SIZET2NUM(m->match.tried_at));
  return rb_assoc_new(h, NK_RBOOL(m->matched));
}

// Reads `match`, a Hash of the fields of an `nk_match_t` with `n` spans of the
// groups, into `captures`, and returns its `tried_at`.
size_t naraku_c_match_get(VALUE match, size_t n, nk_span_t* captures) {
  VALUE hash = naraku_c_struct(match, 2);
  VALUE values = NARAKU_C_FIELD(hash, "captures");
  Check_Type(values, T_ARRAY);
  if ((size_t)RARRAY_LEN(values) != n) {
    rb_raise(rb_eArgError, "not the captures of the program");
  }
  for (size_t i = 0; i < n; i++) {
    captures[i] = naraku_c_span_get(RARRAY_AREF(values, (long)i));
  }
  return NUM2SIZET(NARAKU_C_FIELD(hash, "tried_at"));
}

// ============================================================================
//
// Init
//
// ============================================================================

#define DEFINE_CONSTANT(name) rb_define_const(mRuntime, &(#name)[sizeof("INK_") - 1], UINT2NUM(name))

#include "engine_bindings.h"

void Init_naraku_engine(void) {
  register_engine_bindings();
  VALUE mNaraku = rb_define_module("Naraku");
  VALUE mC = rb_define_module_under(mNaraku, "C");
  /* @nodoc */
  VALUE mInternal = rb_define_module_under(mNaraku, "Internal");
  /* @nodoc */
  VALUE mEngine = rb_define_module_under(mInternal, "Engine");
  /* @nodoc */
  internal_match_state_class = rb_define_class_under(mEngine, "MatchState", rb_cObject);
  rb_undef_alloc_func(internal_match_state_class);
  rb_define_module_function(mEngine, "match_state_init", c_internal_match_state_init, 2);
  VALUE cCompiler = rb_define_class_under(mNaraku, "Compiler", rb_cObject);
  /* @nodoc */
  VALUE mRuntime = rb_define_module_under(cCompiler, "Runtime");

  rb_define_const(mC, "UNSET", SIZET2NUM(NK_UNSET));

  DEFINE_CONSTANT(INK_NFA_UNBOUNDED_BEFORE_MATCH);
  DEFINE_CONSTANT(INK_NFA_OP_MASK);
  DEFINE_CONSTANT(INK_NFA_STATE_SIZE);
  DEFINE_CONSTANT(INK_PREFILTER_NO_BOUND);
}
