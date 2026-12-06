#include "naraku_ext.h"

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

// ============================================================================
//
// Init
//
// ============================================================================

RUBY_FUNC_EXPORTED void Init_naraku(void) {
  VALUE mNaraku = rb_define_module("Naraku");
  /*
   * The C API of Naraku as it is, function by function: `Naraku::C.NAME` is
   * the function `nk_NAME` of the public headers (`include/naraku.h`,
   * `include/naraku_prism.h`), and the constant `Naraku::C::NAME` is the
   * constant or the enumerator `NK_NAME`. It is not the API for the users of
   * the extension, who use `Naraku.parse`, `Naraku::Encoding` and the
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
   * - Data of C that lives over the calls is an object of a class of this
   *   module that holds it: an `nk_encoding_t` is a `Naraku::C::Encoding`,
   *   an `nk_parser_t` a `Naraku::C::Parser`, an `nk_head_cache_t` a
   *   `Naraku::C::HeadCache`, an `nk_prop_cache_t` a `Naraku::C::PropCache`,
   *   an `nk_node_t` in the arena of its parser a `Naraku::C::Node`, and an
   *   `nk_prism_encoding_t` a `Naraku::C::PrismEncoding`. The functions take
   *   and return the objects of these classes only (not the ones of the API,
   *   as a `Naraku::Encoding`), and the function named as the type of the
   *   data (`encoding_t`, `head_cache_t`, `parser_t`, `node_t`) reads its
   *   fields, as a Hash.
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
  VALUE mC = rb_define_module_under(mNaraku, "C");
  // The variable is for RDoc, which reads the description of a module where
  // the module is assigned.
  (void)mC;

  // A file is of a header of the C API, and defines the functions and the
  // constants of `Naraku::C` of the header, with the classes of its data.
  Init_naraku_encoding();
  Init_naraku_error();
  Init_naraku_limits();
  Init_naraku_match_options();
  Init_naraku_scheme();
  Init_naraku_syntax();
  Init_naraku_prism();
  Init_naraku_internal();
}
