#include "naraku_ext.h"

#include <ruby/encoding.h>

#include <naraku/internal/syntax.h>

#include <string.h>

// ============================================================================
//
// `Naraku::C`: the parser (`naraku/syntax.h`).
//
// ============================================================================

#define SYM(name) ID2SYM(rb_intern(name))
#define SET(h, key, value) rb_hash_aset((h), SYM(key), (value))

// ----------------------------------------------------------------------------
// `Naraku::C::ParseResult`: an `nk_parse_result_t` and the copy of its pattern
// ----------------------------------------------------------------------------

void naraku_c_forget_parse_result(naraku_c_parse_result_data_t* data) {
  data->result = NULL;
  if (data->kept_size > 0) {
    rb_gc_adjust_memory_usage(-(ssize_t)data->kept_size);
    data->kept_size = 0;
  }
  xfree(data->pattern);
  data->pattern = NULL;
}

static void parse_result_data_free(void* ptr) {
  naraku_c_parse_result_data_t* data = (naraku_c_parse_result_data_t*)ptr;
  nk_parse_result_free(data->result);
  naraku_c_forget_parse_result(data);
  xfree(data);
}

static const rb_data_type_t parse_result_type = {
  .wrap_struct_name = "Naraku::C::ParseResult",
  .function = {.dmark = NULL, .dfree = parse_result_data_free, .dsize = NULL},
  .flags = RUBY_TYPED_FREE_IMMEDIATELY,
};

static VALUE c_cParseResult;

naraku_c_parse_result_data_t* naraku_c_parse_result_data(VALUE obj) {
  naraku_c_parse_result_data_t* data = (naraku_c_parse_result_data_t*)rb_check_typeddata(obj, &parse_result_type);
  if (data->result == NULL) {
    rb_raise(rb_eArgError, "the parse result is freed");
  }
  return data;
}

const nk_parse_result_t* naraku_c_parse_result_get(VALUE result) {
  return naraku_c_parse_result_data(result)->result;
}

// ----------------------------------------------------------------------------
// `Naraku::C::Node`: the root of a tree of `nk_parse_result_root`
// ----------------------------------------------------------------------------

static const nk_node_t* node_get(VALUE obj, naraku_c_parse_result_data_t** out_result) {
  const nk_node_t* root = naraku_c_node_get(obj);
  *out_result = naraku_c_parse_result_data(rb_ivar_get(obj, rb_intern("kikyo_parent")));
  return root;
}

// ----------------------------------------------------------------------------
// The parser
// ----------------------------------------------------------------------------

VALUE naraku_c_parse_result_new(VALUE pattern_bytes, naraku_c_parse_result_data_t** out) {
  naraku_c_parse_result_data_t* data;
  VALUE obj = TypedData_Make_Struct(c_cParseResult, naraku_c_parse_result_data_t, &parse_result_type, data);
  data->result = NULL;
  data->kept_size = 0;
  data->encindex = rb_enc_get_index(pattern_bytes);
  data->pattern_len = NARAKU_BYTES_LEN(pattern_bytes);
  data->pattern = ALLOC_N(uint8_t, data->pattern_len > 0 ? data->pattern_len : 1);
  memcpy(data->pattern, RSTRING_PTR(pattern_bytes), data->pattern_len);

  *out = data;
  return obj;
}

void naraku_c_parse_result_finish(naraku_c_parse_result_data_t* data, nk_error_t err) {
  if (data->result == NULL) {
    naraku_c_check_error(err);
  }
  data->kept_size = ink_parse_result_memory_size(data->result);
  rb_gc_adjust_memory_usage((ssize_t)data->kept_size);
}

VALUE naraku_c_capture_name(VALUE result, const uint8_t* bytes, size_t length) {
  if (bytes == NULL) {
    return Qnil;
  }
  int index = naraku_c_parse_result_data(result)->encindex;
  VALUE name = rb_str_new((const char*)bytes, (long)length);
  rb_enc_associate_index(name, index);
  return name;
}

