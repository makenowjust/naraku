#ifndef NARAKU_EXT_H
#define NARAKU_EXT_H

#include <ruby.h>

#include <naraku/encoding.h>
#include <naraku/internal/engine.h>
#include <naraku/limits.h>
#include <naraku/match_options.h>
#include <naraku_prism.h>
#include <naraku/syntax.h>

#define NK_RBOOL(x) ((x) ? Qtrue : Qfalse)

// ============================================================================
//
// `Naraku::C`: what its files share.
//
// A file is of a header of the C API, and defines the functions, the
// constants and the classes of the data of `Naraku::C` of the header. The API
// of `Naraku` is defined in Ruby, by the functions of `Naraku::C`.
//
// ============================================================================

void Init_naraku_encoding(void);
void Init_naraku_error(void);
void Init_naraku_limits(void);
void Init_naraku_match_options(void);
void Init_naraku_scheme(void);
void Init_naraku_syntax(void);
void Init_naraku_prism(void);
void Init_naraku_internal(void);
void Init_naraku_engine(void);
void Init_naraku_compiler(void);

#define NARAKU_BYTES_PTR(str) ((const uint8_t*)RSTRING_PTR(str))
#define NARAKU_BYTES_LEN(str) ((size_t)RSTRING_LEN(str))

// Raises `Naraku::C::Error` unless `err` is `NK_SUCCESS`.
void naraku_c_check_error(nk_error_t err);

// ---- The arguments: `ArgumentError` for a value that the functions of the C
// API do not take.

nk_scheme_t naraku_c_scheme(VALUE s);
nk_charset_mode_t naraku_c_charset_mode(VALUE m);
uint8_t naraku_c_byte(VALUE b);
void naraku_c_check_nonempty(VALUE bytes);
size_t naraku_c_position(VALUE bytes, VALUE pos);

// An empty String of the capacity `cap` for an output of bytes.
VALUE naraku_c_buffer_new(VALUE cap, size_t* out_cap);

// ---- The structs: a struct is a Hash by the names of its fields.

VALUE naraku_c_struct(VALUE value, long fields);

// `name` is a string literal.
#define NARAKU_C_FIELD(hash, name) naraku_c_field((hash), ID2SYM(rb_intern(name)), (name))
VALUE naraku_c_field(VALUE hash, VALUE key, const char* name);

nk_case_fold_t naraku_c_case_fold_get(VALUE value);
VALUE naraku_c_case_fold_new(nk_case_fold_t case_fold);

const nk_encoding_t* naraku_encoding_get(VALUE obj);

// The cache is not freed.
nk_encoding_cache_t* naraku_c_encoding_cache_get(VALUE obj);

// `string` of `nk_char_name_t` is an Array of its `1 + NK_MAX_CHAR_NAME_CODES`
// elements.
VALUE naraku_c_prop_name_new(const nk_prop_name_t* prop);
VALUE naraku_c_char_name_new(const nk_char_name_t* char_name);

nk_pattern_limits_t naraku_c_pattern_limits_get(VALUE value);
VALUE naraku_c_pattern_limits_new(const nk_pattern_limits_t* limits);
nk_match_limits_t naraku_c_match_limits_get(VALUE value);
VALUE naraku_c_match_limits_new(const nk_match_limits_t* limits);

nk_match_options_t naraku_c_match_options_get(VALUE value);
VALUE naraku_c_match_options_new(const nk_match_options_t* options);

nk_parser_options_t naraku_c_parser_options_get(VALUE value);

VALUE naraku_c_codes_new(const uint32_t* codes, size_t len);

// The parser (`*out_parser`) is not freed.
const nk_node_t* naraku_c_node_get(VALUE node, const nk_parser_t** out_parser);

// ---- `Naraku::Internal`: what its files share.

// Makes `program`, an allocated `Naraku::Program`, the program `prog`, which
// it then owns (it frees `prog` if it raises).
void naraku_internal_program_set(VALUE program, ink_program_t* prog);

// As `Naraku::Internal.program_new` takes it.
VALUE naraku_internal_program_desc_new(const ink_program_desc_t* desc);

#endif  // NARAKU_EXT_H
