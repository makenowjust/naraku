#ifndef NARAKU_EXT_H
#define NARAKU_EXT_H

#include <ruby.h>

#include <naraku/encoding.h>
#include <naraku/engine.h>
#include <naraku/internal/engine/engine.h>
#include <naraku/internal/syntax.h>
#include <naraku/limits.h>
#include <naraku/match_options.h>
#include <naraku_prism.h>
#include <naraku/syntax.h>

typedef struct {
  nk_match_settings_t settings;
  nk_match_limits_t limits;
  nk_match_options_t options;
  VALUE clock;
  VALUE interrupt_check;
  int state;
  uint64_t now;
  bool interrupted;
} settings_data_t;

#include "adapters.h"

VALUE naraku_c_freeze_value(VALUE value);
const nk_prism_encoding_t* naraku_c_prism_encoding_get(VALUE enc);
nk_scheme_info_t naraku_c_scheme_info_get(VALUE value);
nk_case_map_op_t naraku_c_case_map_op(VALUE op);
size_t naraku_c_folded_codes_get(VALUE codes, uint32_t* out_codes, size_t capacity);
VALUE naraku_c_code_ranges_new(VALUE arg);
VALUE naraku_c_strings_new(VALUE arg);
VALUE naraku_c_fold_classes_new(VALUE arg);

#define NK_RBOOL(x) ((x) ? Qtrue : Qfalse)

void Init_naraku_encoding(void);
void Init_naraku_error(void);
void Init_naraku_limits(void);
void Init_naraku_bindings(void);
void Init_naraku_match_options(void);
void Init_naraku_scheme(void);
void Init_naraku_syntax(void);
void Init_naraku_prism(void);
void Init_naraku_internal(void);
void Init_naraku_engine(void);
void Init_naraku_compiler(void);

#define NARAKU_BYTES_PTR(str) ((const uint8_t*)RSTRING_PTR(str))
#define NARAKU_BYTES_LEN(str) ((size_t)RSTRING_LEN(str))

void naraku_c_check_error(nk_error_t err);

// ---- The arguments: `ArgumentError` for a value that the C API does not take.

nk_scheme_t naraku_c_scheme(VALUE s);
nk_charset_mode_t naraku_c_charset_mode(VALUE m);
uint8_t naraku_c_byte(VALUE b);
void naraku_c_check_nonempty(VALUE bytes);
size_t naraku_c_position(VALUE bytes, VALUE pos);

nk_head_cache_t* naraku_c_head_cache_reset(VALUE cache, size_t words);
nk_grapheme_cache_t* naraku_c_grapheme_cache_reset(VALUE cache, size_t words);
nk_head_cache_t* naraku_c_head_cache_for(VALUE cache, nk_scheme_t scheme, VALUE bytes, VALUE* text);
nk_grapheme_cache_t* naraku_c_grapheme_cache_for(
  VALUE cache,
  const nk_encoding_t* encoding,
  nk_charset_mode_t mode,
  VALUE bytes,
  VALUE* text
);

VALUE naraku_c_case_map_state_new(const nk_case_map_state_t* state);
VALUE naraku_c_grapheme_state_new(const nk_grapheme_state_t* state);
// ---- The structs: a struct is a Hash by the names of its fields.

VALUE naraku_c_struct(VALUE value, long fields);

// `name` is a string literal.
#define NARAKU_C_FIELD(hash, name) naraku_c_field((hash), ID2SYM(rb_intern(name)), (name))
VALUE naraku_c_field(VALUE hash, VALUE key, const char* name);

nk_case_fold_t naraku_c_case_fold_get(VALUE value);
VALUE naraku_c_case_fold_new(nk_case_fold_t case_fold);

const nk_encoding_t* naraku_encoding_get(VALUE obj);

// The constant of `Naraku::C::Encoding` of `enc`.
VALUE naraku_encoding_value(const nk_encoding_t* enc);

// NULL for `nil`.
nk_encoding_cache_t* naraku_c_encoding_cache_or_null(VALUE obj);

nk_pattern_limits_t naraku_c_pattern_limits_get(VALUE value);
VALUE naraku_c_pattern_limits_new(const nk_pattern_limits_t* limits);
nk_match_limits_t naraku_c_match_limits_get(VALUE value);
VALUE naraku_c_match_limits_new(const nk_match_limits_t* limits);

nk_match_options_t naraku_c_match_options_get(VALUE value);
VALUE naraku_c_match_options_new(const nk_match_options_t* options);