static VALUE bytes_to_str(const uint8_t* bytes, size_t len, int encindex) {
  VALUE str = rb_str_new((const char*)bytes, (long)len);
  rb_enc_associate_index(str, encindex);
  return str;
}

static VALUE name_to_str(const nk_char_name_ref_t* name, int encindex) {
  return bytes_to_str(name->name_bytes, name->name_bytes_len, encindex);
}

// ----------------------------------------------------------------------------
// The tree as Hashes
// ----------------------------------------------------------------------------

static void set_char_settings(VALUE h, const nk_char_settings_t* settings) {
  SET(h, "ignore_case", NK_RBOOL(settings->ignore_case));
  SET(h, "case_fold", naraku_c_case_fold_new(settings->case_fold));
  SET(h, "charset_mode", INT2FIX(settings->charset_mode));
}

static VALUE class_expr_to_h(const naraku_c_parse_result_data_t* data, const nk_class_expr_t* expr) {
  VALUE h = rb_hash_new();
  SET(h, "type", INT2FIX(expr->type));
  SET(h, "span_offset", SIZET2NUM(expr->span_offset));
  SET(h, "span_length", SIZET2NUM(expr->span_length));

  switch (expr->type) {
    case NK_CLASS_EXPR_CODE:
      SET(h, "code", UINT2NUM(expr->data.code.code));
      break;
    case NK_CLASS_EXPR_RANGE:
      if (expr->data.range.begin_name != NULL) {
        SET(h, "begin_name", name_to_str(expr->data.range.begin_name, data->encindex));
        SET(h, "begin_name_offset", SIZET2NUM(expr->data.range.begin_name->name_offset));
        SET(h, "begin_name_length", SIZET2NUM(expr->data.range.begin_name->name_length));
      } else {
        SET(h, "begin_code", UINT2NUM(expr->data.range.begin_code));
      }
      if (expr->data.range.end_name != NULL) {
        SET(h, "end_name", name_to_str(expr->data.range.end_name, data->encindex));
        SET(h, "end_name_offset", SIZET2NUM(expr->data.range.end_name->name_offset));
        SET(h, "end_name_length", SIZET2NUM(expr->data.range.end_name->name_length));
      } else {
        SET(h, "end_code", UINT2NUM(expr->data.range.end_code));
      }
      break;
    case NK_CLASS_EXPR_CHAR_TYPE:
      SET(h, "is_positive", NK_RBOOL(expr->data.char_type.is_positive));
      SET(h, "is_ascii_only", NK_RBOOL(expr->data.char_type.is_ascii_only));
      SET(h, "char_type", INT2FIX(expr->data.char_type.char_type));
      break;
    case NK_CLASS_EXPR_POSIX_BRACKET:
      SET(h, "is_positive", NK_RBOOL(expr->data.posix_bracket.is_positive));
      SET(h, "is_ascii_only", NK_RBOOL(expr->data.posix_bracket.is_ascii_only));
      SET(h, "posix_bracket", INT2FIX(expr->data.posix_bracket.posix_bracket));
      break;
    case NK_CLASS_EXPR_CHAR_PROP:
      SET(h, "is_positive", NK_RBOOL(expr->data.char_prop.is_positive));
      SET(
        h,
        "name",
        bytes_to_str(expr->data.char_prop.name_bytes, expr->data.char_prop.name_bytes_len, data->encindex)
      );
      SET(h, "name_offset", SIZET2NUM(expr->data.char_prop.name_offset));
      SET(h, "name_length", SIZET2NUM(expr->data.char_prop.name_length));
      break;
    case NK_CLASS_EXPR_CHAR_NAME:
      SET(h, "name", name_to_str(&expr->data.char_name, data->encindex));
      SET(h, "name_offset", SIZET2NUM(expr->data.char_name.name_offset));
      SET(h, "name_length", SIZET2NUM(expr->data.char_name.name_length));
      break;
    case NK_CLASS_EXPR_STRING:
    case NK_CLASS_EXPR_UNION:
    case NK_CLASS_EXPR_INTERSECTION:
    case NK_CLASS_EXPR_DIFFERENCE:
    case NK_CLASS_EXPR_SYMMETRIC_DIFFERENCE:
    {
      VALUE children = rb_ary_new();
      for (size_t i = 0; i < expr->data.nary.children_len; i++) {
        rb_ary_push(children, class_expr_to_h(data, expr->data.nary.children[i]));
      }
      SET(h, "children", children);
      break;
    }
    case NK_CLASS_EXPR_COMPLEMENT:
      SET(h, "child", class_expr_to_h(data, expr->data.complement.child));
      break;
  }
  return h;
}

