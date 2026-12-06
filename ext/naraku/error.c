#include "naraku_ext.h"

#include <naraku/error.h>
#include <naraku/internal/error_messages.h>  // for the list of the error and warning codes

// ============================================================================
//
// `Naraku::C`: the errors and the warnings (`naraku/error.h`).
//
// ============================================================================

/*
 * call-seq:
 *   error_category(err) -> integer
 *
 * `nk_error_category`: the category of the error code `err`, an
 * `ERROR_CATEGORY_*`.
 */
static VALUE c_error_category(VALUE self, VALUE err) {
  return INT2FIX(nk_error_category((nk_error_t)NUM2INT(err)));
}

/*
 * call-seq:
 *   error_message(err) -> string or nil
 *
 * `nk_error_message`: the message of the error code `err`, or `nil` (`NULL`)
 * for `SUCCESS`.
 */
static VALUE c_error_message(VALUE self, VALUE err) {
  const uint8_t* message = nk_error_message((nk_error_t)NUM2INT(err));
  return message != NULL ? rb_str_new_cstr((const char*)message) : Qnil;
}

/*
 * call-seq:
 *   warning_message(warning) -> string or nil
 *
 * `nk_warning_message`: the message of the warning code `warning`.
 */
static VALUE c_warning_message(VALUE self, VALUE warning) {
  const uint8_t* message = nk_warning_message((nk_warning_t)NUM2INT(warning));
  return message != NULL ? rb_str_new_cstr((const char*)message) : Qnil;
}

/*
 * Defines the constant of `Naraku::C` of an enumerator of `naraku/error.h`,
 * by its name without `NK_`.
 */
#define DEFINE_CONSTANT(name) rb_define_const(mC, &(#name)[sizeof("NK_") - 1], INT2FIX(name))

/*
 * Defines the constant of `Naraku::C` of the error or warning code `code` of
 * a list of the codes, by its name without `NK_` (e.g.,
 * `Naraku::C::ERR_KEEP_IN_LOOKAROUND`, `Naraku::C::WARN_UNKNOWN_ESCAPE`).
 */
#define DEFINE_CODE(code, message) rb_define_const(mC, &(#code)[sizeof("NK_") - 1], INT2FIX(code));

void Init_naraku_error(void) {
  VALUE mNaraku = rb_define_module("Naraku");
  VALUE mC = rb_define_module_under(mNaraku, "C");

  rb_define_module_function(mC, "error_category", c_error_category, 1);
  rb_define_module_function(mC, "error_message", c_error_message, 1);
  rb_define_module_function(mC, "warning_message", c_warning_message, 1);

  /* The code of no error (`NK_SUCCESS`), which a function returns in the place of an error code. */
  rb_define_const(mC, "SUCCESS", INT2FIX(NK_SUCCESS));

  /* The codes of the errors (`nk_error_t`), which the functions return. */
  INK_PARSER_ERROR_MESSAGES(DEFINE_CODE)
  INK_NON_PARSER_ERROR_MESSAGES(DEFINE_CODE)

  /* The codes of the warnings (`nk_warning_t`). */
  INK_WARNING_MESSAGES(DEFINE_CODE)

  /* The categories of the errors (`nk_error_category_t`), which `error_category` returns. */
  DEFINE_CONSTANT(NK_ERROR_CATEGORY_SUCCESS);
  DEFINE_CONSTANT(NK_ERROR_CATEGORY_RESOURCE);
  DEFINE_CONSTANT(NK_ERROR_CATEGORY_INTERNAL);
  DEFINE_CONSTANT(NK_ERROR_CATEGORY_API_MISUSE);
  DEFINE_CONSTANT(NK_ERROR_CATEGORY_PATTERN);
  DEFINE_CONSTANT(NK_ERROR_CATEGORY_LIMIT);
  DEFINE_CONSTANT(NK_ERROR_CATEGORY_INPUT);
}
