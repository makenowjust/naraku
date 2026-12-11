#include "naraku_ext.h"

#include <naraku/engine.h>
#include <naraku/internal/compile.h>
#include <naraku/internal/engine.h>

// ============================================================================
//
// `Naraku::C`: the engine (`naraku/engine.h`); `Naraku::Internal`: the
// matching (`naraku/internal/engine.h`).
//
// ============================================================================

#define SET(h, key, value) rb_hash_aset((h), ID2SYM(rb_intern(key)), (value))

// ----------------------------------------------------------------------------
// `Naraku::C::Pattern`: an `nk_pattern_t`
// ----------------------------------------------------------------------------

typedef struct {
  // `NULL` after `pattern_free`.
  nk_pattern_t* pattern;
} pattern_data_t;

static void pattern_data_free(void* ptr) {
  pattern_data_t* data = (pattern_data_t*)ptr;
  nk_pattern_free(data->pattern);
  xfree(data);
}

static const rb_data_type_t pattern_type = {
  .wrap_struct_name = "Naraku::C::Pattern",
  .function = {.dmark = NULL, .dfree = pattern_data_free, .dsize = NULL},
  .flags = RUBY_TYPED_FREE_IMMEDIATELY,
};

static VALUE c_cPattern;

static const nk_pattern_t* pattern_get(VALUE obj) {
  pattern_data_t* data = (pattern_data_t*)rb_check_typeddata(obj, &pattern_type);
  if (data->pattern == NULL) {
    rb_raise(rb_eArgError, "the pattern is freed");
  }
  return data->pattern;
}

// ----------------------------------------------------------------------------
// `Naraku::C::Program`: an `nk_program_t`
// ----------------------------------------------------------------------------

typedef struct {
  // `NULL` until the program is made, and after `program_free`.
  nk_program_t* prog;
} program_data_t;

static void program_data_free(void* ptr) {
  program_data_t* data = (program_data_t*)ptr;
  nk_program_free(data->prog);
  xfree(data);
}

static size_t program_data_size(const void* ptr) {
  const program_data_t* data = (const program_data_t*)ptr;
  return sizeof(*data) + (data->prog != NULL ? nk_program_size(data->prog) : 0);
}

static const rb_data_type_t program_type = {
  .wrap_struct_name = "Naraku::C::Program",
  .function = {.dmark = NULL, .dfree = program_data_free, .dsize = program_data_size},
  .flags = RUBY_TYPED_FREE_IMMEDIATELY,
};

static VALUE c_cProgram;

static VALUE program_alloc(VALUE klass) {
  program_data_t* data;
  VALUE obj = TypedData_Make_Struct(klass, program_data_t, &program_type, data);
  data->prog = NULL;
  return obj;
}

static nk_program_t* program_get(VALUE obj) {
  program_data_t* data = (program_data_t*)rb_check_typeddata(obj, &program_type);
  if (data->prog == NULL) {
    rb_raise(rb_eArgError, "the program is not made");
  }
  return data->prog;
}

void naraku_internal_program_set(VALUE program, nk_program_t* prog) {
  program_data_t* data = (program_data_t*)rb_check_typeddata(program, &program_type);
  if (data->prog != NULL) {
    nk_program_free(prog);
    rb_raise(rb_eArgError, "the program is already made");
  }
  data->prog = prog;
}

// ----------------------------------------------------------------------------
// `Naraku::C::MatchState`: an `nk_match_state_t`
// ----------------------------------------------------------------------------

typedef struct {
  nk_match_state_t state;
  bool destroyed;
} match_state_data_t;

static void match_state_data_free(void* ptr) {
  match_state_data_t* data = (match_state_data_t*)ptr;
  if (!data->destroyed) {
    nk_match_state_destroy(&data->state);
  }
  xfree(data);
}

static const rb_data_type_t match_state_type = {
  .wrap_struct_name = "Naraku::C::MatchState",
  .function = {.dmark = NULL, .dfree = match_state_data_free, .dsize = NULL},
  .flags = RUBY_TYPED_FREE_IMMEDIATELY,
};

static VALUE match_state_alloc(VALUE klass) {
  match_state_data_t* data;
  return TypedData_Make_Struct(klass, match_state_data_t, &match_state_type, data);
}

static nk_match_state_t* match_state_get(VALUE obj) {
  match_state_data_t* data = (match_state_data_t*)rb_check_typeddata(obj, &match_state_type);
  if (data->destroyed) {
    rb_raise(rb_eArgError, "the match state is destroyed");
  }
  return &data->state;
}

// ----------------------------------------------------------------------------
// `Naraku::C::ProgramCache`: an `nk_program_cache_t`
// ----------------------------------------------------------------------------

typedef struct {
  // `NULL` after `program_cache_free`.
  nk_program_cache_t* cache;
} program_cache_data_t;

static void program_cache_data_free(void* ptr) {
  program_cache_data_t* data = (program_cache_data_t*)ptr;
  nk_program_cache_free(data->cache);
  xfree(data);
}

static const rb_data_type_t program_cache_type = {
  .wrap_struct_name = "Naraku::C::ProgramCache",
  .function = {.dmark = NULL, .dfree = program_cache_data_free, .dsize = NULL},
  .flags = RUBY_TYPED_FREE_IMMEDIATELY,
};

