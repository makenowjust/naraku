#include "naraku_ext.h"

#include <ruby/encoding.h>

#include <internal/naraku_syntax_internal.h>  // for the capture names map

#include <string.h>

// ============================================================================
//
// `Naraku::Parser` and `Naraku::Node`.
//
// A `Naraku::Node` refers to the root of a parsed tree, which lives in the
// arena of the parser (the node keeps the parser alive); `to_h` converts the
// whole tree to Hashes in C (the tests only look at the Hashes).
//
// ============================================================================

static VALUE naraku_cParser;
static VALUE naraku_cNode;

// ----------------------------------------------------------------------------
// Parser
// ----------------------------------------------------------------------------

typedef struct {
  nk_parser_t parser;
  uint8_t* pattern;
  bool initialized;
  // The Ruby encoding of the pattern; strings in the tree are returned in it.
  int encindex;
} parser_data_t;

static void parser_free(void* ptr) {
  parser_data_t* data = (parser_data_t*)ptr;
  if (data->initialized) {
    nk_parser_free(&data->parser);
  }
  xfree(data->pattern);
  xfree(data);
}

static const rb_data_type_t parser_type = {
  .wrap_struct_name = "Naraku::Parser",
  .function = {.dmark = NULL, .dfree = parser_free, .dsize = NULL},
  .flags = RUBY_TYPED_FREE_IMMEDIATELY,
};

static parser_data_t* parser_get(VALUE obj) {
  return (parser_data_t*)rb_check_typeddata(obj, &parser_type);
}

static NORETURN(void raise_parse_error(VALUE self, parser_data_t* data, nk_error_t err));

static void raise_parse_error(VALUE self, parser_data_t* data, nk_error_t err) {
  const nk_parser_t* parser = &data->parser;
  size_t offset = 0;
  size_t length = 0;
  if (parser->error_bytes != NULL && parser->error_bytes >= parser->pattern_bytes_begin) {
    offset = (size_t)(parser->error_bytes - parser->pattern_bytes_begin);
    if (parser->error_bytes_end != NULL && parser->error_bytes_end >= parser->error_bytes) {
      length = (size_t)(parser->error_bytes_end - parser->error_bytes);
    }
  }
  VALUE args[4] = {self, INT2FIX(err), SIZET2NUM(offset), SIZET2NUM(length)};
  rb_exc_raise(rb_class_new_instance(4, args, rb_eNarakuParseError));
}

// `_new(enc, pattern, options_array)`; `options_array` is
// `[is_extended_mode, is_ignore_case, dot_allows_newline,
// char_type_is_ascii_only, posix_char_class_is_ascii_only, fold_flags,
// class_sets, unicode_consistent, strict_escapes, limits...]`.
static VALUE parser_s_new(VALUE klass, VALUE enc_obj, VALUE pattern, VALUE opts) {
  const nk_encoding_t* enc = naraku_encoding_get(enc_obj);
  StringValue(pattern);
  Check_Type(opts, T_ARRAY);
  if (RARRAY_LEN(opts) != 16) {
    rb_raise(rb_eArgError, "wrong number of parser options");
  }

  parser_data_t* data = ALLOC(parser_data_t);
  memset(data, 0, sizeof(*data));
  VALUE obj = TypedData_Wrap_Struct(klass, &parser_type, data);

  data->encindex = rb_enc_get_index(pattern);
  size_t len = (size_t)RSTRING_LEN(pattern);
  data->pattern = ALLOC_N(uint8_t, len > 0 ? len : 1);
  memcpy(data->pattern, RSTRING_PTR(pattern), len);

#define OPT(i) rb_ary_entry(opts, i)
  nk_parser_options_t options = {
    .is_extended_mode = RTEST(OPT(0)),
    .is_ignore_case = RTEST(OPT(1)),
    .dot_allows_newline = RTEST(OPT(2)),
    .char_type_is_ascii_only = RTEST(OPT(3)),
    .posix_char_class_is_ascii_only = RTEST(OPT(4)),
    .fold_flags = (nk_fold_flag_t)NUM2INT(OPT(5)),
    .class_sets = RTEST(OPT(6)),
    .unicode_consistent = RTEST(OPT(7)),
    .strict_escapes = RTEST(OPT(8)),
    .limits = {
      .range_quantifier_max_repetition = NUM2UINT(OPT(9)),
      .bare_back_ref_max_num = NUM2UINT(OPT(10)),
      .max_capture_num = NUM2UINT(OPT(11)),
      .back_ref_max_num = NUM2UINT(OPT(12)),
      .max_capture_depth = NUM2UINT(OPT(13)),
      .max_parse_depth = NUM2UINT(OPT(14)),
      .max_parse_arena_size = NUM2SIZET(OPT(15)),
    },
  };
#undef OPT

  nk_error_t err = nk_parser_init(enc, data->pattern, data->pattern + len, options, &data->parser);
  if (err != NK_SUCCESS) {
    naraku_raise_error(err);
  }
  data->initialized = true;
  return obj;
}

