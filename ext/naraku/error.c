#include "naraku_ext.h"

#include <naraku/error.h>
#include <naraku/internal/error_messages.h>  // for the list of the error and warning codes

// ============================================================================
//
// `Naraku::C`: the errors and the warnings (`naraku/error.h`).
//
// ============================================================================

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
