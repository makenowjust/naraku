#include "naraku_ext.h"

#include <naraku/internal/error_messages.h>  // for the names of the error and warning codes

VALUE rb_mNaraku;
VALUE rb_eNarakuError;
VALUE rb_eNarakuParseError;

// Raises the `Naraku::Error` of `err`: its message is the one of the code, and
// its `error_code` is the code.
void naraku_raise_error(nk_error_t err) {
  VALUE error = rb_exc_new_cstr(rb_eNarakuError, (const char*)nk_error_message(err));
  rb_ivar_set(error, rb_intern("@error_code"), INT2FIX(err));
  rb_exc_raise(error);
}

/*
 * call-seq:
 *   error_message(err) -> string or nil
 *
 * The message of the error of the code `err` (`nk_error_message`).
 */
static VALUE naraku_s_error_message(VALUE self, VALUE err) {
  const uint8_t* msg = nk_error_message((nk_error_t)NUM2INT(err));
  return msg != NULL ? rb_str_new_cstr((const char*)msg) : Qnil;
}

/*
 * call-seq:
 *   error_category(code)
 *
 * The category of the error `code` (an Integer,
 * e.g., a value of `Naraku::ErrorCode`), told by the range of the code, as a
 * Symbol: `:success` (0), `:resource`, `:internal`, `:api_misuse`, `:pattern`,
 * `:limit` or `:input` (`nk_error_category`, whose `nk_error_category_t` it
 * names without `NK_ERROR_CATEGORY_`).
 */
static VALUE naraku_s_error_category(VALUE self, VALUE err) {
  switch (nk_error_category((nk_error_t)NUM2INT(err))) {
    case NK_ERROR_CATEGORY_SUCCESS:
      return ID2SYM(rb_intern("success"));
    case NK_ERROR_CATEGORY_RESOURCE:
      return ID2SYM(rb_intern("resource"));
    case NK_ERROR_CATEGORY_INTERNAL:
      return ID2SYM(rb_intern("internal"));
    case NK_ERROR_CATEGORY_API_MISUSE:
      return ID2SYM(rb_intern("api_misuse"));
    case NK_ERROR_CATEGORY_PATTERN:
      return ID2SYM(rb_intern("pattern"));
    case NK_ERROR_CATEGORY_LIMIT:
      return ID2SYM(rb_intern("limit"));
    case NK_ERROR_CATEGORY_INPUT:
      return ID2SYM(rb_intern("input"));
  }
  return Qnil;
}

/*
 * call-seq:
 *   warning_message(warning) -> string or nil
 *
 * The message of the warning of the code `warning` (`nk_warning_message`).
 */
static VALUE naraku_s_warning_message(VALUE self, VALUE warning) {
  const uint8_t* msg = nk_warning_message((nk_warning_t)NUM2INT(warning));
  return msg != NULL ? rb_str_new_cstr((const char*)msg) : Qnil;
}

nk_case_fold_t naraku_case_fold_get(VALUE pair) {
  Check_Type(pair, T_ARRAY);
  if (RARRAY_LEN(pair) != 2) {
    rb_raise(rb_eArgError, "a case folding is [mode, locale]");
  }
  nk_case_fold_t case_fold = {
    (nk_case_fold_mode_t)NUM2INT(rb_ary_entry(pair, 0)),
    (nk_case_fold_locale_t)NUM2INT(rb_ary_entry(pair, 1)),
  };
  return case_fold;
}

VALUE naraku_case_fold_new(nk_case_fold_t case_fold) {
  VALUE klass = rb_const_get(rb_mNaraku, rb_intern("CaseFold"));
  return rb_funcall(klass, rb_intern("from_ext"), 2, INT2FIX(case_fold.mode), INT2FIX(case_fold.locale));
}

// ============================================================================
//
// `Naraku::C`: what its files share.
//
// ============================================================================

// ----------------------------------------------------------------------------
// The arguments
// ----------------------------------------------------------------------------

nk_scheme_t naraku_c_scheme(VALUE s) {
  int scheme = NUM2INT(s);
  if (scheme < 0 || scheme >= NK_SCHEME_COUNT) {
    rb_raise(rb_eArgError, "invalid scheme");
  }
  return (nk_scheme_t)scheme;
}

