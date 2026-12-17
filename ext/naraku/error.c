#include "naraku_ext.h"

#include <naraku/error.h>

static VALUE c_eError;

static ID id_code;

void naraku_c_check_error(nk_error_t err) {
  if (err == NK_SUCCESS) {
    return;
  }
  VALUE error = rb_exc_new_cstr(c_eError, (const char*)nk_error_message(err));
  rb_ivar_set(error, id_code, INT2FIX(err));
  rb_exc_raise(error);
}

static VALUE c_error_code(VALUE self) {
  return rb_attr_get(self, id_code);
}

void Init_naraku_error(void) {
  VALUE mNaraku = rb_define_module("Naraku");
  VALUE mC = rb_define_module_under(mNaraku, "C");

  id_code = rb_intern("@code");
  c_eError = rb_define_class_under(mC, "Error", rb_eStandardError);
  rb_define_method(c_eError, "code", c_error_code, 0);
}