// ----------------------------------------------------------------------------
// Node
// ----------------------------------------------------------------------------

typedef struct {
  nk_node_t* root;
  VALUE parser;
} node_data_t;

static void node_mark(void* ptr) {
  rb_gc_mark(((node_data_t*)ptr)->parser);
}

static void node_free(void* ptr) {
  // The tree is freed with the arena of the parser.
  xfree(ptr);
}

static const rb_data_type_t node_type = {
  .wrap_struct_name = "Naraku::Node",
  .function = {.dmark = node_mark, .dfree = node_free, .dsize = NULL},
  .flags = RUBY_TYPED_FREE_IMMEDIATELY,
};

static VALUE parser_parse(VALUE self) {
  parser_data_t* data = parser_get(self);

  nk_node_t* node = NULL;
  nk_error_t err = nk_parser_parse(&data->parser, &node);
  if (err != NK_SUCCESS) {
    raise_parse_error(self, data, err);
  }
  if (node == NULL) {
    return Qnil;
  }

  node_data_t* node_data = ALLOC(node_data_t);
  node_data->root = node;
  node_data->parser = self;
  return TypedData_Wrap_Struct(naraku_cNode, &node_type, node_data);
}

static VALUE parser_postprocess(VALUE self, VALUE node_obj) {
  parser_data_t* data = parser_get(self);
  node_data_t* node_data = (node_data_t*)rb_check_typeddata(node_obj, &node_type);

  nk_error_t err = nk_parser_postprocess(&data->parser, node_data->root);
  if (err != NK_SUCCESS) {
    raise_parse_error(self, data, err);
  }
  node_data->parser = self;
  return node_obj;
}

// Returns `[{warning:, offset:, length:}, ...]`, in the order they are found.
static VALUE parser_warnings(VALUE self) {
  size_t len;
  const nk_parser_warning_t* warnings = nk_parser_warnings(&parser_get(self)->parser, &len);
  VALUE ary = rb_ary_new_capa((long)len);
  for (size_t i = 0; i < len; i++) {
    VALUE h = rb_hash_new();
    rb_hash_aset(h, ID2SYM(rb_intern("warning")), INT2FIX(warnings[i].warning));
    rb_hash_aset(h, ID2SYM(rb_intern("offset")), SIZET2NUM(warnings[i].offset));
    rb_hash_aset(h, ID2SYM(rb_intern("length")), SIZET2NUM(warnings[i].length));
    rb_ary_push(ary, h);
  }
  return ary;
}

static VALUE parser_num_capture_groups(VALUE self) {
  return UINT2NUM(parser_get(self)->parser.num_capture_groups);
}

static VALUE parser_has_named_captures(VALUE self) {
  return NK_RBOOL(parser_get(self)->parser.has_named_captures);
}

// Returns `[{capture_nums: [...]}, ...]`.
static VALUE parser_capture_entries(VALUE self) {
  const nk_parser_t* parser = &parser_get(self)->parser;
  VALUE ary = rb_ary_new_capa((long)parser->capture_entries_len);
  for (size_t i = 0; i < parser->capture_entries_len; i++) {
    const nk_capture_entry_t* entry = &parser->capture_entries[i];
    VALUE capture_nums = rb_ary_new_capa((long)entry->capture_nums_len);
    for (size_t j = 0; j < entry->capture_nums_len; j++) {
      rb_ary_push(capture_nums, UINT2NUM(entry->capture_nums[j]));
    }
    VALUE h = rb_hash_new();
    rb_hash_aset(h, ID2SYM(rb_intern("capture_nums")), capture_nums);
    rb_ary_push(ary, h);
  }
  return ary;
}

