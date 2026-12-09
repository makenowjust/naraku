#include "naraku_ext.h"

#include <naraku/internal/compile.h>
#include <naraku/internal/compiler.h>

#include <stdint.h>

// ============================================================================
//
// `Naraku::Internal`: the compiler on the values of the Ruby, for the tests.
//
// ============================================================================

#define COMPILER_SIZE_LIMIT ((size_t)1 << 30)

typedef nk_error_t (*unary_t)(ink_compiler_t*, ink_arena_t*, ink_range_array_t*, ink_range_array_t**);
typedef nk_error_t (*binary_t)(
  ink_compiler_t*,
  ink_arena_t*,
  ink_range_array_t*,
  ink_range_array_t*,
  ink_range_array_t**
);

typedef struct {
  ink_compiler_t compiler;
  nk_encoding_cache_t* encoding_cache;
  unary_t unary;
  binary_t binary;
  VALUE args[5];
} call_t;

static VALUE free_compiler(VALUE arg) {
  call_t* call = (call_t*)arg;
  ink_compiler_free(&call->compiler);
  return Qnil;
}

static VALUE with_compiler(VALUE (*body)(VALUE), call_t* call) {
  ink_compiler_init(&call->compiler, COMPILER_SIZE_LIMIT);
  return rb_ensure(body, (VALUE)call, free_compiler, (VALUE)call);
}

// An error of the pattern is either of its category or the one of
// `ink_compiler_error`, as `NK_ERR_NFA_SIZE_LIMIT_EXCEEDED` of the checks of
// the execution settings.
NORETURN(static void raise_compiler_error(ink_compiler_t* compiler, nk_error_t err));

static void raise_compiler_error(ink_compiler_t* compiler, nk_error_t err) {
  if (nk_error_category(err) != NK_ERROR_CATEGORY_PATTERN && err != compiler->error_code) {
    rb_exc_raise(rb_funcall(rb_path2class("Naraku::Error"), rb_intern("from_code"), 1, INT2FIX(err)));
  }
  VALUE klass = rb_path2class("Naraku::Compiler::PatternError");
  VALUE args[3] = {INT2FIX(err), SIZET2NUM(compiler->error_offset), SIZET2NUM(compiler->error_length)};
  rb_exc_raise(rb_class_new_instance(3, args, klass));
}

static void check(ink_compiler_t* compiler, nk_error_t err) {
  if (err != NK_SUCCESS) {
    raise_compiler_error(compiler, err);
  }
}

static uint32_t code_from_ruby(VALUE value) {
  long long code = NUM2LL(value);
  if (code < 0 || code > (long long)UINT32_MAX) {
    rb_raise(rb_eRangeError, "a code out of 0..0xFFFFFFFF: %lld", code);
  }
  return (uint32_t)code;
}

static size_t size_from_ruby(VALUE value) {
  long long size = NUM2LL(value);
  if (size < 0) {
    rb_raise(rb_eRangeError, "a negative size: %lld", size);
  }
  return (size_t)size;
}

// Code ranges.

static ink_range_array_t* ranges_from_ruby(ink_compiler_t* compiler, ink_arena_t* arena, VALUE ary) {
  Check_Type(ary, T_ARRAY);
  ink_range_array_t* ranges;
  check(compiler, ink_range_array_new(compiler, arena, &ranges));
  for (long i = 0; i < RARRAY_LEN(ary); i++) {
    VALUE first;
    VALUE last;
    int exclude_end;
    if (!rb_range_values(rb_ary_entry(ary, i), &first, &last, &exclude_end) || exclude_end) {
      rb_raise(rb_eArgError, "a code range is first..last");
    }
    nk_range_t range = {code_from_ruby(first), code_from_ruby(last)};
    check(compiler, ink_range_array_push(compiler, arena, ranges, range));
  }
  return ranges;
}

static VALUE ranges_to_ruby(const ink_range_array_t* ranges) {
  VALUE ary = rb_ary_new_capa((long)ranges->len);
  for (size_t i = 0; i < ranges->len; i++) {
    rb_ary_push(ary, rb_range_new(UINT2NUM(ranges->items[i].first), UINT2NUM(ranges->items[i].last), 0));
  }
  return ary;
}

static ink_u32_array_t* codes_from_ruby(ink_compiler_t* compiler, ink_arena_t* arena, VALUE ary) {
  Check_Type(ary, T_ARRAY);
  ink_u32_array_t* codes;
  check(compiler, ink_u32_array_new(compiler, arena, &codes));
  for (long i = 0; i < RARRAY_LEN(ary); i++) {
    check(compiler, ink_u32_array_push(compiler, arena, codes, code_from_ruby(rb_ary_entry(ary, i))));
  }
  return codes;
}

static VALUE codes_to_ruby(const ink_u32_array_t* codes) {
  VALUE ary = rb_ary_new_capa((long)codes->len);
  for (size_t i = 0; i < codes->len; i++) {
    rb_ary_push(ary, UINT2NUM(codes->items[i]));
  }
  return ary;
}

// `CodeRanges`.

static VALUE unary_body(VALUE arg) {
  call_t* call = (call_t*)arg;
  ink_compiler_t* compiler = &call->compiler;
  ink_arena_t* arena = &compiler->arenas[0];
  ink_range_array_t* a = ranges_from_ruby(compiler, arena, call->args[0]);
  ink_range_array_t* result;
  check(compiler, call->unary(compiler, arena, a, &result));
  return ranges_to_ruby(result);
}

static VALUE binary_body(VALUE arg) {
  call_t* call = (call_t*)arg;
  ink_compiler_t* compiler = &call->compiler;
  ink_arena_t* arena = &compiler->arenas[0];
  ink_range_array_t* a = ranges_from_ruby(compiler, arena, call->args[0]);
  ink_range_array_t* b = ranges_from_ruby(compiler, arena, call->args[1]);
  ink_range_array_t* result;
  check(compiler, call->binary(compiler, arena, a, b, &result));
  return ranges_to_ruby(result);
}

static VALUE unary(unary_t fn, VALUE a) {
  call_t call = {.unary = fn, .args = {a}};
  return with_compiler(unary_body, &call);
}

static VALUE binary(binary_t fn, VALUE a, VALUE b) {
  call_t call = {.binary = fn, .args = {a, b}};
  return with_compiler(binary_body, &call);
}

static VALUE c_internal_code_ranges_normalize(VALUE self, VALUE ranges) {
  return unary(ink_code_ranges_normalize, ranges);
}

static VALUE c_internal_code_ranges_complement(VALUE self, VALUE a) {
  return unary(ink_code_ranges_complement, a);
}

static VALUE c_internal_code_ranges_union(VALUE self, VALUE a, VALUE b) {
  return binary(ink_code_ranges_union, a, b);
}

static VALUE c_internal_code_ranges_intersection(VALUE self, VALUE a, VALUE b) {
  return binary(ink_code_ranges_intersection, a, b);
}

static VALUE c_internal_code_ranges_difference(VALUE self, VALUE a, VALUE b) {
  return binary(ink_code_ranges_difference, a, b);
}

static VALUE include_body(VALUE arg) {
  call_t* call = (call_t*)arg;
  ink_range_array_t* a = ranges_from_ruby(&call->compiler, &call->compiler.arenas[0], call->args[0]);
  return NK_RBOOL(ink_code_ranges_include(a, code_from_ruby(call->args[1])));
}

static VALUE c_internal_code_ranges_include(VALUE self, VALUE a, VALUE code) {
  call_t call = {.args = {a, code}};
  return with_compiler(include_body, &call);
}

// `ClassSet`.

static VALUE member(VALUE obj, const char* name) {
  return rb_funcall(obj, rb_intern(name), 0);
}

// In the order of `ink_class_set_kind_t`.
static const char* const class_set_kinds[] = {
  "ranges",
  "strings",
  "union",
  "intersection",
  "difference",
  "symmetric_difference",
  "complement",
};

static ink_class_set_kind_t kind_from_ruby(VALUE symbol) {
  Check_Type(symbol, T_SYMBOL);
  for (size_t i = 0; i < sizeof(class_set_kinds) / sizeof(class_set_kinds[0]); i++) {
    if (SYM2ID(symbol) == rb_intern(class_set_kinds[i])) {
      return (ink_class_set_kind_t)i;
    }
  }
  rb_raise(rb_eArgError, "an unknown kind of a node of a class set");
}

static VALUE class_set_body(VALUE arg) {
  call_t* call = (call_t*)arg;
  ink_compiler_t* compiler = &call->compiler;
  ink_arena_t* arena = &compiler->arenas[0];
  VALUE nodes_ary = call->args[0];
  VALUE keys_ary = call->args[1];
  VALUE fold_classes_ary = call->args[2];
  Check_Type(nodes_ary, T_ARRAY);
  Check_Type(keys_ary, T_ARRAY);
  Check_Type(fold_classes_ary, T_ARRAY);

  ink_class_set_node_array_t* nodes;
  check(compiler, ink_class_set_node_array_new(compiler, arena, &nodes));
  for (long i = 0; i < RARRAY_LEN(nodes_ary); i++) {
    VALUE node = rb_ary_entry(nodes_ary, i);
    VALUE keys = member(node, "keys");
    Check_Type(keys, T_ARRAY);
    ink_usize_array_t* key_indices;
    check(compiler, ink_usize_array_new(compiler, arena, &key_indices));
    for (long k = 0; k < RARRAY_LEN(keys); k++) {
      check(compiler, ink_usize_array_push(compiler, arena, key_indices, size_from_ruby(rb_ary_entry(keys, k))));
    }
    ink_class_set_node_t item = {
      .kind = kind_from_ruby(member(node, "kind")),
      .subtree_end = size_from_ruby(member(node, "subtree_end")),
      .ranges = ranges_from_ruby(compiler, arena, member(node, "ranges")),
      .keys = key_indices,
      .span_offset = size_from_ruby(member(node, "span_offset")),
      .span_length = size_from_ruby(member(node, "span_length")),
    };
    check(compiler, ink_class_set_node_array_push(compiler, arena, nodes, item));
  }

  ink_class_set_key_array_t* keys;
  check(compiler, ink_class_set_key_array_new(compiler, arena, &keys));
  for (long i = 0; i < RARRAY_LEN(keys_ary); i++) {
    VALUE key = rb_ary_entry(keys_ary, i);
    ink_class_set_key_t item = {
      .codes = codes_from_ruby(compiler, arena, member(key, "codes")),
      .chars = codes_from_ruby(compiler, arena, member(key, "chars")),
    };
    check(compiler, ink_class_set_key_array_push(compiler, arena, keys, item));
  }

  ink_u32_array_array_t* fold_classes;
  check(compiler, ink_u32_array_array_new(compiler, arena, &fold_classes));
  for (long i = 0; i < RARRAY_LEN(fold_classes_ary); i++) {
    ink_u32_array_t* codes = codes_from_ruby(compiler, arena, rb_ary_entry(fold_classes_ary, i));
    check(compiler, ink_u32_array_array_push(compiler, arena, fold_classes, codes));
  }

  ink_class_set_t set;
  check(compiler, ink_class_set_init(compiler, arena, &set, nodes, keys, fold_classes, RTEST(call->args[3])));
  VALUE sequences = rb_ary_new_capa((long)set.sequences->len);
  for (size_t i = 0; i < set.sequences->len; i++) {
    rb_ary_push(sequences, codes_to_ruby(set.sequences->items[i]));
  }
  return rb_assoc_new(ranges_to_ruby(set.singles), sequences);
}

static VALUE c_internal_class_set_init(VALUE self, VALUE nodes, VALUE keys, VALUE fold_classes, VALUE ignore_case) {
  call_t call = {.args = {nodes, keys, fold_classes, ignore_case}};
  return with_compiler(class_set_body, &call);
}

// `CaseFolds`.

static nk_charset_mode_t charset_mode_from_ruby(VALUE value) {
  int mode = NUM2INT(value);
  if (mode != NK_CHARSET_COMPAT && mode != NK_CHARSET_CONSISTENT) {
    rb_raise(rb_eArgError, "an unknown charset mode: %d", mode);
  }
  return (nk_charset_mode_t)mode;
}

static VALUE code_lists_to_ruby(const ink_u32_array_array_t* lists) {
  VALUE ary = rb_ary_new_capa((long)lists->len);
  for (size_t i = 0; i < lists->len; i++) {
    rb_ary_push(ary, codes_to_ruby(lists->items[i]));
  }
  return ary;
}

