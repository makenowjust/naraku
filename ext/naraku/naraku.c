#include "naraku_ext.h"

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

// Not checked: the C API takes an invalid case folding.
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
  return rb_obj_freeze(h);
}

VALUE naraku_c_codes_new(const uint32_t* codes, size_t len) {
  VALUE ary = rb_ary_new_capa((long)len);
  for (size_t i = 0; i < len; i++) {
    rb_ary_push(ary, UINT2NUM(codes[i]));
  }
  return ary;
}

static int freeze_field(VALUE key, VALUE value, VALUE unused) {
  naraku_c_freeze_value(value);
  return ST_CONTINUE;
}

// Only visit value trees created by the converters. Handles stay live and
// mutable. Freeze containers before visiting children to handle shared values.
VALUE naraku_c_freeze_value(VALUE value) {
  if (RB_OBJ_FROZEN(value)) return value;
  if (RB_TYPE_P(value, T_HASH)) {
    rb_obj_freeze(value);
    rb_hash_foreach(value, freeze_field, Qnil);
  } else if (RB_TYPE_P(value, T_ARRAY)) {
    rb_obj_freeze(value);
    for (long i = 0; i < RARRAY_LEN(value); i++) {
      naraku_c_freeze_value(RARRAY_AREF(value, i));
    }
  } else if (RB_TYPE_P(value, T_STRING)) {
    rb_obj_freeze(value);
  }
  return value;
}

RUBY_FUNC_EXPORTED void Init_naraku(void) {
  VALUE mNaraku = rb_define_module("Naraku");
  // `Naraku::C.NAME` calls `nk_NAME` of the public headers, and
  // `Naraku::C::NAME` is the macro or the enumerator `NK_NAME`;
  // `Naraku::Internal` is the same for `ink_NAME` and `INK_NAME`.
  //
  // - The arguments are the parameters in their order but the outputs (`out_*`); a `size_t cap` after an output is
  //   its capacity.
  // - A returned `nk_error_t` other than `NK_SUCCESS` raises `Naraku::C::Error`, but an error of the pattern that an
  //   `nk_parser_error_t` output places is in the result instead.
  // - The `nk_match_t` that a matching writes is an output, with all the positions of the program in `captures`.
  // - The result is the returned value (unless `void` or `nk_error_t`) and then the outputs: one as it is, more in an
  //   Array, `nil` for none.
  // - An output with a capacity has min(total, cap) elements, total being the returned `size_t` or `written`; one
  //   without has the returned `size_t` elements. A `const T**` and the `size_t*` after it are a frozen Array.
  // - Integers, enumerators and bits are Integers; `bool` is true or false. A struct, also one that a `const T*`
  //   without a length points to, is a Hash of all its fields.
  // - Bytes are a String; another pointer and a length, an Array. `nk_ranges_t` is an Array of inclusive Ranges, and
  //   `nk_strings_t` an Array of Arrays.
  // - Returned Hashes, Arrays and Strings are frozen, including nested values. State objects remain mutable.
  // - A pointer to `nk_NAME_t` that lives over the calls is an object of the class `NAME` in CamelCase, `nil` for
  //   NULL; `NAME_t(object)` reads its fields.
  // - There are no Symbols, keywords or default values.
  rb_define_module_under(mNaraku, "C");

  Init_naraku_encoding();
  Init_naraku_error();
  Init_naraku_limits();
  Init_naraku_bindings();
  Init_naraku_match_options();
  Init_naraku_scheme();
  Init_naraku_syntax();
  Init_naraku_prism();
  Init_naraku_internal();
  Init_naraku_engine();
  Init_naraku_compiler();
}
