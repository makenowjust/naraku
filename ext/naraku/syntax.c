#include "naraku_ext.h"

#include <ruby/encoding.h>

#include <naraku/internal/syntax.h>  // for the capture names map

#include <string.h>

// ============================================================================
//
// `Naraku::C`: the parser (`naraku/syntax.h`).
//
// ============================================================================

#define SYM(name) ID2SYM(rb_intern(name))
#define SET(h, key, value) rb_hash_aset((h), SYM(key), (value))

// ----------------------------------------------------------------------------
// `Naraku::C::Parser`: an `nk_parser_t` and the copy of its pattern
// ----------------------------------------------------------------------------

typedef enum {
  // As `allocate` makes it: `parser_init` initializes it.
  PARSER_NEW,
  PARSER_INITIALIZED,
  // After `parser_free`: no function takes it.
  PARSER_FREED,
} parser_state_t;

typedef struct {
  nk_parser_t parser;
  // The pattern, which lives as long as the parser.
  uint8_t* pattern;
  parser_state_t state;
  // Whether `parser_parse` was called (it parses once).
  bool parsed;
  // The Ruby encoding of the pattern: the strings of its bytes (the pattern,
  // the names) are in it.
  int encindex;
} parser_data_t;

static void parser_data_free(void* ptr) {
  parser_data_t* data = (parser_data_t*)ptr;
  if (data->state == PARSER_INITIALIZED) {
    nk_parser_free(&data->parser);
  }
  xfree(data->pattern);
  xfree(data);
}

static const rb_data_type_t parser_type = {
  .wrap_struct_name = "Naraku::C::Parser",
  .function = {.dmark = NULL, .dfree = parser_data_free, .dsize = NULL},
  .flags = RUBY_TYPED_FREE_IMMEDIATELY,
};

static VALUE parser_alloc(VALUE klass) {
  parser_data_t* data;
  VALUE obj = TypedData_Make_Struct(klass, parser_data_t, &parser_type, data);
  data->pattern = NULL;
  data->state = PARSER_NEW;
  data->parsed = false;
  data->encindex = 0;
  return obj;
}

// The parser of a `Naraku::C::Parser` that is initialized and not freed.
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

// ----------------------------------------------------------------------------
// `Naraku::C::Node`: an `nk_node_t` in the arena of its parser
// ----------------------------------------------------------------------------