static VALUE case_folds_tables(
  ink_compiler_t* compiler,
  ink_arena_t* arena,
  ink_case_folds_t* folds,
  nk_case_fold_t case_fold,
  nk_charset_mode_t mode,
  VALUE queries,
  void** tables
) {
  ink_u32_array_t* simple_classes;
  ink_u32_to_u32_array_map_t* multi_folds;
  ink_u32_array_array_t* classes;
  check(compiler, ink_case_folds_simple_classes(compiler, arena, folds, case_fold, mode, &simple_classes));
  check(compiler, ink_case_folds_multi_folds(compiler, arena, folds, case_fold, mode, &multi_folds));
  check(compiler, ink_case_folds_classes(compiler, arena, folds, case_fold, mode, &classes));
  tables[0] = simple_classes->items;
  tables[1] = multi_folds;
  tables[2] = classes;
  if (NIL_P(queries)) {
    return Qnil;
  }

  VALUE multi_folds_ary = rb_ary_new_capa((long)multi_folds->len);
  for (size_t i = 0; i < multi_folds->len; i++) {
    VALUE code = UINT2NUM(multi_folds->entries[i].key);
    rb_ary_push(multi_folds_ary, rb_assoc_new(code, codes_to_ruby(multi_folds->entries[i].value)));
  }
  VALUE folded_from_others = rb_ary_new_capa(RARRAY_LEN(queries));
  VALUE folding_to = rb_ary_new_capa(RARRAY_LEN(queries));
  for (long i = 0; i < RARRAY_LEN(queries); i++) {
    ink_u32_array_t* folded = codes_from_ruby(compiler, arena, rb_ary_entry(queries, i));
    VALUE others = rb_ary_new_capa((long)folded->len);
    for (size_t k = 0; k < folded->len; k++) {
      bool other;
      check(
        compiler,
        ink_case_folds_folded_from_others(compiler, arena, folds, folded->items[k], case_fold, mode, &other)
      );
      rb_ary_push(others, NK_RBOOL(other));
    }
    rb_ary_push(folded_from_others, others);
    ink_u32_array_t* codes;
    check(compiler, ink_case_folds_folding_to(compiler, arena, folds, folded, case_fold, mode, &codes));
    rb_ary_push(folding_to, codes_to_ruby(codes));
  }
  VALUE values[] = {
    codes_to_ruby(simple_classes),
    multi_folds_ary,
    folded_from_others,
    code_lists_to_ruby(classes),
    folding_to,
  };
  return rb_ary_new_from_values((long)(sizeof(values) / sizeof(values[0])), values);
}

static VALUE case_folds_body(VALUE arg) {
  call_t* call = (call_t*)arg;
  ink_compiler_t* compiler = &call->compiler;
  ink_arena_t* arena = &compiler->arenas[0];
  VALUE keys = call->args[1];
  VALUE queries = call->args[2];
  Check_Type(keys, T_ARRAY);
  Check_Type(queries, T_ARRAY);

  ink_case_folds_t folds;
  check(
    compiler,
    ink_case_folds_init(compiler, arena, &folds, naraku_encoding_get(call->args[0]), call->encoding_cache)
  );
  // The tables of each key, made at the first time and kept.
  long count = RARRAY_LEN(keys);
  void* room;
  check(compiler, ink_compiler_alloc(compiler, arena, (size_t)(count > 0 ? count : 1) * 3 * sizeof(void*), &room));
  void** tables = room;
  VALUE results = rb_ary_new_capa(count);
  bool cached = true;
  for (int pass = 0; pass < 2; pass++) {
    for (long i = 0; i < count; i++) {
      VALUE key = rb_ary_entry(keys, i);
      Check_Type(key, T_ARRAY);
      nk_case_fold_t case_fold = naraku_c_case_fold_get(rb_ary_entry(key, 0));
      nk_charset_mode_t mode = charset_mode_from_ruby(rb_ary_entry(key, 1));
      void* again[3];
      void** out = pass == 0 ? &tables[i * 3] : again;
      VALUE result = case_folds_tables(compiler, arena, &folds, case_fold, mode, pass == 0 ? queries : Qnil, out);
      if (pass == 0) {
        rb_ary_push(results, result);
        continue;
      }
      for (int t = 0; t < 3; t++) {
        cached = cached && again[t] == tables[i * 3 + t];
      }
    }
  }
  return rb_assoc_new(results, NK_RBOOL(cached));
}

static VALUE c_internal_case_folds_init(VALUE self, VALUE enc, VALUE encoding_cache, VALUE keys, VALUE queries) {
  call_t call = {.encoding_cache = naraku_c_encoding_cache_get(encoding_cache), .args = {enc, keys, queries}};
  return with_compiler(case_folds_body, &call);
}

// `Names`.

static ink_u8_array_t* bytes_from_ruby(ink_compiler_t* compiler, ink_arena_t* arena, VALUE str) {
  StringValue(str);
  ink_u8_array_t* bytes;
  check(compiler, ink_u8_array_new(compiler, arena, &bytes));
  for (long i = 0; i < RSTRING_LEN(str); i++) {
    check(compiler, ink_u8_array_push(compiler, arena, bytes, (uint8_t)RSTRING_PTR(str)[i]));
  }
  return bytes;
}

static VALUE bytes_to_ruby(const ink_u8_array_t* bytes) {
  return rb_str_new((const char*)bytes->items, (long)bytes->len);
}

static VALUE names_body(VALUE arg) {
  call_t* call = (call_t*)arg;
  ink_compiler_t* compiler = &call->compiler;
  ink_arena_t* arena = &compiler->arenas[0];
  ink_names_t names;
  ink_names_init(&names, naraku_encoding_get(call->args[0]));
  ID method = SYM2ID(call->args[1]);
  VALUE query = call->args[2];
  Check_Type(query, T_ARRAY);
  bool is_prop = method == rb_intern("prop");
  if (RARRAY_LEN(query) != (is_prop ? 6 : 5)) {
    rb_raise(
      rb_eArgError,
      is_prop ? "a query of a property is [name, name_offset, name_length, mode, class_sets, string_escapes]"
              : "a query of a name is [name, name_offset, name_length, mode, string_escapes]"
    );
  }
  ink_u8_array_t* name = bytes_from_ruby(compiler, arena, rb_ary_entry(query, 0));
  size_t name_offset = size_from_ruby(rb_ary_entry(query, 1));
  size_t name_length = size_from_ruby(rb_ary_entry(query, 2));
  nk_charset_mode_t mode = charset_mode_from_ruby(rb_ary_entry(query, 3));
  if (is_prop) {
    bool class_sets = RTEST(rb_ary_entry(query, 4));
    bool string_escapes = RTEST(rb_ary_entry(query, 5));
    ink_names_prop_name_t prop;
    check(
      compiler,
      ink_names_prop(compiler, arena, &names, name, name_offset, name_length, mode, class_sets, string_escapes, &prop)
    );
    return rb_assoc_new(INT2FIX(prop.kind), UINT2NUM(prop.number));
  }
  bool string_escapes = RTEST(rb_ary_entry(query, 4));
  if (method == rb_intern("char_name")) {
    ink_names_char_name_t char_name;
    check(
      compiler,
      ink_names_char_name(compiler, arena, &names, name, name_offset, name_length, mode, string_escapes, &char_name)
    );
    return rb_assoc_new(INT2FIX(char_name.kind), codes_to_ruby(char_name.codes));
  }
  if (method != rb_intern("range_end")) {
    rb_raise(rb_eArgError, "an unknown method of the names: %" PRIsVALUE, call->args[1]);
  }
  uint32_t code;
  check(
    compiler,
    ink_names_range_end(compiler, arena, &names, name, name_offset, name_length, mode, string_escapes, &code)
  );
  return UINT2NUM(code);
}

static VALUE names(VALUE enc, VALUE method, VALUE query) {
  Check_Type(method, T_SYMBOL);
  call_t call = {.args = {enc, method, query}};
  return with_compiler(names_body, &call);
}

// `Tree` and `Nullable`.

static int enum_from_ruby(VALUE value, int first, int last, const char* what) {
  int number = NUM2INT(value);
  if (number < first || number > last) {
    rb_raise(rb_eArgError, "an unknown %s: %d", what, number);
  }
  return number;
}

static nk_node_type_t node_type_from_ruby(VALUE value) {
  return (nk_node_type_t)enum_from_ruby(value, NK_NODE_TYPE_LITERAL, NK_NODE_TYPE_ALT, "type of a node");
}

static nk_assertion_type_t assertion_type_from_ruby(VALUE value) {
  int type = enum_from_ruby(
    value,
    NK_ASSERTION_TYPE_BEGIN_OF_LINE,
    NK_ASSERTION_TYPE_NEGATIVE_LOOKBEHIND,
    "type of an assertion"
  );
  return (nk_assertion_type_t)type;
}

static nk_quantifier_type_t quantifier_type_from_ruby(VALUE value) {
  int type = enum_from_ruby(value, NK_QUANTIFIER_TYPE_GREEDY, NK_QUANTIFIER_TYPE_POSSESSIVE, "quantifier type");
  return (nk_quantifier_type_t)type;
}

static nk_class_expr_type_t class_expr_type_from_ruby(VALUE value) {
  int type = enum_from_ruby(value, NK_CLASS_EXPR_CODE, NK_CLASS_EXPR_COMPLEMENT, "class expression");
  return (nk_class_expr_type_t)type;
}

static nk_char_type_t char_type_from_ruby(VALUE value) {
  return (nk_char_type_t)enum_from_ruby(value, NK_CHAR_TYPE_WORD, NK_CHAR_TYPE_HEX_DIGIT, "character type");
}

static nk_posix_char_class_t posix_class_from_ruby(VALUE value) {
  int posix_class = enum_from_ruby(value, NK_POSIX_CHAR_CLASS_ALNUM, NK_POSIX_CHAR_CLASS_WORD, "POSIX bracket");
  return (nk_posix_char_class_t)posix_class;
}

static void tree_from_ruby(ink_compiler_t* compiler, ink_arena_t* arena, VALUE tree_obj, ink_tree_t* tree) {
  VALUE nodes_ary = member(tree_obj, "nodes");
  VALUE exprs_ary = member(tree_obj, "exprs");
  Check_Type(nodes_ary, T_ARRAY);
  Check_Type(exprs_ary, T_ARRAY);
  ink_tree_node_array_t* nodes;
  check(compiler, ink_tree_node_array_new(compiler, arena, &nodes));
  for (long i = 0; i < RARRAY_LEN(nodes_ary); i++) {
    VALUE node = rb_ary_entry(nodes_ary, i);
    ink_tree_node_t item = {
      .type = node_type_from_ruby(member(node, "type")),
      .subtree_end = size_from_ruby(member(node, "subtree_end")),
      .buf = bytes_from_ruby(compiler, arena, member(node, "buf")),
      .lower_bound = code_from_ruby(member(node, "lower_bound")),
      .capture_num = code_from_ruby(member(node, "capture_num")),
      .capture_nums = codes_from_ruby(compiler, arena, member(node, "capture_nums")),
      .has_empty_string = RTEST(member(node, "has_empty_string")),
      .has_depth = RTEST(member(node, "has_depth")),
      .upper_bound = NIL_P(member(node, "upper_bound")) ? UINT64_MAX : code_from_ruby(member(node, "upper_bound")),
      .assertion_type = assertion_type_from_ruby(member(node, "assertion_type")),
      .expr = size_from_ruby(member(node, "expr")),
      .ignore_case = RTEST(member(node, "ignore_case")),
      .case_fold = naraku_c_case_fold_get(member(node, "case_fold")),
      .charset_mode = charset_mode_from_ruby(member(node, "charset_mode")),
      .string_escapes = RTEST(member(node, "string_escapes")),
      .class_sets = RTEST(member(node, "class_sets")),
      .allows_newline = RTEST(member(node, "allows_newline")),
      .quantifier_type = quantifier_type_from_ruby(member(node, "quantifier_type")),
      .is_ascii_only = RTEST(member(node, "is_ascii_only")),
      .depth = NUM2INT(member(node, "depth")),
      .span_offset = size_from_ruby(member(node, "span_offset")),
      .span_length = size_from_ruby(member(node, "span_length")),
    };
    check(compiler, ink_tree_node_array_push(compiler, arena, nodes, item));
  }
  ink_tree_class_expr_array_t* exprs;
  check(compiler, ink_tree_class_expr_array_new(compiler, arena, &exprs));
  for (long i = 0; i < RARRAY_LEN(exprs_ary); i++) {
    VALUE expr = rb_ary_entry(exprs_ary, i);
    ink_tree_class_expr_t item = {
      .type = class_expr_type_from_ruby(member(expr, "type")),
      .subtree_end = size_from_ruby(member(expr, "subtree_end")),
      .code = code_from_ruby(member(expr, "code")),
      .is_positive = RTEST(member(expr, "is_positive")),
      .is_ascii_only = RTEST(member(expr, "is_ascii_only")),
      .char_type = char_type_from_ruby(member(expr, "char_type")),
      .posix_class = posix_class_from_ruby(member(expr, "posix_class")),
      .name = bytes_from_ruby(compiler, arena, member(expr, "name")),
      .name_offset = size_from_ruby(member(expr, "name_offset")),
      .name_length = size_from_ruby(member(expr, "name_length")),
      .span_offset = size_from_ruby(member(expr, "span_offset")),
      .span_length = size_from_ruby(member(expr, "span_length")),
    };
    check(compiler, ink_tree_class_expr_array_push(compiler, arena, exprs, item));
  }
  check(compiler, ink_tree_init(compiler, arena, tree, nodes, exprs));
}

static VALUE optional_code_to_ruby(uint64_t code) {
  return code == UINT64_MAX ? Qnil : UINT2NUM((uint32_t)code);
}