// `nil` on an error.
static VALUE resolved_capture_nums(const naraku_c_parse_result_data_t* data, const nk_node_t* node, size_t count) {
  if (count == 0) {
    return rb_ary_new();
  }
  VALUE heap = 0;
  uint32_t* nums = ALLOCV_N(uint32_t, heap, count);
  nk_error_t err = nk_node_get_resolved_capture_nums(data->result, node, nums);
  VALUE ary = err == NK_SUCCESS ? naraku_c_codes_new(nums, count) : Qnil;
  ALLOCV_END(heap);
  return ary;
}

static VALUE node_to_h(const naraku_c_parse_result_data_t* data, const nk_node_t* node) {
  if (node == NULL) {
    return Qnil;
  }

  VALUE h = rb_hash_new();
  SET(h, "type", INT2FIX(node->type));
  SET(h, "span_offset", SIZET2NUM(node->span_offset));
  SET(h, "span_length", SIZET2NUM(node->span_length));

  switch (node->type) {
    case NK_NODE_TYPE_LITERAL:
    {
      const nk_literal_node_t* literal = (const nk_literal_node_t*)node;
      SET(h, "buf", bytes_to_str(literal->bytes, literal->bytes_len, data->encindex));
      set_char_settings(h, &literal->char_settings);
      break;
    }
    case NK_NODE_TYPE_CHAR_CLASS:
    {
      const nk_char_class_node_t* char_class = (const nk_char_class_node_t*)node;
      SET(h, "class_sets", NK_RBOOL(char_class->class_sets));
      SET(h, "string_escapes", NK_RBOOL(char_class->string_escapes));
      set_char_settings(h, &char_class->char_settings);
      SET(h, "expr", class_expr_to_h(data, char_class->expr));
      break;
    }
    case NK_NODE_TYPE_CHAR_TYPE:
    {
      const nk_char_type_node_t* char_type = (const nk_char_type_node_t*)node;
      set_char_settings(h, &char_type->char_settings);
      SET(h, "is_positive", NK_RBOOL(char_type->is_positive));
      SET(h, "is_ascii_only", NK_RBOOL(char_type->is_ascii_only));
      SET(h, "char_type", INT2FIX(char_type->char_type));
      break;
    }
    case NK_NODE_TYPE_CHAR_PROP:
    {
      const nk_char_prop_node_t* char_prop = (const nk_char_prop_node_t*)node;
      set_char_settings(h, &char_prop->char_settings);
      SET(h, "class_sets", NK_RBOOL(char_prop->class_sets));
      SET(h, "string_escapes", NK_RBOOL(char_prop->string_escapes));
      SET(h, "is_positive", NK_RBOOL(char_prop->is_positive));
      SET(h, "name", bytes_to_str(char_prop->name_bytes, char_prop->name_bytes_len, data->encindex));
      SET(h, "name_offset", SIZET2NUM(char_prop->name_offset));
      SET(h, "name_length", SIZET2NUM(char_prop->name_length));
      break;
    }
    case NK_NODE_TYPE_CHAR_NAME:
    {
      const nk_char_name_node_t* char_name = (const nk_char_name_node_t*)node;
      set_char_settings(h, &char_name->char_settings);
      SET(h, "string_escapes", NK_RBOOL(char_name->string_escapes));
      SET(h, "name", name_to_str(&char_name->name, data->encindex));
      SET(h, "name_offset", SIZET2NUM(char_name->name.name_offset));
      SET(h, "name_length", SIZET2NUM(char_name->name.name_length));
      break;
    }
    case NK_NODE_TYPE_DOT:
      SET(h, "allows_newline", NK_RBOOL(((const nk_dot_node_t*)node)->allows_newline));
      break;
    case NK_NODE_TYPE_GRAPHEME_CLUSTER:
      SET(h, "charset_mode", INT2FIX(((const nk_grapheme_cluster_node_t*)node)->charset_mode));
      break;
    case NK_NODE_TYPE_NEWLINE:
    case NK_NODE_TYPE_KEEP:
    case NK_NODE_TYPE_UNKNOWN:
      break;
    case NK_NODE_TYPE_BACK_REF:
    {
      const nk_back_ref_node_t* back_ref = (const nk_back_ref_node_t*)node;
      bool by_name = back_ref->target_kind == NK_REF_TARGET_KIND_NAME;
      SET(h, "target_kind", INT2FIX(back_ref->target_kind));
      set_char_settings(h, &back_ref->char_settings);
      SET(h, "has_name", NK_RBOOL(by_name));
      SET(h, "name", by_name ? bytes_to_str(back_ref->name_bytes, back_ref->name_bytes_len, data->encindex) : Qnil);
      SET(h, "capture_num", by_name ? Qnil : UINT2NUM(back_ref->capture_num));
      SET(h, "resolved_capture_nums", resolved_capture_nums(data, node, back_ref->resolved_capture_num_count));
      SET(h, "has_depth", NK_RBOOL(back_ref->has_depth));
      SET(h, "depth", back_ref->has_depth ? INT2NUM(back_ref->depth) : Qnil);
      break;
    }
    case NK_NODE_TYPE_CALL:
    {
      const nk_call_node_t* call = (const nk_call_node_t*)node;
      SET(h, "target_kind", INT2FIX(call->target_kind));
      bool by_name = call->target_kind == NK_CALL_TARGET_KIND_NAME;
      SET(h, "has_name", NK_RBOOL(by_name));
      SET(h, "name", by_name ? bytes_to_str(call->name_bytes, call->name_bytes_len, data->encindex) : Qnil);
      SET(h, "capture_num", call->target_kind == NK_CALL_TARGET_KIND_CAPTURE_NUM ? UINT2NUM(call->capture_num) : Qnil);
      SET(h, "resolved_capture_num", UINT2NUM(call->resolved_capture_num));
      break;
    }
    case NK_NODE_TYPE_ASSERTION:
    {
      const nk_assertion_node_t* assertion = (const nk_assertion_node_t*)node;
      SET(h, "assertion_type", INT2FIX(assertion->type));
      SET(h, "charset_mode", INT2FIX(assertion->charset_mode));
      SET(h, "is_ascii_only", NK_RBOOL(assertion->is_ascii_only));
      SET(h, "child", node_to_h(data, assertion->child));
      break;
    }
    case NK_NODE_TYPE_QUANTIFIER:
    {
      const nk_quantifier_node_t* quantifier = (const nk_quantifier_node_t*)node;
      SET(h, "min", UINT2NUM(quantifier->min));
      SET(h, "has_max", NK_RBOOL(quantifier->has_max));
      SET(h, "max", quantifier->has_max ? UINT2NUM(quantifier->max) : Qnil);
      SET(h, "quantifier_type", INT2FIX(quantifier->type));
      SET(h, "child", node_to_h(data, quantifier->child));
      break;
    }
    case NK_NODE_TYPE_CAPTURE:
    {
      const nk_capture_node_t* capture = (const nk_capture_node_t*)node;
      SET(h, "has_name", NK_RBOOL(capture->has_name));
      SET(
        h,
        "name",
        capture->has_name ? bytes_to_str(capture->name_bytes, capture->name_bytes_len, data->encindex) : Qnil
      );
      SET(h, "name_offset", capture->has_name ? SIZET2NUM(capture->name_offset) : Qnil);
      SET(h, "name_length", capture->has_name ? SIZET2NUM(capture->name_length) : Qnil);
      SET(h, "capture_num", UINT2NUM(capture->capture_num));
      SET(h, "child", node_to_h(data, capture->child));
      break;
    }
    case NK_NODE_TYPE_GROUP:
    {
      const nk_group_node_t* group = (const nk_group_node_t*)node;
      SET(h, "has_flags", NK_RBOOL(group->has_flags));
      SET(h, "child", node_to_h(data, group->child));
      break;
    }
    case NK_NODE_TYPE_ATOMIC:
      SET(h, "child", node_to_h(data, ((const nk_atomic_node_t*)node)->child));
      break;
    case NK_NODE_TYPE_ABSENCE:
      SET(h, "child", node_to_h(data, ((const nk_absence_node_t*)node)->child));
      break;
    case NK_NODE_TYPE_CONDITIONAL:
    {
      const nk_conditional_node_t* conditional = (const nk_conditional_node_t*)node;
      bool by_name = conditional->target_kind == NK_REF_TARGET_KIND_NAME;
      SET(h, "target_kind", INT2FIX(conditional->target_kind));
      SET(h, "has_name", NK_RBOOL(by_name));
      SET(
        h,
        "name",
        by_name ? bytes_to_str(conditional->name_bytes, conditional->name_bytes_len, data->encindex) : Qnil
      );
      SET(h, "capture_num", by_name ? Qnil : UINT2NUM(conditional->capture_num));
      SET(h, "resolved_capture_nums", resolved_capture_nums(data, node, conditional->resolved_capture_num_count));
      SET(h, "has_depth", NK_RBOOL(conditional->has_depth));
      SET(h, "depth", conditional->has_depth ? INT2NUM(conditional->depth) : Qnil);
      SET(h, "yes_child", node_to_h(data, conditional->yes_child));
      SET(h, "no_child", node_to_h(data, conditional->no_child));
      break;
    }
    case NK_NODE_TYPE_CONCAT:
    case NK_NODE_TYPE_ALT:
    {
      nk_node_t* const* list;
      size_t len;
      if (node->type == NK_NODE_TYPE_CONCAT) {
        const nk_concat_node_t* concat = (const nk_concat_node_t*)node;
        list = concat->children;
        len = concat->children_len;
      } else {
        const nk_alt_node_t* alt = (const nk_alt_node_t*)node;
        list = alt->children;
        len = alt->children_len;
      }
      VALUE children = rb_ary_new();
      for (size_t i = 0; i < len; i++) {
        rb_ary_push(children, node_to_h(data, list[i]));
      }
      SET(h, "children", children);
      break;
    }
  }
  return h;
}