static VALUE c_cProgramCache;

static nk_program_cache_t* program_cache_get(VALUE obj) {
  if (NIL_P(obj)) {
    return NULL;
  }
  program_cache_data_t* data = (program_cache_data_t*)rb_check_typeddata(obj, &program_cache_type);
  if (data->cache == NULL) {
    rb_raise(rb_eArgError, "the program cache is freed");
  }
  return data->cache;
}

// `raised` is the exception that the clock or the interrupt check raised in a
// matching, which stops it.
typedef struct {
  nk_match_settings_t settings;
  nk_match_limits_t limits;
  nk_match_options_t options;
  VALUE clock;
  VALUE interrupt_check;
  VALUE raised;
  uint64_t now;
  bool interrupted;
} settings_data_t;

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
  int tag = 0;
  rb_protect(call, (VALUE)data, &tag);
  if (tag != 0) {
    data->raised = rb_errinfo();
    rb_set_errinfo(Qnil);
    return false;
  }
  return true;
}

// After an exception, the time is 0 and then the largest one, so that the
// matching stops at its timeout soon.
static uint64_t clock_of_settings(void* user_data) {
  settings_data_t* data = (settings_data_t*)user_data;
  if (!NIL_P(data->raised)) {
    return UINT64_MAX;
  }
  return call_protected(data, call_clock) ? data->now : 0;
}

static bool interrupt_check_of_settings(void* user_data) {
  settings_data_t* data = (settings_data_t*)user_data;
  if (!NIL_P(data->raised)) {
    return true;
  }
  return !call_protected(data, call_interrupt_check) || data->interrupted;
}

static const nk_match_settings_t* settings_get(VALUE value, settings_data_t* data) {
  data->settings = (nk_match_settings_t){0};
  data->clock = Qnil;
  data->interrupt_check = Qnil;
  data->raised = Qnil;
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
  if (!NIL_P(data->clock)) {
    data->settings.clock = clock_of_settings;
    data->settings.clock_data = data;
  }
  data->interrupt_check = NARAKU_C_FIELD(hash, "interrupt_check");
  if (!NIL_P(data->interrupt_check)) {
    data->settings.interrupt_check = interrupt_check_of_settings;
    data->settings.interrupt_data = data;
  }
  return &data->settings;
}

// ----------------------------------------------------------------------------
// The patterns and the programs
// ----------------------------------------------------------------------------

static nk_pattern_options_t pattern_options_get(VALUE value) {
  VALUE hash = naraku_c_struct(value, 7);
  return (nk_pattern_options_t){
    .parser_options = naraku_c_parser_options_get(NARAKU_C_FIELD(hash, "parser_options")),
    .match_limits = naraku_c_match_limits_get(NARAKU_C_FIELD(hash, "match_limits")),
    .match_options = naraku_c_match_options_get(NARAKU_C_FIELD(hash, "match_options")),
    .no_backtrack = RTEST(NARAKU_C_FIELD(hash, "no_backtrack")),
    .must_be_memoizable = RTEST(NARAKU_C_FIELD(hash, "must_be_memoizable")),
    .fixed_encoding = RTEST(NARAKU_C_FIELD(hash, "fixed_encoding")),
    .no_encoding = RTEST(NARAKU_C_FIELD(hash, "no_encoding")),
  };
}

// An error of the pattern is in the result, with `nil` for the object; the
// others raise.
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
  ink_parser_t* parser;
  nk_parser_error_t error;
} pattern_error_data_t;

static VALUE detailed_pattern_error(VALUE arg) {
  const pattern_error_data_t* data = (const pattern_error_data_t*)arg;
  VALUE result = made_or_error(data->error.error, &data->error, Qnil);
  VALUE h = rb_ary_entry(result, 0);
  size_t num_warnings;
  const nk_parser_warning_t* warnings = ink_parser_warnings(data->parser, &num_warnings);
  SET(h, "warnings", naraku_c_parser_warnings_new(warnings, num_warnings));
  SET(h, "execution_settings", naraku_c_execution_settings_new(ink_parser_execution_settings(data->parser)));
  SET(h, "limits", naraku_c_pattern_limits_new(&data->parser->limits));
  return result;
}

static VALUE free_pattern_parser(VALUE arg) {
  ink_parser_free((ink_parser_t*)arg);
  return Qnil;
}

typedef struct {
  const uint8_t* bytes;
  const uint8_t* end;
  const nk_encoding_t* enc;
  nk_pattern_options_t options;
  nk_encoding_cache_t* cache;
  VALUE obj;
  pattern_data_t* data;
  VALUE program;
  nk_parser_error_t error;
} pattern_args_t;

// The objects are made before the pattern, so that no error leaks it.
static void
pattern_args(pattern_args_t* a, VALUE source, VALUE enc, VALUE options, nk_encoding_cache_t* encoding_cache) {
  a->enc = naraku_encoding_get(enc);
  a->options = pattern_options_get(options);
  a->cache = encoding_cache;
  a->obj = TypedData_Make_Struct(c_cPattern, pattern_data_t, &pattern_type, a->data);
  a->data->pattern = NULL;
  a->program = program_alloc(c_cProgram);
  a->bytes = NARAKU_BYTES_PTR(source);
  a->end = a->bytes + NARAKU_BYTES_LEN(source);
}

