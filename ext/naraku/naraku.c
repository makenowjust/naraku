#include "naraku_ext.h"

VALUE rb_mNaraku;
VALUE rb_eNarakuError;
VALUE rb_eNarakuParseError;

void naraku_raise_error(nk_error_t err) {
  rb_raise(rb_eNarakuError, "%s", (const char*)nk_error_message(err));
}

static VALUE naraku_s_error_message(VALUE self, VALUE err) {
  const uint8_t* msg = nk_error_message((nk_error_t)NUM2INT(err));
  return msg != NULL ? rb_str_new_cstr((const char*)msg) : Qnil;
}

static VALUE naraku_s_warning_message(VALUE self, VALUE warning) {
  const uint8_t* msg = nk_warning_message((nk_warning_t)NUM2INT(warning));
  return msg != NULL ? rb_str_new_cstr((const char*)msg) : Qnil;
}

RUBY_FUNC_EXPORTED void Init_naraku(void) {
  rb_mNaraku = rb_define_module("Naraku");
  rb_eNarakuError = rb_define_class_under(rb_mNaraku, "Error", rb_eStandardError);
  rb_eNarakuParseError = rb_define_class_under(rb_mNaraku, "ParseError", rb_eNarakuError);

  rb_define_singleton_method(rb_mNaraku, "error_message", naraku_s_error_message, 1);
  rb_define_singleton_method(rb_mNaraku, "warning_message", naraku_s_warning_message, 1);

  rb_define_const(rb_mNaraku, "FOLD_DEFAULT", INT2FIX(NK_FOLD_DEFAULT));
  rb_define_const(rb_mNaraku, "FOLD_SIMPLE", INT2FIX(NK_FOLD_SIMPLE));
  rb_define_const(rb_mNaraku, "FOLD_TURKISH_AZERI", INT2FIX(NK_FOLD_TURKISH_AZERI));
  rb_define_const(rb_mNaraku, "FOLD_ASCII_ONLY", INT2FIX(NK_FOLD_ASCII_ONLY));
  rb_define_const(rb_mNaraku, "FOLD_LITHUANIAN", INT2FIX(NK_FOLD_LITHUANIAN));

  Init_naraku_encoding();
  Init_naraku_parser();
}