static VALUE c_node_t(VALUE self, VALUE node) {
  naraku_c_parse_result_data_t* data;
  const nk_node_t* root = node_get(node, &data);
  VALUE tree = node_to_h(data, root);
  RB_GC_GUARD(node);
  return naraku_c_freeze_value(tree);
}

// ----------------------------------------------------------------------------
// `Naraku::C.parse_light`: the light parser
// ----------------------------------------------------------------------------

static VALUE get_callback(VALUE hash, VALUE key, const char* name) {
  VALUE callback = naraku_c_field(hash, key, name);
  if (!NIL_P(callback) && !rb_respond_to(callback, rb_intern("call"))) {
    rb_raise(rb_eTypeError, "a callback is nil or answers call: %s", name);
  }
  return callback;
}

typedef struct {
  naraku_c_light_parse_t* parse;
  VALUE callback;
  int code;
  size_t offset;
  size_t length;
} report_t;

static VALUE call_report(VALUE arg) {
  report_t* report = (report_t*)arg;
  VALUE args[4] = {
    report->parse->data,
    INT2FIX(report->code),
    SIZET2NUM(report->offset),
    SIZET2NUM(report->length),
  };
  return rb_funcallv(report->callback, rb_intern("call"), 4, args);
}

static void report(naraku_c_light_parse_t* parse, VALUE callback, int code, size_t offset, size_t length) {
  if (parse->state != 0) {
    return;
  }
  report_t arg = {parse, callback, code, offset, length};
  rb_protect(call_report, (VALUE)&arg, &parse->state);
}