static nk_program_t** pattern_program(pattern_args_t* a) {
  return &((program_data_t*)rb_check_typeddata(a->program, &program_type))->prog;
}

// `[error, pattern, program]`, with `nil` for the program if the pattern has no first program.
static VALUE pattern_result(pattern_args_t* a, nk_error_t err) {
  VALUE result = made_or_error(err, &a->error, a->obj);
  rb_ary_push(result, *pattern_program(a) != NULL ? a->program : Qnil);
  return result;
}

static VALUE c_pattern_new(VALUE self, VALUE source, VALUE enc, VALUE options, VALUE encoding_cache) {
  StringValue(source);
  pattern_args_t a;
  pattern_args(&a, source, enc, options, naraku_c_encoding_cache_or_null(encoding_cache));
  nk_error_t err =
    nk_pattern_new(a.bytes, a.end, a.enc, a.options, a.cache, &a.error, &a.data->pattern, pattern_program(&a));
  RB_GC_GUARD(source);
  return pattern_result(&a, err);
}

static VALUE c_internal_pattern_new(VALUE self, VALUE source, VALUE enc, VALUE options, VALUE encoding_cache) {
  StringValue(source);
  pattern_args_t a;
  pattern_args(&a, source, enc, options, naraku_c_encoding_cache_get(encoding_cache));
  ink_parser_t parser;
  nk_error_t err = ink_pattern_new(
    a.bytes,
    a.end,
    a.enc,
    a.options,
    a.cache,
    &a.error,
    &a.data->pattern,
    pattern_program(&a),
    &parser
  );
  RB_GC_GUARD(source);
  if (a.error.error != NK_SUCCESS) {
    pattern_error_data_t failure = {.parser = &parser, .error = a.error};
    VALUE result = rb_ensure(detailed_pattern_error, (VALUE)&failure, free_pattern_parser, (VALUE)&parser);
    rb_ary_push(result, Qnil);
    return result;
  }
  ink_parser_free(&parser);
  return pattern_result(&a, err);
}

static VALUE c_pattern_encoding(VALUE self, VALUE pattern) {
  return naraku_encoding_value(nk_pattern_encoding(pattern_get(pattern)));
}

static VALUE c_pattern_fixed_encoding(VALUE self, VALUE pattern) {
  return NK_RBOOL(nk_pattern_fixed_encoding(pattern_get(pattern)));
}

static VALUE c_pattern_matching_encoding(VALUE self, VALUE pattern, VALUE str_enc, VALUE ascii_only) {
  const nk_encoding_t* enc = NULL;
  naraku_c_check_error(
    nk_pattern_matching_encoding(pattern_get(pattern), naraku_encoding_get(str_enc), RTEST(ascii_only), &enc)
  );
  return naraku_encoding_value(enc);
}

// The names are binary Strings.
static VALUE c_pattern_num_captures(VALUE self, VALUE pattern) {
  return SIZET2NUM(nk_pattern_num_captures(pattern_get(pattern)));
}

static VALUE c_pattern_group_names(VALUE self, VALUE pattern) {
  size_t len = 0;
  const nk_group_name_t* names = nk_pattern_group_names(pattern_get(pattern), &len);
  VALUE ary = rb_ary_new_capa((long)len);
  for (size_t i = 0; i < len; i++) {
    VALUE name = rb_str_new((const char*)names[i].name, (long)names[i].name_len);
    VALUE nums = rb_ary_new_capa((long)names[i].num_groups);
    for (size_t k = 0; k < names[i].num_groups; k++) {
      rb_ary_push(nums, UINT2NUM(names[i].group_nums[k]));
    }
    rb_ary_push(ary, rb_assoc_new(name, nums));
  }
  RB_GC_GUARD(pattern);
  return ary;
}

static size_t match_get(VALUE match, size_t n, size_t* captures);

// `match` is `nil`, or a Hash of the fields of an `nk_match_t` of a program of
// the pattern.
static VALUE c_pattern_group_number(VALUE self, VALUE pattern, VALUE name, VALUE match) {
  StringValue(name);
  const nk_pattern_t* pat = pattern_get(pattern);
  size_t n = 2;
  size_t len = 0;
  const nk_group_name_t* names = nk_pattern_group_names(pat, &len);
  if (len == 0) {
    return UINT2NUM(0);
  }
  for (size_t i = 0; i < len; i++) {
    if (names[i].num_groups > 0 && 2 * ((size_t)names[i].group_nums[names[i].num_groups - 1] + 1) > n) {
      n = 2 * ((size_t)names[i].group_nums[names[i].num_groups - 1] + 1);
    }
  }
  VALUE buf_v;
  nk_match_t m = {.captures = ALLOCV_N(size_t, buf_v, n), .tried_at = 0};
  if (!NIL_P(match)) {
    m.tried_at = match_get(match, n, m.captures);
  }
  const uint8_t* bytes = NARAKU_BYTES_PTR(name);
  uint32_t num = nk_pattern_group_number(pat, bytes, bytes + NARAKU_BYTES_LEN(name), NIL_P(match) ? NULL : &m);
  ALLOCV_END(buf_v);
  RB_GC_GUARD(pattern);
  RB_GC_GUARD(name);
  return UINT2NUM(num);
}

