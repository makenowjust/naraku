#include "naraku_ext.h"

#include <ruby/encoding.h>

#include <naraku/internal/syntax.h>

#include <string.h>

// ============================================================================
//
// `Naraku::C`: the tree and the light parser (`naraku/syntax.h`);
// `Naraku::Internal`: the parser (`naraku/internal/syntax.h`).
//
// ============================================================================

#define SYM(name) ID2SYM(rb_intern(name))
#define SET(h, key, value) rb_hash_aset((h), SYM(key), (value))

// ----------------------------------------------------------------------------
// `Naraku::Internal::Parser`: an `ink_parser_t` and the copy of its pattern
// ----------------------------------------------------------------------------

typedef enum {
  PARSER_NEW,
  PARSER_INITIALIZED,
  PARSER_FREED,
} parser_state_t;

// The parser keeps the resolved tree for the compiler in C until it is freed:
// the GC is told of the memory of its arena (`kept_size`).
typedef struct {
  ink_parser_t parser;
  uint8_t* pattern;
  parser_state_t state;
  bool parsed;
  size_t kept_size;
  int encindex;
} parser_data_t;

static void forget_tree(parser_data_t* data) {
  if (data->kept_size > 0) {
    rb_gc_adjust_memory_usage(-(ssize_t)data->kept_size);
    data->kept_size = 0;
  }
}

static void parser_data_free(void* ptr) {
  parser_data_t* data = (parser_data_t*)ptr;
  if (data->state == PARSER_INITIALIZED) {
    ink_parser_free(&data->parser);
  }
  forget_tree(data);
  xfree(data->pattern);
  xfree(data);
}

static const rb_data_type_t parser_type = {
  .wrap_struct_name = "Naraku::Internal::Parser",
  .function = {.dmark = NULL, .dfree = parser_data_free, .dsize = NULL},
  .flags = RUBY_TYPED_FREE_IMMEDIATELY,
};

static VALUE parser_alloc(VALUE klass) {
  parser_data_t* data;
  VALUE obj = TypedData_Make_Struct(klass, parser_data_t, &parser_type, data);
  data->pattern = NULL;
  data->state = PARSER_NEW;
  data->parsed = false;
  data->kept_size = 0;
  data->encindex = 0;
  return obj;
}

static parser_data_t* parser_get(VALUE obj) {
  parser_data_t* data = (parser_data_t*)rb_check_typeddata(obj, &parser_type);
  if (data->state == PARSER_NEW) {
    rb_raise(rb_eArgError, "the parser is not initialized");
  }
  if (data->state == PARSER_FREED) {
    rb_raise(rb_eArgError, "the parser is freed");
  }
  return data;
}

static void keep_tree(parser_data_t* data) {
  data->kept_size = data->parser.arena.size;
  rb_gc_adjust_memory_usage((ssize_t)data->kept_size);
}

// ----------------------------------------------------------------------------
// `Naraku::C::Node`: an `nk_node_t` in the arena of its parser
// ----------------------------------------------------------------------------

typedef struct {
  // The node lives until the parser is freed.
  VALUE parser;
  nk_node_t* node;
} node_data_t;

static void node_data_mark(void* ptr) {
  rb_gc_mark(((node_data_t*)ptr)->parser);
}

static const rb_data_type_t node_type = {
  .wrap_struct_name = "Naraku::C::Node",
  .function = {.dmark = node_data_mark, .dfree = RUBY_TYPED_DEFAULT_FREE, .dsize = NULL},
  .flags = RUBY_TYPED_FREE_IMMEDIATELY,
};

static VALUE c_cNode;

static VALUE node_new(VALUE parser, nk_node_t* node) {
  node_data_t* data;
  VALUE obj = TypedData_Make_Struct(c_cNode, node_data_t, &node_type, data);
  data->parser = parser;
  data->node = node;
  return obj;
}

static nk_node_t* node_get(VALUE obj, parser_data_t** out_parser) {
  node_data_t* data = (node_data_t*)rb_check_typeddata(obj, &node_type);
  *out_parser = parser_get(data->parser);
  return data->node;
}