// Returns `{name => capture entry index}`.
static VALUE parser_capture_names_map(VALUE self) {
  parser_data_t* data = parser_get(self);
  const nk_parser_t* parser = &data->parser;
  VALUE h = rb_hash_new();
  if (parser->capture_names_map == NULL) {
    return h;
  }
  for (size_t i = 0; i < parser->capture_names_map->buckets_len; i++) {
    const ink_capture_names_map_bucket_t* bucket = &parser->capture_names_map->buckets[i];
    if (!bucket->in_use) {
      continue;
    }
    VALUE key =
      rb_str_new((const char*)bucket->name_buf.bytes, (long)(bucket->name_buf.bytes_end - bucket->name_buf.bytes));
    rb_enc_associate_index(key, data->encindex);
    rb_hash_aset(h, key, SIZET2NUM(bucket->capture_entry_index));
  }
  return h;
}

// ----------------------------------------------------------------------------
// `Naraku::Node#to_h`
// ----------------------------------------------------------------------------

#define SYM(name) ID2SYM(rb_intern(name))
#define SET(h, key, value) rb_hash_aset((h), SYM(key), (value))

// The Ruby encoding index of the strings made by `to_h` (set while converting).
static int to_h_encindex;

static VALUE pbuf_to_str(const nk_pbuf_t* pbuf) {
  VALUE str = rb_str_new((const char*)pbuf->bytes, (long)(pbuf->bytes_end - pbuf->bytes));
  rb_enc_associate_index(str, to_h_encindex);
  return str;
}

static const char* node_type_name(nk_node_type_t type) {
  switch (type) {
    case NK_NODE_TYPE_UNKNOWN:
      return "unknown";
    case NK_NODE_TYPE_LITERAL:
      return "literal";
    case NK_NODE_TYPE_CHAR_CLASS:
      return "char_class";
    case NK_NODE_TYPE_CHAR_TYPE:
      return "char_type";
    case NK_NODE_TYPE_CHAR_PROP:
      return "char_prop";
    case NK_NODE_TYPE_STRING_PROP:
      return "string_prop";
    case NK_NODE_TYPE_CHAR_NAME:
      return "char_name";
    case NK_NODE_TYPE_DOT:
      return "dot";
    case NK_NODE_TYPE_NEWLINE:
      return "newline";
    case NK_NODE_TYPE_GRAPHEME_CLUSTER:
      return "grapheme_cluster";
    case NK_NODE_TYPE_KEEP:
      return "keep";
    case NK_NODE_TYPE_BACK_REF:
      return "back_ref";
    case NK_NODE_TYPE_CALL:
      return "call";
    case NK_NODE_TYPE_ASSERTION:
      return "assertion";
    case NK_NODE_TYPE_QUANTIFIER:
      return "quantifier";
    case NK_NODE_TYPE_CAPTURE:
      return "capture";
    case NK_NODE_TYPE_GROUP:
      return "group";
    case NK_NODE_TYPE_ATOMIC:
      return "atomic";
    case NK_NODE_TYPE_ABSENCE:
      return "absence";
    case NK_NODE_TYPE_CONDITIONAL:
      return "conditional";
    case NK_NODE_TYPE_CONCAT:
      return "concat";
    case NK_NODE_TYPE_ALT:
      return "alt";
  }
  return "unknown";
}

static const char* char_type_name(nk_char_type_t ct) {
  switch (ct) {
    case NK_CHAR_TYPE_WORD:
      return "word";
    case NK_CHAR_TYPE_DIGIT:
      return "digit";
    case NK_CHAR_TYPE_SPACE:
      return "space";
    case NK_CHAR_TYPE_HEX_DIGIT:
      return "hex_digit";
  }
  return "unknown";
}