static VALUE c_pattern_free(VALUE self, VALUE pattern) {
  pattern_data_t* data = (pattern_data_t*)rb_check_typeddata(pattern, &pattern_type);
  nk_pattern_free(data->pattern);
  data->pattern = NULL;
  return Qnil;
}

static VALUE c_pattern_warnings(VALUE self, VALUE pattern) {
  size_t len = 0;
  const nk_parser_warning_t* warnings = nk_pattern_warnings(pattern_get(pattern), &len);
  VALUE ary = naraku_c_parser_warnings_new(warnings, len);
  RB_GC_GUARD(pattern);
  return ary;
}

static VALUE c_pattern_execution_settings(VALUE self, VALUE pattern) {
  VALUE h = naraku_c_execution_settings_new(nk_pattern_execution_settings(pattern_get(pattern)));
  RB_GC_GUARD(pattern);
  return h;
}

static VALUE c_program_new(VALUE self, VALUE pattern, VALUE enc, VALUE encoding_cache) {
  const nk_pattern_t* pat = pattern_get(pattern);
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  nk_encoding_cache_t* cache = naraku_c_encoding_cache_or_null(encoding_cache);
  VALUE obj = program_alloc(c_cProgram);
  program_data_t* data = (program_data_t*)rb_check_typeddata(obj, &program_type);
  nk_parser_error_t error;
  nk_error_t err = nk_program_new(pat, encoding, cache, &error, &data->prog);
  RB_GC_GUARD(pattern);
  return made_or_error(err, &error, obj);
}

static VALUE c_program_free(VALUE self, VALUE program) {
  program_data_t* data = (program_data_t*)rb_check_typeddata(program, &program_type);
  nk_program_free(data->prog);
  data->prog = NULL;
  return Qnil;
}

static VALUE c_program_release_fast_compile(VALUE self, VALUE program) {
  nk_program_release_fast_compile(program_get(program));
  return Qnil;
}

static VALUE c_program_num_captures(VALUE self, VALUE program) {
  return SIZET2NUM(nk_program_num_captures(program_get(program)));
}

static VALUE c_program_linear_time(VALUE self, VALUE program) {
  return NK_RBOOL(nk_program_linear_time(program_get(program)));
}

static VALUE c_program_size(VALUE self, VALUE program) {
  return SIZET2NUM(nk_program_size(program_get(program)));
}

static VALUE c_program_match_limits(VALUE self, VALUE program) {
  return naraku_c_match_limits_new(nk_program_match_limits(program_get(program)));
}

static VALUE c_program_match_options(VALUE self, VALUE program) {
  return naraku_c_match_options_new(nk_program_match_options(program_get(program)));
}

static VALUE c_program_cache_new(VALUE self, VALUE program) {
  program_cache_data_t* data;
  VALUE obj = TypedData_Make_Struct(c_cProgramCache, program_cache_data_t, &program_cache_type, data);
  nk_error_t err = nk_program_cache_new(program_get(program), &data->cache);
  RB_GC_GUARD(program);
  naraku_c_check_error(err);
  return obj;
}