static void on_warning(void* data, nk_warning_t warning, size_t offset, size_t length) {
  naraku_c_light_parse_t* parse = data;
  report(parse, parse->warning, (int)warning, offset, length);
}

static void on_error(void* data, nk_error_t error, size_t offset, size_t length) {
  naraku_c_light_parse_t* parse = data;
  report(parse, parse->error, (int)error, offset, length);
}

typedef struct {
  naraku_c_light_parse_t* parse;
  const uint8_t* name_bytes;
  size_t name_bytes_len;
  size_t name_offset;
  size_t name_length;
  const uint32_t* capture_nums;
  size_t capture_nums_len;
} named_capture_t;

static VALUE call_named_capture(VALUE arg) {
  named_capture_t* capture = (named_capture_t*)arg;
  VALUE name = rb_str_new((const char*)capture->name_bytes, (long)capture->name_bytes_len);
  rb_enc_associate_index(name, capture->parse->encindex);
  VALUE args[5] = {
    capture->parse->data,
    name,
    SIZET2NUM(capture->name_offset),
    SIZET2NUM(capture->name_length),
    naraku_c_codes_new(capture->capture_nums, capture->capture_nums_len),
  };
  return rb_funcallv(capture->parse->named_capture, rb_intern("call"), 5, args);
}

