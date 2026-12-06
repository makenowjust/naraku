#include "naraku_ext.h"

#include <ruby/encoding.h>

#include <naraku/internal/syntax.h>  // for the capture names map

#include <string.h>

static VALUE naraku_cParser;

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

static void release_parser(parser_data_t* data);

static void parser_free(void* ptr) {
  parser_data_t* data = (parser_data_t*)ptr;
  release_parser(data);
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

// Makes the `Naraku::ParseError` of `err` at the place the parser tells.
static VALUE new_parse_error(VALUE self, parser_data_t* data, nk_error_t err) {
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
  return rb_class_new_instance(4, args, rb_eNarakuParseError);
}

static void release_parser(parser_data_t* data) {
  if (data->initialized) {
    nk_parser_free(&data->parser);
    data->initialized = false;
  }
  xfree(data->pattern);
  data->pattern = NULL;
}

// `_new(enc, pattern, options_array)`; `options_array` is
// `[is_extended_mode, is_ignore_case, dot_allows_newline,
// char_type_is_ascii_only, posix_char_class_is_ascii_only, case_fold,
// class_sets, string_escapes, unicode_consistent, strict_escapes,
// grapheme_cluster_boundaries, strict_assertion_quantifiers, character_names,
// possessive_intervals, limits...]`.
static VALUE parser_s_new(VALUE klass, VALUE enc_obj, VALUE pattern, VALUE opts) {
  const nk_encoding_t* enc = naraku_encoding_get(enc_obj);
  StringValue(pattern);
  Check_Type(opts, T_ARRAY);
  if (RARRAY_LEN(opts) != 19) {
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
    .case_fold = naraku_case_fold_get(OPT(5)),
    .class_sets = RTEST(OPT(6)),
    .string_escapes = RTEST(OPT(7)),
    .unicode_consistent = RTEST(OPT(8)),
    .strict_escapes = RTEST(OPT(9)),
    .grapheme_cluster_boundaries = RTEST(OPT(10)),
    .strict_assertion_quantifiers = RTEST(OPT(11)),
    .character_names = RTEST(OPT(12)),
    .possessive_intervals = RTEST(OPT(13)),
    .limits = {
      .max_interval_bound = NUM2UINT(OPT(14)),
      .max_parse_depth = NUM2UINT(OPT(15)),
      .max_parse_arena_size = NUM2SIZET(OPT(16)),
      .max_parse_stack_size = NIL_P(OPT(17)) ? SIZE_MAX : NUM2SIZET(OPT(17)),
      .max_nfa_size = NUM2SIZET(OPT(18)),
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

// The value of `(**memo_table=...)` as its name (e.g., `:evict`).
static VALUE memo_table_strategy_to_sym(nk_memo_table_strategy_t strategy) {
  switch (strategy) {
    case NK_MEMO_TABLE_STRATEGY_AUTO:
      return ID2SYM(rb_intern("auto"));
    case NK_MEMO_TABLE_STRATEGY_KEEP_ALL:
      return ID2SYM(rb_intern("keep_all"));
    case NK_MEMO_TABLE_STRATEGY_EVICT:
      return ID2SYM(rb_intern("evict"));
    case NK_MEMO_TABLE_STRATEGY_NONE:
      return ID2SYM(rb_intern("none"));
  }
  return Qnil;
}

// Returns the execution settings written at the head of the pattern, as
// `{name => value}` of the written ones only, keyed by the names of their
// fields, `true` for a setting without a value, and the name of the value of
// `memo_table` (e.g., `{max_parse_depth: 10, match_timeout_ns: 500000000,
// no_backtrack: true, memo_table: :evict}`).
static VALUE execution_settings_to_h(const nk_parser_t* parser) {
  const nk_execution_settings_t* settings = nk_parser_execution_settings(parser);
  const nk_pattern_limits_t* pattern = &settings->pattern_limits;
  const nk_match_limits_t* match = &settings->match_limits;
  VALUE h = rb_hash_new();
#define WRITTEN(bit, field, value)                       \
  if ((settings->written & (uint32_t)(bit)) != 0) {      \
    rb_hash_aset(h, ID2SYM(rb_intern(#field)), (value)); \
  }
  WRITTEN(NK_EXECUTION_SETTING_MAX_INTERVAL_BOUND, max_interval_bound, UINT2NUM(pattern->max_interval_bound))
  WRITTEN(NK_EXECUTION_SETTING_MAX_PARSE_DEPTH, max_parse_depth, UINT2NUM(pattern->max_parse_depth))
  WRITTEN(NK_EXECUTION_SETTING_MAX_PARSE_ARENA_SIZE, max_parse_arena_size, SIZET2NUM(pattern->max_parse_arena_size))
  WRITTEN(NK_EXECUTION_SETTING_MAX_PARSE_STACK_SIZE, max_parse_stack_size, SIZET2NUM(pattern->max_parse_stack_size))
  WRITTEN(NK_EXECUTION_SETTING_MAX_NFA_SIZE, max_nfa_size, SIZET2NUM(pattern->max_nfa_size))
  WRITTEN(NK_EXECUTION_SETTING_MAX_MATCH_STACK_SIZE, max_match_stack_size, SIZET2NUM(match->max_match_stack_size))
  WRITTEN(NK_EXECUTION_SETTING_MAX_MEMO_TABLE_SIZE, max_memo_table_size, SIZET2NUM(match->max_memo_table_size))
  WRITTEN(NK_EXECUTION_SETTING_MAX_DFA_CACHE_SIZE, max_dfa_cache_size, SIZET2NUM(match->max_dfa_cache_size))
  WRITTEN(NK_EXECUTION_SETTING_MATCH_TIMEOUT_NS, match_timeout_ns, ULL2NUM(match->match_timeout_ns))
  WRITTEN(NK_EXECUTION_SETTING_NO_BACKTRACK, no_backtrack, Qtrue)
  WRITTEN(NK_EXECUTION_SETTING_MUST_BE_MEMOIZABLE, must_be_memoizable, Qtrue)
  WRITTEN(NK_EXECUTION_SETTING_MEMO_TABLE, memo_table, memo_table_strategy_to_sym(settings->match_options.memo_table))
#undef WRITTEN
  return h;
}

// Returns the limits of reading the pattern that the parser keeps (those of
// its options, lowered by the head of the pattern; the one of compiling,
// `max_nfa_size`, for the compiler), keyed by the names of their fields, with
// `nil` for no limit of `max_parse_stack_size` (`SIZE_MAX`), as in the
// options.
static VALUE limits_to_h(const nk_parser_t* parser) {
  const nk_pattern_limits_t* limits = &parser->limits;
  VALUE h = rb_hash_new();
#define LIMIT(field, value) rb_hash_aset(h, ID2SYM(rb_intern(#field)), (value))
  LIMIT(max_interval_bound, UINT2NUM(limits->max_interval_bound));
  LIMIT(max_parse_depth, UINT2NUM(limits->max_parse_depth));
  LIMIT(max_parse_arena_size, SIZET2NUM(limits->max_parse_arena_size));
  size_t stack_size = limits->max_parse_stack_size;
  LIMIT(max_parse_stack_size, stack_size == SIZE_MAX ? Qnil : SIZET2NUM(stack_size));
  LIMIT(max_nfa_size, SIZET2NUM(limits->max_nfa_size));
#undef LIMIT
  return h;
}

// Returns `[{warning:, offset:, length:}, ...]`, in the order they are found.
static VALUE warnings_to_a(const nk_parser_t* parser) {
  size_t len;
  const nk_parser_warning_t* warnings = nk_parser_warnings(parser, &len);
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

// Returns `[{name:, name_offset:, name_length:, capture_nums: [...]}, ...]`
// (`name` and its span are `nil` without the names).
static VALUE capture_entries_to_a(const parser_data_t* data) {
  const nk_parser_t* parser = &data->parser;
  VALUE ary = rb_ary_new_capa((long)parser->capture_entries_len);
  for (size_t i = 0; i < parser->capture_entries_len; i++) {
    const nk_capture_entry_t* entry = &parser->capture_entries[i];
    VALUE capture_nums = rb_ary_new_capa((long)entry->capture_nums_len);
    for (size_t j = 0; j < entry->capture_nums_len; j++) {
      rb_ary_push(capture_nums, UINT2NUM(entry->capture_nums[j]));
    }
    VALUE name = Qnil;
    VALUE name_offset = Qnil;
    VALUE name_length = Qnil;
    if (parser->has_named_captures) {
      name = rb_str_new((const char*)entry->name_buf.bytes, (long)(entry->name_buf.bytes_end - entry->name_buf.bytes));
      rb_enc_associate_index(name, data->encindex);
      name_offset = SIZET2NUM(entry->name_offset);
      name_length = SIZET2NUM(entry->name_length);
    }
    VALUE h = rb_hash_new();
    rb_hash_aset(h, ID2SYM(rb_intern("name")), name);
    rb_hash_aset(h, ID2SYM(rb_intern("name_offset")), name_offset);
    rb_hash_aset(h, ID2SYM(rb_intern("name_length")), name_length);
    rb_hash_aset(h, ID2SYM(rb_intern("capture_nums")), capture_nums);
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
    VALUE key =
      rb_str_new((const char*)bucket->name_buf.bytes, (long)(bucket->name_buf.bytes_end - bucket->name_buf.bytes));
    rb_enc_associate_index(key, data->encindex);
    rb_hash_aset(h, key, SIZET2NUM(bucket->capture_entry_index));
  }
  return h;
}

// ----------------------------------------------------------------------------
// The tree as Hashes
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
  SET(h, "case_fold", naraku_case_fold_new(settings->case_fold));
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
      if (expr->data.range.begin_name != NULL) {
        SET(h, "begin_name", pbuf_to_str(&expr->data.range.begin_name->name_buf));
        SET(h, "begin_name_offset", SIZET2NUM(expr->data.range.begin_name->name_offset));
        SET(h, "begin_name_length", SIZET2NUM(expr->data.range.begin_name->name_length));
      } else {
        SET(h, "begin_code", UINT2NUM(expr->data.range.begin_code));
      }
      if (expr->data.range.end_name != NULL) {
        SET(h, "end_name", pbuf_to_str(&expr->data.range.end_name->name_buf));
        SET(h, "end_name_offset", SIZET2NUM(expr->data.range.end_name->name_offset));
        SET(h, "end_name_length", SIZET2NUM(expr->data.range.end_name->name_length));
      } else {
        SET(h, "end_code", UINT2NUM(expr->data.range.end_code));
      }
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
      SET(h, "name_offset", SIZET2NUM(expr->data.char_prop.name_offset));
      SET(h, "name_length", SIZET2NUM(expr->data.char_prop.name_length));
      break;
    case NK_CLASS_EXPR_CHAR_NAME:
      SET(h, "name", pbuf_to_str(&expr->data.char_name.name_buf));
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
      SET(h, "string_escapes", NK_RBOOL(node->char_class.string_escapes));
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
      SET(h, "string_escapes", NK_RBOOL(node->char_prop.string_escapes));
      SET(h, "is_positive", NK_RBOOL(node->char_prop.is_positive));
      SET(h, "name", pbuf_to_str(&node->char_prop.name_buf));
      SET(h, "name_offset", SIZET2NUM(node->char_prop.name_offset));
      SET(h, "name_length", SIZET2NUM(node->char_prop.name_length));
      break;
    case NK_NODE_TYPE_CHAR_NAME:
      set_char_settings(h, &node->char_name.char_settings);
      SET(h, "string_escapes", NK_RBOOL(node->char_name.string_escapes));
      SET(h, "name", pbuf_to_str(&node->char_name.name.name_buf));
      SET(h, "name_offset", SIZET2NUM(node->char_name.name.name_offset));
      SET(h, "name_length", SIZET2NUM(node->char_name.name.name_length));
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
      // The span of the name as written in this group (`nil` without a name).
      SET(h, "name_offset", node->capture.has_name ? SIZET2NUM(node->capture.name_offset) : Qnil);
      SET(h, "name_length", node->capture.has_name ? SIZET2NUM(node->capture.name_length) : Qnil);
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

// ----------------------------------------------------------------------------
// `Naraku::Parser#parse`
// ----------------------------------------------------------------------------

/*
 * call-seq:
 *   parse -> hash or nil
 *
 * Parses the pattern and resolves the names and the references in it (once).
 * Returns the tree as Hashes (`nil` without a tree), and sets
 * `@warnings`, the execution settings written at the head of the pattern
 * (`@execution_settings`), the limits that the parser keeps (`@limits`), and
 * the information of the captures
 * (`@num_capture_groups`, `@has_named_captures`, `@capture_entries`,
 * `@capture_names_map`). Raises `Naraku::ParseError` on an error of either
 * step, with the warnings, the execution settings and the limits read until
 * it.
 */
static VALUE parser_parse(VALUE self) {
  parser_data_t* data = parser_get(self);
  if (!data->initialized) {
    rb_raise(rb_eRuntimeError, "the pattern is already parsed");
  }
  nk_parser_t* parser = &data->parser;

  nk_node_t* node = NULL;
  nk_error_t err = nk_parser_parse(parser, &node);
  if (err == NK_SUCCESS && node != NULL) {
    err = nk_parser_postprocess(parser, node);
  }

  // What was read up to an error, as C can read it after the error.
  rb_ivar_set(self, rb_intern("@warnings"), warnings_to_a(parser));
  rb_ivar_set(self, rb_intern("@execution_settings"), execution_settings_to_h(parser));
  rb_ivar_set(self, rb_intern("@limits"), limits_to_h(parser));
  if (err != NK_SUCCESS) {
    VALUE error = new_parse_error(self, data, err);
    release_parser(data);
    rb_exc_raise(error);
  }

  rb_ivar_set(self, rb_intern("@num_capture_groups"), UINT2NUM(parser->num_capture_groups));
  rb_ivar_set(self, rb_intern("@has_named_captures"), NK_RBOOL(parser->has_named_captures));
  rb_ivar_set(self, rb_intern("@capture_entries"), capture_entries_to_a(data));
  rb_ivar_set(self, rb_intern("@capture_names_map"), capture_names_map_to_h(data));
  to_h_encindex = data->encindex;
  VALUE result = node_to_h_impl(parser, node);
  release_parser(data);
  return result;
}

// ----------------------------------------------------------------------------
// `Naraku::Parser#parse_light`
// ----------------------------------------------------------------------------

typedef struct {
  VALUE errors;
  VALUE warnings;
  VALUE capture_entries;
  VALUE capture_names_map;
  int encindex;
} light_result_t;

static void light_error(void* data, nk_error_t error, size_t offset, size_t length) {
  light_result_t* r = data;
  VALUE h = rb_hash_new();
  rb_hash_aset(h, ID2SYM(rb_intern("error")), INT2FIX(error));
  rb_hash_aset(h, ID2SYM(rb_intern("offset")), SIZET2NUM(offset));
  rb_hash_aset(h, ID2SYM(rb_intern("length")), SIZET2NUM(length));
  rb_ary_push(r->errors, h);
}

static void light_warning(void* data, nk_warning_t warning, size_t offset, size_t length) {
  light_result_t* r = data;
  VALUE h = rb_hash_new();
  rb_hash_aset(h, ID2SYM(rb_intern("warning")), INT2FIX(warning));
  rb_hash_aset(h, ID2SYM(rb_intern("offset")), SIZET2NUM(offset));
  rb_hash_aset(h, ID2SYM(rb_intern("length")), SIZET2NUM(length));
  rb_ary_push(r->warnings, h);
}

static void light_named_capture(
  void* data,
  const uint8_t* name_bytes,
  const uint8_t* name_bytes_end,
  size_t name_offset,
  size_t name_length,
  const uint32_t* capture_nums,
  size_t capture_nums_len
) {
  light_result_t* r = data;
  VALUE nums = rb_ary_new_capa((long)capture_nums_len);
  for (size_t i = 0; i < capture_nums_len; i++) {
    rb_ary_push(nums, UINT2NUM(capture_nums[i]));
  }
  VALUE name = rb_str_new((const char*)name_bytes, (long)(name_bytes_end - name_bytes));
  rb_enc_associate_index(name, r->encindex);
  VALUE h = rb_hash_new();
  rb_hash_aset(h, ID2SYM(rb_intern("name")), name);
  rb_hash_aset(h, ID2SYM(rb_intern("name_offset")), SIZET2NUM(name_offset));
  rb_hash_aset(h, ID2SYM(rb_intern("name_length")), SIZET2NUM(name_length));
  rb_hash_aset(h, ID2SYM(rb_intern("capture_nums")), nums);
  rb_hash_aset(r->capture_names_map, name, LONG2NUM(RARRAY_LEN(r->capture_entries)));
  rb_ary_push(r->capture_entries, h);
}

/*
 * call-seq:
 *   parse_light(recovers_errors = false) -> nil
 *
 * Parses the pattern by the light parser (`nk_prism_parse_regexp`), with the encoding
 * for prism of the same name, in place of `parse` (once): returns `nil`, and
 * sets the warnings and the information of the captures as `parse` does
 * (without the names, no entries of the captures). Raises
 * `Naraku::ParseError` on an error (the first), and `ArgumentError` if the
 * encoding has no encoding for prism. With `recovers_errors` true, it reads
 * on after the errors that keep the structure, and sets all the errors
 * (`[{error:, offset:, length:}, ...]`, also when it raises).
 */
static VALUE parser_parse_light(int argc, VALUE* argv, VALUE self) {
  VALUE recovers_errors = Qfalse;
  rb_scan_args(argc, argv, "01", &recovers_errors);
  parser_data_t* data = parser_get(self);
  if (!data->initialized) {
    rb_raise(rb_eRuntimeError, "the pattern is already parsed");
  }
  const nk_prism_encoding_t* prism_enc = naraku_prism_encoding_of(data->parser.enc);
  if (prism_enc == NULL) {
    rb_raise(rb_eArgError, "the encoding has no encoding for prism");
  }

  const nk_parser_t* full = &data->parser;
  nk_parser_options_t options = {
    .is_extended_mode = full->is_extended_mode,
    .is_ignore_case = full->is_ignore_case,
    .dot_allows_newline = full->dot_allows_newline,
    .char_type_is_ascii_only = full->char_type_is_ascii_only,
    .posix_char_class_is_ascii_only = full->posix_char_class_is_ascii_only,
    .case_fold = full->case_fold,
    .class_sets = full->class_sets,
    .string_escapes = full->string_escapes,
    .unicode_consistent = full->unicode_consistent,
    .strict_escapes = full->strict_escapes,
    .grapheme_cluster_boundaries = full->grapheme_cluster_boundaries,
    .strict_assertion_quantifiers = full->strict_assertion_quantifiers,
    .character_names = full->character_names,
    .possessive_intervals = full->possessive_intervals,
    .limits = full->limits,
  };
  light_result_t r = {
    .errors = rb_ary_new(),
    .warnings = rb_ary_new(),
    .capture_entries = rb_ary_new(),
    .capture_names_map = rb_hash_new(),
    .encindex = data->encindex,
  };
  nk_prism_regexp_callbacks_t callbacks = {
    .data = &r,
    .warning = light_warning,
    .named_capture = light_named_capture,
    .error = RTEST(recovers_errors) ? light_error : NULL,
  };
  // A callback raises only when Ruby has no memory, which leaks the memory of
  // the light parser.
  nk_prism_regexp_result_t result =
    nk_prism_parse_regexp(prism_enc, full->pattern_bytes_begin, full->pattern_bytes_end, options, &callbacks);

  rb_ivar_set(self, rb_intern("@warnings"), r.warnings);
  rb_ivar_set(self, rb_intern("@errors"), r.errors);
  if (result.error != NK_SUCCESS) {
    release_parser(data);
    VALUE args[4] = {self, INT2FIX(result.error), SIZET2NUM(result.error_offset), SIZET2NUM(result.error_length)};
    rb_exc_raise(rb_class_new_instance(4, args, rb_eNarakuParseError));
  }

  rb_ivar_set(self, rb_intern("@num_capture_groups"), UINT2NUM(result.num_capture_groups));
  rb_ivar_set(self, rb_intern("@has_named_captures"), NK_RBOOL(result.has_named_captures));
  rb_ivar_set(self, rb_intern("@capture_entries"), r.capture_entries);
  rb_ivar_set(self, rb_intern("@capture_names_map"), r.capture_names_map);
  release_parser(data);
  return Qnil;
}

// ============================================================================
//
// Init
//
// ============================================================================

// ----------------------------------------------------------------------------
// `Naraku::Parser._lookup_prop_name`
// ----------------------------------------------------------------------------

// `_lookup_prop_name(enc, name, unicode_consistent, class_sets,
// string_escapes)`: the property that the name of `\p{...}` (in the encoding)
// names in a pattern, or the error code (a negative number).
static VALUE parser_s_lookup_prop_name(
  VALUE klass,
  VALUE enc_obj,
  VALUE name,
  VALUE consistent,
  VALUE class_sets,
  VALUE string_escapes
) {
  (void)klass;
  const nk_encoding_t* enc = naraku_encoding_get(enc_obj);
  StringValue(name);
  nk_pbuf_t name_buf = {
    .type = NK_PBUF_VIEW,
    .bytes = (const uint8_t*)RSTRING_PTR(name),
    .bytes_end = (const uint8_t*)RSTRING_PTR(name) + RSTRING_LEN(name),
  };
  nk_prop_name_t prop;
  nk_error_t err = ink_lookup_prop_name(
    enc,
    RTEST(consistent) ? NK_CHARSET_CONSISTENT : NK_CHARSET_COMPAT,
    RTEST(class_sets),
    RTEST(string_escapes),
    &name_buf,
    &prop
  );
  RB_GC_GUARD(name);
  if (err != NK_SUCCESS) {
    return INT2NUM(-(int)err);
  }
  return UINT2NUM(prop.kind == NK_PROP_NAME_CHAR ? prop.char_prop : prop.string_prop);
}

void Init_naraku_parser(void) {
  /*
   * A parser of a pattern (`nk_parser_t`). `Naraku::Parser.new` takes the
   * pattern, its encoding and the options of parsing, and one of these parses
   * it, once (again, `RuntimeError`):
   *
   * - `#parse` parses the pattern, resolves the names and the references in
   *   it, and returns the tree as Hashes;
   * - `#parse_light` parses it by the light parser (`nk_prism_parse_regexp`),
   *   without the tree.
   *
   * The other attributes are the results of parsing (the warnings, the
   * errors, the execution settings, the limits, and the information of the
   * captures). The tree lives in the arena of the C parser, so the C parser
   * is freed as soon as the tree and the results are converted (kept in the
   * attributes).
   */
  naraku_cParser = rb_define_class_under(rb_mNaraku, "Parser", rb_cObject);
  rb_undef_alloc_func(naraku_cParser);
  rb_define_singleton_method(naraku_cParser, "_new", parser_s_new, 3);
  rb_define_singleton_method(naraku_cParser, "_lookup_prop_name", parser_s_lookup_prop_name, 5);
  rb_define_method(naraku_cParser, "parse", parser_parse, 0);
  rb_define_method(naraku_cParser, "parse_light", parser_parse_light, -1);

  /*
   * The default limit of the largest number in an interval (e.g., `a{n,m}`)
   * (`NK_DEFAULT_MAX_INTERVAL_BOUND`), the default of the option
   * `max_interval_bound_limit` of `Naraku::Parser.new`.
   */
  rb_define_const(naraku_cParser, "DEFAULT_MAX_INTERVAL_BOUND", UINT2NUM(NK_DEFAULT_MAX_INTERVAL_BOUND));
  /*
   * The default limit of the deepest nesting of groups and character classes
   * (`NK_DEFAULT_MAX_PARSE_DEPTH`), the default of the option
   * `max_parse_depth_limit` of `Naraku::Parser.new`.
   */
  rb_define_const(naraku_cParser, "DEFAULT_MAX_PARSE_DEPTH", UINT2NUM(NK_DEFAULT_MAX_PARSE_DEPTH));
  /*
   * The default limit of the memory for the tree, in bytes
   * (`NK_DEFAULT_MAX_PARSE_ARENA_SIZE`), the default of the option
   * `max_parse_arena_size_limit` of `Naraku::Parser.new`.
   */
  rb_define_const(naraku_cParser, "DEFAULT_MAX_PARSE_ARENA_SIZE", SIZET2NUM(NK_DEFAULT_MAX_PARSE_ARENA_SIZE));
  /*
   * The default limit of the memory of the NFA of a pattern, in bytes
   * (`NK_DEFAULT_MAX_NFA_SIZE`), the default of the option
   * `max_nfa_size_limit` of `Naraku::Parser.new`.
   */
  rb_define_const(naraku_cParser, "DEFAULT_MAX_NFA_SIZE", SIZET2NUM(NK_DEFAULT_MAX_NFA_SIZE));
}