static const char* posix_char_class_name(nk_posix_char_class_t pc) {
  switch (pc) {
    case NK_POSIX_CHAR_CLASS_ALNUM:
      return "alnum";
    case NK_POSIX_CHAR_CLASS_ALPHA:
      return "alpha";
    case NK_POSIX_CHAR_CLASS_BLANK:
      return "blank";
    case NK_POSIX_CHAR_CLASS_CNTRL:
      return "cntrl";
    case NK_POSIX_CHAR_CLASS_DIGIT:
      return "digit";
    case NK_POSIX_CHAR_CLASS_GRAPH:
      return "graph";
    case NK_POSIX_CHAR_CLASS_LOWER:
      return "lower";
    case NK_POSIX_CHAR_CLASS_PRINT:
      return "print";
    case NK_POSIX_CHAR_CLASS_PUNCT:
      return "punct";
    case NK_POSIX_CHAR_CLASS_SPACE:
      return "space";
    case NK_POSIX_CHAR_CLASS_UPPER:
      return "upper";
    case NK_POSIX_CHAR_CLASS_XDIGIT:
      return "xdigit";
    case NK_POSIX_CHAR_CLASS_ASCII:
      return "ascii";
    case NK_POSIX_CHAR_CLASS_WORD:
      return "word";
  }
  return "unknown";
}

static const char* assertion_type_name(nk_assertion_type_t type) {
  switch (type) {
    case NK_ASSERTION_TYPE_BEGIN_OF_LINE:
      return "begin_of_line";
    case NK_ASSERTION_TYPE_END_OF_LINE:
      return "end_of_line";
    case NK_ASSERTION_TYPE_BEGIN_OF_STRING:
      return "begin_of_string";
    case NK_ASSERTION_TYPE_END_OF_STRING_STRICT:
      return "end_of_string_strict";
    case NK_ASSERTION_TYPE_END_OF_STRING_LOOSE:
      return "end_of_string_loose";
    case NK_ASSERTION_TYPE_BEGIN_OF_MATCHING:
      return "begin_of_matching";
    case NK_ASSERTION_TYPE_WORD_BOUNDARY:
      return "word_boundary";
    case NK_ASSERTION_TYPE_NON_WORD_BOUNDARY:
      return "non_word_boundary";
    case NK_ASSERTION_TYPE_GRAPHEME_BOUNDARY:
      return "grapheme_boundary";
    case NK_ASSERTION_TYPE_NON_GRAPHEME_BOUNDARY:
      return "non_grapheme_boundary";
    case NK_ASSERTION_TYPE_POSITIVE_LOOKAHEAD:
      return "positive_lookahead";
    case NK_ASSERTION_TYPE_NEGATIVE_LOOKAHEAD:
      return "negative_lookahead";
    case NK_ASSERTION_TYPE_POSITIVE_LOOKBEHIND:
      return "positive_lookbehind";
    case NK_ASSERTION_TYPE_NEGATIVE_LOOKBEHIND:
      return "negative_lookbehind";
  }
  return "unknown";
}

static const char* call_target_kind_name(nk_call_target_kind_t kind) {
  switch (kind) {
    case NK_CALL_TARGET_KIND_ROOT:
      return "root";
    case NK_CALL_TARGET_KIND_CAPTURE_NUM:
      return "capture_num";
    case NK_CALL_TARGET_KIND_NAME:
      return "name";
  }
  return "unknown";
}

static const char* quantifier_type_name(nk_quantifier_type_t type) {
  switch (type) {
    case NK_QUANTIFIER_TYPE_GREEDY:
      return "greedy";
    case NK_QUANTIFIER_TYPE_RELUCTANT:
      return "reluctant";
    case NK_QUANTIFIER_TYPE_POSSESSIVE:
      return "possessive";
  }
  return "unknown";
}

static VALUE charset_mode_sym(nk_charset_mode_t mode) {
  return SYM(mode == NK_CHARSET_CONSISTENT ? "consistent" : "compat");
}