static void on_named_capture(
  void* data,
  const uint8_t* name_bytes,
  size_t name_bytes_len,
  size_t name_offset,
  size_t name_length,
  const uint32_t* capture_nums,
  size_t capture_nums_len
) {
  naraku_c_light_parse_t* parse = data;
  if (parse->state != 0) {
    return;
  }
  named_capture_t arg = {
    parse,
    name_bytes,
    name_bytes_len,
    name_offset,
    name_length,
    capture_nums,
    capture_nums_len,
  };
  rb_protect(call_named_capture, (VALUE)&arg, &parse->state);
}

void naraku_c_light_parse_begin(naraku_c_light_parse_t* parse, VALUE pattern_bytes, VALUE options, VALUE callbacks) {
  StringValue(pattern_bytes);
  parse->options = naraku_c_parser_options_get(options);
  VALUE hash = naraku_c_struct(callbacks, 4);
  parse->data = NARAKU_C_FIELD(hash, "data");
  parse->warning = get_callback(hash, SYM("warning"), "warning");
  parse->named_capture = get_callback(hash, SYM("named_capture"), "named_capture");
  parse->error = get_callback(hash, SYM("error"), "error");
  parse->encindex = rb_enc_get_index(pattern_bytes);
  parse->state = 0;
  parse->callbacks = (nk_parse_light_callbacks_t){
    .data = parse,
    .warning = NIL_P(parse->warning) ? NULL : on_warning,
    .named_capture = NIL_P(parse->named_capture) ? NULL : on_named_capture,
    .error = NIL_P(parse->error) ? NULL : on_error,
  };

  parse->pattern = rb_str_new_frozen(pattern_bytes);
  parse->pattern_bytes = NARAKU_BYTES_PTR(parse->pattern);
  parse->pattern_bytes_len = NARAKU_BYTES_LEN(parse->pattern);
}

VALUE naraku_c_light_parse_end(naraku_c_light_parse_t* parse, const nk_parse_light_result_t* result) {
  RB_GC_GUARD(parse->pattern);
  if (parse->state != 0) {
    rb_jump_tag(parse->state);
  }

  VALUE h = rb_hash_new();
  SET(h, "error", INT2FIX(result->error));
  SET(h, "error_offset", SIZET2NUM(result->error_offset));
  SET(h, "error_length", SIZET2NUM(result->error_length));
  SET(h, "num_capture_groups", UINT2NUM(result->num_capture_groups));
  SET(h, "has_named_captures", NK_RBOOL(result->has_named_captures));
  SET(h, "encoding", INT2FIX(result->encoding));
  return h;
}

// ----------------------------------------------------------------------------
// `Naraku::C.parse_fragments`: the fragments of a literal
// ----------------------------------------------------------------------------