const nk_node_t* naraku_c_node_get(VALUE node, const ink_parser_t** out_parser) {
  parser_data_t* data;
  const nk_node_t* n = node_get(node, &data);
  *out_parser = &data->parser;
  return n;
}

// ----------------------------------------------------------------------------
// The options
// ----------------------------------------------------------------------------

nk_parser_options_t naraku_c_parser_options_get(VALUE value) {
  VALUE hash = naraku_c_struct(value, 16);
  nk_parser_options_t options = {
    .extended_mode = RTEST(NARAKU_C_FIELD(hash, "extended_mode")),
    .ignore_case = RTEST(NARAKU_C_FIELD(hash, "ignore_case")),
    .dot_allows_newline = RTEST(NARAKU_C_FIELD(hash, "dot_allows_newline")),
    .char_type_is_ascii_only = RTEST(NARAKU_C_FIELD(hash, "char_type_is_ascii_only")),
    .posix_char_class_is_ascii_only = RTEST(NARAKU_C_FIELD(hash, "posix_char_class_is_ascii_only")),
    .class_sets = RTEST(NARAKU_C_FIELD(hash, "class_sets")),
    .string_escapes = RTEST(NARAKU_C_FIELD(hash, "string_escapes")),
    .unicode_consistent = RTEST(NARAKU_C_FIELD(hash, "unicode_consistent")),
    .strict_escapes = RTEST(NARAKU_C_FIELD(hash, "strict_escapes")),
    .grapheme_cluster_boundaries = RTEST(NARAKU_C_FIELD(hash, "grapheme_cluster_boundaries")),
    .strict_assertion_quantifiers = RTEST(NARAKU_C_FIELD(hash, "strict_assertion_quantifiers")),
    .character_names = RTEST(NARAKU_C_FIELD(hash, "character_names")),
    .possessive_intervals = RTEST(NARAKU_C_FIELD(hash, "possessive_intervals")),
    .case_fold = naraku_c_case_fold_get(NARAKU_C_FIELD(hash, "case_fold")),
    .limits = naraku_c_pattern_limits_get(NARAKU_C_FIELD(hash, "limits")),
    .stack_base = (uintptr_t)NUM2ULL(NARAKU_C_FIELD(hash, "stack_base")),
  };
  return options;
}

// ----------------------------------------------------------------------------
// The parser
// ----------------------------------------------------------------------------

static VALUE c_parser_init(VALUE self, VALUE pattern_bytes, VALUE enc, VALUE options, VALUE parser) {
  StringValue(pattern_bytes);
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  nk_parser_options_t opts = naraku_c_parser_options_get(options);
  parser_data_t* data = (parser_data_t*)rb_check_typeddata(parser, &parser_type);
  if (data->state != PARSER_NEW) {
    rb_raise(rb_eArgError, "the parser is already initialized");
  }

  size_t len = NARAKU_BYTES_LEN(pattern_bytes);
  uint8_t* pattern = ALLOC_N(uint8_t, len > 0 ? len : 1);
  memcpy(pattern, RSTRING_PTR(pattern_bytes), len);
  nk_error_t err = ink_parser_init(pattern, pattern + len, encoding, encoding->scheme, opts, &data->parser);
  if (err != NK_SUCCESS) {
    xfree(pattern);
    naraku_c_check_error(err);
  }
  data->pattern = pattern;
  data->encindex = rb_enc_get_index(pattern_bytes);
  data->state = PARSER_INITIALIZED;
  return Qnil;
}

static VALUE c_parser_parse(VALUE self, VALUE parser) {
  parser_data_t* data = parser_get(parser);
  if (data->parsed) {
    rb_raise(rb_eArgError, "the pattern is already parsed");
  }
  data->parsed = true;
  nk_node_t* node = NULL;
  naraku_c_check_error(ink_parser_parse(&data->parser, &node));
  return node != NULL ? node_new(parser, node) : Qnil;
}

