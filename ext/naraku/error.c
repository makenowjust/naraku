#include "naraku_ext.h"

#include <naraku/error.h>
#include <naraku/internal/error_messages.h>  // for the list of the error and warning codes

// ============================================================================
//
// `Naraku::C`: the errors and the warnings (`naraku/error.h`).
//
// ============================================================================

// `Naraku::C::Error`: the error that a function of `Naraku::C` or
// `Naraku::Internal` raises when its function in C returns an error code,
// with the code (`code`) and its message (`nk_error_message`).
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

// The error code, `nil` for an error made without one.
static VALUE c_error_code(VALUE self) {
  return rb_attr_get(self, id_code);
}

static VALUE c_error_category(VALUE self, VALUE err) {
  return INT2FIX(nk_error_category((nk_error_t)NUM2INT(err)));
}

static VALUE c_error_message(VALUE self, VALUE err) {
  const uint8_t* message = nk_error_message((nk_error_t)NUM2INT(err));
  return message != NULL ? rb_str_new_cstr((const char*)message) : Qnil;
}

static VALUE c_warning_message(VALUE self, VALUE warning) {
  const uint8_t* message = nk_warning_message((nk_warning_t)NUM2INT(warning));
  return message != NULL ? rb_str_new_cstr((const char*)message) : Qnil;
}

#define DEFINE_CONSTANT(name) rb_define_const(mC, &(#name)[sizeof("NK_") - 1], INT2FIX(name))

#define DEFINE_CODE(code, message) rb_define_const(mC, &(#code)[sizeof("NK_") - 1], INT2FIX(code));

void Init_naraku_error(void) {
  VALUE mNaraku = rb_define_module("Naraku");
  VALUE mC = rb_define_module_under(mNaraku, "C");

  rb_define_module_function(mC, "error_category", c_error_category, 1);
  rb_define_module_function(mC, "error_message", c_error_message, 1);
  rb_define_module_function(mC, "warning_message", c_warning_message, 1);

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