// The fields are in the order of the members of `Tree::Node` and
// `Tree::ClassExpr`.
static VALUE tree_to_ruby(const ink_tree_t* tree) {
  VALUE nodes = rb_ary_new_capa((long)tree->nodes->len);
  for (size_t i = 0; i < tree->nodes->len; i++) {
    const ink_tree_node_t* node = &tree->nodes->items[i];
    VALUE fields[] = {
      INT2FIX(node->type),
      SIZET2NUM(node->subtree_end),
      bytes_to_ruby(node->buf),
      UINT2NUM(node->lower_bound),
      UINT2NUM(node->capture_num),
      codes_to_ruby(node->capture_nums),
      NK_RBOOL(node->has_empty_string),
      NK_RBOOL(node->has_depth),
      optional_code_to_ruby(node->upper_bound),
      INT2FIX(node->assertion_type),
      SIZET2NUM(node->expr),
      NK_RBOOL(node->ignore_case),
      naraku_c_case_fold_new(node->case_fold),
      INT2FIX(node->charset_mode),
      NK_RBOOL(node->string_escapes),
      NK_RBOOL(node->class_sets),
      NK_RBOOL(node->allows_newline),
      INT2FIX(node->quantifier_type),
      NK_RBOOL(node->is_ascii_only),
      INT2NUM(node->depth),
      SIZET2NUM(node->span_offset),
      SIZET2NUM(node->span_length),
    };
    rb_ary_push(nodes, rb_ary_new_from_values((long)(sizeof(fields) / sizeof(fields[0])), fields));
  }
  VALUE exprs = rb_ary_new_capa((long)tree->exprs->len);
  for (size_t i = 0; i < tree->exprs->len; i++) {
    const ink_tree_class_expr_t* expr = &tree->exprs->items[i];
    VALUE fields[] = {
      INT2FIX(expr->type),
      SIZET2NUM(expr->subtree_end),
      UINT2NUM(expr->code),
      NK_RBOOL(expr->is_positive),
      NK_RBOOL(expr->is_ascii_only),
      INT2FIX(expr->char_type),
      INT2FIX(expr->posix_class),
      bytes_to_ruby(expr->name),
      SIZET2NUM(expr->name_offset),
      SIZET2NUM(expr->name_length),
      SIZET2NUM(expr->span_offset),
      SIZET2NUM(expr->span_length),
    };
    rb_ary_push(exprs, rb_ary_new_from_values((long)(sizeof(fields) / sizeof(fields[0])), fields));
  }
  return rb_assoc_new(nodes, exprs);
}

typedef struct {
  call_t call;
  const ink_parser_t* parser;
  const nk_node_t* root;
} parsed_call_t;

static VALUE with_c_tree(VALUE root, VALUE (*fn)(const ink_parser_t*, const nk_node_t*, VALUE), VALUE arg) {
  const ink_parser_t* parser;
  const nk_node_t* node = naraku_c_node_get(root, &parser);
  VALUE result = fn(parser, node, arg);
  RB_GC_GUARD(root);
  return result;
}

static VALUE tree_of_body(VALUE arg) {
  parsed_call_t* parsed = (parsed_call_t*)arg;
  ink_compiler_t* compiler = &parsed->call.compiler;
  ink_arena_t* arena = &compiler->arenas[0];
  ink_tree_t* tree;
  check(compiler, ink_tree_of(compiler, arena, parsed->parser, parsed->root, &tree));
  return tree_to_ruby(tree);
}

static VALUE tree_of_parsed(const ink_parser_t* parser, const nk_node_t* root, VALUE arg) {
  (void)arg;
  parsed_call_t parsed = {.parser = parser, .root = root};
  return with_compiler(tree_of_body, &parsed.call);
}

static VALUE c_internal_tree_of(VALUE self, VALUE root) {
  return with_c_tree(root, tree_of_parsed, Qnil);
}

static VALUE sizes_to_ruby(const ink_usize_array_t* sizes) {
  VALUE ary = rb_ary_new_capa((long)sizes->len);
  for (size_t i = 0; i < sizes->len; i++) {
    rb_ary_push(ary, SIZET2NUM(sizes->items[i]));
  }
  return ary;
}

static VALUE bools_to_ruby(const ink_bool_array_t* bools) {
  VALUE ary = rb_ary_new_capa((long)bools->len);
  for (size_t i = 0; i < bools->len; i++) {
    rb_ary_push(ary, NK_RBOOL(bools->items[i]));
  }
  return ary;
}

static VALUE nullable_body(VALUE arg) {
  call_t* call = (call_t*)arg;
  ink_compiler_t* compiler = &call->compiler;
  ink_arena_t* arena = &compiler->arenas[0];
  ink_tree_t tree;
  tree_from_ruby(compiler, arena, call->args[0], &tree);
  ink_nullable_t nullable;
  check(compiler, ink_nullable_init(compiler, arena, &nullable, &tree));
  VALUE nodes = rb_ary_new_capa((long)tree.nodes->len);
  for (size_t i = 0; i < tree.nodes->len; i++) {
    rb_ary_push(nodes, ink_nullable_nullable(&nullable, i) ? Qtrue : Qfalse);
  }
  return rb_assoc_new(sizes_to_ruby(tree.groups), nodes);
}

static VALUE c_internal_nullable_nullable(VALUE self, VALUE tree) {
  call_t call = {.args = {tree}};
  return with_compiler(nullable_body, &call);
}

static VALUE inlined_calls_body(VALUE arg) {
  call_t* call = (call_t*)arg;
  ink_compiler_t* compiler = &call->compiler;
  ink_arena_t* arena = &compiler->arenas[0];
  ink_tree_t tree;
  tree_from_ruby(compiler, arena, call->args[0], &tree);
  ink_inlined_calls_t inlined_calls;
  ink_inlined_calls_init(&inlined_calls, &tree);
  ink_bool_array_t* inlined;
  check(compiler, ink_inlined_calls_find(compiler, arena, &inlined_calls, &inlined));
  return bools_to_ruby(inlined);
}

static VALUE recursion_body(VALUE arg) {
  call_t* call = (call_t*)arg;
  ink_compiler_t* compiler = &call->compiler;
  ink_arena_t* arena = &compiler->arenas[0];
  ink_tree_t tree;
  tree_from_ruby(compiler, arena, call->args[0], &tree);
  ink_nullable_t nullable;
  check(compiler, ink_nullable_init(compiler, arena, &nullable, &tree));
  ink_recursion_at_same_position_t recursion;
  check(compiler, ink_recursion_at_same_position_init(compiler, arena, &recursion, &tree, &nullable));
  size_t found;
  check(compiler, ink_recursion_at_same_position_find(compiler, arena, &recursion, &found));
  return found == SIZE_MAX ? Qnil : SIZET2NUM(found);
}

static VALUE c_internal_recursion_at_same_position_find(VALUE self, VALUE tree) {
  call_t call = {.args = {tree}};
  return with_compiler(recursion_body, &call);
}

static VALUE c_internal_inlined_calls_find(VALUE self, VALUE tree) {
  call_t call = {.args = {tree}};
  return with_compiler(inlined_calls_body, &call);
}

// `TreeRewrites`.

static VALUE tree_rewrites_body(VALUE arg) {
  call_t* call = (call_t*)arg;
  ink_compiler_t* compiler = &call->compiler;
  ink_arena_t* arena = &compiler->arenas[0];
  const nk_encoding_t* enc = naraku_encoding_get(call->args[0]);
  ink_tree_t tree;
  tree_from_ruby(compiler, arena, call->args[1], &tree);
  ink_names_t names;
  ink_names_init(&names, enc);
  ink_case_folds_t folds;
  check(compiler, ink_case_folds_init(compiler, arena, &folds, enc, call->encoding_cache));
  ink_char_sets_t char_sets;
  check(compiler, ink_char_sets_init(compiler, arena, &char_sets, enc, call->encoding_cache, &names, &folds));
  ink_nullable_t nullable;
  check(compiler, ink_nullable_init(compiler, arena, &nullable, &tree));
  ink_tree_rewrites_t rewrites;
  ink_tree_rewrites_init(&rewrites, &tree, enc, &char_sets, &nullable);
  VALUE result = rb_ary_new_capa((long)tree.nodes->len);
  for (size_t i = 0; i < tree.nodes->len; i++) {
    nk_node_type_t type = tree.nodes->items[i].type;
    ink_range_array_t* set;
    check(compiler, ink_tree_rewrites_one_char_set(compiler, arena, &rewrites, i, &set));
    VALUE peek = Qnil;
    if (type == NK_NODE_TYPE_ASSERTION) {
      ink_u8_array_t* table;
      check(compiler, ink_tree_rewrites_byte_peek(compiler, arena, &rewrites, i, &table));
      peek = table ? bytes_to_ruby(table) : Qnil;
    }
    VALUE nested = Qnil;
    if (type == NK_NODE_TYPE_QUANTIFIER) {
      ink_tree_rewrites_repetition_t repetition;
      check(compiler, ink_tree_rewrites_reduce_nested(compiler, arena, &rewrites, i, &repetition));
      nested = rb_assoc_new(SIZET2NUM(repetition.node), UINT2NUM(repetition.min));
    }
    bool keep;
    check(compiler, ink_tree_keep_reachable(compiler, arena, &tree, i, &keep));
    VALUE sets_groups = NK_RBOOL(ink_tree_sets_groups(&tree, i));
    VALUE values[] = {set ? ranges_to_ruby(set) : Qnil, peek, nested, sets_groups, NK_RBOOL(keep)};
    rb_ary_push(result, rb_ary_new_from_values((long)(sizeof(values) / sizeof(values[0])), values));
  }
  return result;
}

static VALUE c_internal_tree_rewrites_init(VALUE self, VALUE enc, VALUE encoding_cache, VALUE tree) {
  call_t call = {.encoding_cache = naraku_c_encoding_cache_get(encoding_cache), .args = {enc, tree}};
  return with_compiler(tree_rewrites_body, &call);
}

// `CharSets`.

static VALUE char_sets_body(VALUE arg) {
  call_t* call = (call_t*)arg;
  ink_compiler_t* compiler = &call->compiler;
  ink_arena_t* arena = &compiler->arenas[0];
  const nk_encoding_t* enc = naraku_encoding_get(call->args[0]);
  ink_tree_t tree;
  tree_from_ruby(compiler, arena, call->args[1], &tree);
  ID method = SYM2ID(call->args[2]);
  VALUE args = call->args[3];
  Check_Type(args, T_ARRAY);
  ink_names_t names;
  ink_names_init(&names, enc);
  ink_case_folds_t folds;
  check(compiler, ink_case_folds_init(compiler, arena, &folds, enc, call->encoding_cache));
  ink_char_sets_t char_sets;
  check(compiler, ink_char_sets_init(compiler, arena, &char_sets, enc, call->encoding_cache, &names, &folds));
  ink_range_array_t* ranges;
  if (method == rb_intern("strings")) {
    size_t i = size_from_ruby(rb_ary_entry(args, 0));
    ink_u32_array_array_t* strings;
    check(compiler, ink_char_sets_strings(compiler, arena, &char_sets, &tree, i, &strings));
    return code_lists_to_ruby(strings);
  }
  if (method == rb_intern("check_names")) {
    size_t i = size_from_ruby(rb_ary_entry(args, 0));
    check(compiler, ink_char_sets_check_names(compiler, arena, &char_sets, &tree, i, RTEST(rb_ary_entry(args, 1))));
    return Qnil;
  }
  if (method == rb_intern("check_complements")) {
    size_t i = size_from_ruby(rb_ary_entry(args, 0));
    check(compiler, ink_char_sets_check_complements(compiler, arena, &char_sets, &tree, i));
    return Qnil;
  }
  if (method == rb_intern("ignore_case")) {
    size_t i = size_from_ruby(rb_ary_entry(args, 0));
    ink_char_sets_char_set_t set;
    check(compiler, ink_char_sets_ignore_case(compiler, arena, &char_sets, &tree, i, &set));
    return rb_assoc_new(ranges_to_ruby(set.singles), code_lists_to_ruby(set.sequences));
  }
  if (method == rb_intern("of_node")) {
    size_t i = size_from_ruby(rb_ary_entry(args, 0));
    check(compiler, ink_char_sets_of_node(compiler, arena, &char_sets, &tree, i, &ranges));
  } else if (method == rb_intern("range")) {
    size_t e = size_from_ruby(rb_ary_entry(args, 0));
    nk_charset_mode_t mode = charset_mode_from_ruby(rb_ary_entry(args, 1));
    bool string_escapes = RTEST(rb_ary_entry(args, 2));
    check(compiler, ink_char_sets_range(compiler, arena, &char_sets, &tree, e, mode, string_escapes, &ranges));
  } else if (method == rb_intern("named")) {
    size_t e = size_from_ruby(rb_ary_entry(args, 0));
    bool positive = RTEST(rb_ary_entry(args, 1));
    nk_charset_mode_t mode = charset_mode_from_ruby(rb_ary_entry(args, 2));
    check(compiler, ink_char_sets_named(compiler, arena, &char_sets, &tree, e, positive, mode, &ranges));
  } else if (method == rb_intern("word")) {
    nk_charset_mode_t mode = charset_mode_from_ruby(rb_ary_entry(args, 0));
    bool ascii_only = RTEST(rb_ary_entry(args, 1));
    check(compiler, ink_char_sets_word(compiler, arena, &char_sets, mode, ascii_only, &ranges));
  } else if (method == rb_intern("prop")) {
    uint32_t prop = code_from_ruby(rb_ary_entry(args, 0));
    nk_charset_mode_t mode = charset_mode_from_ruby(rb_ary_entry(args, 1));
    check(compiler, ink_char_sets_prop(compiler, arena, &char_sets, prop, mode, &ranges));
  } else {
    rb_raise(rb_eArgError, "an unknown method of the character sets: %" PRIsVALUE, call->args[2]);
  }
  return ranges_to_ruby(ranges);
}

