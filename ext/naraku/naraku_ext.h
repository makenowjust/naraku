#ifndef NARAKU_EXT_H
#define NARAKU_EXT_H

#include <ruby.h>

#include <naraku/encoding.h>
#include <naraku_prism.h>
#include <naraku/syntax.h>

#define NK_RBOOL(x) ((x) ? Qtrue : Qfalse)

extern VALUE rb_mNaraku;
extern VALUE rb_eNarakuError;
extern VALUE rb_eNarakuParseError;

NORETURN(void naraku_raise_error(nk_error_t err));

const nk_encoding_t* naraku_encoding_get(VALUE obj);

// The encoding for prism of the same name as `enc`, or `NULL`.
const nk_prism_encoding_t* naraku_prism_encoding_of(const nk_encoding_t* enc);

// The case folding of `{mode:, locale:}` (the values of `nk_case_fold_mode_t`
// and `nk_case_fold_locale_t`), as `Naraku::CaseFold#to_ext` gives it.
nk_case_fold_t naraku_case_fold_get(VALUE value);

// The case folding as a `Naraku::CaseFold`.
VALUE naraku_case_fold_new(nk_case_fold_t case_fold);

void Init_naraku_encoding(void);
void Init_naraku_parser(void);

// ============================================================================
//
// `Naraku::C`: what its files share.
//
// A file is of a header of the C API (scheme.c of `naraku/scheme.h`), and
// defines the functions and the constants of `Naraku::C` of the header, and
// the classes of the data of C that the header declares.
//
// ============================================================================

void Init_naraku_error(void);
void Init_naraku_limits(void);
void Init_naraku_match_options(void);
void Init_naraku_scheme(void);
void Init_naraku_syntax(void);
void Init_naraku_prism(void);
void Init_naraku_internal(void);

// The bytes of a String.
#define NARAKU_BYTES_PTR(str) ((const uint8_t*)RSTRING_PTR(str))
#define NARAKU_BYTES_LEN(str) ((size_t)RSTRING_LEN(str))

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

// A cache of a text, which is not bound yet: only `nil` (`NULL`).
void naraku_c_check_no_cache(VALUE cache);

// ---- The structs (naraku.c): a struct is a Hash by the names of its fields.

// The Hash of a struct of `fields` fields.
VALUE naraku_c_struct(VALUE value, long fields);

// The field `name` (a string literal) of the Hash of a struct.
#define NARAKU_C_FIELD(hash, name) naraku_c_field((hash), ID2SYM(rb_intern(name)), (name))
VALUE naraku_c_field(VALUE hash, VALUE key, const char* name);

// `nk_case_fold_t`.
nk_case_fold_t naraku_c_case_fold_get(VALUE value);
VALUE naraku_c_case_fold_new(nk_case_fold_t case_fold);

// `nk_prop_name_t` (encoding.c).
VALUE naraku_c_prop_name_new(const nk_prop_name_t* prop);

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