nk_charset_mode_t naraku_c_charset_mode(VALUE m) {
  int mode = NUM2INT(m);
  if (mode != NK_CHARSET_COMPAT && mode != NK_CHARSET_CONSISTENT) {
    rb_raise(rb_eArgError, "invalid charset mode");
  }
  return (nk_charset_mode_t)mode;
}

// `NUM2UINT` would wrap a negative one.
uint8_t naraku_c_byte(VALUE b) {
  VALUE byte = rb_to_int(b);
  if (!FIXNUM_P(byte) || FIX2LONG(byte) < 0 || FIX2LONG(byte) > 0xFF) {
    rb_raise(rb_eArgError, "byte out of range");
  }
  return (uint8_t)FIX2LONG(byte);
}

void naraku_c_check_nonempty(VALUE bytes) {
  if (RSTRING_LEN(bytes) == 0) {
    rb_raise(rb_eArgError, "empty bytes");
  }
}

size_t naraku_c_position(VALUE bytes, VALUE pos) {
  size_t p = NUM2SIZET(pos);
  if (p > NARAKU_BYTES_LEN(bytes)) {
    rb_raise(rb_eArgError, "position out of range");
  }
  return p;
}

// `rb_str_buf_new` takes a `long`.
VALUE naraku_c_buffer_new(VALUE cap, size_t* out_cap) {
  size_t capacity = NUM2SIZET(cap);
  if (capacity >= (size_t)LONG_MAX) {
    rb_raise(rb_eArgError, "invalid capacity");
  }
  *out_cap = capacity;
  return rb_str_buf_new((long)(capacity > 0 ? capacity : 1));
}

void naraku_c_check_no_cache(VALUE cache) {
  if (!NIL_P(cache)) {
    rb_raise(rb_eTypeError, "a cache is not taken yet: only nil");
  }
}

// ----------------------------------------------------------------------------
// The structs
// ----------------------------------------------------------------------------

VALUE naraku_c_struct(VALUE value, long fields) {
  Check_Type(value, T_HASH);
  if ((long)RHASH_SIZE(value) != fields) {
    rb_raise(rb_eArgError, "wrong number of fields (given %ld, expected %ld)", (long)RHASH_SIZE(value), fields);
  }
  return value;
}

VALUE naraku_c_field(VALUE hash, VALUE key, const char* name) {
  VALUE value = rb_hash_lookup2(hash, key, Qundef);
  if (value == Qundef) {
    rb_raise(rb_eArgError, "missing field: %s", name);
  }
  return value;
}

// A value out of the enumerations is a value that the functions of the C API
// take (an invalid case folding).
nk_case_fold_t naraku_c_case_fold_get(VALUE value) {
  VALUE hash = naraku_c_struct(value, 2);
  nk_case_fold_t case_fold = {
    (nk_case_fold_mode_t)NUM2INT(NARAKU_C_FIELD(hash, "mode")),
    (nk_case_fold_locale_t)NUM2INT(NARAKU_C_FIELD(hash, "locale")),
  };
  return case_fold;
}

VALUE naraku_c_case_fold_new(nk_case_fold_t case_fold) {
  VALUE h = rb_hash_new();
  rb_hash_aset(h, ID2SYM(rb_intern("mode")), INT2FIX(case_fold.mode));
  rb_hash_aset(h, ID2SYM(rb_intern("locale")), INT2FIX(case_fold.locale));
  return h;
}

VALUE naraku_c_codes_new(const uint32_t* codes, size_t len) {
  VALUE ary = rb_ary_new_capa((long)len);
  for (size_t i = 0; i < len; i++) {
    rb_ary_push(ary, UINT2NUM(codes[i]));
  }
  return ary;
}

/*
 * Defines the error code `code` in `module`, by its name without `NK_ERR_`
 * (e.g., `Naraku::ErrorCode::KEEP_IN_LOOKAROUND`).
 */
#define DEFINE_ERROR_CODE(code, message) rb_define_const(module, &(#code)[sizeof("NK_ERR_") - 1], INT2FIX(code));