// `ClassSet::Reader`.

static VALUE class_set_reader_body(VALUE arg) {
  call_t* call = (call_t*)arg;
  ink_compiler_t* compiler = &call->compiler;
  ink_arena_t* arena = &compiler->arenas[0];
  const nk_encoding_t* enc = naraku_encoding_get(call->args[0]);
  ink_tree_t tree;
  tree_from_ruby(compiler, arena, call->args[1], &tree);
  size_t i = size_from_ruby(call->args[2]);
  ink_names_t names;
  ink_names_init(&names, enc);
  ink_case_folds_t folds;
  check(compiler, ink_case_folds_init(compiler, arena, &folds, enc, call->encoding_cache));
  ink_char_sets_t char_sets;
  check(compiler, ink_char_sets_init(compiler, arena, &char_sets, enc, call->encoding_cache, &names, &folds));
  ink_class_set_reader_t reader;
  check(compiler, ink_class_set_reader_init(compiler, arena, &reader, &tree, i, &names, &char_sets, &folds));
  VALUE nodes = rb_ary_new_capa((long)reader.nodes->len);
  for (size_t k = 0; k < reader.nodes->len; k++) {
    ink_class_set_node_t node = reader.nodes->items[k];
    VALUE values[] = {
      ID2SYM(rb_intern(class_set_kinds[node.kind])),
      SIZET2NUM(node.subtree_end),
      ranges_to_ruby(node.ranges),
      sizes_to_ruby(node.keys),
      SIZET2NUM(node.span_offset),
      SIZET2NUM(node.span_length),
    };
    rb_ary_push(nodes, rb_ary_new_from_values((long)(sizeof(values) / sizeof(values[0])), values));
  }
  VALUE keys = rb_ary_new_capa((long)reader.keys->len);
  for (size_t k = 0; k < reader.keys->len; k++) {
    ink_class_set_key_t key = reader.keys->items[k];
    rb_ary_push(keys, rb_assoc_new(codes_to_ruby(key.codes), codes_to_ruby(key.chars)));
  }
  VALUE values[] = {nodes, keys, code_lists_to_ruby(reader.fold_classes), NK_RBOOL(reader.ignore_case)};
  return rb_ary_new_from_values((long)(sizeof(values) / sizeof(values[0])), values);
}

static VALUE c_internal_class_set_reader_init(VALUE self, VALUE enc, VALUE encoding_cache, VALUE tree, VALUE i) {
  call_t call = {.encoding_cache = naraku_c_encoding_cache_get(encoding_cache), .args = {enc, tree, i}};
  return with_compiler(class_set_reader_body, &call);
}

// `Pipeline.duplicate_items`.

static VALUE duplicate_items_body(VALUE arg) {
  call_t* call = (call_t*)arg;
  ink_compiler_t* compiler = &call->compiler;
  ink_arena_t* arena = &compiler->arenas[0];
  const nk_encoding_t* enc = naraku_encoding_get(call->args[0]);
  ink_tree_t tree;
  tree_from_ruby(compiler, arena, call->args[1], &tree);
  ink_char_sets_place_array_t* places;
  check(compiler, ink_pipeline_duplicate_items(compiler, arena, &tree, enc, call->encoding_cache, &places));
  VALUE result = rb_ary_new_capa((long)places->len);
  for (size_t i = 0; i < places->len; i++) {
    rb_ary_push(result, rb_assoc_new(SIZET2NUM(places->items[i].offset), SIZET2NUM(places->items[i].length)));
  }
  return result;
}

static VALUE c_internal_pipeline_duplicate_items(VALUE self, VALUE enc, VALUE encoding_cache, VALUE tree) {
  call_t call = {.encoding_cache = naraku_c_encoding_cache_get(encoding_cache), .args = {enc, tree}};
  return with_compiler(duplicate_items_body, &call);
}

// The charset modes of `args` are Symbols.
static VALUE char_sets(VALUE enc, VALUE encoding_cache, VALUE tree, VALUE method, VALUE args) {
  Check_Type(method, T_SYMBOL);
  call_t call = {.encoding_cache = naraku_c_encoding_cache_get(encoding_cache), .args = {enc, tree, method, args}};
  return with_compiler(char_sets_body, &call);
}

// `IR` and `Alphabet`.

typedef enum {
  IR_USIZE,
  IR_OPTIONAL_USIZE,
  IR_U32,
  IR_BOOL,
  IR_ASSERTION,
  IR_BLOCKS,
} ir_field_kind_t;

// `name` is NULL for a class without fields.
typedef struct {
  const char* klass;
  int tag;
  const char* name;
  size_t offset;
  ir_field_kind_t kind;
} ir_field_t;

