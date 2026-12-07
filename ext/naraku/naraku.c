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
  // `Naraku::C.NAME` calls `nk_NAME` of the public headers, and
  // `Naraku::C::NAME` is the macro or the enumerator `NK_NAME`;
  // `Naraku::Internal` is the same for `ink_NAME` and `INK_NAME`.
  //
  // - The arguments are the parameters in their order, but the outputs
  //   (`out_*`). A `size_t cap` after an output is its capacity.
  // - A returned `nk_error_t` other than `NK_SUCCESS` raises
  //   `Naraku::C::Error`.
  // - The result is the returned value (unless `void` or `nk_error_t`) and
  //   then the outputs: one as it is, more in an Array, `nil` for none.
  // - An output with a capacity has min(total, cap) elements, where total is
  //   the returned `size_t`, or the `written` of the returned struct. An output
  //   without one (`nk_encoding_fold`, `nk_encoding_unfold`) has the returned
  //   `size_t` elements. A `const T**` and the `size_t*` after it, the
  //   elements that the C has (`nk_encoding_fold_classes_cached`): a frozen
  //   Array.
  // - An integer, an enumerator, a set of bits: Integer. `bool`: true or false.
  // - A struct, also one that a `const T*` without a length points to: a Hash
  //   of all its fields.
  // - Bytes (a `const uint8_t*` and a length, or two pointers) and `nk_pbuf_t`:
  //   a String. Another pointer and a length: an Array.
  // - `nk_ranges_t`: an Array of inclusive Ranges. `nk_strings_t`: an Array of
  //   Arrays.
  // - What a `_cached` function gives from the cache is frozen, the Arrays and
  //   the Ranges in it too; the results of the other functions are not.
  // - A pointer to `nk_NAME_t` that lives over the calls: an object of the
  //   class `NAME` in CamelCase (`Naraku::C::Encoding`), `nil` for NULL.
  //   `NAME_t(object)` reads its fields as a Hash.
  // - There are no Symbols, keywords or default values.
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
  Init_naraku_engine();
  Init_naraku_compiler();
}