static void define_error_codes(void) {
  /* The codes of the errors (`nk_error_t`) by their names, in `Naraku::ErrorCode`. */
  VALUE module = rb_define_module_under(rb_mNaraku, "ErrorCode");
  INK_PARSER_ERROR_MESSAGES(DEFINE_ERROR_CODE)
  INK_NON_PARSER_ERROR_MESSAGES(DEFINE_ERROR_CODE)
}

/*
 * Defines the warning code `code` in `module`, by its name without `NK_WARN_`
 * (e.g., `Naraku::WarningCode::UNKNOWN_ESCAPE`).
 */
#define DEFINE_WARNING_CODE(code, message) rb_define_const(module, &(#code)[sizeof("NK_WARN_") - 1], INT2FIX(code));

static void define_warning_codes(void) {
  /*
   * The codes of the warnings (`nk_warning_t`) by their names, in
   * `Naraku::WarningCode`: the values of `:warning` of `Naraku::Parser#warnings`,
   * whose messages `Naraku.warning_message` gives.
   */
  VALUE module = rb_define_module_under(rb_mNaraku, "WarningCode");
  INK_WARNING_MESSAGES(DEFINE_WARNING_CODE)
}

RUBY_FUNC_EXPORTED void Init_naraku(void) {
  /*
   * Naraku, the regular expression engine, as a CRuby extension (the entry
   * point of the tests in Ruby): the parser of the patterns
   * (`Naraku::Parser`), the encodings (`Naraku::Encoding`), and the codes and
   * the messages of the errors and of the warnings of the C API
   * (`Naraku::ErrorCode`, `Naraku::WarningCode`).
   */
  rb_mNaraku = rb_define_module("Naraku");
  /*
   * The C API of Naraku as it is, function by function: `Naraku::C.NAME` is
   * the function `nk_NAME` of the public headers (`include/naraku.h`,
   * `include/naraku_prism.h`), and the constant `Naraku::C::NAME` is the
   * constant or the enumerator `NK_NAME`. It is not the API for the users of
   * the extension, who use `Naraku::Encoding`, `Naraku::Parser` and the
   * others: these are written in Ruby by the functions of this module. Not
   * every function of the C API has its function here yet.
   *
   * A function takes the arguments of the function in C in the same order, as
   * plain values, and returns what the function in C returns:
   *
   * - An integer, a value of an enumeration and a set of bits are an Integer,
   *   and a `bool` is `true` or `false`.
   * - Bytes (a pointer and a length, or two pointers) are one String, whose
   *   encoding is ignored.
   * - A struct is a Hash by the names of its fields, with all of them, and an
   *   array (a pointer and a length) is an Array.
   * - Data of C that lives over the calls is an object that holds it: an
   *   `nk_encoding_t` is a `Naraku::Encoding`, an `nk_parser_t` a
   *   `Naraku::Parser`, an `nk_head_cache_t` a
   *   `Naraku::Encoding::HeadCache`, an `nk_prop_cache_t` a
   *   `Naraku::C::PropCache`, an `nk_node_t` in the arena of its parser a
   *   `Naraku::C::Node`, and an `nk_prism_encoding_t` a
   *   `Naraku::C::PrismEncoding`. The function named as the type of the data
   *   (`encoding_t`, `head_cache_t`, `parser_t`, `node_t`) reads its fields,
   *   as a Hash.
   * - A buffer for an output is not an argument (only its capacity is, where
   *   the function in C takes it): the function returns what is written to
   *   it, as a String or an Array. A function with output parameters returns
   *   an Array of what the function in C returns and of them, in their order
   *   (e.g., `[err, char_prop]`).
   *
   * Nothing is made into the ways of Ruby: an error code is returned as it is
   * (`SUCCESS`, or an `ERR_*`), not raised, and there are no Symbols, no
   * keyword arguments and no default values.
   *
   * The functions check what the functions in C require of their arguments
   * (e.g., the values of an enumeration, a position in the bytes, a capacity,
   * the data that a cache is used with), and raise `ArgumentError` or
   * `TypeError` for an argument that they do not take.
   */
  VALUE mC = rb_define_module_under(rb_mNaraku, "C");
  (void)mC;
  /*
   * An error that a function of the C API returns (`nk_error_t`): its message
   * is the one of the code (`nk_error_message`), and `#error_code` is the
   * code. An error raised without a code (e.g., by Ruby code) has `nil` as
   * its `#error_code`. The superclass of `Naraku::ParseError`.
   */
  rb_eNarakuError = rb_define_class_under(rb_mNaraku, "Error", rb_eStandardError);
  /*
   * An error of parsing a pattern, which `Naraku::Parser#parse` and
   * `Naraku::Parser#parse_light` raise: its code (`#error_code`), its place
   * in the pattern (`#offset` and `#length`, in bytes), and the parser
   * (`#parser`).
   *
   * Its message is the one of the code with the place, as
   * `invalid group name (at span 3...5)`, or `(at offset 13)` for an empty
   * place. For a pattern of the printable ASCII characters in an encoding
   * whose characters are one byte at least, the message goes on with the
   * pattern between `/`, and a line that marks the place under it.
   */
  rb_eNarakuParseError = rb_define_class_under(rb_mNaraku, "ParseError", rb_eNarakuError);

  rb_define_singleton_method(rb_mNaraku, "error_message", naraku_s_error_message, 1);
  rb_define_singleton_method(rb_mNaraku, "error_category", naraku_s_error_category, 1);
  rb_define_singleton_method(rb_mNaraku, "warning_message", naraku_s_warning_message, 1);
  define_error_codes();
  define_warning_codes();

  // The values of the case folding of the C API (`nk_case_fold_t`), which
  // `Naraku::CaseFold` names.

  /*
   * The mode of the full case folding (`NK_CASE_FOLD_MODE_FULL`), which
   * `Naraku::CaseFold::MODES` names `:full`.
   */
  rb_define_const(rb_mNaraku, "CASE_FOLD_MODE_FULL", INT2FIX(NK_CASE_FOLD_MODE_FULL));
  /*
   * The mode of the simple case folding (`NK_CASE_FOLD_MODE_SIMPLE`), which
   * `Naraku::CaseFold::MODES` names `:simple`.
   */
  rb_define_const(rb_mNaraku, "CASE_FOLD_MODE_SIMPLE", INT2FIX(NK_CASE_FOLD_MODE_SIMPLE));
  /*
   * The locale of the case folding without the rules of a locale
   * (`NK_CASE_FOLD_LOCALE_NONE`), which `Naraku::CaseFold::LOCALES` names
   * `:none`.
   */
  rb_define_const(rb_mNaraku, "CASE_FOLD_LOCALE_NONE", INT2FIX(NK_CASE_FOLD_LOCALE_NONE));
  /*
   * The locale of the case folding by the Turkic rules
   * (`NK_CASE_FOLD_LOCALE_TURKIC`), which `Naraku::CaseFold::LOCALES` names
   * `:turkic`.
   */
  rb_define_const(rb_mNaraku, "CASE_FOLD_LOCALE_TURKIC", INT2FIX(NK_CASE_FOLD_LOCALE_TURKIC));
  /*
   * The locale of the case folding by the Lithuanian rules
   * (`NK_CASE_FOLD_LOCALE_LITHUANIAN`), which `Naraku::CaseFold::LOCALES`
   * names `:lithuanian`.
   */
  rb_define_const(rb_mNaraku, "CASE_FOLD_LOCALE_LITHUANIAN", INT2FIX(NK_CASE_FOLD_LOCALE_LITHUANIAN));
  /*
   * The locale of the case folding of ASCII only
   * (`NK_CASE_FOLD_LOCALE_ASCII`), which `Naraku::CaseFold::LOCALES` names
   * `:ascii`.
   */
  rb_define_const(rb_mNaraku, "CASE_FOLD_LOCALE_ASCII", INT2FIX(NK_CASE_FOLD_LOCALE_ASCII));

  Init_naraku_encoding();
  Init_naraku_parser();

  Init_naraku_error();
  Init_naraku_limits();
  Init_naraku_match_options();
  Init_naraku_scheme();
  Init_naraku_syntax();
  Init_naraku_prism();
  Init_naraku_internal();
}