// The settings of reading characters, as the keys of the node itself.
static void set_char_settings(VALUE h, const nk_char_settings_t* settings) {
  SET(h, "is_ignore_case", NK_RBOOL(settings->is_ignore_case));
  SET(h, "fold_flags", INT2FIX(settings->fold_flags));
  SET(h, "charset_mode", charset_mode_sym(settings->charset_mode));
}

static const char* class_expr_type_name(nk_class_expr_type_t type) {
  switch (type) {
    case NK_CLASS_EXPR_CODE:
      return "code";
    case NK_CLASS_EXPR_RANGE:
      return "range";
    case NK_CLASS_EXPR_CHAR_TYPE:
      return "char_type";
    case NK_CLASS_EXPR_POSIX_CLASS:
      return "posix_class";
    case NK_CLASS_EXPR_CHAR_PROP:
      return "char_prop";
    case NK_CLASS_EXPR_STRING_PROP:
      return "string_prop";
    case NK_CLASS_EXPR_CHAR_NAME:
      return "char_name";
    case NK_CLASS_EXPR_STRING:
      return "string";
    case NK_CLASS_EXPR_UNION:
      return "union";
    case NK_CLASS_EXPR_INTERSECTION:
      return "intersection";
    case NK_CLASS_EXPR_DIFFERENCE:
      return "difference";
    case NK_CLASS_EXPR_SYMMETRIC_DIFFERENCE:
      return "symmetric_difference";
    case NK_CLASS_EXPR_COMPLEMENT:
      return "complement";
  }
  return "unknown";
}

static VALUE class_expr_to_h(const nk_class_expr_t* expr) {
  VALUE h = rb_hash_new();
  SET(h, "type", SYM(class_expr_type_name(expr->type)));
  SET(h, "span_offset", SIZET2NUM(expr->span_offset));
  SET(h, "span_length", SIZET2NUM(expr->span_length));

  switch (expr->type) {
    case NK_CLASS_EXPR_CODE:
      SET(h, "code", UINT2NUM(expr->data.code.code));
      break;
    case NK_CLASS_EXPR_RANGE:
      SET(h, "begin_code", UINT2NUM(expr->data.range.begin_code));
      SET(h, "end_code", UINT2NUM(expr->data.range.end_code));
      break;
    case NK_CLASS_EXPR_CHAR_TYPE:
      SET(h, "is_positive", NK_RBOOL(expr->data.char_type.is_positive));
      SET(h, "is_ascii_only", NK_RBOOL(expr->data.char_type.is_ascii_only));
      SET(h, "char_type", SYM(char_type_name(expr->data.char_type.char_type)));
      break;
    case NK_CLASS_EXPR_POSIX_CLASS:
      SET(h, "is_positive", NK_RBOOL(expr->data.posix_class.is_positive));
      SET(h, "is_ascii_only", NK_RBOOL(expr->data.posix_class.is_ascii_only));
      SET(h, "posix_class", SYM(posix_char_class_name(expr->data.posix_class.posix_class)));
      break;
    case NK_CLASS_EXPR_CHAR_PROP:
      SET(h, "is_positive", NK_RBOOL(expr->data.char_prop.is_positive));
      SET(h, "name", pbuf_to_str(&expr->data.char_prop.name_buf));
      SET(h, "char_prop", UINT2NUM(expr->data.char_prop.char_prop));
      break;
    case NK_CLASS_EXPR_STRING_PROP:
      SET(h, "string_prop", UINT2NUM(expr->data.string_prop.string_prop));
      break;
    case NK_CLASS_EXPR_CHAR_NAME:
      SET(h, "name", pbuf_to_str(&expr->data.char_name.name_buf));
      break;
    case NK_CLASS_EXPR_STRING:
    {
      VALUE codes = rb_ary_new();
      for (size_t i = 0; i < expr->data.string.codes_len; i++) {
        rb_ary_push(codes, UINT2NUM(expr->data.string.codes[i]));
      }
      SET(h, "codes", codes);
      break;
    }
    case NK_CLASS_EXPR_UNION:
    case NK_CLASS_EXPR_INTERSECTION:
    case NK_CLASS_EXPR_DIFFERENCE:
    case NK_CLASS_EXPR_SYMMETRIC_DIFFERENCE:
    {
      VALUE children = rb_ary_new();
      for (size_t i = 0; i < expr->data.nary.children_len; i++) {
        rb_ary_push(children, class_expr_to_h(expr->data.nary.children[i]));
      }
      SET(h, "children", children);
      break;
    }
    case NK_CLASS_EXPR_COMPLEMENT:
      SET(h, "child", class_expr_to_h(expr->data.complement.child));
      break;
  }
  return h;
}

