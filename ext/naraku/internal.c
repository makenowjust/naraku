#include "naraku_ext.h"

#include <naraku/internal/syntax.h>

// ============================================================================
//
// `Naraku::Internal`: the functions of the internal headers
// (`naraku/internal/`), apart from `Naraku::C`.
//
// ============================================================================

/*
 * call-seq:
 *   lookup_prop_name(enc, mode, class_sets, string_escapes, name_buf) -> {kind:, char_prop:, string_prop:}
 *
 * `ink_lookup_prop_name`: the property that the name `name_buf` of `\p{...}`
 * (a String, in the scheme of `enc`) names in a pattern at a place whose
 * charset is of `mode`, as an `nk_prop_name_t` (`out_prop`).
 */
static VALUE
c_internal_lookup_prop_name(VALUE self, VALUE enc, VALUE mode, VALUE class_sets, VALUE string_escapes, VALUE name_buf) {
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  nk_charset_mode_t m = naraku_c_charset_mode(mode);
  StringValue(name_buf);
  nk_pbuf_t name = {
    .type = NK_PBUF_VIEW,
    .cap = 0,
    .bytes = NARAKU_BYTES_PTR(name_buf),
    .bytes_end = NARAKU_BYTES_PTR(name_buf) + NARAKU_BYTES_LEN(name_buf),
  };
  nk_prop_name_t prop = {NK_PROP_NAME_CHAR, 0, 0};
  nk_error_t err = ink_lookup_prop_name(encoding, m, RTEST(class_sets), RTEST(string_escapes), &name, &prop);
  RB_GC_GUARD(name_buf);
  naraku_c_check_error(err);
  return naraku_c_prop_name_new(&prop);
}

/*
 * call-seq:
 *   lookup_char_name(enc, mode, string_escapes, name_buf) -> [err, {kind:, string:}]
 *
 * `ink_lookup_char_name`: the error code, and the characters that the name
 * `name_buf` of `\N{...}` (a String, in the scheme of `enc`) names in a
 * pattern at a place whose charset is of `mode`, as an `nk_char_name_t`
 * (`out_char_name`, as `Naraku::C.encoding_char_name_lookup` gives it; `nil`
 * on an error).
 */
static VALUE c_internal_lookup_char_name(VALUE self, VALUE enc, VALUE mode, VALUE string_escapes, VALUE name_buf) {
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  nk_charset_mode_t m = naraku_c_charset_mode(mode);
  StringValue(name_buf);
  nk_pbuf_t name = {
    .type = NK_PBUF_VIEW,
    .cap = 0,
    .bytes = NARAKU_BYTES_PTR(name_buf),
    .bytes_end = NARAKU_BYTES_PTR(name_buf) + NARAKU_BYTES_LEN(name_buf),
  };
  nk_char_name_t char_name = {NK_CHAR_NAME_CHAR, {0}};
  nk_error_t err = ink_lookup_char_name(encoding, m, RTEST(string_escapes), &name, &char_name);
  RB_GC_GUARD(name_buf);
  return rb_ary_new_from_args(2, INT2FIX(err), err == NK_SUCCESS ? naraku_c_char_name_new(&char_name) : Qnil);
}

void Init_naraku_internal(void) {
  VALUE mNaraku = rb_define_module("Naraku");
  /*
   * The functions of the internal headers of Naraku (`naraku/internal/`): the
   * function `ink_NAME` is `Naraku::Internal.NAME`, with the arguments and the
   * results as the functions of `Naraku::C` have them. They are not a part of
   * the API of the extension, and not of `Naraku::C`, which is the public C
   * API: they may change, and a function moves to `Naraku::C` when the C API
   * has it.
   *
   * :nodoc:
   */
  VALUE mInternal = rb_define_module_under(mNaraku, "Internal");

  rb_define_module_function(mInternal, "lookup_prop_name", c_internal_lookup_prop_name, 5);
  rb_define_module_function(mInternal, "lookup_char_name", c_internal_lookup_char_name, 4);
}
