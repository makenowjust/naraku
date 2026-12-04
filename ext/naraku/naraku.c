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

RUBY_FUNC_EXPORTED void Init_naraku(void) {
  rb_mNaraku = rb_define_module("Naraku");
  rb_eNarakuError = rb_define_class_under(rb_mNaraku, "Error", rb_eStandardError);
  rb_eNarakuParseError = rb_define_class_under(rb_mNaraku, "ParseError", rb_eNarakuError);

  rb_define_singleton_method(rb_mNaraku, "error_message", naraku_s_error_message, 1);
  rb_define_singleton_method(rb_mNaraku, "warning_message", naraku_s_warning_message, 1);

  rb_define_const(rb_mNaraku, "CASE_FOLD_MODE_FULL", INT2FIX(NK_CASE_FOLD_MODE_FULL));
  rb_define_const(rb_mNaraku, "CASE_FOLD_MODE_SIMPLE", INT2FIX(NK_CASE_FOLD_MODE_SIMPLE));
  rb_define_const(rb_mNaraku, "CASE_FOLD_LOCALE_NONE", INT2FIX(NK_CASE_FOLD_LOCALE_NONE));
  rb_define_const(rb_mNaraku, "CASE_FOLD_LOCALE_TURKIC", INT2FIX(NK_CASE_FOLD_LOCALE_TURKIC));
  rb_define_const(rb_mNaraku, "CASE_FOLD_LOCALE_LITHUANIAN", INT2FIX(NK_CASE_FOLD_LOCALE_LITHUANIAN));
  rb_define_const(rb_mNaraku, "CASE_FOLD_LOCALE_ASCII", INT2FIX(NK_CASE_FOLD_LOCALE_ASCII));

  Init_naraku_encoding();
  Init_naraku_parser();
}