static VALUE resolved_capture_nums(const nk_parser_t* parser, const nk_node_t* node, size_t count) {
  VALUE ary = rb_ary_new();
  if (count == 0) {
    return ary;
  }
  if (parser == NULL) {
    rb_raise(rb_eRuntimeError, "resolved_capture_nums requires parser.postprocess result");
  }

  uint32_t* nums = ALLOC_N(uint32_t, count);
  nk_error_t err = nk_node_get_resolved_capture_nums(parser, node, nums);
  if (err != NK_SUCCESS) {
    xfree(nums);
    naraku_raise_error(err);
  }
  for (size_t i = 0; i < count; i++) {
    rb_ary_push(ary, UINT2NUM(nums[i]));
  }
  xfree(nums);
  return ary;
}

static VALUE node_to_h_impl(const nk_parser_t* parser, const nk_node_t* node) {
  if (node == NULL) {
    return Qnil;
  }

  VALUE h = rb_hash_new();
  SET(h, "type", SYM(node_type_name(node->base.type)));
  SET(h, "span_offset", SIZET2NUM(node->base.span_offset));
  SET(h, "span_length", SIZET2NUM(node->base.span_length));

  switch (node->base.type) {
    case NK_NODE_TYPE_LITERAL:
      SET(h, "buf", pbuf_to_str(&node->literal.buf));
      set_char_settings(h, &node->literal.char_settings);
      break;
    case NK_NODE_TYPE_CHAR_CLASS:
    {
      SET(h, "class_sets", NK_RBOOL(node->char_class.class_sets));
      set_char_settings(h, &node->char_class.char_settings);
      SET(h, "expr", class_expr_to_h(node->char_class.expr));
      break;
    }
    case NK_NODE_TYPE_CHAR_TYPE:
      set_char_settings(h, &node->char_type.char_settings);
      SET(h, "is_positive", NK_RBOOL(node->char_type.is_positive));
      SET(h, "is_ascii_only", NK_RBOOL(node->char_type.is_ascii_only));
      SET(h, "char_type", SYM(char_type_name(node->char_type.char_type)));
      break;
    case NK_NODE_TYPE_CHAR_PROP:
      set_char_settings(h, &node->char_prop.char_settings);
      SET(h, "class_sets", NK_RBOOL(node->char_prop.class_sets));
      SET(h, "is_positive", NK_RBOOL(node->char_prop.is_positive));
      SET(h, "name", pbuf_to_str(&node->char_prop.name_buf));
      SET(h, "char_prop", UINT2NUM(node->char_prop.char_prop));
      break;
    case NK_NODE_TYPE_STRING_PROP:
      set_char_settings(h, &node->string_prop.char_settings);
      SET(h, "string_prop", UINT2NUM(node->string_prop.string_prop));
      break;
    case NK_NODE_TYPE_CHAR_NAME:
      set_char_settings(h, &node->char_name.char_settings);
      SET(h, "class_sets", NK_RBOOL(node->char_name.class_sets));
      SET(h, "name", pbuf_to_str(&node->char_name.name.name_buf));
      break;
    case NK_NODE_TYPE_DOT:
      SET(h, "allows_newline", NK_RBOOL(node->dot.allows_newline));
      break;
    case NK_NODE_TYPE_GRAPHEME_CLUSTER:
      SET(h, "charset_mode", charset_mode_sym(node->grapheme_cluster.charset_mode));
      break;
    case NK_NODE_TYPE_NEWLINE:
    case NK_NODE_TYPE_KEEP:
    case NK_NODE_TYPE_UNKNOWN:
      break;
    case NK_NODE_TYPE_BACK_REF:
    {
      bool by_name = node->back_ref.target_kind == NK_REF_TARGET_KIND_NAME;
      SET(h, "target_kind", SYM(by_name ? "name" : "capture_num"));
      set_char_settings(h, &node->back_ref.char_settings);
      SET(h, "has_name", NK_RBOOL(by_name));
      SET(h, "name", by_name ? pbuf_to_str(&node->back_ref.name_buf) : Qnil);
      SET(h, "capture_num", by_name ? Qnil : UINT2NUM(node->back_ref.capture_num));
      SET(h, "resolved_capture_nums", resolved_capture_nums(parser, node, node->back_ref.resolved_capture_num_count));
      SET(h, "has_depth", NK_RBOOL(node->back_ref.has_depth));
      SET(h, "depth", node->back_ref.has_depth ? INT2NUM(node->back_ref.depth) : Qnil);
      break;
    }
    case NK_NODE_TYPE_CALL:
    {
      SET(h, "target_kind", SYM(call_target_kind_name(node->call.target_kind)));
      bool by_name = node->call.target_kind == NK_CALL_TARGET_KIND_NAME;
      SET(h, "has_name", NK_RBOOL(by_name));
      SET(h, "name", by_name ? pbuf_to_str(&node->call.name_buf) : Qnil);
      SET(
        h,
        "capture_num",
        node->call.target_kind == NK_CALL_TARGET_KIND_CAPTURE_NUM ? UINT2NUM(node->call.capture_num) : Qnil
      );
      SET(h, "resolved_capture_num", UINT2NUM(node->call.resolved_capture_num));
      break;
    }
    case NK_NODE_TYPE_ASSERTION:
      SET(h, "assertion_type", SYM(assertion_type_name(node->assertion.type)));
      SET(h, "charset_mode", charset_mode_sym(node->assertion.charset_mode));
      SET(h, "is_ascii_only", NK_RBOOL(node->assertion.is_ascii_only));
      SET(h, "child", node_to_h_impl(parser, node->assertion.child));
      break;
    case NK_NODE_TYPE_QUANTIFIER:
      SET(h, "min", UINT2NUM(node->quantifier.min));
      SET(h, "has_max", NK_RBOOL(node->quantifier.has_max));
      SET(h, "max", node->quantifier.has_max ? UINT2NUM(node->quantifier.max) : Qnil);
      SET(h, "quantifier_type", SYM(quantifier_type_name(node->quantifier.type)));
      SET(h, "child", node_to_h_impl(parser, node->quantifier.child));
      break;
    case NK_NODE_TYPE_CAPTURE:
      SET(h, "has_name", NK_RBOOL(node->capture.has_name));
      SET(h, "name", node->capture.has_name ? pbuf_to_str(&node->capture.name_buf) : Qnil);
      SET(h, "capture_num", UINT2NUM(node->capture.capture_num));
      SET(h, "child", node_to_h_impl(parser, node->capture.child));
      break;
    case NK_NODE_TYPE_GROUP:
      SET(h, "child", node_to_h_impl(parser, node->group.child));
      break;
    case NK_NODE_TYPE_ATOMIC:
      SET(h, "child", node_to_h_impl(parser, node->atomic.child));
      break;
    case NK_NODE_TYPE_ABSENCE:
      SET(h, "child", node_to_h_impl(parser, node->absence.child));
      break;
    case NK_NODE_TYPE_CONDITIONAL:
    {
      bool by_name = node->conditional.target_kind == NK_REF_TARGET_KIND_NAME;
      SET(h, "target_kind", SYM(by_name ? "name" : "capture_num"));
      SET(h, "has_name", NK_RBOOL(by_name));
      SET(h, "name", by_name ? pbuf_to_str(&node->conditional.name_buf) : Qnil);
      SET(h, "capture_num", by_name ? Qnil : UINT2NUM(node->conditional.capture_num));
      SET(
        h,
        "resolved_capture_nums",
        resolved_capture_nums(parser, node, node->conditional.resolved_capture_num_count)
      );
      SET(h, "has_depth", NK_RBOOL(node->conditional.has_depth));
      SET(h, "depth", node->conditional.has_depth ? INT2NUM(node->conditional.depth) : Qnil);
      SET(h, "yes_child", node_to_h_impl(parser, node->conditional.yes_child));
      SET(h, "no_child", node_to_h_impl(parser, node->conditional.no_child));
      break;
    }
    case NK_NODE_TYPE_CONCAT:
    case NK_NODE_TYPE_ALT:
    {
      VALUE children = rb_ary_new();
      const nk_node_t* const* list = node->base.type == NK_NODE_TYPE_CONCAT
                                       ? (const nk_node_t* const*)node->concat.children
                                       : (const nk_node_t* const*)node->alt.children;
      size_t len = node->base.type == NK_NODE_TYPE_CONCAT ? node->concat.children_len : node->alt.children_len;
      for (size_t i = 0; i < len; i++) {
        rb_ary_push(children, node_to_h_impl(parser, list[i]));
      }
      SET(h, "children", children);
      break;
    }
  }
  return h;
}