static VALUE c_program_cache_free(VALUE self, VALUE cache) {
  program_cache_data_t* data = (program_cache_data_t*)rb_check_typeddata(cache, &program_cache_type);
  nk_program_cache_free(data->cache);
  data->cache = NULL;
  return Qnil;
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

#define PREFILTER_FIELDS(X) \
  X(str)                    \
  X(offset)                 \
  X(offset2)                \
  X(min_distance)           \
  X(max_distance)           \
  X(flags)                  \
  X(head)                   \
  X(min_len)                \
  X(max_to_end)             \
  X(max_reach)

static ink_prefilter_t prefilter_get(VALUE value) {
  VALUE hash = naraku_c_struct(value, 11);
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
      absence_buf[i].search = u32_of(RARRAY_AREF(absences, 3 * i + 1));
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

VALUE naraku_internal_program_desc_new(const ink_program_desc_t* desc) {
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
  SET(h, "pattern_limits", desc->pattern_limits != NULL ? naraku_c_pattern_limits_new(desc->pattern_limits) : Qnil);
  SET(h, "match_limits", desc->match_limits != NULL ? naraku_c_match_limits_new(desc->match_limits) : Qnil);
  SET(h, "match_options", desc->match_options != NULL ? naraku_c_match_options_new(desc->match_options) : Qnil);
  return h;
}

// ----------------------------------------------------------------------------
// The programs
// ----------------------------------------------------------------------------

/*
 * `desc` is a Hash of the fields of an `ink_program_desc_t`, its arrays of structs in rows
 * (`nil` for `INK_REPEAT_INFINITE`, `INK_NO_MEMO` or `NULL`).
 */
static VALUE c_internal_program_new(VALUE self, VALUE enc, VALUE desc, VALUE program) {
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  program_data_t* data = (program_data_t*)rb_check_typeddata(program, &program_type);
  if (data->prog != NULL) {
    rb_raise(rb_eArgError, "the program is already made");
  }
  VALUE keep = rb_ary_new();
  nk_pattern_limits_t pattern_limits;
  nk_match_limits_t limits;
  nk_match_options_t options;
  ink_program_desc_t d = program_desc_get(desc, keep, &pattern_limits, &limits, &options);
  nk_program_t* prog = NULL;
  nk_error_t err = ink_program_new(encoding, &d, &prog);
  RB_GC_GUARD(keep);
  naraku_c_check_error(err);
  data->prog = prog;
  return Qnil;
}

// Those of the body of the full compile once the program is upgraded.
static VALUE c_internal_program_has_nfa(VALUE self, VALUE program) {
  VALUE has = NK_RBOOL(ink_program_has_nfa(ink_program_body(program_get(program))));
  RB_GC_GUARD(program);
  return has;
}

static VALUE c_internal_program_has_dfa(VALUE self, VALUE program) {
  VALUE has = NK_RBOOL(ink_program_has_dfa(ink_program_body(program_get(program))));
  RB_GC_GUARD(program);
  return has;
}

static VALUE body_fields(const ink_program_body_t* prog) {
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
  SET(h, "fast_compile", NK_RBOOL(prog->fast_compile));
  return h;
}

// Those of the body that the matchings use now.
static VALUE c_internal_program_t(VALUE self, VALUE program) {
  const nk_program_t* prog = program_get(program);
  const ink_program_body_t* body = ink_program_body(prog);
  VALUE h = body_fields(body);
  SET(h, "upgraded", NK_RBOOL(prog->full_compile_ops != NULL && !body->fast_compile));
  RB_GC_GUARD(program);
  return h;
}

static VALUE c_internal_program_upgrade(VALUE self, VALUE program, VALUE encoding_cache) {
  const ink_program_body_t* full;
  naraku_c_check_error(
    ink_program_upgrade(program_get(program), naraku_c_encoding_cache_get(encoding_cache), &full, NULL)
  );
  RB_GC_GUARD(program);
  RB_GC_GUARD(encoding_cache);
  return Qnil;
}

// ----------------------------------------------------------------------------
// The instructions and the states of an NFA
// ----------------------------------------------------------------------------

static VALUE c_internal_insn_count(VALUE self) {
  return SIZET2NUM(ink_insn_count());
}

static size_t opcode_of(VALUE op) {
  size_t n = NUM2SIZET(op);
  if (n >= ink_insn_count()) {
    rb_raise(rb_eArgError, "invalid opcode");
  }
  return n;
}

static VALUE c_internal_insn_name(VALUE self, VALUE op) {
  return rb_str_new_cstr(ink_insn_name(opcode_of(op)));
}

static VALUE c_internal_insn_num_operands(VALUE self, VALUE op) {
  return SIZET2NUM(ink_insn_num_operands(opcode_of(op)));
}

static VALUE c_internal_insn_units(VALUE self, VALUE op) {
  return SIZET2NUM(ink_insn_units(opcode_of(op)));
}

static VALUE c_internal_insn_operand_kind(VALUE self, VALUE op, VALUE i) {
  size_t opcode = opcode_of(op);
  size_t index = NUM2SIZET(i);
  if (index >= ink_insn_num_operands(opcode)) {
    rb_raise(rb_eArgError, "invalid operand");
  }
  return rb_str_new_cstr(ink_insn_operand_kind(opcode, index));
}

static VALUE c_internal_nfa_op_name(VALUE self, VALUE op) {
  const char* name = ink_nfa_op_name(NUM2SIZET(op));
  return name != NULL ? rb_str_new_cstr(name) : Qnil;
}

// ----------------------------------------------------------------------------
// The match states
// ----------------------------------------------------------------------------

static VALUE c_match_state_destroy(VALUE self, VALUE state) {
  match_state_data_t* data = (match_state_data_t*)rb_check_typeddata(state, &match_state_type);
  if (!data->destroyed) {
    nk_match_state_destroy(&data->state);
    data->destroyed = true;
  }
  return Qnil;
}

static VALUE c_match_state_upgraded(VALUE self, VALUE state) {
  return NK_RBOOL(nk_match_state_upgraded(match_state_get(state)));
}

static VALUE c_internal_match_state_set_memo_mode(VALUE self, VALUE state, VALUE mode) {
  nk_match_state_t* st = match_state_get(state);
  int m = NUM2INT(mode);
  if (m != INK_MEMO_AUTO && m != INK_MEMO_ALWAYS && m != INK_MEMO_NEVER) {
    rb_raise(rb_eArgError, "invalid memo mode");
  }
  ink_match_state_set_memo_mode(st, (ink_memo_mode_t)m);
  return Qnil;
}

static VALUE c_internal_match_state_memo_visits(VALUE self, VALUE state) {
  return SIZET2NUM(ink_match_state_memo_visits(match_state_get(state)));
}

static VALUE c_internal_match_state_absence_reads(VALUE self, VALUE state) {
  return SIZET2NUM(ink_match_state_absence_reads(match_state_get(state)));
}

static VALUE c_internal_match_state_set_engine(VALUE self, VALUE state, VALUE engine) {
  nk_match_state_t* st = match_state_get(state);
  int e = NUM2INT(engine);
  if (e != INK_ENGINE_AUTO && e != INK_ENGINE_BACKTRACK && e != INK_ENGINE_PIKE && e != INK_ENGINE_DFA) {
    rb_raise(rb_eArgError, "invalid engine");
  }
  ink_match_state_set_engine(st, (ink_engine_t)e);
  return Qnil;
}

static VALUE c_internal_match_state_engines_used(VALUE self, VALUE state) {
  return UINT2NUM(ink_match_state_engines_used(match_state_get(state)));
}

// ----------------------------------------------------------------------------
// The matchings
// ----------------------------------------------------------------------------

// A value of the match that no matching writes.
#define NOT_WRITTEN (SIZE_MAX - 1)

static VALUE written_value(size_t value) {
  return value == NOT_WRITTEN ? Qnil : SIZET2NUM(value);
}

typedef struct {
  const nk_program_t* prog;
  settings_data_t settings_data;
  const nk_match_settings_t* settings;
  nk_program_cache_t* program_cache;
  nk_match_state_t* state;
  nk_encoding_cache_t* cache;
  const uint8_t* str;
  size_t len;
  size_t n;
  nk_match_t match;
  bool matched;
} matching_t;

static void matching_begin(
  matching_t* m,
  VALUE program,
  VALUE settings,
  VALUE program_cache,
  VALUE state,
  nk_encoding_cache_t* encoding_cache,
  VALUE str
) {
  m->prog = program_get(program);
  m->settings = settings_get(settings, &m->settings_data);
  m->program_cache = program_cache_get(program_cache);
  m->state = match_state_get(state);
  m->cache = encoding_cache;
  m->str = NARAKU_BYTES_PTR(str);
  m->len = NARAKU_BYTES_LEN(str);
  m->n = 2 * (nk_program_num_captures(m->prog) + 1);
  size_t* captures = ALLOC_N(size_t, m->n);
  for (size_t i = 0; i < m->n; i++) {
    captures[i] = NOT_WRITTEN;
  }
  m->match = (nk_match_t){.captures = captures, .tried_at = NOT_WRITTEN};
  m->matched = false;
}

static void matching_check_error(settings_data_t* data, nk_error_t err) {
  VALUE raised = data->raised;
  if (!NIL_P(raised)) {
    data->raised = Qnil;
    rb_exc_raise(raised);
  }
  naraku_c_check_error(err);
}

static VALUE matching_end(matching_t* m, nk_error_t err) {
  VALUE values = rb_ary_new_capa((long)m->n);
  for (size_t i = 0; i < m->n; i++) {
    rb_ary_push(values, written_value(m->match.captures[i]));
  }
  xfree(m->match.captures);
  matching_check_error(&m->settings_data, err);
  VALUE h = rb_hash_new();
  SET(h, "captures", values);
  SET(h, "tried_at", written_value(m->match.tried_at));
  return rb_ary_new_from_args(2, h, NK_RBOOL(m->matched));
}

#define MATCHING_GC_GUARD()      \
  do {                           \
    RB_GC_GUARD(program);        \
    RB_GC_GUARD(settings);       \
    RB_GC_GUARD(program_cache);  \
    RB_GC_GUARD(state);          \
    RB_GC_GUARD(encoding_cache); \
    RB_GC_GUARD(str);            \
  } while (0)

static VALUE c_search(
  VALUE self,
  VALUE program,
  VALUE settings,
  VALUE program_cache,
  VALUE state,
  VALUE encoding_cache,
  VALUE str,
  VALUE start
) {
  StringValue(str);
  size_t pos = naraku_c_position(str, start);
  matching_t m;
  matching_begin(&m, program, settings, program_cache, state, naraku_c_encoding_cache_or_null(encoding_cache), str);
  nk_error_t err =
    nk_search(m.prog, m.settings, m.program_cache, m.state, m.cache, m.str, m.len, pos, &m.match, &m.matched);
  MATCHING_GC_GUARD();
  return matching_end(&m, err);
}

static VALUE c_search_exists(
  VALUE self,
  VALUE program,
  VALUE settings,
  VALUE program_cache,
  VALUE state,
  VALUE encoding_cache,
  VALUE str,
  VALUE start
) {
  StringValue(str);
  size_t pos = naraku_c_position(str, start);
  const nk_program_t* prog = program_get(program);
  settings_data_t settings_data;
  const nk_match_settings_t* match_settings = settings_get(settings, &settings_data);
  nk_program_cache_t* pc = program_cache_get(program_cache);
  nk_match_state_t* st = match_state_get(state);
  nk_encoding_cache_t* cache = naraku_c_encoding_cache_or_null(encoding_cache);
  bool matched = false;
  const uint8_t* bytes = NARAKU_BYTES_PTR(str);
  nk_error_t err = nk_search_exists(prog, match_settings, pc, st, cache, bytes, NARAKU_BYTES_LEN(str), pos, &matched);
  MATCHING_GC_GUARD();
  matching_check_error(&settings_data, err);
  return NK_RBOOL(matched);
}

// Reads `match`, a Hash of the fields of an `nk_match_t` with `n` values of the
// groups, into `captures`, and returns its `tried_at`.
static size_t match_get(VALUE match, size_t n, size_t* captures) {
  VALUE hash = naraku_c_struct(match, 2);
  VALUE values = NARAKU_C_FIELD(hash, "captures");
  Check_Type(values, T_ARRAY);
  if ((size_t)RARRAY_LEN(values) != n) {
    rb_raise(rb_eArgError, "not the captures of the program");
  }
  for (size_t i = 0; i < n; i++) {
    captures[i] = NUM2SIZET(RARRAY_AREF(values, (long)i));
  }
  return NUM2SIZET(NARAKU_C_FIELD(hash, "tried_at"));
}

// `previous` is a Hash of the fields of an `nk_match_t`.
static VALUE c_search_next(
  VALUE self,
  VALUE program,
  VALUE settings,
  VALUE program_cache,
  VALUE state,
  VALUE encoding_cache,
  VALUE str,
  VALUE previous
) {
  StringValue(str);
  size_t n = 2 * (nk_program_num_captures(program_get(program)) + 1);
  VALUE buf_v;
  size_t* captures = ALLOCV_N(size_t, buf_v, n);
  nk_match_t prev = {.captures = captures, .tried_at = match_get(previous, n, captures)};
  matching_t m;
  matching_begin(&m, program, settings, program_cache, state, naraku_c_encoding_cache_or_null(encoding_cache), str);
  nk_error_t err =
    nk_search_next(m.prog, m.settings, m.program_cache, m.state, m.cache, m.str, m.len, &prev, &m.match, &m.matched);
  ALLOCV_END(buf_v);
  MATCHING_GC_GUARD();
  return matching_end(&m, err);
}

static VALUE c_search_backward(
  VALUE self,
  VALUE program,
  VALUE settings,
  VALUE program_cache,
  VALUE state,
  VALUE encoding_cache,
  VALUE str,
  VALUE start
) {
  StringValue(str);
  size_t pos = NUM2SIZET(start);
  matching_t m;
  matching_begin(&m, program, settings, program_cache, state, naraku_c_encoding_cache_or_null(encoding_cache), str);
  nk_error_t err =
    nk_search_backward(m.prog, m.settings, m.program_cache, m.state, m.cache, m.str, m.len, pos, &m.match, &m.matched);
  MATCHING_GC_GUARD();
  return matching_end(&m, err);
}

static VALUE c_match_at(
  VALUE self,
  VALUE program,
  VALUE settings,
  VALUE program_cache,
  VALUE state,
  VALUE encoding_cache,
  VALUE str,
  VALUE pos
) {
  StringValue(str);
  size_t at = naraku_c_position(str, pos);
  matching_t m;
  matching_begin(&m, program, settings, program_cache, state, naraku_c_encoding_cache_or_null(encoding_cache), str);
  nk_error_t err =
    nk_match_at(m.prog, m.settings, m.program_cache, m.state, m.cache, m.str, m.len, at, &m.match, &m.matched);
  MATCHING_GC_GUARD();
  return matching_end(&m, err);
}

static VALUE c_internal_search_again(
  VALUE self,
  VALUE program,
  VALUE settings,
  VALUE program_cache,
  VALUE state,
  VALUE encoding_cache,
  VALUE str,
  VALUE start,
  VALUE begin_of_matching
) {
  StringValue(str);
  size_t pos = naraku_c_position(str, start);
  size_t begin = NUM2SIZET(begin_of_matching);
  matching_t m;
  matching_begin(&m, program, settings, program_cache, state, naraku_c_encoding_cache_get(encoding_cache), str);
  nk_error_t err = ink_search_again(
    m.prog,
    m.settings,
    m.program_cache,
    m.state,
    m.cache,
    m.str,
    m.len,
    pos,
    begin,
    &m.match,
    &m.matched
  );
  MATCHING_GC_GUARD();
  return matching_end(&m, err);
}

// ============================================================================
//
// Init
//
// ============================================================================

#define DEFINE_CONSTANT(name) rb_define_const(mInternal, &(#name)[sizeof("INK_") - 1], UINT2NUM(name))

void Init_naraku_engine(void) {
  VALUE mNaraku = rb_define_module("Naraku");
  VALUE mC = rb_define_module_under(mNaraku, "C");
  /* :nodoc: */
  VALUE mInternal = rb_define_module_under(mNaraku, "Internal");

  c_cPattern = rb_define_class_under(mC, "Pattern", rb_cObject);
  rb_undef_alloc_func(c_cPattern);

  c_cProgram = rb_define_class_under(mC, "Program", rb_cObject);
  rb_define_alloc_func(c_cProgram, program_alloc);

  c_cProgramCache = rb_define_class_under(mC, "ProgramCache", rb_cObject);
  rb_undef_alloc_func(c_cProgramCache);

  VALUE cMatchState = rb_define_class_under(mC, "MatchState", rb_cObject);
  rb_define_alloc_func(cMatchState, match_state_alloc);

  rb_define_module_function(mC, "pattern_new", c_pattern_new, 4);
  rb_define_module_function(mC, "pattern_free", c_pattern_free, 1);
  rb_define_module_function(mC, "pattern_warnings", c_pattern_warnings, 1);
  rb_define_module_function(mC, "pattern_execution_settings", c_pattern_execution_settings, 1);
  rb_define_module_function(mC, "pattern_encoding", c_pattern_encoding, 1);
  rb_define_module_function(mC, "pattern_fixed_encoding", c_pattern_fixed_encoding, 1);
  rb_define_module_function(mC, "pattern_matching_encoding", c_pattern_matching_encoding, 3);
  rb_define_module_function(mC, "pattern_num_captures", c_pattern_num_captures, 1);
  rb_define_module_function(mC, "pattern_group_names", c_pattern_group_names, 1);
  rb_define_module_function(mC, "pattern_group_number", c_pattern_group_number, 3);
  rb_define_module_function(mC, "program_new", c_program_new, 3);
  rb_define_module_function(mC, "program_free", c_program_free, 1);
  rb_define_module_function(mC, "program_release_fast_compile", c_program_release_fast_compile, 1);
  rb_define_module_function(mC, "program_num_captures", c_program_num_captures, 1);
  rb_define_module_function(mC, "program_linear_time", c_program_linear_time, 1);
  rb_define_module_function(mC, "program_size", c_program_size, 1);
  rb_define_module_function(mC, "program_match_limits", c_program_match_limits, 1);
  rb_define_module_function(mC, "program_match_options", c_program_match_options, 1);
  rb_define_module_function(mC, "program_cache_new", c_program_cache_new, 1);
  rb_define_module_function(mC, "program_cache_free", c_program_cache_free, 1);
  rb_define_module_function(mC, "match_state_destroy", c_match_state_destroy, 1);
  rb_define_module_function(mC, "match_state_upgraded", c_match_state_upgraded, 1);
  rb_define_module_function(mC, "search", c_search, 7);
  rb_define_module_function(mC, "search_exists", c_search_exists, 7);
  rb_define_module_function(mC, "search_next", c_search_next, 7);
  rb_define_module_function(mC, "search_backward", c_search_backward, 7);
  rb_define_module_function(mC, "match_at", c_match_at, 7);
  rb_define_const(mC, "UNSET", SIZET2NUM(NK_UNSET));

  rb_define_module_function(mInternal, "pattern_new", c_internal_pattern_new, 4);
  rb_define_module_function(mInternal, "program_new", c_internal_program_new, 3);
  rb_define_module_function(mInternal, "program_has_nfa", c_internal_program_has_nfa, 1);
  rb_define_module_function(mInternal, "program_has_dfa", c_internal_program_has_dfa, 1);
  rb_define_module_function(mInternal, "program_t", c_internal_program_t, 1);
  rb_define_module_function(mInternal, "program_upgrade", c_internal_program_upgrade, 2);
  rb_define_module_function(mInternal, "insn_count", c_internal_insn_count, 0);
  rb_define_module_function(mInternal, "insn_name", c_internal_insn_name, 1);
  rb_define_module_function(mInternal, "insn_num_operands", c_internal_insn_num_operands, 1);
  rb_define_module_function(mInternal, "insn_units", c_internal_insn_units, 1);
  rb_define_module_function(mInternal, "insn_operand_kind", c_internal_insn_operand_kind, 2);
  rb_define_module_function(mInternal, "nfa_op_name", c_internal_nfa_op_name, 1);
  rb_define_module_function(mInternal, "match_state_set_memo_mode", c_internal_match_state_set_memo_mode, 2);
  rb_define_module_function(mInternal, "match_state_memo_visits", c_internal_match_state_memo_visits, 1);
  rb_define_module_function(mInternal, "match_state_absence_reads", c_internal_match_state_absence_reads, 1);
  rb_define_module_function(mInternal, "match_state_set_engine", c_internal_match_state_set_engine, 2);
  rb_define_module_function(mInternal, "match_state_engines_used", c_internal_match_state_engines_used, 1);
  rb_define_module_function(mInternal, "search_again", c_internal_search_again, 8);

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

  DEFINE_CONSTANT(INK_MEMO_AUTO);
  DEFINE_CONSTANT(INK_MEMO_ALWAYS);
  DEFINE_CONSTANT(INK_MEMO_NEVER);

  DEFINE_CONSTANT(INK_ENGINE_AUTO);
  DEFINE_CONSTANT(INK_ENGINE_BACKTRACK);
  DEFINE_CONSTANT(INK_ENGINE_PIKE);
  DEFINE_CONSTANT(INK_ENGINE_DFA);

  DEFINE_CONSTANT(INK_PREFILTER_NONE);
  DEFINE_CONSTANT(INK_PREFILTER_BEGIN_STRING);
  DEFINE_CONSTANT(INK_PREFILTER_BEGIN_MATCHING);
  DEFINE_CONSTANT(INK_PREFILTER_LITERAL);
  DEFINE_CONSTANT(INK_PREFILTER_SETS);
  DEFINE_CONSTANT(INK_PREFILTER_LITERALS);

  DEFINE_CONSTANT(INK_PREFILTER_HEAD);
  DEFINE_CONSTANT(INK_PREFILTER_LINE_HEAD);
  DEFINE_CONSTANT(INK_PREFILTER_NEXT_LINE);
  DEFINE_CONSTANT(INK_PREFILTER_ONCE);
  DEFINE_CONSTANT(INK_PREFILTER_LOOP_BEFORE_NEEDLE);
  DEFINE_CONSTANT(INK_PREFILTER_HEAD_BY_UNITS);
  DEFINE_CONSTANT(INK_PREFILTER_NO_BOUND);

  DEFINE_CONSTANT(INK_ABSENCE_BACKWARD);
  DEFINE_CONSTANT(INK_ABSENCE_DFA);
  DEFINE_CONSTANT(INK_ABSENCE_REUSABLE);
}