typedef struct {
  // The `Naraku::C::Parser` whose arena has the node: the node lives until the
  // parser is freed.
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

// The node of a `Naraku::C::Node` whose parser is not freed (`*out_parser`).
static nk_node_t* node_get(VALUE obj, parser_data_t** out_parser) {
  node_data_t* data = (node_data_t*)rb_check_typeddata(obj, &node_type);
  *out_parser = parser_get(data->parser);
  return data->node;
}

// ----------------------------------------------------------------------------
// The options
// ----------------------------------------------------------------------------

nk_parser_options_t naraku_c_parser_options_get(VALUE value) {
  VALUE hash = naraku_c_struct(value, 16);
  nk_parser_options_t options = {
    .is_extended_mode = RTEST(NARAKU_C_FIELD(hash, "is_extended_mode")),
    .is_ignore_case = RTEST(NARAKU_C_FIELD(hash, "is_ignore_case")),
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

/*
 * call-seq:
 *   parser_init(enc, pattern_bytes, options, parser) -> err
 *
 * `nk_parser_init`: initializes `parser` (`out_parser`: a `Naraku::C::Parser`,
 * as `allocate` makes it) with the pattern `pattern_bytes` in the encoding
 * `enc` and `options` (an `nk_parser_options_t`, with `case_fold` as an
 * `nk_case_fold_t` and `limits` as an `nk_pattern_limits_t`), and returns the
 * error code. The parser keeps a copy of the bytes of the pattern, and the
 * Strings that the functions make of its bytes have the encoding of
 * `pattern_bytes`.
 */
static VALUE c_parser_init(VALUE self, VALUE enc, VALUE pattern_bytes, VALUE options, VALUE parser) {
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  StringValue(pattern_bytes);
  nk_parser_options_t opts = naraku_c_parser_options_get(options);
  parser_data_t* data = (parser_data_t*)rb_check_typeddata(parser, &parser_type);
  if (data->state != PARSER_NEW) {
    rb_raise(rb_eArgError, "the parser is already initialized");
  }

  size_t len = NARAKU_BYTES_LEN(pattern_bytes);
  uint8_t* pattern = ALLOC_N(uint8_t, len > 0 ? len : 1);
  memcpy(pattern, RSTRING_PTR(pattern_bytes), len);
  nk_error_t err = nk_parser_init(encoding, pattern, pattern + len, opts, &data->parser);
  if (err != NK_SUCCESS) {
    xfree(pattern);
    return INT2FIX(err);
  }
  data->pattern = pattern;
  data->encindex = rb_enc_get_index(pattern_bytes);
  data->state = PARSER_INITIALIZED;
  return INT2FIX(err);
}

/*
 * call-seq:
 *   parser_parse(parser) -> [err, node]
 *
 * `nk_parser_parse`: parses the pattern of `parser`, and returns the error
 * code and the root of the tree (`out_node_ptr`: a `Naraku::C::Node`, or
 * `nil` on an error and without a tree). The tree lives until
 * `parser_free`. A parser parses once (`ArgumentError` again).
 */
static VALUE c_parser_parse(VALUE self, VALUE parser) {
  parser_data_t* data = parser_get(parser);
  if (data->parsed) {
    rb_raise(rb_eArgError, "the pattern is already parsed");
  }
  data->parsed = true;
  nk_node_t* node = NULL;
  nk_error_t err = nk_parser_parse(&data->parser, &node);
  return rb_ary_new_from_args(2, INT2FIX(err), err == NK_SUCCESS && node != NULL ? node_new(parser, node) : Qnil);
}

/*
 * call-seq:
 *   parser_postprocess(parser, root_node) -> err
 *
 * `nk_parser_postprocess`: resolves the names and the references in the tree
 * of `root_node` (the `Naraku::C::Node` that `parser_parse` of `parser`
 * returned), and returns the error code.
 */
static VALUE c_parser_postprocess(VALUE self, VALUE parser, VALUE root_node) {
  parser_data_t* data = parser_get(parser);
  parser_data_t* owner;
  nk_node_t* node = node_get(root_node, &owner);
  if (owner != data) {
    rb_raise(rb_eArgError, "the node is of another parser");
  }
  return INT2FIX(nk_parser_postprocess(&data->parser, node));
}

/*
 * call-seq:
 *   parser_warnings(parser) -> warnings
 *
 * `nk_parser_warnings`: the warnings that `parser` found, in the order they
 * are found, each an `nk_parser_warning_t`, `{warning:, offset:, length:}`
 * (`out_len` is the size of the Array).
 */
static VALUE c_parser_warnings(VALUE self, VALUE parser) {
  parser_data_t* data = parser_get(parser);
  size_t len = 0;
  const nk_parser_warning_t* warnings = nk_parser_warnings(&data->parser, &len);
  VALUE ary = rb_ary_new_capa((long)len);
  for (size_t i = 0; i < len; i++) {
    VALUE h = rb_hash_new();
    SET(h, "warning", INT2FIX(warnings[i].warning));
    SET(h, "offset", SIZET2NUM(warnings[i].offset));
    SET(h, "length", SIZET2NUM(warnings[i].length));
    rb_ary_push(ary, h);
  }
  RB_GC_GUARD(parser);
  return ary;
}

/*
 * call-seq:
 *   parser_execution_settings(parser) -> {written:, pattern_limits:, match_limits:, match_options:}
 *
 * `nk_parser_execution_settings`: the execution settings written at the head
 * of the pattern of `parser`, as an `nk_execution_settings_t`: `written` is
 * the bits of `EXECUTION_SETTING_*`, `pattern_limits` an
 * `nk_pattern_limits_t`, `match_limits` an `nk_match_limits_t`, and
 * `match_options` an `nk_match_options_t`.
 */
static VALUE c_parser_execution_settings(VALUE self, VALUE parser) {
  parser_data_t* data = parser_get(parser);
  const nk_execution_settings_t* settings = nk_parser_execution_settings(&data->parser);
  VALUE h = rb_hash_new();
  SET(h, "written", UINT2NUM(settings->written));
  SET(h, "pattern_limits", naraku_c_pattern_limits_new(&settings->pattern_limits));
  SET(h, "match_limits", naraku_c_match_limits_new(&settings->match_limits));
  SET(h, "match_options", naraku_c_match_options_new(&settings->match_options));
  RB_GC_GUARD(parser);
  return h;
}

/*
 * call-seq:
 *   parser_free(parser) -> nil
 *
 * `nk_parser_free`: releases the memory of `parser`, with its tree: no
 * function takes the parser and the nodes of its tree after it
 * (`ArgumentError`). A parser that is not freed is freed with its object.
 */
static VALUE c_parser_free(VALUE self, VALUE parser) {
  parser_data_t* data = parser_get(parser);
  nk_parser_free(&data->parser);
  data->state = PARSER_FREED;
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

// Returns `[{name:, name_offset:, name_length:, capture_nums: [...]}, ...]`
// (`name` and its span are `nil` without the names).
static VALUE capture_entries_to_a(const parser_data_t* data) {
  const nk_parser_t* parser = &data->parser;
  VALUE ary = rb_ary_new_capa((long)parser->capture_entries_len);
  for (size_t i = 0; i < parser->capture_entries_len; i++) {
    const nk_capture_entry_t* entry = &parser->capture_entries[i];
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

// Returns `{name => capture entry index}`.
static VALUE capture_names_map_to_h(const parser_data_t* data) {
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
    rb_hash_aset(h, pbuf_to_str(&bucket->name_buf, data->encindex), SIZET2NUM(bucket->capture_entry_index));
  }
  return h;
}

// A pointer into the pattern as its offset (`nil` for `NULL`).
static VALUE pattern_offset(const nk_parser_t* parser, const uint8_t* bytes) {
  return bytes != NULL ? LL2NUM((long long)(bytes - parser->pattern_bytes_begin)) : Qnil;
}

/*
 * call-seq:
 *   parser_t(parser) -> hash
 *
 * The fields of the `nk_parser_t` of `parser` (a `Naraku::C::Parser`), by their
 * names, without the states of parsing:
 *
 * - `scheme`, `ascii_compatible`;
 * - `pattern_bytes_begin`: the pattern (`pattern_bytes_begin` to
 *   `pattern_bytes_end`), a String;
 * - the options and the switches (`is_extended_mode`, `is_ignore_case`,
 *   `dot_allows_newline`, `char_type_is_ascii_only`,
 *   `posix_char_class_is_ascii_only`, `class_sets`, `string_escapes`,
 *   `unicode_consistent`, `strict_escapes`, `grapheme_cluster_boundaries`,
 *   `strict_assertion_quantifiers`, `character_names`,
 *   `possessive_intervals`), `case_fold` (an `nk_case_fold_t`), `limits` (an
 *   `nk_pattern_limits_t`) and `stack_base`: with these names, the fields of
 *   an `nk_parser_options_t`;
 * - `num_capture_groups`, `has_named_captures`;
 * - `capture_entries`: the `nk_capture_entry_t`s, each
 *   `{name:, name_offset:, name_length:, capture_nums:}` (the name and its
 *   place are `nil` without the names);
 * - `capture_names_map`: the index in `capture_entries` of each name;
 * - `error_bytes`, `error_bytes_end`: the place of the error, as offsets in
 *   the pattern (`nil` for `NULL`).
 */
static VALUE c_parser_t(VALUE self, VALUE parser) {
  parser_data_t* data = parser_get(parser);
  const nk_parser_t* p = &data->parser;
  VALUE pattern =
    rb_str_new((const char*)p->pattern_bytes_begin, (long)(p->pattern_bytes_end - p->pattern_bytes_begin));
  rb_enc_associate_index(pattern, data->encindex);

  VALUE h = rb_hash_new();
  SET(h, "scheme", INT2FIX(p->scheme));
  SET(h, "ascii_compatible", NK_RBOOL(p->ascii_compatible));
  SET(h, "pattern_bytes_begin", pattern);
  SET(h, "is_extended_mode", NK_RBOOL(p->is_extended_mode));
  SET(h, "is_ignore_case", NK_RBOOL(p->is_ignore_case));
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

// The settings of reading characters, as the keys of the node itself.
static void set_char_settings(VALUE h, const nk_char_settings_t* settings) {
  SET(h, "is_ignore_case", NK_RBOOL(settings->is_ignore_case));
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

// The numbers of the groups that a reference is resolved to
// (`nk_node_get_resolved_capture_nums`), or `nil` on an error of it.
static VALUE resolved_capture_nums(const parser_data_t* data, const nk_node_t* node, size_t count) {
  if (count == 0) {
    return rb_ary_new();
  }
  VALUE heap = 0;
  uint32_t* nums = ALLOCV_N(uint32_t, heap, count);
  nk_error_t err = nk_node_get_resolved_capture_nums(&data->parser, node, nums);
  VALUE ary = err == NK_SUCCESS ? naraku_c_codes_new(nums, count) : Qnil;
  ALLOCV_END(heap);
  return ary;
}

static VALUE node_to_h(const parser_data_t* data, const nk_node_t* node) {
  if (node == NULL) {
    return Qnil;
  }

  VALUE h = rb_hash_new();
  SET(h, "type", INT2FIX(node->base.type));
  SET(h, "span_offset", SIZET2NUM(node->base.span_offset));
  SET(h, "span_length", SIZET2NUM(node->base.span_length));

  switch (node->base.type) {
    case NK_NODE_TYPE_LITERAL:
      SET(h, "buf", pbuf_to_str(&node->literal.buf, data->encindex));
      set_char_settings(h, &node->literal.char_settings);
      break;
    case NK_NODE_TYPE_CHAR_CLASS:
    {
      SET(h, "class_sets", NK_RBOOL(node->char_class.class_sets));
      SET(h, "string_escapes", NK_RBOOL(node->char_class.string_escapes));
      set_char_settings(h, &node->char_class.char_settings);
      SET(h, "expr", class_expr_to_h(data, node->char_class.expr));
      break;
    }
    case NK_NODE_TYPE_CHAR_TYPE:
      set_char_settings(h, &node->char_type.char_settings);
      SET(h, "is_positive", NK_RBOOL(node->char_type.is_positive));
      SET(h, "is_ascii_only", NK_RBOOL(node->char_type.is_ascii_only));
      SET(h, "char_type", INT2FIX(node->char_type.char_type));
      break;
    case NK_NODE_TYPE_CHAR_PROP:
      set_char_settings(h, &node->char_prop.char_settings);
      SET(h, "class_sets", NK_RBOOL(node->char_prop.class_sets));
      SET(h, "string_escapes", NK_RBOOL(node->char_prop.string_escapes));
      SET(h, "is_positive", NK_RBOOL(node->char_prop.is_positive));
      SET(h, "name", pbuf_to_str(&node->char_prop.name_buf, data->encindex));
      SET(h, "name_offset", SIZET2NUM(node->char_prop.name_offset));
      SET(h, "name_length", SIZET2NUM(node->char_prop.name_length));
      break;
    case NK_NODE_TYPE_CHAR_NAME:
      set_char_settings(h, &node->char_name.char_settings);
      SET(h, "string_escapes", NK_RBOOL(node->char_name.string_escapes));
      SET(h, "name", pbuf_to_str(&node->char_name.name.name_buf, data->encindex));
      SET(h, "name_offset", SIZET2NUM(node->char_name.name.name_offset));
      SET(h, "name_length", SIZET2NUM(node->char_name.name.name_length));
      break;
    case NK_NODE_TYPE_DOT:
      SET(h, "allows_newline", NK_RBOOL(node->dot.allows_newline));
      break;
    case NK_NODE_TYPE_GRAPHEME_CLUSTER:
      SET(h, "charset_mode", INT2FIX(node->grapheme_cluster.charset_mode));
      break;
    case NK_NODE_TYPE_NEWLINE:
    case NK_NODE_TYPE_KEEP:
    case NK_NODE_TYPE_UNKNOWN:
      break;
    case NK_NODE_TYPE_BACK_REF:
    {
      bool by_name = node->back_ref.target_kind == NK_REF_TARGET_KIND_NAME;
      SET(h, "target_kind", INT2FIX(node->back_ref.target_kind));
      set_char_settings(h, &node->back_ref.char_settings);
      SET(h, "has_name", NK_RBOOL(by_name));
      SET(h, "name", by_name ? pbuf_to_str(&node->back_ref.name_buf, data->encindex) : Qnil);
      SET(h, "capture_num", by_name ? Qnil : UINT2NUM(node->back_ref.capture_num));
      SET(h, "resolved_capture_nums", resolved_capture_nums(data, node, node->back_ref.resolved_capture_num_count));
      SET(h, "has_depth", NK_RBOOL(node->back_ref.has_depth));
      SET(h, "depth", node->back_ref.has_depth ? INT2NUM(node->back_ref.depth) : Qnil);
      break;
    }
    case NK_NODE_TYPE_CALL:
    {
      SET(h, "target_kind", INT2FIX(node->call.target_kind));
      bool by_name = node->call.target_kind == NK_CALL_TARGET_KIND_NAME;
      SET(h, "has_name", NK_RBOOL(by_name));
      SET(h, "name", by_name ? pbuf_to_str(&node->call.name_buf, data->encindex) : Qnil);
      SET(
        h,
        "capture_num",
        node->call.target_kind == NK_CALL_TARGET_KIND_CAPTURE_NUM ? UINT2NUM(node->call.capture_num) : Qnil
      );
      SET(h, "resolved_capture_num", UINT2NUM(node->call.resolved_capture_num));
      break;
    }
    case NK_NODE_TYPE_ASSERTION:
      SET(h, "assertion_type", INT2FIX(node->assertion.type));
      SET(h, "charset_mode", INT2FIX(node->assertion.charset_mode));
      SET(h, "is_ascii_only", NK_RBOOL(node->assertion.is_ascii_only));
      SET(h, "child", node_to_h(data, node->assertion.child));
      break;
    case NK_NODE_TYPE_QUANTIFIER:
      SET(h, "min", UINT2NUM(node->quantifier.min));
      SET(h, "has_max", NK_RBOOL(node->quantifier.has_max));
      SET(h, "max", node->quantifier.has_max ? UINT2NUM(node->quantifier.max) : Qnil);
      SET(h, "quantifier_type", INT2FIX(node->quantifier.type));
      SET(h, "child", node_to_h(data, node->quantifier.child));
      break;
    case NK_NODE_TYPE_CAPTURE:
      SET(h, "has_name", NK_RBOOL(node->capture.has_name));
      SET(h, "name", node->capture.has_name ? pbuf_to_str(&node->capture.name_buf, data->encindex) : Qnil);
      // The span of the name as written in this group (`nil` without a name).
      SET(h, "name_offset", node->capture.has_name ? SIZET2NUM(node->capture.name_offset) : Qnil);
      SET(h, "name_length", node->capture.has_name ? SIZET2NUM(node->capture.name_length) : Qnil);
      SET(h, "capture_num", UINT2NUM(node->capture.capture_num));
      SET(h, "child", node_to_h(data, node->capture.child));
      break;
    case NK_NODE_TYPE_GROUP:
      SET(h, "child", node_to_h(data, node->group.child));
      break;
    case NK_NODE_TYPE_ATOMIC:
      SET(h, "child", node_to_h(data, node->atomic.child));
      break;
    case NK_NODE_TYPE_ABSENCE:
      SET(h, "child", node_to_h(data, node->absence.child));
      break;
    case NK_NODE_TYPE_CONDITIONAL:
    {
      bool by_name = node->conditional.target_kind == NK_REF_TARGET_KIND_NAME;
      SET(h, "target_kind", INT2FIX(node->conditional.target_kind));
      SET(h, "has_name", NK_RBOOL(by_name));
      SET(h, "name", by_name ? pbuf_to_str(&node->conditional.name_buf, data->encindex) : Qnil);
      SET(h, "capture_num", by_name ? Qnil : UINT2NUM(node->conditional.capture_num));
      SET(h, "resolved_capture_nums", resolved_capture_nums(data, node, node->conditional.resolved_capture_num_count));
      SET(h, "has_depth", NK_RBOOL(node->conditional.has_depth));
      SET(h, "depth", node->conditional.has_depth ? INT2NUM(node->conditional.depth) : Qnil);
      SET(h, "yes_child", node_to_h(data, node->conditional.yes_child));
      SET(h, "no_child", node_to_h(data, node->conditional.no_child));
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
        rb_ary_push(children, node_to_h(data, list[i]));
      }
      SET(h, "children", children);
      break;
    }
  }
  return h;
}

/*
 * call-seq:
 *   node_t(node) -> hash
 *
 * The tree of `node` (a `Naraku::C::Node`, whose parser is not freed), an
 * `nk_node_t`, as Hashes: a node is the Hash of the fields of its base
 * (`type`, a `NODE_TYPE_*`; `span_offset`; `span_length`) and of the fields of
 * its type, with these differences from the fields of the structs.
 *
 * - The fields of an `nk_char_settings_t` are the keys of the node itself
 *   (`is_ignore_case`; `case_fold`, an `nk_case_fold_t`; `charset_mode`, a
 *   `CHARSET_*`).
 * - A pattern buffer is a String: `buf`, and `name` for a `name_buf`
 *   (`nil` when the node has no name).
 * - The `type` of an assertion is `assertion_type` (an `ASSERTION_TYPE_*`),
 *   and the one of a quantifier `quantifier_type` (a `QUANTIFIER_TYPE_*`).
 * - A field that another field makes void is `nil` (`max` without `has_max`,
 *   `depth` without `has_depth`, `capture_num` of a reference by a name).
 * - A reference (a back reference, a call and a conditional) has `has_name`,
 *   whether its `target_kind` (a `REF_TARGET_KIND_*`, or a
 *   `CALL_TARGET_KIND_*` for a call) is the one of a name, and a back
 *   reference and a conditional have `resolved_capture_nums`, the numbers
 *   that `nk_node_get_resolved_capture_nums` gives (`nil` on an error of it),
 *   in the place of the fields that it reads.
 * - A child is the Hash of its node (`nil` for `NULL`), and `children` an
 *   Array of them.
 * - The `expr` of a character class is the Hash of its `nk_class_expr_t`:
 *   `type` (a `CLASS_EXPR_*`), `span_offset`, `span_length`, and the fields
 *   of the member of `data` of its type (`char_type`, a `CHAR_TYPE_*`;
 *   `posix_class`, a `POSIX_CHAR_CLASS_*`). An end of a range is its code
 *   (`begin_code`, `end_code`) or its name (`begin_name`, `begin_name_offset`
 *   and `begin_name_length`; the same of `end`).
 */
static VALUE c_node_t(VALUE self, VALUE node) {
  parser_data_t* data;
  const nk_node_t* root = node_get(node, &data);
  VALUE tree = node_to_h(data, root);
  RB_GC_GUARD(node);
  return tree;
}

// ============================================================================
//
// Init
//
// ============================================================================

/*
 * Defines the constant of `Naraku::C` of an enumerator of `naraku/syntax.h`,
 * by its name without `NK_`.
 */
#define DEFINE_CONSTANT(name) rb_define_const(mC, &(#name)[sizeof("NK_") - 1], INT2FIX(name))

void Init_naraku_syntax(void) {
  VALUE mNaraku = rb_define_module("Naraku");
  VALUE mC = rb_define_module_under(mNaraku, "C");
  /*
   * A parser of a pattern (an `nk_parser_t` and the copy of its pattern):
   * `allocate` makes one, `Naraku::C.parser_init` initializes it, and
   * `Naraku::C.parser_free` frees it (it is also freed with its object).
   * `Naraku::C.parser_t` reads its fields.
   */
  VALUE cParser = rb_define_class_under(mC, "Parser", rb_cObject);
  rb_define_alloc_func(cParser, parser_alloc);
  /*
   * A node of the tree of a pattern (an `nk_node_t`) in the arena of its
   * parser, which `Naraku::C.parser_parse` returns: `Naraku::C.node_t` reads
   * its tree. It lives until its parser is freed.
   */
  c_cNode = rb_define_class_under(mC, "Node", rb_cObject);
  rb_undef_alloc_func(c_cNode);

  rb_define_module_function(mC, "parser_init", c_parser_init, 4);
  rb_define_module_function(mC, "parser_parse", c_parser_parse, 1);
  rb_define_module_function(mC, "parser_postprocess", c_parser_postprocess, 2);
  rb_define_module_function(mC, "parser_warnings", c_parser_warnings, 1);
  rb_define_module_function(mC, "parser_execution_settings", c_parser_execution_settings, 1);
  rb_define_module_function(mC, "parser_free", c_parser_free, 1);
  rb_define_module_function(mC, "parser_t", c_parser_t, 1);
  rb_define_module_function(mC, "node_t", c_node_t, 1);

  /* The types of the nodes (`nk_node_type_t`), the `type` of a node. */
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

  /* The character types (`nk_char_type_t`), as `\w` and `\d`. */
  DEFINE_CONSTANT(NK_CHAR_TYPE_WORD);
  DEFINE_CONSTANT(NK_CHAR_TYPE_DIGIT);
  DEFINE_CONSTANT(NK_CHAR_TYPE_SPACE);
  DEFINE_CONSTANT(NK_CHAR_TYPE_HEX_DIGIT);

  /* The POSIX brackets (`nk_posix_char_class_t`), as `[[:alpha:]]`. */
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

  /* The types of the expressions of a character class (`nk_class_expr_type_t`), the `type` of an `nk_class_expr_t`. */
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

  /* How a back reference and a conditional name their group (`nk_ref_target_kind_t`), their `target_kind`. */
  DEFINE_CONSTANT(NK_REF_TARGET_KIND_CAPTURE_NUM);
  DEFINE_CONSTANT(NK_REF_TARGET_KIND_NAME);

  /* How a call names its group (`nk_call_target_kind_t`), its `target_kind`. */
  DEFINE_CONSTANT(NK_CALL_TARGET_KIND_ROOT);
  DEFINE_CONSTANT(NK_CALL_TARGET_KIND_CAPTURE_NUM);
  DEFINE_CONSTANT(NK_CALL_TARGET_KIND_NAME);

  /* The types of the assertions (`nk_assertion_type_t`), the `assertion_type` of an assertion. */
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

  /* The types of the quantifiers (`nk_quantifier_type_t`), the `quantifier_type` of a quantifier. */
  DEFINE_CONSTANT(NK_QUANTIFIER_TYPE_GREEDY);
  DEFINE_CONSTANT(NK_QUANTIFIER_TYPE_RELUCTANT);
  DEFINE_CONSTANT(NK_QUANTIFIER_TYPE_POSSESSIVE);

  /* The execution settings (`nk_execution_setting_t`), the bits of `written` of an `nk_execution_settings_t`. */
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