static VALUE node_to_h(VALUE self) {
  node_data_t* data = (node_data_t*)rb_check_typeddata(self, &node_type);
  parser_data_t* parser_data = parser_get(data->parser);
  to_h_encindex = parser_data->encindex;
  return node_to_h_impl(&parser_data->parser, data->root);
}

static VALUE node_type_method(VALUE self) {
  node_data_t* data = (node_data_t*)rb_check_typeddata(self, &node_type);
  return SYM(node_type_name(data->root->base.type));
}

// ============================================================================
//
// Init
//
// ============================================================================

void Init_naraku_parser(void) {
  naraku_cParser = rb_define_class_under(rb_mNaraku, "Parser", rb_cObject);
  rb_undef_alloc_func(naraku_cParser);
  rb_define_singleton_method(naraku_cParser, "_new", parser_s_new, 3);
  rb_define_method(naraku_cParser, "parse", parser_parse, 0);
  rb_define_method(naraku_cParser, "postprocess", parser_postprocess, 1);
  rb_define_method(naraku_cParser, "warnings", parser_warnings, 0);
  rb_define_method(naraku_cParser, "num_capture_groups", parser_num_capture_groups, 0);
  rb_define_method(naraku_cParser, "has_named_captures", parser_has_named_captures, 0);
  rb_define_method(naraku_cParser, "capture_entries", parser_capture_entries, 0);
  rb_define_method(naraku_cParser, "capture_names_map", parser_capture_names_map, 0);

  rb_define_const(
    naraku_cParser,
    "DEFAULT_RANGE_QUANTIFIER_MAX_REPETITION",
    UINT2NUM(NK_DEFAULT_RANGE_QUANTIFIER_MAX_REPETITION)
  );
  rb_define_const(naraku_cParser, "DEFAULT_BARE_BACK_REF_MAX_NUM", UINT2NUM(NK_DEFAULT_BARE_BACK_REF_MAX_NUM));
  rb_define_const(naraku_cParser, "DEFAULT_MAX_CAPTURE_NUM", UINT2NUM(NK_DEFAULT_MAX_CAPTURE_NUM));
  rb_define_const(naraku_cParser, "DEFAULT_BACK_REF_MAX_NUM", UINT2NUM(NK_DEFAULT_BACK_REF_MAX_NUM));
  rb_define_const(naraku_cParser, "DEFAULT_MAX_CAPTURE_DEPTH", UINT2NUM(NK_DEFAULT_MAX_CAPTURE_DEPTH));
  rb_define_const(naraku_cParser, "DEFAULT_MAX_PARSE_DEPTH", UINT2NUM(NK_DEFAULT_MAX_PARSE_DEPTH));
  rb_define_const(naraku_cParser, "DEFAULT_MAX_PARSE_ARENA_SIZE", SIZET2NUM(NK_DEFAULT_MAX_PARSE_ARENA_SIZE));

  naraku_cNode = rb_define_class_under(rb_mNaraku, "Node", rb_cObject);
  rb_undef_alloc_func(naraku_cNode);
  rb_define_method(naraku_cNode, "to_h", node_to_h, 0);
  rb_define_method(naraku_cNode, "type", node_type_method, 0);
}
