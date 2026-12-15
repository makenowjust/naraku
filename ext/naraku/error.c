#include "naraku_ext.h"

#include <naraku/error.h>
#include <naraku/internal/error_messages.h>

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

#define DEFINE_CONSTANT(name) rb_define_const(mC, &(#name)[sizeof("NK_") - 1], INT2FIX(name))

#define DEFINE_CODE(code, message) rb_define_const(mC, &(#code)[sizeof("NK_") - 1], INT2FIX(code));

void Init_naraku_error(void) {
  VALUE mNaraku = rb_define_module("Naraku");
  VALUE mC = rb_define_module_under(mNaraku, "C");

  id_code = rb_intern("@code");
  c_eError = rb_define_class_under(mC, "Error", rb_eStandardError);
  rb_define_method(c_eError, "code", c_error_code, 0);

  rb_define_const(mC, "SUCCESS", INT2FIX(NK_SUCCESS));

  INK_PARSER_ERROR_MESSAGES(DEFINE_CODE)
  INK_NON_PARSER_ERROR_MESSAGES(DEFINE_CODE)

  INK_WARNING_MESSAGES(DEFINE_CODE)

  DEFINE_CONSTANT(NK_ERROR_CATEGORY_SUCCESS);
  DEFINE_CONSTANT(NK_ERROR_CATEGORY_RESOURCE);
  DEFINE_CONSTANT(NK_ERROR_CATEGORY_INTERNAL);
  DEFINE_CONSTANT(NK_ERROR_CATEGORY_API_MISUSE);
  DEFINE_CONSTANT(NK_ERROR_CATEGORY_PATTERN);
  DEFINE_CONSTANT(NK_ERROR_CATEGORY_LIMIT);
  DEFINE_CONSTANT(NK_ERROR_CATEGORY_INPUT);
}