typedef struct {
  naraku_c_fragments_parse_t* parse;
  int code;
  size_t fragment_index;
  size_t offset;
  size_t length;
} fragment_report_t;

static VALUE call_fragment_report(VALUE arg) {
  fragment_report_t* report = (fragment_report_t*)arg;
  VALUE args[5] = {
    report->parse->data,
    INT2FIX(report->code),
    SIZET2NUM(report->fragment_index),
    SIZET2NUM(report->offset),
    SIZET2NUM(report->length),
  };
  return rb_funcallv(report->parse->error, rb_intern("call"), 5, args);
}

static void on_fragment_error(void* data, nk_error_t error, size_t fragment_index, size_t offset, size_t length) {
  naraku_c_fragments_parse_t* parse = data;
  if (parse->state != 0) {
    return;
  }
  fragment_report_t arg = {parse, (int)error, fragment_index, offset, length};
  rb_protect(call_fragment_report, (VALUE)&arg, &parse->state);
}

void naraku_c_fragments_parse_begin(
  naraku_c_fragments_parse_t* parse,
  VALUE fragments,
  VALUE options,
  VALUE callbacks
) {
  Check_Type(fragments, T_ARRAY);
  parse->options = naraku_c_parser_options_get(options);
  VALUE hash = naraku_c_struct(callbacks, 2);
  parse->data = NARAKU_C_FIELD(hash, "data");
  parse->error = get_callback(hash, SYM("error"), "error");
  parse->state = 0;
  parse->callbacks = (nk_parse_fragments_callbacks_t){
    .data = parse,
    .error = NIL_P(parse->error) ? NULL : on_fragment_error,
  };

  long len = RARRAY_LEN(fragments);
  parse->strings = rb_ary_new_capa(len);
  VALUE after_interpolations = rb_ary_new_capa(len);
  for (long i = 0; i < len; i++) {
    VALUE fragment = naraku_c_struct(RARRAY_AREF(fragments, i), 2);
    VALUE bytes = NARAKU_C_FIELD(fragment, "bytes");
    StringValue(bytes);
    rb_ary_push(parse->strings, rb_str_new_frozen(bytes));
    rb_ary_push(after_interpolations, NARAKU_C_FIELD(fragment, "after_interpolation"));
  }
  parse->fragments = rb_alloc_tmp_buffer_with_count(&parse->buffer, sizeof(nk_fragment_t) * (size_t)len, (size_t)len);
  parse->fragments_len = (size_t)len;
  for (long i = 0; i < len; i++) {
    VALUE string = RARRAY_AREF(parse->strings, i);
    parse->fragments[i] = (nk_fragment_t){
      .bytes = NARAKU_BYTES_PTR(string),
      .bytes_len = NARAKU_BYTES_LEN(string),
      .after_interpolation = RTEST(RARRAY_AREF(after_interpolations, i)),
    };
  }
  RB_GC_GUARD(after_interpolations);
}

VALUE naraku_c_fragments_parse_end(naraku_c_fragments_parse_t* parse, const nk_parse_fragments_result_t* result) {
  rb_free_tmp_buffer(&parse->buffer);
  RB_GC_GUARD(parse->strings);
  if (parse->state != 0) {
    rb_jump_tag(parse->state);
  }

  VALUE h = rb_hash_new();
  SET(h, "error", INT2FIX(result->error));
  SET(h, "error_fragment_index", SIZET2NUM(result->error_fragment_index));
  SET(h, "error_offset", SIZET2NUM(result->error_offset));
  SET(h, "error_length", SIZET2NUM(result->error_length));
  return h;
}

// ============================================================================
//
// Init
//
// ============================================================================

void Init_naraku_syntax(void) {
  VALUE mNaraku = rb_define_module("Naraku");
  VALUE mC = rb_define_module_under(mNaraku, "C");
  c_cParseResult = rb_define_class_under(mC, "ParseResult", rb_cObject);
  rb_undef_alloc_func(c_cParseResult);

  rb_define_module_function(mC, "node_t", c_node_t, 1);
}