#define IR_FIELD(type, prefix, klass, tag, member, field, kind) \
  {klass, prefix##tag, #field, offsetof(type, as.member.field), kind}
#define IR_EMPTY(prefix, klass, tag) {klass, prefix##tag, NULL, 0, IR_USIZE}

#define OP(klass, tag, member, field, kind) IR_FIELD(ink_ir_op_t, INK_IR_OP_, klass, tag, member, field, kind)
#define OP0(klass, tag) IR_EMPTY(INK_IR_OP_, klass, tag)

static const ir_field_t op_fields[] = {
  OP("Str", STR, str, str, IR_USIZE),
  OP("CharSet", CHAR_SET, char_set, set, IR_USIZE),
  OP0("Any", ANY),
  OP0("AnyButNewline", ANY_BUT_NEWLINE),
  OP("GraphemeCluster", GRAPHEME_CLUSTER, grapheme_cluster, mode, IR_U32),
  OP("StrFold", STR_FOLD, str_fold, fold_str, IR_USIZE),
  OP("StrFold", STR_FOLD, str_fold, fold, IR_USIZE),
  OP("StrBack", STR_BACK, str_back, str, IR_USIZE),
  OP("CharSetBack", CHAR_SET_BACK, char_set_back, set, IR_USIZE),
  OP0("AnyBack", ANY_BACK),
  OP0("AnyButNewlineBack", ANY_BUT_NEWLINE_BACK),
  OP("StrFoldBack", STR_FOLD_BACK, str_fold_back, fold_str, IR_USIZE),
  OP("StrFoldBack", STR_FOLD_BACK, str_fold_back, fold, IR_USIZE),
  OP("GraphemeClusterBack", GRAPHEME_CLUSTER_BACK, grapheme_cluster_back, mode, IR_U32),
  OP("Assert", ASSERT, assert, assertion, IR_ASSERTION),
  OP("Peek", PEEK, peek, table, IR_USIZE),
  OP("WordBoundary", WORD_BOUNDARY, word_boundary, set, IR_USIZE),
  OP("NotWordBoundary", NOT_WORD_BOUNDARY, not_word_boundary, set, IR_USIZE),
  OP("GraphemeBoundary", GRAPHEME_BOUNDARY, grapheme_boundary, mode, IR_U32),
  OP("NotGraphemeBoundary", NOT_GRAPHEME_BOUNDARY, not_grapheme_boundary, mode, IR_U32),
  OP("CaptureBegin", CAPTURE_BEGIN, capture_begin, group, IR_U32),
  OP("CaptureEnd", CAPTURE_END, capture_end, group, IR_U32),
  OP("CaptureEndBack", CAPTURE_END_BACK, capture_end_back, group, IR_U32),
  OP("BackRef", BACK_REF, back_ref, groups, IR_USIZE),
  OP("BackRefBack", BACK_REF_BACK, back_ref_back, groups, IR_USIZE),
  OP("BackRefFold", BACK_REF_FOLD, back_ref_fold, groups, IR_USIZE),
  OP("BackRefFold", BACK_REF_FOLD, back_ref_fold, fold, IR_USIZE),
  OP("BackRefFoldBack", BACK_REF_FOLD_BACK, back_ref_fold_back, groups, IR_USIZE),
  OP("BackRefFoldBack", BACK_REF_FOLD_BACK, back_ref_fold_back, fold, IR_USIZE),
  OP("BackRefLevel", BACK_REF_LEVEL, back_ref_level, groups, IR_USIZE),
  OP("BackRefLevel", BACK_REF_LEVEL, back_ref_level, level, IR_U32),
  OP("BackRefLevelBack", BACK_REF_LEVEL_BACK, back_ref_level_back, groups, IR_USIZE),
  OP("BackRefLevelBack", BACK_REF_LEVEL_BACK, back_ref_level_back, level, IR_U32),
  OP("BackRefLevelFold", BACK_REF_LEVEL_FOLD, back_ref_level_fold, groups, IR_USIZE),
  OP("BackRefLevelFold", BACK_REF_LEVEL_FOLD, back_ref_level_fold, fold, IR_USIZE),
  OP("BackRefLevelFold", BACK_REF_LEVEL_FOLD, back_ref_level_fold, level, IR_U32),
  OP("BackRefLevelFoldBack", BACK_REF_LEVEL_FOLD_BACK, back_ref_level_fold_back, groups, IR_USIZE),
  OP("BackRefLevelFoldBack", BACK_REF_LEVEL_FOLD_BACK, back_ref_level_fold_back, fold, IR_USIZE),
  OP("BackRefLevelFoldBack", BACK_REF_LEVEL_FOLD_BACK, back_ref_level_fold_back, level, IR_U32),
  OP0("Keep", KEEP),
  OP("RepeatInit", REPEAT_INIT, repeat_init, repeat, IR_USIZE),
  OP("AtomicBegin", ATOMIC_BEGIN, atomic_begin, atomic, IR_USIZE),
  OP("AtomicEnd", ATOMIC_END, atomic_end, atomic, IR_USIZE),
  OP("LookBegin", LOOK_BEGIN, look_begin, look, IR_USIZE),
  OP("LookEnd", LOOK_END, look_end, look, IR_USIZE),
  OP("ShortestMatchFrom", SHORTEST_MATCH_FROM, shortest_match_from, shortest_match, IR_USIZE),
  OP("BeforeShortestMatch", BEFORE_SHORTEST_MATCH, before_shortest_match, shortest_match, IR_USIZE),
};

#define TERM(klass, tag, member, field, kind) IR_FIELD(ink_ir_term_t, INK_IR_TERM_, klass, tag, member, field, kind)
#define TERM0(klass, tag) IR_EMPTY(INK_IR_TERM_, klass, tag)

static const ir_field_t term_fields[] = {
  TERM("Goto", GOTO, goto_, block, IR_USIZE),
  TERM("Split", SPLIT, split, blocks, IR_BLOCKS),
  TERM("Repeat", REPEAT, repeat, repeat, IR_USIZE),
  TERM("Repeat", REPEAT, repeat, greedy, IR_BOOL),
  TERM("Repeat", REPEAT, repeat, body, IR_USIZE),
  TERM("Repeat", REPEAT, repeat, exit, IR_USIZE),
  TERM("RepeatEnd", REPEAT_END, repeat_end, repeat, IR_USIZE),
  TERM("RepeatEnd", REPEAT_END, repeat_end, head, IR_USIZE),
  TERM("RepeatEnd", REPEAT_END, repeat_end, exit, IR_USIZE),
  TERM("NegLook", NEG_LOOK, neg_look, look, IR_USIZE),
  TERM("NegLook", NEG_LOOK, neg_look, body, IR_USIZE),
  TERM("NegLook", NEG_LOOK, neg_look, after, IR_USIZE),
  TERM("NegLookEnd", NEG_LOOK_END, neg_look_end, look, IR_USIZE),
  TERM("IfSet", IF_SET, if_set, group, IR_U32),
  TERM("IfSet", IF_SET, if_set, yes, IR_USIZE),
  TERM("IfSet", IF_SET, if_set, no, IR_USIZE),
  TERM("IfSetLevel", IF_SET_LEVEL, if_set_level, group, IR_U32),
  TERM("IfSetLevel", IF_SET_LEVEL, if_set_level, level, IR_U32),
  TERM("IfSetLevel", IF_SET_LEVEL, if_set_level, yes, IR_USIZE),
  TERM("IfSetLevel", IF_SET_LEVEL, if_set_level, no, IR_USIZE),
  TERM("ShortestMatch", SHORTEST_MATCH, shortest_match, shortest_match, IR_USIZE),
  TERM("ShortestMatch", SHORTEST_MATCH, shortest_match, body, IR_USIZE),
  TERM("ShortestMatch", SHORTEST_MATCH, shortest_match, after, IR_USIZE),
  TERM("ShortestMatchEnd", SHORTEST_MATCH_END, shortest_match_end, shortest_match, IR_USIZE),
  TERM("Call", CALL, call, target, IR_USIZE),
  TERM("Call", CALL, call, after, IR_USIZE),
  TERM0("Return", RETURN),
  TERM0("Match", MATCH),
  TERM0("Fail", FAIL),
};

#define REGION(klass, tag, member, field, kind) \
  IR_FIELD(ink_ir_region_kind_t, INK_IR_REGION_KIND_, klass, tag, member, field, kind)

static const ir_field_t region_fields[] = {
  IR_EMPTY(INK_IR_REGION_KIND_, "PatternRegion", PATTERN_REGION),
  REGION("LookaroundRegion", LOOKAROUND_REGION, lookaround_region, look, IR_USIZE),
  REGION("AtomicRegion", ATOMIC_REGION, atomic_region, atomic, IR_USIZE),
  REGION("ShortestMatchRegion", SHORTEST_MATCH_REGION, shortest_match_region, shortest_match, IR_USIZE),
  REGION("LoopRegion", LOOP_REGION, loop_region, shortest_match, IR_OPTIONAL_USIZE),
  REGION("CaptureRegion", CAPTURE_REGION, capture_region, group, IR_U32),
  REGION("SubroutineRegion", SUBROUTINE_REGION, subroutine_region, group, IR_U32),
  REGION("SubroutineRegion", SUBROUTINE_REGION, subroutine_region, backward, IR_BOOL),
  REGION("RepeatRegion", REPEAT_REGION, repeat_region, repeat, IR_USIZE),
};

static const struct {
  const char* name;
  ink_ir_assertion_t assertion;
} ir_assertions[] = {
  {"begin_line", INK_IR_ASSERTION_BEGIN_LINE},
  {"end_line", INK_IR_ASSERTION_END_LINE},
  {"begin_string", INK_IR_ASSERTION_BEGIN_STRING},
  {"end_string", INK_IR_ASSERTION_END_STRING},
  {"end_string_loose", INK_IR_ASSERTION_END_STRING_LOOSE},
  {"begin_matching", INK_IR_ASSERTION_BEGIN_MATCHING},
};

#define IR_LEN(array) (sizeof(array) / sizeof((array)[0]))

static VALUE ir_class(void) {
  return rb_path2class("Naraku::Compiler::IR");
}

static ink_usize_array_t* sizes_from_ruby(ink_compiler_t* compiler, ink_arena_t* arena, VALUE ary) {
  Check_Type(ary, T_ARRAY);
  ink_usize_array_t* sizes;
  check(compiler, ink_usize_array_new(compiler, arena, &sizes));
  for (long i = 0; i < RARRAY_LEN(ary); i++) {
    check(compiler, ink_usize_array_push(compiler, arena, sizes, size_from_ruby(rb_ary_entry(ary, i))));
  }
  return sizes;
}

static VALUE optional_size_to_ruby(size_t size) {
  return size == SIZE_MAX ? Qnil : SIZET2NUM(size);
}

static size_t optional_size_from_ruby(VALUE value) {
  return NIL_P(value) ? SIZE_MAX : size_from_ruby(value);
}

static int union_from_ruby(
  ink_compiler_t* compiler,
  ink_arena_t* arena,
  VALUE obj,
  const ir_field_t* fields,
  size_t len,
  char* base
) {
  VALUE name = rb_class_name(CLASS_OF(obj));
  const char* klass = StringValueCStr(name);
  const char* last = strrchr(klass, ':');
  klass = last ? last + 1 : klass;
  int tag = -1;
  for (size_t i = 0; i < len; i++) {
    if (strcmp(fields[i].klass, klass) != 0) {
      continue;
    }
    tag = fields[i].tag;
    if (fields[i].name == NULL) {
      continue;
    }
    VALUE value = rb_funcall(obj, rb_intern(fields[i].name), 0);
    char* field = base + fields[i].offset;
    switch (fields[i].kind) {
      case IR_USIZE:
        *(size_t*)field = size_from_ruby(value);
        break;
      case IR_OPTIONAL_USIZE:
        *(size_t*)field = optional_size_from_ruby(value);
        break;
      case IR_U32:
        *(uint32_t*)field = code_from_ruby(value);
        break;
      case IR_BOOL:
        *(bool*)field = RTEST(value);
        break;
      case IR_ASSERTION:
      {
        Check_Type(value, T_SYMBOL);
        size_t a = 0;
        while (a < IR_LEN(ir_assertions) && SYM2ID(value) != rb_intern(ir_assertions[a].name)) {
          a++;
        }
        if (a == IR_LEN(ir_assertions)) {
          rb_raise(rb_eArgError, "an unknown assertion");
        }
        *(ink_ir_assertion_t*)field = ir_assertions[a].assertion;
        break;
      }
      case IR_BLOCKS:
        *(ink_usize_array_t**)field = sizes_from_ruby(compiler, arena, value);
        break;
    }
  }
  if (tag < 0) {
    rb_raise(rb_eArgError, "an unknown class of the IR: %s", klass);
  }
  return tag;
}

static VALUE union_to_ruby(int tag, const ir_field_t* fields, size_t len, const char* base) {
  const char* klass = NULL;
  VALUE args[4];
  int count = 0;
  for (size_t i = 0; i < len; i++) {
    if (fields[i].tag != tag) {
      continue;
    }
    klass = fields[i].klass;
    if (fields[i].name == NULL) {
      continue;
    }
    const char* field = base + fields[i].offset;
    VALUE value = Qnil;
    switch (fields[i].kind) {
      case IR_USIZE:
        value = SIZET2NUM(*(const size_t*)field);
        break;
      case IR_OPTIONAL_USIZE:
        value = optional_size_to_ruby(*(const size_t*)field);
        break;
      case IR_U32:
        value = UINT2NUM(*(const uint32_t*)field);
        break;
      case IR_BOOL:
        value = NK_RBOOL(*(const bool*)field);
        break;
      case IR_ASSERTION:
      {
        ink_ir_assertion_t assertion = *(const ink_ir_assertion_t*)field;
        for (size_t a = 0; a < IR_LEN(ir_assertions); a++) {
          if (ir_assertions[a].assertion == assertion) {
            value = ID2SYM(rb_intern(ir_assertions[a].name));
          }
        }
        break;
      }
      case IR_BLOCKS:
        value = sizes_to_ruby(*(ink_usize_array_t* const*)field);
        break;
    }
    args[count++] = value;
  }
  if (klass == NULL) {
    rb_raise(rb_eArgError, "an unknown tag of the IR: %d", tag);
  }
  return rb_funcallv(rb_const_get(ir_class(), rb_intern(klass)), rb_intern("new"), count, args);
}

static ink_ir_op_t op_from_ruby(ink_compiler_t* compiler, ink_arena_t* arena, VALUE obj) {
  ink_ir_op_t op = {.tag = INK_IR_OP_NONE};
  op.tag = (ink_ir_op_tag_t)union_from_ruby(compiler, arena, obj, op_fields, IR_LEN(op_fields), (char*)&op);
  return op;
}

static VALUE op_to_ruby(const ink_ir_op_t* op) {
  return union_to_ruby((int)op->tag, op_fields, IR_LEN(op_fields), (const char*)op);
}

static ink_ir_term_t term_from_ruby(ink_compiler_t* compiler, ink_arena_t* arena, VALUE obj) {
  ink_ir_term_t term = {.tag = INK_IR_TERM_NONE};
  if (!NIL_P(obj)) {
    term.tag = (ink_ir_term_tag_t)union_from_ruby(compiler, arena, obj, term_fields, IR_LEN(term_fields), (char*)&term);
  }
  return term;
}

static VALUE term_to_ruby(const ink_ir_term_t* term) {
  if (term->tag == INK_IR_TERM_NONE) {
    return Qnil;
  }
  return union_to_ruby((int)term->tag, term_fields, IR_LEN(term_fields), (const char*)term);
}

static ink_ir_region_kind_t region_kind_from_ruby(ink_compiler_t* compiler, ink_arena_t* arena, VALUE obj) {
  ink_ir_region_kind_t kind = {.tag = INK_IR_REGION_KIND_NONE};
  kind.tag =
    (ink_ir_region_kind_tag_t)union_from_ruby(compiler, arena, obj, region_fields, IR_LEN(region_fields), (char*)&kind);
  return kind;
}

static VALUE region_kind_to_ruby(const ink_ir_region_kind_t* kind) {
  return union_to_ruby((int)kind->tag, region_fields, IR_LEN(region_fields), (const char*)kind);
}

static VALUE ir_to_ruby(ink_compiler_t* compiler, ink_arena_t* arena, ink_ir_t* ir) {
  VALUE blocks = rb_ary_new_capa((long)ir->blocks->len);
  for (size_t i = 0; i < ir->blocks->len; i++) {
    const ink_ir_block_t* block = &ir->blocks->items[i];
    VALUE ops = rb_ary_new_capa((long)block->ops->len);
    for (size_t j = 0; j < block->ops->len; j++) {
      rb_ary_push(ops, op_to_ruby(&block->ops->items[j]));
    }
    ink_usize_array_t* successors;
    check(compiler, ink_ir_successors(compiler, arena, block->term, &successors));
    size_t through = ink_ir_through(ir, i);
    VALUE values[] = {
      ops,
      term_to_ruby(&block->term),
      optional_size_to_ruby(block->region),
      sizes_to_ruby(successors),
      SIZET2NUM(through),
    };
    rb_ary_push(blocks, rb_ary_new_from_values((long)(sizeof(values) / sizeof(values[0])), values));
  }
  VALUE regions = rb_ary_new_capa((long)ir->regions->len);
  for (size_t i = 0; i < ir->regions->len; i++) {
    const ink_ir_region_t* region = &ir->regions->items[i];
    VALUE values[] = {
      region_kind_to_ruby(&region->kind),
      optional_size_to_ruby(region->parent),
      SIZET2NUM(region->entry),
    };
    rb_ary_push(regions, rb_ary_new_from_values(3, values));
  }
  VALUE strs = rb_ary_new_capa((long)ir->strs->len);
  for (size_t i = 0; i < ir->strs->len; i++) {
    rb_ary_push(strs, bytes_to_ruby(ir->strs->items[i]));
  }
  VALUE folds = rb_ary_new_capa((long)ir->folds->len);
  for (size_t i = 0; i < ir->folds->len; i++) {
    const ink_ir_fold_t* fold = &ir->folds->items[i];
    VALUE values[] = {INT2FIX(fold->charset_mode), INT2FIX(fold->kind), INT2FIX(fold->locale)};
    rb_ary_push(folds, rb_ary_new_from_values(3, values));
  }
  VALUE sets = rb_ary_new_capa((long)ir->sets->len);
  for (size_t i = 0; i < ir->sets->len; i++) {
    rb_ary_push(sets, ranges_to_ruby(ir->sets->items[i]));
  }
  VALUE repeats = rb_ary_new_capa((long)ir->repeats->len);
  for (size_t i = 0; i < ir->repeats->len; i++) {
    const ink_ir_repetition_t* repeat = &ir->repeats->items[i];
    VALUE max = repeat->max == UINT64_MAX ? Qnil : ULL2NUM(repeat->max);
    VALUE values[] = {UINT2NUM(repeat->min), max, NK_RBOOL(repeat->checks_empty)};
    rb_ary_push(repeats, rb_ary_new_from_values(3, values));
  }
  VALUE looks = rb_ary_new_capa((long)ir->looks->len);
  for (size_t i = 0; i < ir->looks->len; i++) {
    const ink_ir_look_t* look = &ir->looks->items[i];
    VALUE values[] = {NK_RBOOL(look->positive), NK_RBOOL(look->sets_groups), NK_RBOOL(look->backward)};
    rb_ary_push(looks, rb_ary_new_from_values(3, values));
  }
  VALUE fold_strs = rb_ary_new_capa((long)ir->fold_strs->len);
  for (size_t i = 0; i < ir->fold_strs->len; i++) {
    rb_ary_push(fold_strs, codes_to_ruby(ir->fold_strs->items[i]));
  }
  VALUE group_lists = rb_ary_new_capa((long)ir->group_lists->len);
  for (size_t i = 0; i < ir->group_lists->len; i++) {
    rb_ary_push(group_lists, codes_to_ruby(ir->group_lists->items[i]));
  }
  VALUE builtin_sets = rb_ary_new_capa((long)ir->builtin_sets->len);
  for (size_t i = 0; i < ir->builtin_sets->len; i++) {
    const ink_ir_builtin_set_t* builtin = &ir->builtin_sets->items[i];
    rb_ary_push(builtin_sets, rb_assoc_new(SIZET2NUM(builtin->set), UINT2NUM(builtin->key)));
  }
  VALUE values[] = {
    blocks,
    regions,
    strs,
    fold_strs,
    folds,
    sets,
    builtin_sets,
    group_lists,
    repeats,
    bools_to_ruby(ir->repeat_sets_groups),
    looks,
    SIZET2NUM(ir->num_atomics),
    SIZET2NUM(ir->num_looks),
    SIZET2NUM(ir->num_shortest_matches),
    UINT2NUM(ir->num_captures),
    optional_size_to_ruby(ir->current_region),
  };
  return rb_ary_new_from_values((long)(sizeof(values) / sizeof(values[0])), values);
}

static VALUE build_body(VALUE arg) {
  parsed_call_t* parsed = (parsed_call_t*)arg;
  ink_compiler_t* compiler = &parsed->call.compiler;
  ink_arena_t* arena = &compiler->arenas[0];
  ink_tree_t* tree;
  check(compiler, ink_tree_of(compiler, arena, parsed->parser, parsed->root, &tree));
  const nk_encoding_t* enc = naraku_encoding_get(parsed->call.args[0]);
  bool optimize = RTEST(parsed->call.args[1]);
  ink_ir_t* ir;
  check(
    compiler,
    ink_pipeline_build(
      compiler,
      arena,
      tree,
      enc,
      parsed->call.encoding_cache,
      parsed->parser->num_capture_groups,
      optimize,
      &ir
    )
  );
  VALUE contents = rb_ary_new_capa((long)ir->shortest_match_contents->len);
  for (size_t i = 0; i < ir->shortest_match_contents->len; i++) {
    const ink_ir_shortest_match_contents_t* x = &ir->shortest_match_contents->items[i];
    rb_ary_push(contents, rb_assoc_new(SIZET2NUM(x->entry), NK_RBOOL(x->backward)));
  }
  return rb_assoc_new(ir_to_ruby(compiler, arena, ir), contents);
}

static VALUE build_parsed(const ink_parser_t* parser, const nk_node_t* root, VALUE arg) {
  parsed_call_t parsed = *(const parsed_call_t*)arg;
  parsed.parser = parser;
  parsed.root = root;
  return with_compiler(build_body, &parsed.call);
}

static VALUE c_internal_pipeline_build(VALUE self, VALUE root, VALUE enc, VALUE encoding_cache, VALUE optimize) {
  parsed_call_t parsed = {
    .call = {.encoding_cache = naraku_c_encoding_cache_get(encoding_cache), .args = {enc, optimize}}
  };
  return with_c_tree(root, build_parsed, (VALUE)&parsed);
}

// `calls` are `[name, *args]` of the methods of `IR`.
static VALUE replay_ir(ink_compiler_t* compiler, ink_arena_t* arena, VALUE calls, ink_ir_t* out_ir) {
  Check_Type(calls, T_ARRAY);
  ink_ir_t ir;
  check(compiler, ink_ir_init(compiler, arena, &ir));
  VALUE results = rb_ary_new_capa(RARRAY_LEN(calls));
  for (long i = 0; i < RARRAY_LEN(calls); i++) {
    VALUE entry = rb_ary_entry(calls, i);
    Check_Type(entry, T_ARRAY);
    ID name = SYM2ID(rb_ary_entry(entry, 0));
    VALUE a = rb_ary_entry(entry, 1);
    VALUE b = rb_ary_entry(entry, 2);
    VALUE result = Qnil;
    size_t index = 0;
    if (name == rb_intern("new_block")) {
      check(compiler, ink_ir_new_block(compiler, arena, &ir, &index));
      result = SIZET2NUM(index);
    } else if (name == rb_intern("add_op")) {
      check(compiler, ink_ir_add_op(compiler, arena, &ir, size_from_ruby(a), op_from_ruby(compiler, arena, b)));
    } else if (name == rb_intern("terminate")) {
      check(compiler, ink_ir_terminate(compiler, arena, &ir, size_from_ruby(a), term_from_ruby(compiler, arena, b)));
    } else if (name == rb_intern("new_region")) {
      ink_ir_region_kind_t kind = region_kind_from_ruby(compiler, arena, a);
      size_t entry_block = size_from_ruby(rb_ary_entry(entry, 3));
      check(compiler, ink_ir_new_region(compiler, arena, &ir, kind, optional_size_from_ruby(b), entry_block, &index));
      result = SIZET2NUM(index);
    } else if (name == rb_intern("str")) {
      check(compiler, ink_ir_str(compiler, arena, &ir, bytes_from_ruby(compiler, arena, a), &index));
      result = SIZET2NUM(index);
    } else if (name == rb_intern("fold_str")) {
      check(compiler, ink_ir_fold_str(compiler, arena, &ir, codes_from_ruby(compiler, arena, a), &index));
      result = SIZET2NUM(index);
    } else if (name == rb_intern("fold")) {
      Check_Type(a, T_ARRAY);
      ink_ir_fold_t fold = {
        .charset_mode = charset_mode_from_ruby(rb_ary_entry(a, 0)),
        .kind = (nk_case_fold_kind_t)NUM2INT(rb_ary_entry(a, 1)),
        .locale = (nk_case_fold_locale_t)NUM2INT(rb_ary_entry(a, 2)),
      };
      check(compiler, ink_ir_fold(compiler, arena, &ir, fold, &index));
      result = SIZET2NUM(index);
    } else if (name == rb_intern("set")) {
      check(compiler, ink_ir_set(compiler, arena, &ir, ranges_from_ruby(compiler, arena, a), &index));
      result = SIZET2NUM(index);
    } else if (name == rb_intern("note_builtin")) {
      check(
        compiler,
        ink_ir_note_builtin(compiler, arena, &ir, ranges_from_ruby(compiler, arena, a), code_from_ruby(b))
      );
    } else if (name == rb_intern("group_list")) {
      check(compiler, ink_ir_group_list(compiler, arena, &ir, codes_from_ruby(compiler, arena, a), &index));
      result = SIZET2NUM(index);
    } else if (name == rb_intern("new_repeat")) {
      uint64_t max = NIL_P(b) ? UINT64_MAX : code_from_ruby(b);
      bool checks_empty = RTEST(rb_ary_entry(entry, 3));
      bool sets_groups = RTEST(rb_ary_entry(entry, 4));
      check(
        compiler,
        ink_ir_new_repeat(compiler, arena, &ir, code_from_ruby(a), max, checks_empty, sets_groups, &index)
      );
      result = SIZET2NUM(index);
    } else if (name == rb_intern("new_atomic")) {
      result = SIZET2NUM(ink_ir_new_atomic(&ir));
    } else if (name == rb_intern("new_look")) {
      check(compiler, ink_ir_new_look(compiler, arena, &ir, RTEST(a), RTEST(b), RTEST(rb_ary_entry(entry, 3)), &index));
      result = SIZET2NUM(index);
    } else if (name == rb_intern("new_shortest_match")) {
      result = SIZET2NUM(ink_ir_new_shortest_match(&ir));
    } else if (name == rb_intern("successors")) {
      ink_usize_array_t* successors;
      check(compiler, ink_ir_successors(compiler, arena, term_from_ruby(compiler, arena, a), &successors));
      result = sizes_to_ruby(successors);
    } else if (name == rb_intern("through")) {
      result = SIZET2NUM(ink_ir_through(&ir, size_from_ruby(a)));
    } else if (name == rb_intern("num_atomics=")) {
      ir.num_atomics = size_from_ruby(a);
    } else if (name == rb_intern("num_looks=")) {
      ir.num_looks = size_from_ruby(a);
    } else if (name == rb_intern("num_shortest_matches=")) {
      ir.num_shortest_matches = size_from_ruby(a);
    } else if (name == rb_intern("num_captures=")) {
      ir.num_captures = code_from_ruby(a);
    } else if (name == rb_intern("current_region=")) {
      ir.current_region = optional_size_from_ruby(a);
    } else {
      rb_raise(rb_eArgError, "an unknown method of the IR: %" PRIsVALUE, rb_ary_entry(entry, 0));
    }
    rb_ary_push(results, result);
  }
  *out_ir = ir;
  return results;
}

static VALUE ir_body(VALUE arg) {
  call_t* call = (call_t*)arg;
  ink_compiler_t* compiler = &call->compiler;
  ink_arena_t* arena = &compiler->arenas[0];
  ink_ir_t ir;
  VALUE results = replay_ir(compiler, arena, call->args[0], &ir);
  return rb_assoc_new(results, ir_to_ruby(compiler, arena, &ir));
}

static VALUE c_internal_ir_init(VALUE self, VALUE calls) {
  call_t call = {.args = {calls}};
  return with_compiler(ir_body, &call);
}

static ink_nfa_op_t nfa_op_from_ruby(VALUE value) {
  int op = NUM2INT(value);
  if (op < 0 || op >= INK_NFA_OP_COUNT) {
    rb_raise(rb_eArgError, "an unknown kind of a state of an NFA: %d", op);
  }
  return (ink_nfa_op_t)op;
}

static VALUE nfa_states_to_ruby(const ink_alphabet_nfa_state_array_t* states) {
  VALUE ary = rb_ary_new_capa((long)states->len);
  for (size_t i = 0; i < states->len; i++) {
    const ink_alphabet_nfa_state_t* state = &states->items[i];
    VALUE values[] = {
      INT2FIX(state->op),
      UINT2NUM(state->arg),
      UINT2NUM(state->next),
    };
    rb_ary_push(ary, rb_ary_new_from_values((long)(sizeof(values) / sizeof(values[0])), values));
  }
  return ary;
}

static VALUE classes_to_ruby(ink_alphabet_classes_optional_t classes) {
  if (!classes.present) {
    return Qnil;
  }
  VALUE values[] = {
    UINT2NUM(classes.value.num_classes),
    UINT2NUM(classes.value.invalid),
    UINT2NUM(classes.value.end),
    UINT2NUM(classes.value.final_newline),
    codes_to_ruby(classes.value.ranges),
  };
  return rb_ary_new_from_values((long)(sizeof(values) / sizeof(values[0])), values);
}

static VALUE alphabet_body(VALUE arg) {
  call_t* call = (call_t*)arg;
  ink_compiler_t* compiler = &call->compiler;
  ink_arena_t* arena = &compiler->arenas[0];
  VALUE sets = call->args[0];
  VALUE strs = call->args[1];
  VALUE states_ary = call->args[2];
  Check_Type(sets, T_ARRAY);
  Check_Type(strs, T_ARRAY);
  Check_Type(states_ary, T_ARRAY);
  ink_ir_t ir;
  check(compiler, ink_ir_init(compiler, arena, &ir));
  for (long i = 0; i < RARRAY_LEN(sets); i++) {
    check(
      compiler,
      ink_range_array_array_push(compiler, arena, ir.sets, ranges_from_ruby(compiler, arena, rb_ary_entry(sets, i)))
    );
  }
  for (long i = 0; i < RARRAY_LEN(strs); i++) {
    check(
      compiler,
      ink_u8_array_array_push(compiler, arena, ir.strs, bytes_from_ruby(compiler, arena, rb_ary_entry(strs, i)))
    );
  }
  ink_alphabet_nfa_state_array_t* states;
  check(compiler, ink_alphabet_nfa_state_array_new(compiler, arena, &states));
  for (long i = 0; i < RARRAY_LEN(states_ary); i++) {
    VALUE state = rb_ary_entry(states_ary, i);
    Check_Type(state, T_ARRAY);
    ink_alphabet_nfa_state_t item = {
      .op = nfa_op_from_ruby(rb_ary_entry(state, 0)),
      .arg = code_from_ruby(rb_ary_entry(state, 1)),
      .next = code_from_ruby(rb_ary_entry(state, 2)),
    };
    check(compiler, ink_alphabet_nfa_state_array_push(compiler, arena, states, item));
  }
  VALUE builtin_sets = call->args[3];
  Check_Type(builtin_sets, T_ARRAY);
  for (long i = 0; i < RARRAY_LEN(builtin_sets); i++) {
    VALUE builtin = rb_ary_entry(builtin_sets, i);
    Check_Type(builtin, T_ARRAY);
    ink_ir_builtin_set_t item = {
      .set = size_from_ruby(rb_ary_entry(builtin, 0)),
      .key = code_from_ruby(rb_ary_entry(builtin, 1)),
    };
    check(compiler, ink_ir_builtin_set_array_push(compiler, arena, ir.builtin_sets, item));
  }
  ink_alphabet_classes_optional_t classes;
  check(
    compiler,
    ink_alphabet_of(compiler, arena, &ir, states, naraku_encoding_get(call->args[4]), call->encoding_cache, &classes)
  );
  return classes_to_ruby(classes);
}

// The sets of `builtin_sets` (`IR#builtin_sets`) are those of `sets`.
static VALUE c_internal_alphabet_of(
  VALUE self,
  VALUE sets,
  VALUE strs,
  VALUE states,
  VALUE builtin_sets,
  VALUE enc,
  VALUE encoding_cache
) {
  call_t call = {
    .encoding_cache = naraku_c_encoding_cache_get(encoding_cache),
    .args = {sets, strs, states, builtin_sets, enc},
  };
  return with_compiler(alphabet_body, &call);
}

static VALUE byte_set_to_ruby(ink_first_bytes_byte_set_t bits) {
  size_t words = sizeof(bits.words) / sizeof(bits.words[0]);
  return rb_integer_unpack(
    bits.words,
    words,
    sizeof(uint64_t),
    0,
    INTEGER_PACK_LSWORD_FIRST | INTEGER_PACK_NATIVE_BYTE_ORDER
  );
}

static VALUE first_bytes_body(VALUE arg) {
  call_t* call = (call_t*)arg;
  ink_compiler_t* compiler = &call->compiler;
  ink_arena_t* arena = &compiler->arenas[0];
  ink_ir_t ir;
  replay_ir(compiler, arena, call->args[0], &ir);
  ink_first_bytes_t first_bytes;
  check(
    compiler,
    ink_first_bytes_init(
      compiler,
      arena,
      &first_bytes,
      &ir,
      naraku_encoding_get(call->args[1]),
      call->encoding_cache,
      RTEST(call->args[2])
    )
  );
  VALUE entries = rb_ary_new_capa((long)ir.blocks->len);
  VALUE after_ops = rb_ary_new_capa((long)ir.blocks->len);
  VALUE backward = rb_ary_new_capa((long)ir.blocks->len);
  for (size_t i = 0; i < ir.blocks->len; i++) {
    rb_ary_push(entries, byte_set_to_ruby(ink_first_bytes_at(&first_bytes, i)));
    ink_first_bytes_byte_set_array_t* values;
    check(compiler, ink_first_bytes_after_ops(compiler, arena, &first_bytes, i, &values));
    VALUE ary = rb_ary_new_capa((long)values->len);
    for (size_t j = 0; j < values->len; j++) {
      rb_ary_push(ary, byte_set_to_ruby(values->items[j]));
    }
    rb_ary_push(after_ops, ary);
    rb_ary_push(backward, NK_RBOOL(ink_first_bytes_backward(&ir, i)));
  }
  VALUE peeks = rb_ary_new_capa((long)ir.strs->len);
  for (size_t i = 0; i < ir.strs->len; i++) {
    ink_first_bytes_byte_set_t bits;
    check(compiler, ink_first_bytes_peek_bits(compiler, arena, &first_bytes, i, &bits));
    rb_ary_push(peeks, byte_set_to_ruby(bits));
  }
  VALUE values[] = {entries, after_ops, peeks, backward};
  return rb_ary_new_from_values((long)(sizeof(values) / sizeof(values[0])), values);
}

static VALUE c_internal_first_bytes_init(VALUE self, VALUE calls, VALUE enc, VALUE encoding_cache, VALUE units) {
  call_t call = {.encoding_cache = naraku_c_encoding_cache_get(encoding_cache), .args = {calls, enc, units}};
  return with_compiler(first_bytes_body, &call);
}

static VALUE length_to_ruby(ink_lengths_length_t length) {
  return rb_assoc_new(SIZET2NUM(length.min), optional_size_to_ruby(length.max));
}

static VALUE end_anchor_to_ruby(ink_lengths_end_anchor_t end_anchor) {
  switch (end_anchor) {
    case INK_LENGTHS_END_ANCHOR_END_STRING_LOOSE:
      return ID2SYM(rb_intern("end_string_loose"));
    case INK_LENGTHS_END_ANCHOR_END_STRING:
      return ID2SYM(rb_intern("end_string"));
    default:
      return ID2SYM(rb_intern("none"));
  }
}

static VALUE fold_options_to_ruby(
  ink_compiler_t* compiler,
  ink_arena_t* arena,
  ink_lengths_t* lengths,
  size_t fold_str,
  size_t fold
) {
  size_t len = lengths->ir->fold_strs->items[fold_str]->len;
  VALUE codes = rb_ary_new_capa((long)len);
  for (size_t i = 0; i < len; i++) {
    ink_lengths_fold_option_array_t* options;
    check(compiler, ink_lengths_fold_options(compiler, arena, lengths, fold_str, fold, i, &options));
    VALUE ary = rb_ary_new_capa((long)options->len);
    for (size_t j = 0; j < options->len; j++) {
      rb_ary_push(ary, rb_assoc_new(SIZET2NUM(options->items[j].len), bytes_to_ruby(options->items[j].bytes)));
    }
    rb_ary_push(codes, ary);
  }
  return codes;
}

static VALUE lengths_body(VALUE arg) {
  call_t* call = (call_t*)arg;
  ink_compiler_t* compiler = &call->compiler;
  ink_arena_t* arena = &compiler->arenas[0];
  ink_ir_t ir;
  replay_ir(compiler, arena, call->args[0], &ir);
  ink_lengths_t lengths = {0};
  check(compiler, ink_lengths_init(compiler, arena, &lengths, &ir, naraku_encoding_get(call->args[1])));
  VALUE depths = rb_ary_new_capa((long)ir.blocks->len);
  VALUE distances = rb_ary_new_capa((long)ir.blocks->len);
  VALUE op_lengths = rb_ary_new_capa((long)ir.blocks->len);
  VALUE fold_options = rb_ary_new_capa((long)ir.blocks->len);
  for (size_t i = 0; i < ir.blocks->len; i++) {
    rb_ary_push(depths, optional_size_to_ruby(ink_lengths_depth(&lengths, i)));
    ink_lengths_block_distance_t distance = ink_lengths_distance(&lengths, i);
    rb_ary_push(distances, rb_assoc_new(optional_size_to_ruby(distance.min), optional_size_to_ruby(distance.max)));
    ink_ir_op_array_t* ops = ir.blocks->items[i].ops;
    VALUE block_lengths = rb_ary_new_capa((long)ops->len);
    VALUE block_options = rb_ary_new_capa((long)ops->len);
    for (size_t j = 0; j < ops->len; j++) {
      ink_ir_op_t op = ops->items[j];
      ink_lengths_length_t length;
      check(compiler, ink_lengths_op_length(compiler, arena, &lengths, op, &length));
      rb_ary_push(block_lengths, length_to_ruby(length));
      VALUE options = Qnil;
      if (op.tag == INK_IR_OP_STR_FOLD) {
        options = fold_options_to_ruby(compiler, arena, &lengths, op.as.str_fold.fold_str, op.as.str_fold.fold);
      } else if (op.tag == INK_IR_OP_STR_FOLD_BACK) {
        options =
          fold_options_to_ruby(compiler, arena, &lengths, op.as.str_fold_back.fold_str, op.as.str_fold_back.fold);
      }
      rb_ary_push(block_options, options);
    }
    rb_ary_push(op_lengths, block_lengths);
    rb_ary_push(fold_options, block_options);
  }
  VALUE values[] = {
    SIZET2NUM(lengths.min),
    optional_size_to_ruby(lengths.max),
    end_anchor_to_ruby(lengths.end_anchor),
    sizes_to_ruby(lengths.required_blocks),
    depths,
    distances,
    op_lengths,
    fold_options,
  };
  return rb_ary_new_from_values((long)(sizeof(values) / sizeof(values[0])), values);
}

static VALUE c_internal_lengths_init(VALUE self, VALUE calls, VALUE enc) {
  call_t call = {.args = {calls, enc}};
  return with_compiler(lengths_body, &call);
}

static VALUE automaton_body(VALUE arg) {
  call_t* call = (call_t*)arg;
  ink_compiler_t* compiler = &call->compiler;
  ink_arena_t* arena = &compiler->arenas[0];
  ink_ir_t ir;
  replay_ir(compiler, arena, call->args[0], &ir);
  VALUE contents = call->args[1];
  Check_Type(contents, T_ARRAY);
  for (long i = 0; i < RARRAY_LEN(contents); i++) {
    VALUE entry = rb_ary_entry(contents, i);
    Check_Type(entry, T_ARRAY);
    ink_ir_shortest_match_contents_t item = {
      .entry = size_from_ruby(rb_ary_entry(entry, 0)),
      .backward = RTEST(rb_ary_entry(entry, 1)),
    };
    check(compiler, ink_ir_shortest_match_contents_array_push(compiler, arena, ir.shortest_match_contents, item));
  }
  ink_automaton_t automaton = {0};
  check(
    compiler,
    ink_automaton_init(
      compiler,
      arena,
      &automaton,
      &ir,
      naraku_encoding_get(call->args[2]),
      call->encoding_cache,
      size_from_ruby(call->args[3])
    )
  );
  ink_automaton_nfa_optional_t nfa;
  check(compiler, ink_automaton_to_a(compiler, arena, &automaton, &nfa));
  VALUE nfa_value = Qnil;
  if (nfa.present) {
    VALUE values[] = {
      nfa_states_to_ruby(nfa.value.states),
      UINT2NUM(nfa.value.start),
      UINT2NUM(nfa.value.search_start),
      nfa_states_to_ruby(nfa.value.reverse_states),
      UINT2NUM(nfa.value.reverse_start),
      UINT2NUM(nfa.value.reverse_search_start),
      classes_to_ruby(nfa.value.alphabet),
    };
    nfa_value = rb_ary_new_from_values((long)(sizeof(values) / sizeof(values[0])), values);
  }
  VALUE too_large = NK_RBOOL(ink_automaton_too_large(&automaton));
  // As the compiler makes them only for an IR with a shortest match.
  VALUE absences_value = Qnil;
  if (ir.num_shortest_matches > 0) {
    ink_automaton_absences_t absences;
    check(compiler, ink_automaton_absences(compiler, arena, &automaton, &absences));
    VALUE flags = rb_ary_new_capa((long)absences.absences->len);
    for (size_t i = 0; i < absences.absences->len; i++) {
      const ink_automaton_absence_t* absence = &absences.absences->items[i];
      VALUE values[] = {UINT2NUM(absence->flags), UINT2NUM(absence->search), UINT2NUM(absence->reverse)};
      rb_ary_push(flags, rb_ary_new_from_values((long)(sizeof(values) / sizeof(values[0])), values));
    }
    VALUE values[] = {
      flags,
      nfa_states_to_ruby(absences.forward_states),
      nfa_states_to_ruby(absences.backward_states),
      classes_to_ruby(absences.alphabet),
    };
    absences_value = rb_ary_new_from_values((long)(sizeof(values) / sizeof(values[0])), values);
  }
  VALUE values[] = {nfa_value, too_large, absences_value, ir_to_ruby(compiler, arena, &ir)};
  return rb_ary_new_from_values((long)(sizeof(values) / sizeof(values[0])), values);
}

static VALUE
c_internal_automaton_init(VALUE self, VALUE calls, VALUE contents, VALUE enc, VALUE encoding_cache, VALUE max_states) {
  call_t call = {
    .encoding_cache = naraku_c_encoding_cache_get(encoding_cache),
    .args = {calls, contents, enc, max_states}
  };
  return with_compiler(automaton_body, &call);
}

static VALUE memo_deps_to_ruby(const ink_memo_locations_dep_array_t* deps) {
  VALUE ary = rb_ary_new_capa((long)deps->len);
  for (size_t i = 0; i < deps->len; i++) {
    ink_memo_locations_dep_t dep = deps->items[i];
    rb_ary_push(ary, rb_ary_new_from_args(3, UINT2NUM(dep.kind), SIZET2NUM(dep.index), ULL2NUM(dep.radix)));
  }
  return ary;
}

static VALUE memo_locations_body(VALUE arg) {
  call_t* call = (call_t*)arg;
  ink_compiler_t* compiler = &call->compiler;
  ink_arena_t* arena = &compiler->arenas[0];
  ink_ir_t ir;
  replay_ir(compiler, arena, call->args[0], &ir);
  ink_memo_locations_t memo;
  check(compiler, ink_memo_locations_init(compiler, arena, &memo, &ir));
  VALUE places = rb_ary_new_capa((long)memo.places->len);
  for (size_t i = 0; i < memo.places->len; i++) {
    rb_ary_push(places, SIZET2NUM(memo.places->entries[i].key));
  }
  ink_usize_to_memo_locations_location_map_t* locations;
  check(compiler, ink_memo_locations_locations(compiler, arena, &memo, &locations));
  VALUE result = rb_ary_new_capa((long)locations->len);
  for (size_t i = 0; i < locations->len; i++) {
    ink_memo_locations_location_t location = locations->entries[i].value;
    VALUE values[] = {
      SIZET2NUM(locations->entries[i].key),
      memo_deps_to_ruby(location.deps),
      optional_size_to_ruby(location.look),
      NK_RBOOL(location.captures),
      ULL2NUM(ink_memo_locations_keys(location.deps, location.look, ir.repeats)),
    };
    rb_ary_push(result, rb_ary_new_from_values((long)(sizeof(values) / sizeof(values[0])), values));
  }
  VALUE values[] = {places, result, NK_RBOOL(ink_memo_locations_backward(&memo, locations))};
  return rb_ary_new_from_values((long)(sizeof(values) / sizeof(values[0])), values);
}

static VALUE c_internal_memo_locations_init(VALUE self, VALUE calls) {
  call_t call = {.args = {calls}};
  return with_compiler(memo_locations_body, &call);
}

static VALUE memo_keys_body(VALUE arg) {
  call_t* call = (call_t*)arg;
  ink_compiler_t* compiler = &call->compiler;
  ink_arena_t* arena = &compiler->arenas[0];
  VALUE deps_ary = call->args[0];
  VALUE repeats_ary = call->args[2];
  Check_Type(deps_ary, T_ARRAY);
  Check_Type(repeats_ary, T_ARRAY);
  ink_memo_locations_dep_array_t* deps;
  check(compiler, ink_memo_locations_dep_array_new(compiler, arena, &deps));
  for (long i = 0; i < RARRAY_LEN(deps_ary); i++) {
    VALUE dep = rb_ary_entry(deps_ary, i);
    ink_memo_locations_dep_t value = {
      .kind = code_from_ruby(rb_ary_entry(dep, 0)),
      .index = size_from_ruby(rb_ary_entry(dep, 1)),
      .radix = NUM2ULL(rb_ary_entry(dep, 2)),
    };
    check(compiler, ink_memo_locations_dep_array_push(compiler, arena, deps, value));
  }
  ink_ir_repetition_array_t* repeats;
  check(compiler, ink_ir_repetition_array_new(compiler, arena, &repeats));
  for (long i = 0; i < RARRAY_LEN(repeats_ary); i++) {
    VALUE repeat = rb_ary_entry(repeats_ary, i);
    VALUE max = rb_ary_entry(repeat, 1);
    ink_ir_repetition_t value = {
      .min = code_from_ruby(rb_ary_entry(repeat, 0)),
      .max = NIL_P(max) ? UINT64_MAX : code_from_ruby(max),
      .checks_empty = RTEST(rb_ary_entry(repeat, 2)),
    };
    check(compiler, ink_ir_repetition_array_push(compiler, arena, repeats, value));
  }
  return ULL2NUM(ink_memo_locations_keys(deps, optional_size_from_ruby(call->args[1]), repeats));
}

static VALUE c_internal_memo_locations_keys(VALUE self, VALUE deps, VALUE look, VALUE repeats) {
  call_t call = {.args = {deps, look, repeats}};
  return with_compiler(memo_keys_body, &call);
}

static VALUE prefilter_body(VALUE arg) {
  call_t* call = (call_t*)arg;
  ink_compiler_t* compiler = &call->compiler;
  ink_arena_t* arena = &compiler->arenas[0];
  ink_ir_t ir;
  replay_ir(compiler, arena, call->args[0], &ir);
  const nk_encoding_t* enc = naraku_encoding_get(call->args[1]);
  ink_first_bytes_t first_bytes;
  check(compiler, ink_first_bytes_init(compiler, arena, &first_bytes, &ir, enc, call->encoding_cache, false));
  ink_first_bytes_t first_units;
  bool units = ink_first_bytes_units(enc);
  if (units) {
    check(compiler, ink_first_bytes_init(compiler, arena, &first_units, &ir, enc, call->encoding_cache, true));
  }
  ink_prefilter_fields_t fields;
  check(compiler, ink_prefilter_of(compiler, arena, &ir, enc, &first_bytes, units ? &first_units : NULL, &fields));
  VALUE values[] = {
    UINT2NUM(fields.kind),
    UINT2NUM(fields.str),
    UINT2NUM(fields.offset),
    UINT2NUM(fields.offset2),
    UINT2NUM(fields.min_distance),
    UINT2NUM(fields.max_distance),
    UINT2NUM(fields.flags),
    UINT2NUM(fields.head),
    UINT2NUM(fields.min_len),
    UINT2NUM(fields.max_to_end),
    UINT2NUM(fields.max_reach),
  };
  VALUE strs = rb_ary_new_capa((long)ir.strs->len);
  for (size_t i = 0; i < ir.strs->len; i++) {
    rb_ary_push(strs, bytes_to_ruby(ir.strs->items[i]));
  }
  VALUE result[] = {rb_ary_new_from_values((long)(sizeof(values) / sizeof(values[0])), values), strs};
  return rb_ary_new_from_values((long)(sizeof(result) / sizeof(result[0])), result);
}

static VALUE c_internal_prefilter_of(VALUE self, VALUE calls, VALUE enc, VALUE encoding_cache) {
  call_t call = {.encoding_cache = naraku_c_encoding_cache_get(encoding_cache), .args = {calls, enc}};
  return with_compiler(prefilter_body, &call);
}

// The options point to `limits` and `match_options`.
typedef struct {
  parsed_call_t parsed;
  ink_compile_options_t options;
  nk_match_limits_t limits;
  nk_match_options_t match_options;
  VALUE program;
} compile_call_t;

static void compile_options_get(VALUE value, compile_call_t* call) {
  VALUE hash = naraku_c_struct(value, 6);
  call->options = (ink_compile_options_t){
    .optimize = RTEST(NARAKU_C_FIELD(hash, "optimize")),
    .max_linear_memo_keys_per_char = NUM2ULL(NARAKU_C_FIELD(hash, "max_linear_memo_keys_per_char")),
    .no_backtrack = RTEST(NARAKU_C_FIELD(hash, "no_backtrack")),
    .must_be_memoizable = RTEST(NARAKU_C_FIELD(hash, "must_be_memoizable")),
  };
  VALUE limits = NARAKU_C_FIELD(hash, "match_limits");
  if (!NIL_P(limits)) {
    call->limits = naraku_c_match_limits_get(limits);
    call->options.match_limits = &call->limits;
  }
  VALUE options = NARAKU_C_FIELD(hash, "match_options");
  if (!NIL_P(options)) {
    call->match_options = naraku_c_match_options_get(options);
    call->options.match_options = &call->match_options;
  }
}

static VALUE lower_body(VALUE arg) {
  compile_call_t* call = (compile_call_t*)arg;
  ink_compiler_t* compiler = &call->parsed.call.compiler;
  const nk_encoding_t* enc = naraku_encoding_get(call->parsed.call.args[0]);
  ink_program_desc_t desc;
  check(
    compiler,
    ink_lower(
      compiler,
      call->parsed.parser,
      call->parsed.root,
      enc,
      call->parsed.call.encoding_cache,
      &call->options,
      &desc
    )
  );
  nk_program_t* prog;
  check(compiler, ink_program_new(enc, &desc, &prog));
  nk_program_free(prog);
  return naraku_internal_program_desc_new(&desc);
}

static VALUE lower_parsed(const ink_parser_t* parser, const nk_node_t* root, VALUE arg) {
  compile_call_t* call = (compile_call_t*)arg;
  call->parsed.parser = parser;
  call->parsed.root = root;
  return with_compiler(lower_body, &call->parsed.call);
}

static VALUE c_internal_lower(VALUE self, VALUE root, VALUE enc, VALUE encoding_cache, VALUE options) {
  compile_call_t call = {
    .parsed = {.call = {.encoding_cache = naraku_c_encoding_cache_get(encoding_cache), .args = {enc}}}
  };
  compile_options_get(options, &call);
  return with_c_tree(root, lower_parsed, (VALUE)&call);
}

static VALUE program_of_body(VALUE arg) {
  compile_call_t* call = (compile_call_t*)arg;
  ink_compiler_t* compiler = &call->parsed.call.compiler;
  const nk_encoding_t* enc = naraku_encoding_get(call->parsed.call.args[0]);
  nk_program_t* prog;
  check(
    compiler,
    ink_program_of(
      compiler,
      call->parsed.parser,
      call->parsed.root,
      enc,
      call->parsed.call.encoding_cache,
      &call->options,
      &prog,
      NULL
    )
  );
  naraku_internal_program_set(call->program, prog);
  return Qnil;
}

static VALUE program_of_parsed(const ink_parser_t* parser, const nk_node_t* root, VALUE arg) {
  compile_call_t* call = (compile_call_t*)arg;
  call->parsed.parser = parser;
  call->parsed.root = root;
  return with_compiler(program_of_body, &call->parsed.call);
}

static VALUE
c_internal_program_of(VALUE self, VALUE root, VALUE enc, VALUE encoding_cache, VALUE options, VALUE program) {
  compile_call_t call = {
    .parsed = {.call = {.encoding_cache = naraku_c_encoding_cache_get(encoding_cache), .args = {enc}}},
    .program = program
  };
  compile_options_get(options, &call);
  return with_c_tree(root, program_of_parsed, (VALUE)&call);
}

static VALUE c_internal_names_prop(VALUE self, VALUE enc, VALUE query) {
  return names(enc, ID2SYM(rb_intern("prop")), query);
}

static VALUE c_internal_names_char_name(VALUE self, VALUE enc, VALUE query) {
  return names(enc, ID2SYM(rb_intern("char_name")), query);
}

static VALUE c_internal_names_range_end(VALUE self, VALUE enc, VALUE query) {
  return names(enc, ID2SYM(rb_intern("range_end")), query);
}

static VALUE c_internal_char_sets_of_node(VALUE self, VALUE enc, VALUE encoding_cache, VALUE tree, VALUE args) {
  return char_sets(enc, encoding_cache, tree, ID2SYM(rb_intern("of_node")), args);
}

static VALUE c_internal_char_sets_strings(VALUE self, VALUE enc, VALUE encoding_cache, VALUE tree, VALUE args) {
  return char_sets(enc, encoding_cache, tree, ID2SYM(rb_intern("strings")), args);
}

static VALUE c_internal_char_sets_check_names(VALUE self, VALUE enc, VALUE encoding_cache, VALUE tree, VALUE args) {
  return char_sets(enc, encoding_cache, tree, ID2SYM(rb_intern("check_names")), args);
}

static VALUE
c_internal_char_sets_check_complements(VALUE self, VALUE enc, VALUE encoding_cache, VALUE tree, VALUE args) {
  return char_sets(enc, encoding_cache, tree, ID2SYM(rb_intern("check_complements")), args);
}

static VALUE c_internal_char_sets_ignore_case(VALUE self, VALUE enc, VALUE encoding_cache, VALUE tree, VALUE args) {
  return char_sets(enc, encoding_cache, tree, ID2SYM(rb_intern("ignore_case")), args);
}

static VALUE c_internal_char_sets_range(VALUE self, VALUE enc, VALUE encoding_cache, VALUE tree, VALUE args) {
  return char_sets(enc, encoding_cache, tree, ID2SYM(rb_intern("range")), args);
}

static VALUE c_internal_char_sets_named(VALUE self, VALUE enc, VALUE encoding_cache, VALUE tree, VALUE args) {
  return char_sets(enc, encoding_cache, tree, ID2SYM(rb_intern("named")), args);
}

static VALUE c_internal_char_sets_word(VALUE self, VALUE enc, VALUE encoding_cache, VALUE tree, VALUE args) {
  return char_sets(enc, encoding_cache, tree, ID2SYM(rb_intern("word")), args);
}

static VALUE c_internal_char_sets_prop(VALUE self, VALUE enc, VALUE encoding_cache, VALUE tree, VALUE args) {
  return char_sets(enc, encoding_cache, tree, ID2SYM(rb_intern("prop")), args);
}

void Init_naraku_compiler(void) {
  VALUE mNaraku = rb_define_module("Naraku");
  /* :nodoc: */
  VALUE mInternal = rb_define_module_under(mNaraku, "Internal");
  rb_define_module_function(mInternal, "code_ranges_normalize", c_internal_code_ranges_normalize, 1);
  rb_define_module_function(mInternal, "code_ranges_union", c_internal_code_ranges_union, 2);
  rb_define_module_function(mInternal, "code_ranges_complement", c_internal_code_ranges_complement, 1);
  rb_define_module_function(mInternal, "code_ranges_intersection", c_internal_code_ranges_intersection, 2);
  rb_define_module_function(mInternal, "code_ranges_difference", c_internal_code_ranges_difference, 2);
  rb_define_module_function(mInternal, "code_ranges_include", c_internal_code_ranges_include, 2);
  rb_define_module_function(mInternal, "class_set_init", c_internal_class_set_init, 4);
  rb_define_module_function(mInternal, "case_folds_init", c_internal_case_folds_init, 4);
  rb_define_module_function(mInternal, "names_prop", c_internal_names_prop, 2);
  rb_define_module_function(mInternal, "names_char_name", c_internal_names_char_name, 2);
  rb_define_module_function(mInternal, "names_range_end", c_internal_names_range_end, 2);
  rb_define_module_function(mInternal, "tree_of", c_internal_tree_of, 1);
  rb_define_module_function(mInternal, "pipeline_build", c_internal_pipeline_build, 4);
  rb_define_module_function(mInternal, "nullable_nullable", c_internal_nullable_nullable, 1);
  rb_define_module_function(mInternal, "inlined_calls_find", c_internal_inlined_calls_find, 1);
  rb_define_module_function(
    mInternal,
    "recursion_at_same_position_find",
    c_internal_recursion_at_same_position_find,
    1
  );
  rb_define_module_function(mInternal, "char_sets_of_node", c_internal_char_sets_of_node, 4);
  rb_define_module_function(mInternal, "char_sets_strings", c_internal_char_sets_strings, 4);
  rb_define_module_function(mInternal, "char_sets_check_names", c_internal_char_sets_check_names, 4);
  rb_define_module_function(mInternal, "char_sets_check_complements", c_internal_char_sets_check_complements, 4);
  rb_define_module_function(mInternal, "char_sets_ignore_case", c_internal_char_sets_ignore_case, 4);
  rb_define_module_function(mInternal, "char_sets_range", c_internal_char_sets_range, 4);
  rb_define_module_function(mInternal, "char_sets_named", c_internal_char_sets_named, 4);
  rb_define_module_function(mInternal, "char_sets_word", c_internal_char_sets_word, 4);
  rb_define_module_function(mInternal, "char_sets_prop", c_internal_char_sets_prop, 4);
  rb_define_module_function(mInternal, "tree_rewrites_init", c_internal_tree_rewrites_init, 3);
  rb_define_module_function(mInternal, "class_set_reader_init", c_internal_class_set_reader_init, 4);
  rb_define_module_function(mInternal, "pipeline_duplicate_items", c_internal_pipeline_duplicate_items, 3);
  rb_define_module_function(mInternal, "ir_init", c_internal_ir_init, 1);
  rb_define_module_function(mInternal, "alphabet_of", c_internal_alphabet_of, 6);
  rb_define_module_function(mInternal, "first_bytes_init", c_internal_first_bytes_init, 4);
  rb_define_module_function(mInternal, "lengths_init", c_internal_lengths_init, 2);
  rb_define_module_function(mInternal, "automaton_init", c_internal_automaton_init, 5);
  rb_define_module_function(mInternal, "memo_locations_init", c_internal_memo_locations_init, 1);
  rb_define_module_function(mInternal, "memo_locations_keys", c_internal_memo_locations_keys, 3);
  rb_define_module_function(mInternal, "prefilter_of", c_internal_prefilter_of, 3);
  rb_define_module_function(mInternal, "lower", c_internal_lower, 4);
  rb_define_module_function(mInternal, "program_of", c_internal_program_of, 5);
}
