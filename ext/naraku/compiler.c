#include "naraku_ext.h"

#include <naraku/internal/compiler.h>

#include <stdint.h>  // for UINT32_MAX

// The parts of the compiler translated to C (naraku/internal/compiler.h), on
// the values of the Ruby, for the tests that compare them with the Ruby
// (`Naraku::CompilerC`).

// The limit of the arena of a call.
#define COMPILER_SIZE_LIMIT ((size_t)1 << 30)

typedef nk_error_t (*unary_t)(ink_compiler_t*, ink_code_range_array_t*, ink_code_range_array_t**);
typedef nk_error_t (*binary_t)(
  ink_compiler_t*,
  ink_code_range_array_t*,
  ink_code_range_array_t*,
  ink_code_range_array_t**
);

// A call of a translated function: the compiler, whose arena has the objects
// of the call (released by `with_compiler` also when the Ruby raises), the
// function of `CodeRanges` with one or two sets, and the arguments.
typedef struct {
  ink_compiler_t compiler;
  unary_t unary;
  binary_t binary;
  VALUE args[4];
} call_t;

static VALUE free_compiler(VALUE arg) {
  ink_compiler_free(&((call_t*)arg)->compiler);
  return Qnil;
}

static VALUE with_compiler(VALUE (*body)(VALUE), call_t* call) {
  ink_compiler_init(&call->compiler, COMPILER_SIZE_LIMIT);
  return rb_ensure(body, (VALUE)call, free_compiler, (VALUE)call);
}

// Raises the error of a translated function: `Naraku::Compiler::PatternError`
// with the span for an error of the pattern, `Naraku::Error` for another.
NORETURN(static void raise_compiler_error(ink_compiler_t* compiler, nk_error_t err));

