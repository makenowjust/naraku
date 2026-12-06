#ifndef NARAKU_EXT_H
#define NARAKU_EXT_H

#include <ruby.h>

#include <naraku/encoding.h>
#include <naraku/limits.h>
#include <naraku/match_options.h>
#include <naraku_prism.h>
#include <naraku/syntax.h>

#define NK_RBOOL(x) ((x) ? Qtrue : Qfalse)

// ============================================================================
//
// `Naraku::C`: what its files share.
//
// A file is of a header of the C API (scheme.c of `naraku/scheme.h`), and
// defines the functions and the constants of `Naraku::C` of the header, and
// the classes of the data of C that the header declares, which are also in
// `Naraku::C` (`Naraku::C::Encoding`, `Naraku::C::Parser` and the others).
// The extension defines nothing out of `Naraku::C` and `Naraku::Internal`:
// the API of `Naraku` is defined in Ruby (`lib/`), by the functions of
// `Naraku::C`.
//
// ============================================================================

// Returns `fn(parser, root, arg)` of the tree of C of the pattern of `parser`
// (a `Naraku::Parser`), which the parser keeps once it is parsed: by
// `#parse`, or else here, in C, as `#parse` does without the Hashes. Raises
// `Naraku::ParseError` on an error of parsing.
VALUE naraku_parser_with_c_tree(
  VALUE parser,
  VALUE (*fn)(const nk_parser_t* parser, const nk_node_t* root, VALUE arg),
  VALUE arg
);

// The limits and the options of the matchings of a program with the settings
// `settings` (a Hash, or `nil`, as `Naraku::Program.new` takes them): those of
// the tests, with the settings merged.
void naraku_program_settings_get(VALUE settings, nk_match_limits_t* out_limits, nk_match_options_t* out_options);

// A program of the matching (`ink_program_t` of naraku/internal/engine.h).
struct ink_program;

// Makes `program`, a `Naraku::Program` not initialized yet (of
// `rb_obj_alloc`), the program `prog` for `enc`, which it then owns (it frees
// `prog` if it raises).
void naraku_program_set(VALUE program, VALUE enc, struct ink_program* prog);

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

// The bytes of a String.
#define NARAKU_BYTES_PTR(str) ((const uint8_t*)RSTRING_PTR(str))
#define NARAKU_BYTES_LEN(str) ((size_t)RSTRING_LEN(str))

// Raises `Naraku::C::Error` of the error code `err` unless it is
// `NK_SUCCESS` (error.c).
void naraku_c_check_error(nk_error_t err);

// ---- The arguments (naraku.c): `ArgumentError` for a value that the
// functions of the C API do not take.

// A scheme (`nk_scheme_t`).
nk_scheme_t naraku_c_scheme(VALUE s);

// A charset mode (`nk_charset_mode_t`).
nk_charset_mode_t naraku_c_charset_mode(VALUE m);

// A byte, an Integer of 0 to 255.
uint8_t naraku_c_byte(VALUE b);

// Bytes that are not empty.
void naraku_c_check_nonempty(VALUE bytes);

// A position in `bytes`, at most its length.
size_t naraku_c_position(VALUE bytes, VALUE pos);

// A new String of the capacity `cap` for an output of bytes (empty).
VALUE naraku_c_buffer_new(VALUE cap, size_t* out_cap);

// ---- The structs (naraku.c): a struct is a Hash by the names of its fields.

// The Hash of a struct of `fields` fields.
VALUE naraku_c_struct(VALUE value, long fields);

// The field `name` (a string literal) of the Hash of a struct.
#define NARAKU_C_FIELD(hash, name) naraku_c_field((hash), ID2SYM(rb_intern(name)), (name))
VALUE naraku_c_field(VALUE hash, VALUE key, const char* name);

// `nk_case_fold_t`.
nk_case_fold_t naraku_c_case_fold_get(VALUE value);
VALUE naraku_c_case_fold_new(nk_case_fold_t case_fold);

// The `nk_encoding_t` of a `Naraku::C::Encoding` (encoding.c).
const nk_encoding_t* naraku_encoding_get(VALUE obj);

// `nk_prop_name_t`, and `nk_char_name_t` with `string` as an Array of its
// `1 + NK_MAX_CHAR_NAME_CODES` elements (encoding.c).
VALUE naraku_c_prop_name_new(const nk_prop_name_t* prop);
VALUE naraku_c_char_name_new(const nk_char_name_t* char_name);

// `nk_pattern_limits_t` and `nk_match_limits_t` (limits.c).
nk_pattern_limits_t naraku_c_pattern_limits_get(VALUE value);
VALUE naraku_c_pattern_limits_new(const nk_pattern_limits_t* limits);
VALUE naraku_c_match_limits_new(const nk_match_limits_t* limits);

// `nk_match_options_t` (match_options.c).
VALUE naraku_c_match_options_new(const nk_match_options_t* options);

// `nk_parser_options_t` (syntax.c).
nk_parser_options_t naraku_c_parser_options_get(VALUE value);

// The codes as an Array.
VALUE naraku_c_codes_new(const uint32_t* codes, size_t len);

#endif  // NARAKU_EXT_H