void naraku_c_check_pattern_error(nk_error_t err, const nk_parser_error_t* error);
nk_pattern_options_t naraku_c_pattern_options_get(VALUE value);
nk_parser_options_t naraku_c_parser_options_get(VALUE value);
VALUE naraku_c_capture_name(VALUE result, const uint8_t* bytes, size_t length);
VALUE naraku_c_parser_warnings_new(const nk_parser_warning_t* warnings, size_t len);
VALUE naraku_c_execution_settings_new(const nk_execution_settings_t* settings);

VALUE naraku_c_codes_new(const uint32_t* codes, size_t len);

// The result keeps the flat nodes for the compiler in C until it is freed: the
// GC is told of their memory (`kept_size`).
typedef struct {
  // `NULL` after `parse_result_free`.
  nk_parse_result_t* result;
  uint8_t* pattern;
  size_t pattern_len;
  size_t kept_size;
  int encindex;
} naraku_c_parse_result_data_t;

size_t naraku_c_pattern_capture_slots(const nk_pattern_t* pat);
VALUE naraku_c_parse_result_new(VALUE pattern_bytes, naraku_c_parse_result_data_t** out);
void naraku_c_parse_result_finish(naraku_c_parse_result_data_t* data, nk_error_t err);
void naraku_c_forget_parse_result(naraku_c_parse_result_data_t* data);
naraku_c_parse_result_data_t* naraku_c_parse_result_data(VALUE obj);
const nk_parse_result_t* naraku_c_parse_result_get(VALUE result);

void naraku_c_settings_mark(settings_data_t* data);
const nk_match_settings_t* naraku_c_settings_bind(VALUE value, settings_data_t* data);
size_t naraku_c_match_capture_count(VALUE program);
nk_span_t naraku_c_span_get(VALUE value);
VALUE naraku_c_span_new(const nk_span_t* value);

typedef struct {
  settings_data_t* settings;
  nk_encoding_cache_t* cache;
  const uint8_t* str;
  size_t len;
  size_t n;
  nk_match_t match;
  bool matched;
} naraku_c_matching_t;

// `n` spans for the match, or none for no match.
void naraku_c_matching_begin(
  naraku_c_matching_t* m,
  settings_data_t* settings,
  VALUE encoding_cache,
  VALUE str,
  size_t n
);
VALUE naraku_c_matching_end(naraku_c_matching_t* m, nk_error_t err);
size_t naraku_c_match_get(VALUE match, size_t n, nk_span_t* captures);

// `Naraku::Internal::Engine::MatchState`; `_get` also takes a `Naraku::C::MatchIter`.
ink_match_state_t* naraku_internal_match_state_get(VALUE obj);
settings_data_t* naraku_internal_match_state_settings(VALUE obj);
size_t naraku_internal_match_state_capture_count(VALUE obj);

// ---- The light parser: the arguments of `Naraku::C.parse_light` but the
// encoding, and its result.

// The exception of a callback (`state`) is raised again by
// `naraku_c_light_parse_end`, so that the parse leaves nothing to free; no
// callback is called after it.
typedef struct {
  VALUE pattern;  // frozen, so that a callback cannot change its bytes
  const uint8_t* pattern_bytes;
  size_t pattern_bytes_len;
  nk_parser_options_t options;
  nk_parse_light_callbacks_t callbacks;
  VALUE data;
  VALUE warning;
  VALUE named_capture;
  VALUE error;
  int encindex;
  int state;
} naraku_c_light_parse_t;

void naraku_c_light_parse_begin(naraku_c_light_parse_t* parse, VALUE pattern_bytes, VALUE options, VALUE callbacks);
VALUE naraku_c_light_parse_end(naraku_c_light_parse_t* parse, const nk_parse_light_result_t* result);

// ---- The fragments of a literal: the arguments of `Naraku::C.parse_fragments`
// but the encoding and the decision of it, and its result.

// As `naraku_c_light_parse_t`.
typedef struct {
  VALUE strings;  // frozen copies of the fragments, so that a callback cannot change their bytes
  VALUE buffer;
  nk_fragment_t* fragments;
  size_t fragments_len;
  nk_parser_options_t options;
  nk_parse_fragments_callbacks_t callbacks;
  VALUE data;
  VALUE error;
  int state;
} naraku_c_fragments_parse_t;

void naraku_c_fragments_parse_begin(naraku_c_fragments_parse_t* parse, VALUE fragments, VALUE options, VALUE callbacks);
VALUE naraku_c_fragments_parse_end(naraku_c_fragments_parse_t* parse, const nk_parse_fragments_result_t* result);

// ---- `Naraku::Internal`: what its files share.

ink_prefilter_t naraku_internal_prefilter_get(VALUE value);
VALUE naraku_internal_prefilter_new(const ink_prefilter_t* value);

// Return the writable slot of an allocated but uninitialized Program.
nk_program_t** naraku_internal_program_slot(VALUE program);

#endif  // NARAKU_EXT_H