static VALUE c_parser_postprocess(VALUE self, VALUE parser, VALUE root_node) {
  parser_data_t* data = parser_get(parser);
  parser_data_t* owner;
  nk_node_t* node = node_get(root_node, &owner);
  if (owner != data) {
    rb_raise(rb_eArgError, "the node is of another parser");
  }
  naraku_c_check_error(ink_parser_postprocess(&data->parser, node));
  if (data->kept_size == 0) {
    keep_tree(data);
  }
  return Qnil;
}

VALUE naraku_c_parser_warnings_new(const nk_parser_warning_t* warnings, size_t len) {
  VALUE ary = rb_ary_new_capa((long)len);
  for (size_t i = 0; i < len; i++) {
    VALUE h = rb_hash_new();
    SET(h, "warning", INT2FIX(warnings[i].warning));
    SET(h, "offset", SIZET2NUM(warnings[i].offset));
    SET(h, "length", SIZET2NUM(warnings[i].length));
    rb_ary_push(ary, h);
  }
  return ary;
}

VALUE naraku_c_execution_settings_new(const nk_execution_settings_t* settings) {
  VALUE h = rb_hash_new();
  SET(h, "specified", UINT2NUM(settings->specified));
  SET(h, "pattern_limits", naraku_c_pattern_limits_new(&settings->pattern_limits));
  SET(h, "match_limits", naraku_c_match_limits_new(&settings->match_limits));
  SET(h, "match_options", naraku_c_match_options_new(&settings->match_options));
  return h;
}

static VALUE c_parser_warnings(VALUE self, VALUE parser) {
  parser_data_t* data = parser_get(parser);
  size_t len = 0;
  const nk_parser_warning_t* warnings = ink_parser_warnings(&data->parser, &len);
  VALUE ary = naraku_c_parser_warnings_new(warnings, len);
  RB_GC_GUARD(parser);
  return ary;
}

static VALUE c_parser_execution_settings(VALUE self, VALUE parser) {
  parser_data_t* data = parser_get(parser);
  VALUE h = naraku_c_execution_settings_new(ink_parser_execution_settings(&data->parser));
  RB_GC_GUARD(parser);
  return h;
}

static VALUE c_parser_free(VALUE self, VALUE parser) {
  parser_data_t* data = parser_get(parser);
  ink_parser_free(&data->parser);
  data->state = PARSER_FREED;
  forget_tree(data);
  xfree(data->pattern);
  data->pattern = NULL;
  return Qnil;
}

// ----------------------------------------------------------------------------
// The fields of a parser
// ----------------------------------------------------------------------------

static VALUE pbuf_to_str(const nk_pbuf_t* pbuf, int encindex) {
  VALUE str = rb_str_new((const char*)pbuf->bytes, (long)(pbuf->bytes_end - pbuf->bytes));
  rb_enc_associate_index(str, encindex);
  return str;
}

static VALUE capture_entries_to_a(const parser_data_t* data) {
  const ink_parser_t* parser = &data->parser;
  VALUE ary = rb_ary_new_capa((long)parser->capture_entries_len);
  for (size_t i = 0; i < parser->capture_entries_len; i++) {
    const ink_capture_entry_t* entry = &parser->capture_entries[i];
    VALUE name = Qnil;
    VALUE name_offset = Qnil;
    VALUE name_length = Qnil;
    if (parser->has_named_captures) {
      name = pbuf_to_str(&entry->name_buf, data->encindex);
      name_offset = SIZET2NUM(entry->name_offset);
      name_length = SIZET2NUM(entry->name_length);
    }
    VALUE h = rb_hash_new();
    SET(h, "name", name);
    SET(h, "name_offset", name_offset);
    SET(h, "name_length", name_length);
    SET(h, "capture_nums", naraku_c_codes_new(entry->capture_nums, entry->capture_nums_len));
    rb_ary_push(ary, h);
  }
  return ary;
}

