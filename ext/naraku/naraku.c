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
    (nk_case_fold_kind_t)NUM2INT(NARAKU_C_FIELD(hash, "kind")),
    (nk_case_fold_locale_t)NUM2INT(NARAKU_C_FIELD(hash, "locale")),
  };
  return case_fold;
}

VALUE naraku_c_case_fold_new(nk_case_fold_t case_fold) {
  VALUE h = rb_hash_new();
  rb_hash_aset(h, ID2SYM(rb_intern("kind")), INT2FIX(case_fold.kind));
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
  rb_define_module_under(mNaraku, "C");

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