static void raise_compiler_error(ink_compiler_t* compiler, nk_error_t err) {
  if (nk_error_category(err) != NK_ERROR_CATEGORY_PATTERN) {
    naraku_raise_error(err);
  }
  VALUE compiler_class = rb_const_get(rb_mNaraku, rb_intern("Compiler"));
  VALUE klass = rb_const_get(compiler_class, rb_intern("PatternError"));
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

// Code ranges (an Array of `[first, last]`).

static ink_code_range_array_t* ranges_from_ruby(ink_compiler_t* compiler, VALUE ary) {
  Check_Type(ary, T_ARRAY);
  ink_code_range_array_t* ranges;
  check(compiler, ink_code_range_array_new(compiler, &ranges));
  for (long i = 0; i < RARRAY_LEN(ary); i++) {
    VALUE pair = rb_ary_entry(ary, i);
    Check_Type(pair, T_ARRAY);
    if (RARRAY_LEN(pair) != 2) {
      rb_raise(rb_eArgError, "a code range is [first, last]");
    }
    ink_code_range_t range = {code_from_ruby(rb_ary_entry(pair, 0)), code_from_ruby(rb_ary_entry(pair, 1))};
    check(compiler, ink_code_range_array_push(compiler, ranges, range));
  }
  return ranges;
}

static VALUE ranges_to_ruby(const ink_code_range_array_t* ranges) {
  VALUE ary = rb_ary_new_capa((long)ranges->len);
  for (size_t i = 0; i < ranges->len; i++) {
    rb_ary_push(ary, rb_assoc_new(UINT2NUM(ranges->items[i].first), UINT2NUM(ranges->items[i].last)));
  }
  return ary;
}

static ink_u32_array_t* codes_from_ruby(ink_compiler_t* compiler, VALUE ary) {
  Check_Type(ary, T_ARRAY);
  ink_u32_array_t* codes;
  check(compiler, ink_u32_array_new(compiler, &codes));
  for (long i = 0; i < RARRAY_LEN(ary); i++) {
    check(compiler, ink_u32_array_push(compiler, codes, code_from_ruby(rb_ary_entry(ary, i))));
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

// The operations of `CodeRanges` with one or two sets.

static VALUE unary_body(VALUE arg) {
  call_t* call = (call_t*)arg;
  ink_code_range_array_t* a = ranges_from_ruby(&call->compiler, call->args[0]);
  ink_code_range_array_t* result;
  check(&call->compiler, call->unary(&call->compiler, a, &result));
  return ranges_to_ruby(result);
}

static VALUE binary_body(VALUE arg) {
  call_t* call = (call_t*)arg;
  ink_code_range_array_t* a = ranges_from_ruby(&call->compiler, call->args[0]);
  ink_code_range_array_t* b = ranges_from_ruby(&call->compiler, call->args[1]);
  ink_code_range_array_t* result;
  check(&call->compiler, call->binary(&call->compiler, a, b, &result));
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

static VALUE compiler_c_s_normalize(VALUE self, VALUE ranges) {
  return unary(ink_code_ranges_normalize, ranges);
}

static VALUE compiler_c_s_complement(VALUE self, VALUE a) {
  return unary(ink_code_ranges_complement, a);
}

static VALUE compiler_c_s_union(VALUE self, VALUE a, VALUE b) {
  return binary(ink_code_ranges_union, a, b);
}

static VALUE compiler_c_s_intersection(VALUE self, VALUE a, VALUE b) {
  return binary(ink_code_ranges_intersection, a, b);
}

static VALUE compiler_c_s_difference(VALUE self, VALUE a, VALUE b) {
  return binary(ink_code_ranges_difference, a, b);
}

static VALUE include_body(VALUE arg) {
  call_t* call = (call_t*)arg;
  ink_code_range_array_t* a = ranges_from_ruby(&call->compiler, call->args[0]);
  return NK_RBOOL(ink_code_ranges_include(a, code_from_ruby(call->args[1])));
}

static VALUE compiler_c_s_include_p(VALUE self, VALUE a, VALUE code) {
  call_t call = {.args = {a, code}};
  return with_compiler(include_body, &call);
}

// `ClassSet` of the nodes and the keys that `ClassSet::Reader` makes.

static VALUE member(VALUE obj, const char* name) {
  return rb_funcall(obj, rb_intern(name), 0);
}

static ink_class_set_kind_t kind_from_ruby(VALUE symbol) {
  static const char* const names[] = {
    "ranges",
    "strings",
    "union",
    "intersection",
    "difference",
    "symmetric_difference",
    "complement",
  };
  Check_Type(symbol, T_SYMBOL);
  for (size_t i = 0; i < sizeof(names) / sizeof(names[0]); i++) {
    if (SYM2ID(symbol) == rb_intern(names[i])) {
      return (ink_class_set_kind_t)i;
    }
  }
  rb_raise(rb_eArgError, "an unknown kind of a node of a class set");
}

static VALUE class_set_body(VALUE arg) {
  call_t* call = (call_t*)arg;
  ink_compiler_t* compiler = &call->compiler;
  VALUE nodes_ary = call->args[0];
  VALUE keys_ary = call->args[1];
  VALUE fold_classes_ary = call->args[2];
  Check_Type(nodes_ary, T_ARRAY);
  Check_Type(keys_ary, T_ARRAY);
  Check_Type(fold_classes_ary, T_ARRAY);

  ink_class_set_node_array_t* nodes;
  check(compiler, ink_class_set_node_array_new(compiler, &nodes));
  for (long i = 0; i < RARRAY_LEN(nodes_ary); i++) {
    VALUE node = rb_ary_entry(nodes_ary, i);
    VALUE keys = member(node, "keys");
    Check_Type(keys, T_ARRAY);
    ink_usize_array_t* key_indices;
    check(compiler, ink_usize_array_new(compiler, &key_indices));
    for (long k = 0; k < RARRAY_LEN(keys); k++) {
      check(compiler, ink_usize_array_push(compiler, key_indices, size_from_ruby(rb_ary_entry(keys, k))));
    }
    ink_class_set_node_t item = {
      .kind = kind_from_ruby(member(node, "kind")),
      .subtree_end = size_from_ruby(member(node, "subtree_end")),
      .ranges = ranges_from_ruby(compiler, member(node, "ranges")),
      .keys = key_indices,
      .span_offset = size_from_ruby(member(node, "span_offset")),
      .span_length = size_from_ruby(member(node, "span_length")),
    };
    check(compiler, ink_class_set_node_array_push(compiler, nodes, item));
  }

  ink_class_set_key_array_t* keys;
  check(compiler, ink_class_set_key_array_new(compiler, &keys));
  for (long i = 0; i < RARRAY_LEN(keys_ary); i++) {
    VALUE key = rb_ary_entry(keys_ary, i);
    ink_class_set_key_t item = {
      .codes = codes_from_ruby(compiler, member(key, "codes")),
      .chars = codes_from_ruby(compiler, member(key, "chars")),
    };
    check(compiler, ink_class_set_key_array_push(compiler, keys, item));
  }

  ink_u32_array_array_t* fold_classes;
  check(compiler, ink_u32_array_array_new(compiler, &fold_classes));
  for (long i = 0; i < RARRAY_LEN(fold_classes_ary); i++) {
    ink_u32_array_t* codes = codes_from_ruby(compiler, rb_ary_entry(fold_classes_ary, i));
    check(compiler, ink_u32_array_array_push(compiler, fold_classes, codes));
  }

  ink_class_set_t set;
  check(compiler, ink_class_set_init(compiler, &set, nodes, keys, fold_classes, RTEST(call->args[3])));
  VALUE sequences = rb_ary_new_capa((long)set.sequences->len);
  for (size_t i = 0; i < set.sequences->len; i++) {
    rb_ary_push(sequences, codes_to_ruby(set.sequences->items[i]));
  }
  return rb_assoc_new(ranges_to_ruby(set.singles), sequences);
}

// `[singles, sequences]` of the class set of `nodes` (`ClassSet::Node`),
// `keys` (`ClassSet::Key`) and `fold_classes`, under `i` if `ignore_case`.
static VALUE compiler_c_s_class_set(VALUE self, VALUE nodes, VALUE keys, VALUE fold_classes, VALUE ignore_case) {
  call_t call = {.args = {nodes, keys, fold_classes, ignore_case}};
  return with_compiler(class_set_body, &call);
}

// `CaseFolds` of an encoding.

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

// The tables of a case folding and a charset, as the Ruby gives them (a Hash
// and a Set as their entries in order), and the codes that fold to each of
// `queries`.
static VALUE case_folds_tables(
  ink_compiler_t* compiler,
  ink_case_folds_t* folds,
  nk_case_fold_t case_fold,
  nk_charset_mode_t mode,
  VALUE queries,
  void** tables
) {
  ink_u32_array_array_t* simple_classes;
  ink_u32_to_u32_array_map_t* multi_folds;
  ink_u32_set_t* folded_from_others;
  ink_u32_array_array_t* classes;
  check(compiler, ink_case_folds_simple_classes(compiler, folds, case_fold, mode, &simple_classes));
  check(compiler, ink_case_folds_multi_folds(compiler, folds, case_fold, mode, &multi_folds));
  check(compiler, ink_case_folds_folded_from_others(compiler, folds, case_fold, mode, &folded_from_others));
  check(compiler, ink_case_folds_classes(compiler, folds, case_fold, mode, &classes));
  tables[0] = simple_classes;
  tables[1] = multi_folds;
  tables[2] = folded_from_others;
  tables[3] = classes;
  if (NIL_P(queries)) {
    return Qnil;
  }

  VALUE multi_folds_ary = rb_ary_new_capa((long)multi_folds->len);
  for (size_t i = 0; i < multi_folds->len; i++) {
    VALUE code = UINT2NUM(multi_folds->entries[i].key);
    rb_ary_push(multi_folds_ary, rb_assoc_new(code, codes_to_ruby(multi_folds->entries[i].value)));
  }
  VALUE folded_from_others_ary = rb_ary_new_capa((long)folded_from_others->len);
  for (size_t i = 0; i < folded_from_others->len; i++) {
    rb_ary_push(folded_from_others_ary, UINT2NUM(folded_from_others->entries[i]));
  }
  VALUE folding_to = rb_ary_new_capa(RARRAY_LEN(queries));
  for (long i = 0; i < RARRAY_LEN(queries); i++) {
    ink_u32_array_t* folded = codes_from_ruby(compiler, rb_ary_entry(queries, i));
    ink_u32_array_t* codes;
    check(compiler, ink_case_folds_folding_to(compiler, folds, folded, case_fold, mode, &codes));
    rb_ary_push(folding_to, codes_to_ruby(codes));
  }
  VALUE values[] = {
    code_lists_to_ruby(simple_classes),
    multi_folds_ary,
    folded_from_others_ary,
    code_lists_to_ruby(classes),
    folding_to,
  };
  return rb_ary_new_from_values((long)(sizeof(values) / sizeof(values[0])), values);
}

static VALUE case_folds_body(VALUE arg) {
  call_t* call = (call_t*)arg;
  ink_compiler_t* compiler = &call->compiler;
  VALUE keys = call->args[1];
  VALUE queries = call->args[2];
  Check_Type(keys, T_ARRAY);
  Check_Type(queries, T_ARRAY);

  ink_case_folds_t folds;
  check(compiler, ink_case_folds_init(compiler, &folds, naraku_encoding_get(call->args[0])));
  // The tables of each key (four), made at the first time and kept.
  long count = RARRAY_LEN(keys);
  void* room;
  check(compiler, ink_compiler_alloc(compiler, (size_t)(count > 0 ? count : 1) * 4 * sizeof(void*), &room));
  void** tables = room;
  VALUE results = rb_ary_new_capa(count);
  bool cached = true;
  for (int pass = 0; pass < 2; pass++) {
    for (long i = 0; i < count; i++) {
      VALUE key = rb_ary_entry(keys, i);
      Check_Type(key, T_ARRAY);
      nk_case_fold_t case_fold = naraku_case_fold_get(rb_ary_entry(key, 0));
      nk_charset_mode_t mode = charset_mode_from_ruby(rb_ary_entry(key, 1));
      void* again[4];
      void** out = pass == 0 ? &tables[i * 4] : again;
      VALUE result = case_folds_tables(compiler, &folds, case_fold, mode, pass == 0 ? queries : Qnil, out);
      if (pass == 0) {
        rb_ary_push(results, result);
        continue;
      }
      for (int t = 0; t < 4; t++) {
        cached = cached && again[t] == tables[i * 4 + t];
      }
    }
  }
  return rb_assoc_new(results, NK_RBOOL(cached));
}

// `[[[simple_classes, multi_folds, folded_from_others, classes, folding_to],
// ...], cached]` of `CaseFolds` of `enc` for each of `keys`, `[case_fold,
// mode]` (`CaseFold#to_ext` and the value of the charset mode), where
// `folding_to` are the codes that fold to each of `queries`, and `cached` is
// whether the tables of the keys are the same when they are asked again.
static VALUE compiler_c_s_case_folds(VALUE self, VALUE enc, VALUE keys, VALUE queries) {
  call_t call = {.args = {enc, keys, queries}};
  return with_compiler(case_folds_body, &call);
}

// `Names` of an encoding.

static ink_u8_array_t* bytes_from_ruby(ink_compiler_t* compiler, VALUE str) {
  StringValue(str);
  ink_u8_array_t* bytes;
  check(compiler, ink_u8_array_new(compiler, &bytes));
  for (long i = 0; i < RSTRING_LEN(str); i++) {
    check(compiler, ink_u8_array_push(compiler, bytes, (uint8_t)RSTRING_PTR(str)[i]));
  }
  return bytes;
}

static VALUE names_body(VALUE arg) {
  call_t* call = (call_t*)arg;
  ink_compiler_t* compiler = &call->compiler;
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
  ink_u8_array_t* name = bytes_from_ruby(compiler, rb_ary_entry(query, 0));
  size_t name_offset = size_from_ruby(rb_ary_entry(query, 1));
  size_t name_length = size_from_ruby(rb_ary_entry(query, 2));
  nk_charset_mode_t mode = charset_mode_from_ruby(rb_ary_entry(query, 3));
  if (is_prop) {
    bool class_sets = RTEST(rb_ary_entry(query, 4));
    bool string_escapes = RTEST(rb_ary_entry(query, 5));
    ink_encoding_prop_name_t prop;
    check(
      compiler,
      ink_names_prop(compiler, &names, name, name_offset, name_length, mode, class_sets, string_escapes, &prop)
    );
    VALUE kind = ID2SYM(rb_intern(prop.kind == NK_PROP_NAME_CHAR ? "char" : "string"));
    return rb_assoc_new(kind, UINT2NUM(prop.number));
  }
  bool string_escapes = RTEST(rb_ary_entry(query, 4));
  if (method == rb_intern("char_name")) {
    ink_encoding_char_name_t char_name;
    check(
      compiler,
      ink_names_char_name(compiler, &names, name, name_offset, name_length, mode, string_escapes, &char_name)
    );
    VALUE kind = ID2SYM(rb_intern(char_name.kind == NK_CHAR_NAME_CHAR ? "char" : "sequence"));
    return rb_assoc_new(kind, codes_to_ruby(char_name.codes));
  }
  if (method != rb_intern("range_end")) {
    rb_raise(rb_eArgError, "an unknown method of the names: %" PRIsVALUE, call->args[1]);
  }
  uint32_t code;
  check(compiler, ink_names_range_end(compiler, &names, name, name_offset, name_length, mode, string_escapes, &code));
  return UINT2NUM(code);
}

// The result of the method `method` (`:prop`, `:char_name` or `:range_end`)
// of `Names` of `enc` for `query` (with the value of the charset mode):
// `[name, name_offset, name_length, mode, class_sets, string_escapes]` of a
// name of `\p{...}`, or `[name, name_offset, name_length, mode,
// string_escapes]` of a name of `\N{...}`.
static VALUE compiler_c_s_names(VALUE self, VALUE enc, VALUE method, VALUE query) {
  Check_Type(method, T_SYMBOL);
  call_t call = {.args = {enc, method, query}};
  return with_compiler(names_body, &call);
}

// `Tree` and `Nullable`.

static nk_node_type_t node_type_from_ruby(VALUE symbol) {
  // The types from `NK_NODE_TYPE_LITERAL`, in their order.
  static const char* const names[] = {
    "literal", "char_class",  "char_type", "char_prop", "char_name",  "dot",     "newline", "grapheme_cluster",
    "keep",    "back_ref",    "call",      "assertion", "quantifier", "capture", "group",   "atomic",
    "absence", "conditional", "concat",    "alt",
  };
  Check_Type(symbol, T_SYMBOL);
  for (size_t i = 0; i < sizeof(names) / sizeof(names[0]); i++) {
    if (SYM2ID(symbol) == rb_intern(names[i])) {
      return (nk_node_type_t)(NK_NODE_TYPE_LITERAL + i);
    }
  }
  rb_raise(rb_eArgError, "an unknown type of a node of the tree");
}

static void tree_from_ruby(ink_compiler_t* compiler, VALUE nodes_ary, ink_tree_t* tree) {
  Check_Type(nodes_ary, T_ARRAY);
  ink_tree_node_array_t* nodes;
  check(compiler, ink_tree_node_array_new(compiler, &nodes));
  for (long i = 0; i < RARRAY_LEN(nodes_ary); i++) {
    VALUE node = rb_ary_entry(nodes_ary, i);
    ink_tree_node_t item = {
      .type = node_type_from_ruby(member(node, "type")),
      .subtree_end = size_from_ruby(member(node, "subtree_end")),
      .buf_length = size_from_ruby(member(node, "buf_length")),
      .lower_bound = code_from_ruby(member(node, "lower_bound")),
      .capture_num = code_from_ruby(member(node, "capture_num")),
      .capture_nums = codes_from_ruby(compiler, member(node, "capture_nums")),
    };
    check(compiler, ink_tree_node_array_push(compiler, nodes, item));
  }
  check(compiler, ink_tree_init(compiler, tree, nodes));
}

static VALUE sizes_to_ruby(const ink_usize_array_t* sizes) {
  VALUE ary = rb_ary_new_capa((long)sizes->len);
  for (size_t i = 0; i < sizes->len; i++) {
    rb_ary_push(ary, SIZET2NUM(sizes->items[i]));
  }
  return ary;
}

static VALUE nullable_body(VALUE arg) {
  call_t* call = (call_t*)arg;
  ink_compiler_t* compiler = &call->compiler;
  ink_tree_t tree;
  tree_from_ruby(compiler, call->args[0], &tree);
  ink_nullable_t nullable;
  check(compiler, ink_nullable_init(compiler, &nullable, &tree));
  VALUE nodes = rb_ary_new_capa((long)tree.nodes->len);
  for (size_t i = 0; i < tree.nodes->len; i++) {
    rb_ary_push(nodes, ink_nullable_nullable(&nullable, i) ? Qtrue : Qfalse);
  }
  return rb_assoc_new(sizes_to_ruby(tree.groups), nodes);
}

// `[groups, nullable]` of the tree of `nodes` (`Tree::Node`): the indices of
// the groups (`Tree#groups`), and whether each node may match the empty
// string (`Nullable#nullable?`).
static VALUE compiler_c_s_nullable(VALUE self, VALUE nodes) {
  call_t call = {.args = {nodes}};
  return with_compiler(nullable_body, &call);
}

void Init_naraku_compiler(void) {
  /* :nodoc: */
  VALUE module = rb_define_module_under(rb_mNaraku, "CompilerC");
  rb_define_singleton_method(module, "normalize", compiler_c_s_normalize, 1);
  rb_define_singleton_method(module, "union", compiler_c_s_union, 2);
  rb_define_singleton_method(module, "complement", compiler_c_s_complement, 1);
  rb_define_singleton_method(module, "intersection", compiler_c_s_intersection, 2);
  rb_define_singleton_method(module, "difference", compiler_c_s_difference, 2);
  rb_define_singleton_method(module, "include?", compiler_c_s_include_p, 2);
  rb_define_singleton_method(module, "class_set", compiler_c_s_class_set, 4);
  rb_define_singleton_method(module, "case_folds", compiler_c_s_case_folds, 3);
  rb_define_singleton_method(module, "names", compiler_c_s_names, 3);
  rb_define_singleton_method(module, "nullable", compiler_c_s_nullable, 1);
}