static VALUE capture_names_map_to_h(const parser_data_t* data) {
  const ink_parser_t* parser = &data->parser;
  VALUE h = rb_hash_new();
  if (parser->capture_names_map == NULL) {
    return h;
  }
  for (size_t i = 0; i < parser->capture_names_map->buckets_len; i++) {
    const ink_capture_names_map_bucket_t* bucket = &parser->capture_names_map->buckets[i];
    if (!bucket->in_use) {
      continue;
    }
    rb_hash_aset(h, pbuf_to_str(&bucket->name_buf, data->encindex), SIZET2NUM(bucket->capture_entry_index));
  }
  return h;
}

static VALUE pattern_offset(const ink_parser_t* parser, const uint8_t* bytes) {
  return bytes != NULL ? LL2NUM((long long)(bytes - parser->pattern_bytes_begin)) : Qnil;
}

static VALUE c_parser_t(VALUE self, VALUE parser) {
  parser_data_t* data = parser_get(parser);
  const ink_parser_t* p = &data->parser;
  VALUE pattern =
    rb_str_new((const char*)p->pattern_bytes_begin, (long)(p->pattern_bytes_end - p->pattern_bytes_begin));
  rb_enc_associate_index(pattern, data->encindex);

  VALUE h = rb_hash_new();
  SET(h, "scheme", INT2FIX(p->scheme));
  SET(h, "ascii_compatible", NK_RBOOL(p->ascii_compatible));
  SET(h, "pattern_bytes_begin", pattern);
  SET(h, "extended_mode", NK_RBOOL(p->extended_mode));
  SET(h, "ignore_case", NK_RBOOL(p->ignore_case));
  SET(h, "dot_allows_newline", NK_RBOOL(p->dot_allows_newline));
  SET(h, "char_type_is_ascii_only", NK_RBOOL(p->char_type_is_ascii_only));
  SET(h, "posix_char_class_is_ascii_only", NK_RBOOL(p->posix_char_class_is_ascii_only));
  SET(h, "class_sets", NK_RBOOL(p->class_sets));
  SET(h, "string_escapes", NK_RBOOL(p->string_escapes));
  SET(h, "unicode_consistent", NK_RBOOL(p->unicode_consistent));
  SET(h, "strict_escapes", NK_RBOOL(p->strict_escapes));
  SET(h, "grapheme_cluster_boundaries", NK_RBOOL(p->grapheme_cluster_boundaries));
  SET(h, "strict_assertion_quantifiers", NK_RBOOL(p->strict_assertion_quantifiers));
  SET(h, "character_names", NK_RBOOL(p->character_names));
  SET(h, "possessive_intervals", NK_RBOOL(p->possessive_intervals));
  SET(h, "case_fold", naraku_c_case_fold_new(p->case_fold));
  SET(h, "limits", naraku_c_pattern_limits_new(&p->limits));
  SET(h, "stack_base", ULL2NUM((unsigned long long)p->stack_base));
  SET(h, "num_capture_groups", UINT2NUM(p->num_capture_groups));
  SET(h, "has_named_captures", NK_RBOOL(p->has_named_captures));
  SET(h, "capture_entries", capture_entries_to_a(data));
  SET(h, "capture_names_map", capture_names_map_to_h(data));
  SET(h, "error_bytes", pattern_offset(p, p->error_bytes));
  SET(h, "error_bytes_end", pattern_offset(p, p->error_bytes_end));
  RB_GC_GUARD(parser);
  return h;
}

// ----------------------------------------------------------------------------
// The tree as Hashes
// ----------------------------------------------------------------------------

static void set_char_settings(VALUE h, const nk_char_settings_t* settings) {
  SET(h, "ignore_case", NK_RBOOL(settings->ignore_case));
  SET(h, "case_fold", naraku_c_case_fold_new(settings->case_fold));
  SET(h, "charset_mode", INT2FIX(settings->charset_mode));
}

static VALUE class_expr_to_h(const parser_data_t* data, const nk_class_expr_t* expr) {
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
        SET(h, "begin_name", pbuf_to_str(&expr->data.range.begin_name->name_buf, data->encindex));
        SET(h, "begin_name_offset", SIZET2NUM(expr->data.range.begin_name->name_offset));
        SET(h, "begin_name_length", SIZET2NUM(expr->data.range.begin_name->name_length));
      } else {
        SET(h, "begin_code", UINT2NUM(expr->data.range.begin_code));
      }
      if (expr->data.range.end_name != NULL) {
        SET(h, "end_name", pbuf_to_str(&expr->data.range.end_name->name_buf, data->encindex));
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
    case NK_CLASS_EXPR_POSIX_CLASS:
      SET(h, "is_positive", NK_RBOOL(expr->data.posix_class.is_positive));
      SET(h, "is_ascii_only", NK_RBOOL(expr->data.posix_class.is_ascii_only));
      SET(h, "posix_class", INT2FIX(expr->data.posix_class.posix_class));
      break;
    case NK_CLASS_EXPR_CHAR_PROP:
      SET(h, "is_positive", NK_RBOOL(expr->data.char_prop.is_positive));
      SET(h, "name", pbuf_to_str(&expr->data.char_prop.name_buf, data->encindex));
      SET(h, "name_offset", SIZET2NUM(expr->data.char_prop.name_offset));
      SET(h, "name_length", SIZET2NUM(expr->data.char_prop.name_length));
      break;
    case NK_CLASS_EXPR_CHAR_NAME:
      SET(h, "name", pbuf_to_str(&expr->data.char_name.name_buf, data->encindex));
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
static VALUE resolved_capture_nums(const parser_data_t* data, const nk_node_t* node, size_t count) {
  if (count == 0) {
    return rb_ary_new();
  }
  VALUE heap = 0;
  uint32_t* nums = ALLOCV_N(uint32_t, heap, count);
  nk_error_t err = ink_node_get_resolved_capture_nums(&data->parser, node, nums);
  VALUE ary = err == NK_SUCCESS ? naraku_c_codes_new(nums, count) : Qnil;
  ALLOCV_END(heap);
  return ary;
}

static VALUE node_to_h(const parser_data_t* data, const nk_node_t* node) {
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
      SET(h, "buf", pbuf_to_str(&literal->buf, data->encindex));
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
      SET(h, "name", pbuf_to_str(&char_prop->name_buf, data->encindex));
      SET(h, "name_offset", SIZET2NUM(char_prop->name_offset));
      SET(h, "name_length", SIZET2NUM(char_prop->name_length));
      break;
    }
    case NK_NODE_TYPE_CHAR_NAME:
    {
      const nk_char_name_node_t* char_name = (const nk_char_name_node_t*)node;
      set_char_settings(h, &char_name->char_settings);
      SET(h, "string_escapes", NK_RBOOL(char_name->string_escapes));
      SET(h, "name", pbuf_to_str(&char_name->name.name_buf, data->encindex));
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
      SET(h, "name", by_name ? pbuf_to_str(&back_ref->name_buf, data->encindex) : Qnil);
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
      SET(h, "name", by_name ? pbuf_to_str(&call->name_buf, data->encindex) : Qnil);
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
      SET(h, "name", capture->has_name ? pbuf_to_str(&capture->name_buf, data->encindex) : Qnil);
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
      SET(h, "name", by_name ? pbuf_to_str(&conditional->name_buf, data->encindex) : Qnil);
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
  parser_data_t* data;
  const nk_node_t* root = node_get(node, &data);
  VALUE tree = node_to_h(data, root);
  RB_GC_GUARD(node);
  return tree;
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
  const uint8_t* name_bytes_end;
  size_t name_offset;
  size_t name_length;
  const uint32_t* capture_nums;
  size_t capture_nums_len;
} named_capture_t;

static VALUE call_named_capture(VALUE arg) {
  named_capture_t* capture = (named_capture_t*)arg;
  VALUE name = rb_str_new((const char*)capture->name_bytes, (long)(capture->name_bytes_end - capture->name_bytes));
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
  const uint8_t* name_bytes_end,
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
    name_bytes_end,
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
  parse->pattern_bytes_end = parse->pattern_bytes + NARAKU_BYTES_LEN(parse->pattern);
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

static VALUE c_parse_light(
  VALUE self,
  VALUE pattern_bytes,
  VALUE enc,
  VALUE options,
  VALUE fixed_encoding,
  VALUE no_encoding,
  VALUE callbacks
) {
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  naraku_c_light_parse_t parse;
  naraku_c_light_parse_begin(&parse, pattern_bytes, options, callbacks);
  nk_parse_light_result_t result = nk_parse_light(
    parse.pattern_bytes,
    parse.pattern_bytes_end,
    encoding,
    parse.options,
    RTEST(fixed_encoding),
    RTEST(no_encoding),
    &parse.callbacks
  );
  return naraku_c_light_parse_end(&parse, &result);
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
      .bytes_end = NARAKU_BYTES_PTR(string) + NARAKU_BYTES_LEN(string),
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

static VALUE c_parse_fragments(
  VALUE self,
  VALUE fragments,
  VALUE enc,
  VALUE options,
  VALUE fixed_encoding,
  VALUE no_encoding,
  VALUE callbacks
) {
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  naraku_c_fragments_parse_t parse;
  naraku_c_fragments_parse_begin(&parse, fragments, options, callbacks);
  nk_parse_fragments_result_t result = nk_parse_fragments(
    parse.fragments,
    parse.fragments_len,
    encoding,
    parse.options,
    RTEST(fixed_encoding),
    RTEST(no_encoding),
    &parse.callbacks
  );
  return naraku_c_fragments_parse_end(&parse, &result);
}

// ============================================================================
//
// Init
//
// ============================================================================

#define DEFINE_CONSTANT(name) rb_define_const(mC, &(#name)[sizeof("NK_") - 1], INT2FIX(name))

void Init_naraku_syntax(void) {
  VALUE mNaraku = rb_define_module("Naraku");
  VALUE mC = rb_define_module_under(mNaraku, "C");
  VALUE mInternal = rb_define_module_under(mNaraku, "Internal");
  VALUE cParser = rb_define_class_under(mInternal, "Parser", rb_cObject);
  rb_define_alloc_func(cParser, parser_alloc);
  c_cNode = rb_define_class_under(mC, "Node", rb_cObject);
  rb_undef_alloc_func(c_cNode);

  rb_define_module_function(mInternal, "parser_init", c_parser_init, 4);
  rb_define_module_function(mInternal, "parser_parse", c_parser_parse, 1);
  rb_define_module_function(mInternal, "parser_postprocess", c_parser_postprocess, 2);
  rb_define_module_function(mInternal, "parser_warnings", c_parser_warnings, 1);
  rb_define_module_function(mInternal, "parser_execution_settings", c_parser_execution_settings, 1);
  rb_define_module_function(mInternal, "parser_free", c_parser_free, 1);
  rb_define_module_function(mInternal, "parser_t", c_parser_t, 1);
  rb_define_module_function(mC, "node_t", c_node_t, 1);
  rb_define_module_function(mC, "parse_light", c_parse_light, 6);
  rb_define_module_function(mC, "parse_fragments", c_parse_fragments, 6);

  DEFINE_CONSTANT(NK_NODE_TYPE_UNKNOWN);
  DEFINE_CONSTANT(NK_NODE_TYPE_LITERAL);
  DEFINE_CONSTANT(NK_NODE_TYPE_CHAR_CLASS);
  DEFINE_CONSTANT(NK_NODE_TYPE_CHAR_TYPE);
  DEFINE_CONSTANT(NK_NODE_TYPE_CHAR_PROP);
  DEFINE_CONSTANT(NK_NODE_TYPE_CHAR_NAME);
  DEFINE_CONSTANT(NK_NODE_TYPE_DOT);
  DEFINE_CONSTANT(NK_NODE_TYPE_NEWLINE);
  DEFINE_CONSTANT(NK_NODE_TYPE_GRAPHEME_CLUSTER);
  DEFINE_CONSTANT(NK_NODE_TYPE_KEEP);
  DEFINE_CONSTANT(NK_NODE_TYPE_BACK_REF);
  DEFINE_CONSTANT(NK_NODE_TYPE_CALL);
  DEFINE_CONSTANT(NK_NODE_TYPE_ASSERTION);
  DEFINE_CONSTANT(NK_NODE_TYPE_QUANTIFIER);
  DEFINE_CONSTANT(NK_NODE_TYPE_CAPTURE);
  DEFINE_CONSTANT(NK_NODE_TYPE_GROUP);
  DEFINE_CONSTANT(NK_NODE_TYPE_ATOMIC);
  DEFINE_CONSTANT(NK_NODE_TYPE_ABSENCE);
  DEFINE_CONSTANT(NK_NODE_TYPE_CONDITIONAL);
  DEFINE_CONSTANT(NK_NODE_TYPE_CONCAT);
  DEFINE_CONSTANT(NK_NODE_TYPE_ALT);

  DEFINE_CONSTANT(NK_CHAR_TYPE_WORD);
  DEFINE_CONSTANT(NK_CHAR_TYPE_DIGIT);
  DEFINE_CONSTANT(NK_CHAR_TYPE_SPACE);
  DEFINE_CONSTANT(NK_CHAR_TYPE_HEX_DIGIT);

  DEFINE_CONSTANT(NK_POSIX_CHAR_CLASS_ALNUM);
  DEFINE_CONSTANT(NK_POSIX_CHAR_CLASS_ALPHA);
  DEFINE_CONSTANT(NK_POSIX_CHAR_CLASS_BLANK);
  DEFINE_CONSTANT(NK_POSIX_CHAR_CLASS_CNTRL);
  DEFINE_CONSTANT(NK_POSIX_CHAR_CLASS_DIGIT);
  DEFINE_CONSTANT(NK_POSIX_CHAR_CLASS_GRAPH);
  DEFINE_CONSTANT(NK_POSIX_CHAR_CLASS_LOWER);
  DEFINE_CONSTANT(NK_POSIX_CHAR_CLASS_PRINT);
  DEFINE_CONSTANT(NK_POSIX_CHAR_CLASS_PUNCT);
  DEFINE_CONSTANT(NK_POSIX_CHAR_CLASS_SPACE);
  DEFINE_CONSTANT(NK_POSIX_CHAR_CLASS_UPPER);
  DEFINE_CONSTANT(NK_POSIX_CHAR_CLASS_XDIGIT);
  DEFINE_CONSTANT(NK_POSIX_CHAR_CLASS_ASCII);
  DEFINE_CONSTANT(NK_POSIX_CHAR_CLASS_WORD);

  DEFINE_CONSTANT(NK_CLASS_EXPR_CODE);
  DEFINE_CONSTANT(NK_CLASS_EXPR_RANGE);
  DEFINE_CONSTANT(NK_CLASS_EXPR_CHAR_TYPE);
  DEFINE_CONSTANT(NK_CLASS_EXPR_POSIX_CLASS);
  DEFINE_CONSTANT(NK_CLASS_EXPR_CHAR_PROP);
  DEFINE_CONSTANT(NK_CLASS_EXPR_CHAR_NAME);
  DEFINE_CONSTANT(NK_CLASS_EXPR_STRING);
  DEFINE_CONSTANT(NK_CLASS_EXPR_UNION);
  DEFINE_CONSTANT(NK_CLASS_EXPR_INTERSECTION);
  DEFINE_CONSTANT(NK_CLASS_EXPR_DIFFERENCE);
  DEFINE_CONSTANT(NK_CLASS_EXPR_SYMMETRIC_DIFFERENCE);
  DEFINE_CONSTANT(NK_CLASS_EXPR_COMPLEMENT);

  DEFINE_CONSTANT(NK_PARSE_LIGHT_ENCODING_NOT_FIXED);
  DEFINE_CONSTANT(NK_PARSE_LIGHT_ENCODING_GIVEN);
  DEFINE_CONSTANT(NK_PARSE_LIGHT_ENCODING_UTF_8);
  DEFINE_CONSTANT(NK_PARSE_LIGHT_ENCODING_ASCII_8BIT);
  DEFINE_CONSTANT(NK_REF_TARGET_KIND_CAPTURE_NUM);
  DEFINE_CONSTANT(NK_REF_TARGET_KIND_NAME);

  DEFINE_CONSTANT(NK_CALL_TARGET_KIND_ROOT);
  DEFINE_CONSTANT(NK_CALL_TARGET_KIND_CAPTURE_NUM);
  DEFINE_CONSTANT(NK_CALL_TARGET_KIND_NAME);

  DEFINE_CONSTANT(NK_ASSERTION_TYPE_BEGIN_OF_LINE);
  DEFINE_CONSTANT(NK_ASSERTION_TYPE_END_OF_LINE);
  DEFINE_CONSTANT(NK_ASSERTION_TYPE_BEGIN_OF_STRING);
  DEFINE_CONSTANT(NK_ASSERTION_TYPE_END_OF_STRING_STRICT);
  DEFINE_CONSTANT(NK_ASSERTION_TYPE_END_OF_STRING_LOOSE);
  DEFINE_CONSTANT(NK_ASSERTION_TYPE_BEGIN_OF_MATCHING);
  DEFINE_CONSTANT(NK_ASSERTION_TYPE_WORD_BOUNDARY);
  DEFINE_CONSTANT(NK_ASSERTION_TYPE_NON_WORD_BOUNDARY);
  DEFINE_CONSTANT(NK_ASSERTION_TYPE_GRAPHEME_BOUNDARY);
  DEFINE_CONSTANT(NK_ASSERTION_TYPE_NON_GRAPHEME_BOUNDARY);
  DEFINE_CONSTANT(NK_ASSERTION_TYPE_POSITIVE_LOOKAHEAD);
  DEFINE_CONSTANT(NK_ASSERTION_TYPE_NEGATIVE_LOOKAHEAD);
  DEFINE_CONSTANT(NK_ASSERTION_TYPE_POSITIVE_LOOKBEHIND);
  DEFINE_CONSTANT(NK_ASSERTION_TYPE_NEGATIVE_LOOKBEHIND);

  DEFINE_CONSTANT(NK_QUANTIFIER_TYPE_GREEDY);
  DEFINE_CONSTANT(NK_QUANTIFIER_TYPE_RELUCTANT);
  DEFINE_CONSTANT(NK_QUANTIFIER_TYPE_POSSESSIVE);

  DEFINE_CONSTANT(NK_EXECUTION_SETTING_MAX_INTERVAL_BOUND);
  DEFINE_CONSTANT(NK_EXECUTION_SETTING_MAX_PARSE_DEPTH);
  DEFINE_CONSTANT(NK_EXECUTION_SETTING_MATCH_TIMEOUT_NS);
  DEFINE_CONSTANT(NK_EXECUTION_SETTING_MAX_PARSE_ARENA_SIZE);
  DEFINE_CONSTANT(NK_EXECUTION_SETTING_MAX_PARSE_STACK_SIZE);
  DEFINE_CONSTANT(NK_EXECUTION_SETTING_MAX_MATCH_STACK_SIZE);
  DEFINE_CONSTANT(NK_EXECUTION_SETTING_MAX_MEMO_TABLE_SIZE);
  DEFINE_CONSTANT(NK_EXECUTION_SETTING_MAX_DFA_CACHE_SIZE);
  DEFINE_CONSTANT(NK_EXECUTION_SETTING_NO_BACKTRACK);
  DEFINE_CONSTANT(NK_EXECUTION_SETTING_MUST_BE_MEMOIZABLE);
  DEFINE_CONSTANT(NK_EXECUTION_SETTING_MEMO_TABLE);
  DEFINE_CONSTANT(NK_EXECUTION_SETTING_MAX_NFA_SIZE);
}
