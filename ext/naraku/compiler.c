#include "naraku_ext.h"

#include <naraku/internal/compile.h>
#include <naraku/internal/compiler.h>

#include <stdint.h>  // for UINT32_MAX, UINT64_MAX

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

// The kinds of the nodes of a class set, in the order of
// `ink_class_set_kind_t`.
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

static VALUE bytes_to_ruby(const ink_u8_array_t* bytes) {
  return rb_str_new((const char*)bytes->items, (long)bytes->len);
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

// The names of the values of the enums of the tree, in their order: the types
// of the nodes from `NK_NODE_TYPE_LITERAL`, the types of the assertions, the
// charset modes, the kinds of the quantifiers, the types of the expressions
// of the classes, the character types and the POSIX brackets.
static const char* const node_type_names[] = {
  "literal", "char_class",  "char_type", "char_prop", "char_name",  "dot",     "newline", "grapheme_cluster",
  "keep",    "back_ref",    "call",      "assertion", "quantifier", "capture", "group",   "atomic",
  "absence", "conditional", "concat",    "alt",
};
static const char* const assertion_type_names[] = {
  "begin_of_line",
  "end_of_line",
  "begin_of_string",
  "end_of_string_strict",
  "end_of_string_loose",
  "begin_of_matching",
  "word_boundary",
  "non_word_boundary",
  "grapheme_boundary",
  "non_grapheme_boundary",
  "positive_lookahead",
  "negative_lookahead",
  "positive_lookbehind",
  "negative_lookbehind",
};
static const char* const charset_mode_names[] = {"compat", "consistent"};
static const char* const quantifier_type_names[] = {"greedy", "reluctant", "possessive"};
static const char* const class_expr_type_names[] = {
  "code",
  "range",
  "char_type",
  "posix_class",
  "char_prop",
  "char_name",
  "string",
  "union",
  "intersection",
  "difference",
  "symmetric_difference",
  "complement",
};
static const char* const char_type_names[] = {"word", "digit", "space", "hex_digit"};
static const char* const posix_class_names[] = {
  "alnum",
  "alpha",
  "blank",
  "cntrl",
  "digit",
  "graph",
  "lower",
  "print",
  "punct",
  "space",
  "upper",
  "xdigit",
  "ascii",
  "word",
};

#define NAMES_LEN(names) (sizeof(names) / sizeof((names)[0]))

// The index of `symbol` in `names` (of `len` names), the value of an enum of
// C whose constants are in their order from 0.
static int symbol_index(VALUE symbol, const char* const* names, size_t len, const char* what) {
  Check_Type(symbol, T_SYMBOL);
  for (size_t i = 0; i < len; i++) {
    if (SYM2ID(symbol) == rb_intern(names[i])) {
      return (int)i;
    }
  }
  rb_raise(rb_eArgError, "an unknown %s: %" PRIsVALUE, what, symbol);
}

// The Symbol of the value `value` of an enum of C whose constants are in the
// order of `names` (of `len` names) from 0.
static VALUE name_symbol(const char* const* names, size_t len, int value) {
  if (value < 0 || (size_t)value >= len) {
    rb_raise(rb_eArgError, "an unknown value of an enum: %d", value);
  }
  return ID2SYM(rb_intern(names[value]));
}

static nk_node_type_t node_type_from_ruby(VALUE symbol) {
  int index = symbol_index(symbol, node_type_names, NAMES_LEN(node_type_names), "type of a node");
  return (nk_node_type_t)(NK_NODE_TYPE_LITERAL + index);
}

static nk_assertion_type_t assertion_type_from_ruby(VALUE symbol) {
  int index = symbol_index(symbol, assertion_type_names, NAMES_LEN(assertion_type_names), "type of an assertion");
  return (nk_assertion_type_t)index;
}

static nk_charset_mode_t charset_mode_from_symbol(VALUE symbol) {
  return (nk_charset_mode_t)symbol_index(symbol, charset_mode_names, NAMES_LEN(charset_mode_names), "charset mode");
}

static nk_quantifier_type_t quantifier_type_from_ruby(VALUE symbol) {
  int index = symbol_index(symbol, quantifier_type_names, NAMES_LEN(quantifier_type_names), "quantifier type");
  return (nk_quantifier_type_t)index;
}

static nk_class_expr_type_t class_expr_type_from_ruby(VALUE symbol) {
  int index = symbol_index(symbol, class_expr_type_names, NAMES_LEN(class_expr_type_names), "class expression");
  return (nk_class_expr_type_t)index;
}

static nk_char_type_t char_type_from_ruby(VALUE symbol) {
  return (nk_char_type_t)symbol_index(symbol, char_type_names, NAMES_LEN(char_type_names), "character type");
}

static nk_posix_char_class_t posix_class_from_ruby(VALUE symbol) {
  return (nk_posix_char_class_t)symbol_index(symbol, posix_class_names, NAMES_LEN(posix_class_names), "POSIX bracket");
}

// The tree of a `Tree` of the Ruby: its nodes (`Tree::Node`) and the
// expressions of its classes (`Tree::ClassExpr`).
static void tree_from_ruby(ink_compiler_t* compiler, VALUE tree_obj, ink_tree_t* tree) {
  VALUE nodes_ary = member(tree_obj, "nodes");
  VALUE exprs_ary = member(tree_obj, "exprs");
  Check_Type(nodes_ary, T_ARRAY);
  Check_Type(exprs_ary, T_ARRAY);
  ink_tree_node_array_t* nodes;
  check(compiler, ink_tree_node_array_new(compiler, &nodes));
  for (long i = 0; i < RARRAY_LEN(nodes_ary); i++) {
    VALUE node = rb_ary_entry(nodes_ary, i);
    ink_tree_node_t item = {
      .type = node_type_from_ruby(member(node, "type")),
      .subtree_end = size_from_ruby(member(node, "subtree_end")),
      .buf = bytes_from_ruby(compiler, member(node, "buf")),
      .lower_bound = code_from_ruby(member(node, "lower_bound")),
      .capture_num = code_from_ruby(member(node, "capture_num")),
      .capture_nums = codes_from_ruby(compiler, member(node, "capture_nums")),
      .has_empty_string = RTEST(member(node, "has_empty_string")),
      .has_depth = RTEST(member(node, "has_depth")),
      .upper_bound = NIL_P(member(node, "upper_bound")) ? UINT64_MAX : code_from_ruby(member(node, "upper_bound")),
      .assertion_type = assertion_type_from_ruby(member(node, "assertion_type")),
      .expr = size_from_ruby(member(node, "expr")),
      .is_ignore_case = RTEST(member(node, "is_ignore_case")),
      .case_fold = naraku_case_fold_get(member(member(node, "case_fold"), "to_ext")),
      .charset_mode = charset_mode_from_symbol(member(node, "charset_mode")),
      .string_escapes = RTEST(member(node, "string_escapes")),
      .class_sets = RTEST(member(node, "class_sets")),
      .allows_newline = RTEST(member(node, "allows_newline")),
      .quantifier_type = quantifier_type_from_ruby(member(node, "quantifier_type")),
      .is_ascii_only = RTEST(member(node, "is_ascii_only")),
      .depth = NUM2INT(member(node, "depth")),
      .span_offset = size_from_ruby(member(node, "span_offset")),
      .span_length = size_from_ruby(member(node, "span_length")),
    };
    check(compiler, ink_tree_node_array_push(compiler, nodes, item));
  }
  ink_tree_class_expr_array_t* exprs;
  check(compiler, ink_tree_class_expr_array_new(compiler, &exprs));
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
      .name = bytes_from_ruby(compiler, member(expr, "name")),
      .name_offset = size_from_ruby(member(expr, "name_offset")),
      .name_length = size_from_ruby(member(expr, "name_length")),
      .span_offset = size_from_ruby(member(expr, "span_offset")),
      .span_length = size_from_ruby(member(expr, "span_length")),
    };
    check(compiler, ink_tree_class_expr_array_push(compiler, exprs, item));
  }
  check(compiler, ink_tree_init(compiler, tree, nodes, exprs));
}

static VALUE optional_code_to_ruby(uint64_t code) {
  return code == UINT64_MAX ? Qnil : UINT2NUM((uint32_t)code);
}

// `[nodes, exprs]` of a tree, each node and each expression an Array of its
// fields in the order of the members of `Tree::Node` and `Tree::ClassExpr`
// (a case folding as `CaseFold#to_ext`).
static VALUE tree_to_ruby(const ink_tree_t* tree) {
  VALUE nodes = rb_ary_new_capa((long)tree->nodes->len);
  for (size_t i = 0; i < tree->nodes->len; i++) {
    const ink_tree_node_t* node = &tree->nodes->items[i];
    VALUE fields[] = {
      name_symbol(node_type_names, NAMES_LEN(node_type_names), (int)node->type - NK_NODE_TYPE_LITERAL),
      SIZET2NUM(node->subtree_end),
      bytes_to_ruby(node->buf),
      UINT2NUM(node->lower_bound),
      UINT2NUM(node->capture_num),
      codes_to_ruby(node->capture_nums),
      NK_RBOOL(node->has_empty_string),
      NK_RBOOL(node->has_depth),
      optional_code_to_ruby(node->upper_bound),
      name_symbol(assertion_type_names, NAMES_LEN(assertion_type_names), (int)node->assertion_type),
      SIZET2NUM(node->expr),
      NK_RBOOL(node->is_ignore_case),
      rb_assoc_new(INT2FIX(node->case_fold.mode), INT2FIX(node->case_fold.locale)),
      name_symbol(charset_mode_names, NAMES_LEN(charset_mode_names), (int)node->charset_mode),
      NK_RBOOL(node->string_escapes),
      NK_RBOOL(node->class_sets),
      NK_RBOOL(node->allows_newline),
      name_symbol(quantifier_type_names, NAMES_LEN(quantifier_type_names), (int)node->quantifier_type),
      NK_RBOOL(node->is_ascii_only),
      INT2NUM(node->depth),
      SIZET2NUM(node->span_offset),
      SIZET2NUM(node->span_length),
    };
    rb_ary_push(nodes, rb_ary_new_from_values((long)NAMES_LEN(fields), fields));
  }
  VALUE exprs = rb_ary_new_capa((long)tree->exprs->len);
  for (size_t i = 0; i < tree->exprs->len; i++) {
    const ink_tree_class_expr_t* expr = &tree->exprs->items[i];
    VALUE fields[] = {
      name_symbol(class_expr_type_names, NAMES_LEN(class_expr_type_names), (int)expr->type),
      SIZET2NUM(expr->subtree_end),
      UINT2NUM(expr->code),
      NK_RBOOL(expr->is_positive),
      NK_RBOOL(expr->is_ascii_only),
      name_symbol(char_type_names, NAMES_LEN(char_type_names), (int)expr->char_type),
      name_symbol(posix_class_names, NAMES_LEN(posix_class_names), (int)expr->posix_class),
      bytes_to_ruby(expr->name),
      SIZET2NUM(expr->name_offset),
      SIZET2NUM(expr->name_length),
      SIZET2NUM(expr->span_offset),
      SIZET2NUM(expr->span_length),
    };
    rb_ary_push(exprs, rb_ary_new_from_values((long)NAMES_LEN(fields), fields));
  }
  return rb_assoc_new(nodes, exprs);
}

// A call on the tree of the parser of C: the call, and the parser and its
// tree.
typedef struct {
  call_t call;
  const nk_parser_t* parser;
  const nk_node_t* root;
} parsed_call_t;

static VALUE tree_of_body(VALUE arg) {
  parsed_call_t* parsed = (parsed_call_t*)arg;
  ink_compiler_t* compiler = &parsed->call.compiler;
  ink_tree_t* tree;
  check(compiler, ink_tree_of(compiler, parsed->parser, parsed->root, &tree));
  return tree_to_ruby(tree);
}

static VALUE tree_of_parsed(const nk_parser_t* parser, const nk_node_t* root, VALUE arg) {
  (void)arg;
  parsed_call_t parsed = {.parser = parser, .root = root};
  return with_compiler(tree_of_body, &parsed.call);
}

// `[nodes, exprs]` of the tree of the compiler (`Tree.of` in C,
// `ink_tree_of`) of the pattern of `parser` (a `Naraku::Parser` not parsed
// yet), which it parses in C: each node and each expression as an Array of
// its fields (see `tree_to_ruby`).
static VALUE compiler_c_s_tree_of(VALUE self, VALUE parser) {
  return naraku_parser_with_c_tree(parser, tree_of_parsed, Qnil);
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

// `[groups, nullable]` of `tree` (`Tree`): the indices of the groups
// (`Tree#groups`), and whether each node may match the empty string
// (`Nullable#nullable?`).
static VALUE compiler_c_s_nullable(VALUE self, VALUE tree) {
  call_t call = {.args = {tree}};
  return with_compiler(nullable_body, &call);
}

static VALUE inlined_calls_body(VALUE arg) {
  call_t* call = (call_t*)arg;
  ink_compiler_t* compiler = &call->compiler;
  ink_tree_t tree;
  tree_from_ruby(compiler, call->args[0], &tree);
  ink_inlined_calls_t inlined_calls;
  ink_inlined_calls_init(&inlined_calls, &tree);
  ink_bool_array_t* inlined;
  check(compiler, ink_inlined_calls_find(compiler, &inlined_calls, &inlined));
  return bools_to_ruby(inlined);
}

static VALUE recursion_body(VALUE arg) {
  call_t* call = (call_t*)arg;
  ink_compiler_t* compiler = &call->compiler;
  ink_tree_t tree;
  tree_from_ruby(compiler, call->args[0], &tree);
  ink_nullable_t nullable;
  check(compiler, ink_nullable_init(compiler, &nullable, &tree));
  ink_recursion_at_same_position_t recursion;
  check(compiler, ink_recursion_at_same_position_init(compiler, &recursion, &tree, &nullable));
  size_t found;
  check(compiler, ink_recursion_at_same_position_find(compiler, &recursion, &found));
  return found == SIZE_MAX ? Qnil : SIZET2NUM(found);
}

// The index of the first call of a recursion at the same position in `tree`
// (`Tree`), or nil (`RecursionAtSamePosition#find`).
static VALUE compiler_c_s_recursion_at_same_position(VALUE self, VALUE tree) {
  call_t call = {.args = {tree}};
  return with_compiler(recursion_body, &call);
}

// Whether each node of `tree` (`Tree`) is a call to expand
// (`InlinedCalls#find`).
static VALUE compiler_c_s_inlined_calls(VALUE self, VALUE tree) {
  call_t call = {.args = {tree}};
  return with_compiler(inlined_calls_body, &call);
}

// `TreeRewrites`.

static VALUE tree_rewrites_body(VALUE arg) {
  call_t* call = (call_t*)arg;
  ink_compiler_t* compiler = &call->compiler;
  const nk_encoding_t* enc = naraku_encoding_get(call->args[0]);
  ink_tree_t tree;
  tree_from_ruby(compiler, call->args[1], &tree);
  ink_names_t names;
  ink_names_init(&names, enc);
  ink_case_folds_t folds;
  check(compiler, ink_case_folds_init(compiler, &folds, enc));
  ink_char_sets_t char_sets;
  check(compiler, ink_char_sets_init(compiler, &char_sets, enc, &names, &folds));
  ink_nullable_t nullable;
  check(compiler, ink_nullable_init(compiler, &nullable, &tree));
  ink_tree_rewrites_t rewrites;
  ink_tree_rewrites_init(&rewrites, &tree, enc, &char_sets, &nullable);
  VALUE result = rb_ary_new_capa((long)tree.nodes->len);
  for (size_t i = 0; i < tree.nodes->len; i++) {
    nk_node_type_t type = tree.nodes->items[i].type;
    ink_code_range_array_t* set;
    check(compiler, ink_tree_rewrites_one_char_set(compiler, &rewrites, i, &set));
    VALUE peek = Qnil;
    if (type == NK_NODE_TYPE_ASSERTION) {
      ink_u8_array_t* table;
      check(compiler, ink_tree_rewrites_byte_peek(compiler, &rewrites, i, &table));
      peek = table ? bytes_to_ruby(table) : Qnil;
    }
    VALUE nested = Qnil;
    if (type == NK_NODE_TYPE_QUANTIFIER) {
      ink_tree_rewrites_repetition_t repetition;
      check(compiler, ink_tree_rewrites_reduce_nested(compiler, &rewrites, i, &repetition));
      nested = rb_assoc_new(SIZET2NUM(repetition.node), UINT2NUM(repetition.min));
    }
    bool keep;
    check(compiler, ink_tree_keep_reachable(compiler, &tree, i, &keep));
    VALUE sets_groups = NK_RBOOL(ink_tree_sets_groups(&tree, i));
    VALUE values[] = {set ? ranges_to_ruby(set) : Qnil, peek, nested, sets_groups, NK_RBOOL(keep)};
    rb_ary_push(result, rb_ary_new_from_values((long)(sizeof(values) / sizeof(values[0])), values));
  }
  return result;
}

// `[one_char_set, byte_peek, reduce_nested, sets_groups?, keep_reachable?]`
// of each node of `tree` (`Tree`) in `enc`, by `TreeRewrites` and `Tree`:
// `byte_peek` of an assertion and `reduce_nested` of a quantifier (nil for
// the other nodes).
static VALUE compiler_c_s_tree_rewrites(VALUE self, VALUE enc, VALUE tree) {
  call_t call = {.args = {enc, tree}};
  return with_compiler(tree_rewrites_body, &call);
}

// `CharSets`.

static VALUE char_sets_body(VALUE arg) {
  call_t* call = (call_t*)arg;
  ink_compiler_t* compiler = &call->compiler;
  const nk_encoding_t* enc = naraku_encoding_get(call->args[0]);
  ink_tree_t tree;
  tree_from_ruby(compiler, call->args[1], &tree);
  ID method = SYM2ID(call->args[2]);
  VALUE args = call->args[3];
  Check_Type(args, T_ARRAY);
  ink_names_t names;
  ink_names_init(&names, enc);
  ink_case_folds_t folds;
  check(compiler, ink_case_folds_init(compiler, &folds, enc));
  ink_char_sets_t char_sets;
  check(compiler, ink_char_sets_init(compiler, &char_sets, enc, &names, &folds));
  ink_code_range_array_t* ranges;
  if (method == rb_intern("strings")) {
    size_t i = size_from_ruby(rb_ary_entry(args, 0));
    ink_u32_array_array_t* strings;
    check(compiler, ink_char_sets_strings(compiler, &char_sets, &tree, i, &strings));
    return code_lists_to_ruby(strings);
  }
  if (method == rb_intern("check_names")) {
    size_t i = size_from_ruby(rb_ary_entry(args, 0));
    check(compiler, ink_char_sets_check_names(compiler, &char_sets, &tree, i, RTEST(rb_ary_entry(args, 1))));
    return Qnil;
  }
  if (method == rb_intern("check_complements")) {
    size_t i = size_from_ruby(rb_ary_entry(args, 0));
    check(compiler, ink_char_sets_check_complements(compiler, &char_sets, &tree, i));
    return Qnil;
  }
  if (method == rb_intern("ignore_case")) {
    size_t i = size_from_ruby(rb_ary_entry(args, 0));
    ink_char_sets_char_set_t set;
    check(compiler, ink_char_sets_ignore_case(compiler, &char_sets, &tree, i, &set));
    return rb_assoc_new(ranges_to_ruby(set.singles), code_lists_to_ruby(set.sequences));
  }
  if (method == rb_intern("of_node")) {
    size_t i = size_from_ruby(rb_ary_entry(args, 0));
    check(compiler, ink_char_sets_of_node(compiler, &char_sets, &tree, i, &ranges));
  } else if (method == rb_intern("range")) {
    size_t e = size_from_ruby(rb_ary_entry(args, 0));
    nk_charset_mode_t mode = charset_mode_from_symbol(rb_ary_entry(args, 1));
    bool string_escapes = RTEST(rb_ary_entry(args, 2));
    check(compiler, ink_char_sets_range(compiler, &char_sets, &tree, e, mode, string_escapes, &ranges));
  } else if (method == rb_intern("named")) {
    size_t e = size_from_ruby(rb_ary_entry(args, 0));
    bool positive = RTEST(rb_ary_entry(args, 1));
    nk_charset_mode_t mode = charset_mode_from_symbol(rb_ary_entry(args, 2));
    check(compiler, ink_char_sets_named(compiler, &char_sets, &tree, e, positive, mode, &ranges));
  } else if (method == rb_intern("word")) {
    nk_charset_mode_t mode = charset_mode_from_symbol(rb_ary_entry(args, 0));
    bool ascii_only = RTEST(rb_ary_entry(args, 1));
    check(compiler, ink_char_sets_word(compiler, &char_sets, mode, ascii_only, &ranges));
  } else if (method == rb_intern("prop")) {
    uint32_t prop = code_from_ruby(rb_ary_entry(args, 0));
    nk_charset_mode_t mode = charset_mode_from_symbol(rb_ary_entry(args, 1));
    check(compiler, ink_char_sets_prop(compiler, &char_sets, prop, mode, &ranges));
  } else {
    rb_raise(rb_eArgError, "an unknown method of the character sets: %" PRIsVALUE, call->args[2]);
  }
  return ranges_to_ruby(ranges);
}

// `ClassSet::Reader`.

static VALUE class_set_reader_body(VALUE arg) {
  call_t* call = (call_t*)arg;
  ink_compiler_t* compiler = &call->compiler;
  const nk_encoding_t* enc = naraku_encoding_get(call->args[0]);
  ink_tree_t tree;
  tree_from_ruby(compiler, call->args[1], &tree);
  size_t i = size_from_ruby(call->args[2]);
  ink_names_t names;
  ink_names_init(&names, enc);
  ink_case_folds_t folds;
  check(compiler, ink_case_folds_init(compiler, &folds, enc));
  ink_char_sets_t char_sets;
  check(compiler, ink_char_sets_init(compiler, &char_sets, enc, &names, &folds));
  ink_class_set_reader_t reader;
  check(compiler, ink_class_set_reader_init(compiler, &reader, &tree, i, enc, &names, &char_sets, &folds));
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

// `[nodes, keys, fold_classes, ignore_case]` of `ClassSet::Reader` of the node
// `i` of `tree` (`Tree`) in `enc`: the nodes as `ClassSet::Node#to_a`, and the
// keys as `ClassSet::Key#to_a`.
static VALUE compiler_c_s_class_set_reader(VALUE self, VALUE enc, VALUE tree, VALUE i) {
  call_t call = {.args = {enc, tree, i}};
  return with_compiler(class_set_reader_body, &call);
}

// The result of the method `method` of `CharSets` of `enc` for `tree`
// (`Tree`) with `args`, the charset modes as Symbols: `[i]` for `:of_node`,
// `:strings`, `:check_complements` and `:ignore_case`, `[i, class_sets]` for
// `:check_names`, `[e, mode,
// string_escapes]` for `:range`, `[e, positive, mode]` for `:named`, `[mode,
// ascii_only]` for `:word`, and `[prop, mode]` for `:prop`.
static VALUE compiler_c_s_char_sets(VALUE self, VALUE enc, VALUE tree, VALUE method, VALUE args) {
  Check_Type(method, T_SYMBOL);
  call_t call = {.args = {enc, tree, method, args}};
  return with_compiler(char_sets_body, &call);
}

// `IR` and `Alphabet`.

// The kinds of the fields of the classes of the operations, the terminators
// and the kinds of the regions of the IR.
typedef enum {
  IR_USIZE,
  IR_OPTIONAL_USIZE,
  IR_U32,
  IR_BOOL,
  IR_ASSERTION,
  IR_BLOCKS,
} ir_field_kind_t;

// A field of a class of a union of the IR (`name` is NULL for a class
// without fields): the class of Ruby, its tag in C, and where the field is in
// the C struct of the union.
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
  VALUE compiler_class = rb_const_get(rb_mNaraku, rb_intern("Compiler"));
  return rb_const_get(compiler_class, rb_intern("IR"));
}

static ink_usize_array_t* sizes_from_ruby(ink_compiler_t* compiler, VALUE ary) {
  Check_Type(ary, T_ARRAY);
  ink_usize_array_t* sizes;
  check(compiler, ink_usize_array_new(compiler, &sizes));
  for (long i = 0; i < RARRAY_LEN(ary); i++) {
    check(compiler, ink_usize_array_push(compiler, sizes, size_from_ruby(rb_ary_entry(ary, i))));
  }
  return sizes;
}

static VALUE optional_size_to_ruby(size_t size) {
  return size == SIZE_MAX ? Qnil : SIZET2NUM(size);
}

static size_t optional_size_from_ruby(VALUE value) {
  return NIL_P(value) ? SIZE_MAX : size_from_ruby(value);
}

// The tag of the class of `obj` in a union of `fields`, whose fields it
// writes into `base` (the struct of the union).
static int union_from_ruby(ink_compiler_t* compiler, VALUE obj, const ir_field_t* fields, size_t len, char* base) {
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
        *(ink_usize_array_t**)field = sizes_from_ruby(compiler, value);
        break;
    }
  }
  if (tag < 0) {
    rb_raise(rb_eArgError, "an unknown class of the IR: %s", klass);
  }
  return tag;
}

// The value of Ruby of the class of `tag` in a union of `fields`, of the
// fields in `base`.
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
  // `new` of a Data takes the values of its members in their order (its
  // `initialize` takes them by their names).
  return rb_funcallv(rb_const_get(ir_class(), rb_intern(klass)), rb_intern("new"), count, args);
}

static ink_ir_op_t op_from_ruby(ink_compiler_t* compiler, VALUE obj) {
  ink_ir_op_t op = {.tag = INK_IR_OP_NONE};
  op.tag = (ink_ir_op_tag_t)union_from_ruby(compiler, obj, op_fields, IR_LEN(op_fields), (char*)&op);
  return op;
}

static VALUE op_to_ruby(const ink_ir_op_t* op) {
  return union_to_ruby((int)op->tag, op_fields, IR_LEN(op_fields), (const char*)op);
}

// A terminator, or `nil` (of the tag of none).
static ink_ir_term_t term_from_ruby(ink_compiler_t* compiler, VALUE obj) {
  ink_ir_term_t term = {.tag = INK_IR_TERM_NONE};
  if (!NIL_P(obj)) {
    term.tag = (ink_ir_term_tag_t)union_from_ruby(compiler, obj, term_fields, IR_LEN(term_fields), (char*)&term);
  }
  return term;
}

static VALUE term_to_ruby(const ink_ir_term_t* term) {
  if (term->tag == INK_IR_TERM_NONE) {
    return Qnil;
  }
  return union_to_ruby((int)term->tag, term_fields, IR_LEN(term_fields), (const char*)term);
}

static ink_ir_region_kind_t region_kind_from_ruby(ink_compiler_t* compiler, VALUE obj) {
  ink_ir_region_kind_t kind = {.tag = INK_IR_REGION_KIND_NONE};
  kind.tag =
    (ink_ir_region_kind_tag_t)union_from_ruby(compiler, obj, region_fields, IR_LEN(region_fields), (char*)&kind);
  return kind;
}

static VALUE region_kind_to_ruby(const ink_ir_region_kind_t* kind) {
  return union_to_ruby((int)kind->tag, region_fields, IR_LEN(region_fields), (const char*)kind);
}

// The parts of the IR as the test reads them in Ruby (`IRReplay#state` of
// test/ruby/compiler/translated_test.rb).
static VALUE ir_to_ruby(ink_compiler_t* compiler, ink_ir_t* ir) {
  VALUE blocks = rb_ary_new_capa((long)ir->blocks->len);
  for (size_t i = 0; i < ir->blocks->len; i++) {
    const ink_ir_block_t* block = &ir->blocks->items[i];
    VALUE ops = rb_ary_new_capa((long)block->ops->len);
    for (size_t j = 0; j < block->ops->len; j++) {
      rb_ary_push(ops, op_to_ruby(&block->ops->items[j]));
    }
    ink_usize_array_t* successors;
    check(compiler, ink_ir_successors(compiler, block->term, &successors));
    size_t through;
    check(compiler, ink_ir_through(compiler, ir, i, &through));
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
    VALUE values[] = {UINT2NUM(fold->charset_mode), UINT2NUM(fold->mode), UINT2NUM(fold->locale)};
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
  VALUE values[] = {
    blocks,
    regions,
    strs,
    fold_strs,
    folds,
    sets,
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

// The IR of the Builder in C of the tree of the parser of C, for the
// encoding (`call.args[0]`), with the optimizations or not
// (`call.args[1]`): its parts (see `ir_to_ruby`), and the contents of its
// shortest matches.
static VALUE build_body(VALUE arg) {
  parsed_call_t* parsed = (parsed_call_t*)arg;
  ink_compiler_t* compiler = &parsed->call.compiler;
  ink_tree_t* tree;
  check(compiler, ink_tree_of(compiler, parsed->parser, parsed->root, &tree));
  ink_builder_t builder;
  const nk_encoding_t* enc = naraku_encoding_get(parsed->call.args[0]);
  check(compiler, ink_builder_init(compiler, &builder, tree, enc, RTEST(parsed->call.args[1])));
  ink_ir_t* ir;
  check(compiler, ink_builder_build_pattern(compiler, &builder, parsed->parser->num_capture_groups, &ir));
  VALUE contents = rb_ary_new_capa((long)ir->shortest_match_contents->len);
  for (size_t i = 0; i < ir->shortest_match_contents->len; i++) {
    const ink_ir_shortest_match_contents_t* x = &ir->shortest_match_contents->items[i];
    rb_ary_push(contents, rb_assoc_new(SIZET2NUM(x->entry), NK_RBOOL(x->backward)));
  }
  return rb_assoc_new(ir_to_ruby(compiler, ir), contents);
}

static VALUE build_parsed(const nk_parser_t* parser, const nk_node_t* root, VALUE arg) {
  const VALUE* args = (const VALUE*)arg;
  parsed_call_t parsed = {.call = {.args = {args[0], args[1]}}, .parser = parser, .root = root};
  return with_compiler(build_body, &parsed.call);
}

// `[parts, contents]` of the IR of the pattern of `parser` (a
// `Naraku::Parser` not parsed yet), which it parses in C, by the Builder in
// C for `enc`, with the optimizations if `optimize`: the parts of the IR as
// `C.ir` gives them, and its contents of the shortest matches. Raises
// `Naraku::Compiler::PatternError` for an error of the pattern.
static VALUE compiler_c_s_build(VALUE self, VALUE parser, VALUE enc, VALUE optimize) {
  VALUE args[2] = {enc, optimize};
  return naraku_parser_with_c_tree(parser, build_parsed, (VALUE)args);
}

// Makes the IR of the calls of the methods of `IR` (each `[name, *args]`,
// with the writers of its attributes) on a new one, and returns the result
// of each.
static VALUE replay_ir(ink_compiler_t* compiler, VALUE calls, ink_ir_t* out_ir) {
  Check_Type(calls, T_ARRAY);
  ink_ir_t ir;
  check(compiler, ink_ir_init(compiler, &ir));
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
      check(compiler, ink_ir_new_block(compiler, &ir, &index));
      result = SIZET2NUM(index);
    } else if (name == rb_intern("add_op")) {
      check(compiler, ink_ir_add_op(compiler, &ir, size_from_ruby(a), op_from_ruby(compiler, b)));
    } else if (name == rb_intern("terminate")) {
      check(compiler, ink_ir_terminate(compiler, &ir, size_from_ruby(a), term_from_ruby(compiler, b)));
    } else if (name == rb_intern("new_region")) {
      ink_ir_region_kind_t kind = region_kind_from_ruby(compiler, a);
      size_t entry_block = size_from_ruby(rb_ary_entry(entry, 3));
      check(compiler, ink_ir_new_region(compiler, &ir, kind, optional_size_from_ruby(b), entry_block, &index));
      result = SIZET2NUM(index);
    } else if (name == rb_intern("str")) {
      check(compiler, ink_ir_str(compiler, &ir, bytes_from_ruby(compiler, a), &index));
      result = SIZET2NUM(index);
    } else if (name == rb_intern("fold_str")) {
      check(compiler, ink_ir_fold_str(compiler, &ir, codes_from_ruby(compiler, a), &index));
      result = SIZET2NUM(index);
    } else if (name == rb_intern("fold")) {
      Check_Type(a, T_ARRAY);
      ink_ir_fold_t fold = {
        .charset_mode = code_from_ruby(rb_ary_entry(a, 0)),
        .mode = code_from_ruby(rb_ary_entry(a, 1)),
        .locale = code_from_ruby(rb_ary_entry(a, 2)),
      };
      check(compiler, ink_ir_fold(compiler, &ir, fold, &index));
      result = SIZET2NUM(index);
    } else if (name == rb_intern("set")) {
      check(compiler, ink_ir_set(compiler, &ir, ranges_from_ruby(compiler, a), &index));
      result = SIZET2NUM(index);
    } else if (name == rb_intern("group_list")) {
      check(compiler, ink_ir_group_list(compiler, &ir, codes_from_ruby(compiler, a), &index));
      result = SIZET2NUM(index);
    } else if (name == rb_intern("new_repeat")) {
      uint64_t max = NIL_P(b) ? UINT64_MAX : code_from_ruby(b);
      bool checks_empty = RTEST(rb_ary_entry(entry, 3));
      bool sets_groups = RTEST(rb_ary_entry(entry, 4));
      check(compiler, ink_ir_new_repeat(compiler, &ir, code_from_ruby(a), max, checks_empty, sets_groups, &index));
      result = SIZET2NUM(index);
    } else if (name == rb_intern("new_atomic")) {
      result = SIZET2NUM(ink_ir_new_atomic(&ir));
    } else if (name == rb_intern("new_look")) {
      check(compiler, ink_ir_new_look(compiler, &ir, RTEST(a), RTEST(b), RTEST(rb_ary_entry(entry, 3)), &index));
      result = SIZET2NUM(index);
    } else if (name == rb_intern("new_shortest_match")) {
      result = SIZET2NUM(ink_ir_new_shortest_match(&ir));
    } else if (name == rb_intern("successors")) {
      ink_usize_array_t* successors;
      check(compiler, ink_ir_successors(compiler, term_from_ruby(compiler, a), &successors));
      result = sizes_to_ruby(successors);
    } else if (name == rb_intern("through")) {
      check(compiler, ink_ir_through(compiler, &ir, size_from_ruby(a), &index));
      result = SIZET2NUM(index);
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
  ink_ir_t ir;
  VALUE results = replay_ir(compiler, call->args[0], &ir);
  return rb_assoc_new(results, ir_to_ruby(compiler, &ir));
}

// `[results, state]` of the calls of the methods of `IR` (each `[name,
// *args]`, with the writers of its attributes) on a new one: the result of
// each, and the parts of the IR after them, as `IRReplay#state` of
// test/ruby/compiler/translated_test.rb has them.
static VALUE compiler_c_s_ir(VALUE self, VALUE calls) {
  call_t call = {.args = {calls}};
  return with_compiler(ir_body, &call);
}

// The names of the kinds of the states of an NFA (`ink_nfa_op_t`).
static const char* const nfa_op_names[INK_NFA_OP_COUNT] = {
  [INK_NFA_CODE] = "code",
  [INK_NFA_SET] = "set",
  [INK_NFA_SPLIT] = "split",
  [INK_NFA_BEGIN_LINE] = "begin_line",
  [INK_NFA_END_LINE] = "end_line",
  [INK_NFA_BEGIN_STRING] = "begin_string",
  [INK_NFA_END_STRING] = "end_string",
  [INK_NFA_END_STRING_LOOSE] = "end_string_loose",
  [INK_NFA_BEGIN_MATCHING] = "begin_matching",
  [INK_NFA_WORD_BOUNDARY] = "word_boundary",
  [INK_NFA_NOT_WORD_BOUNDARY] = "not_word_boundary",
  [INK_NFA_PEEK] = "peek",
  [INK_NFA_SAVE] = "save",
  [INK_NFA_MATCH] = "match",
  [INK_NFA_FAIL] = "fail",
};

static ink_nfa_op_t nfa_op_from_ruby(VALUE symbol) {
  Check_Type(symbol, T_SYMBOL);
  for (size_t i = 0; i < INK_NFA_OP_COUNT; i++) {
    if (SYM2ID(symbol) == rb_intern(nfa_op_names[i])) {
      return (ink_nfa_op_t)i;
    }
  }
  rb_raise(rb_eArgError, "an unknown kind of a state of an NFA");
}

// The states of an NFA, each `[op, arg, next, alt]`.
static VALUE nfa_states_to_ruby(const ink_alphabet_nfa_state_array_t* states) {
  VALUE ary = rb_ary_new_capa((long)states->len);
  for (size_t i = 0; i < states->len; i++) {
    const ink_alphabet_nfa_state_t* state = &states->items[i];
    VALUE values[] = {
      ID2SYM(rb_intern(nfa_op_names[state->op])),
      UINT2NUM(state->arg),
      UINT2NUM(state->next),
      UINT2NUM(state->alt),
    };
    rb_ary_push(ary, rb_ary_new_from_values((long)(sizeof(values) / sizeof(values[0])), values));
  }
  return ary;
}

// The classes of an alphabet as `Alphabet.of` gives them (nil for none).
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
  VALUE sets = call->args[0];
  VALUE strs = call->args[1];
  VALUE states_ary = call->args[2];
  Check_Type(sets, T_ARRAY);
  Check_Type(strs, T_ARRAY);
  Check_Type(states_ary, T_ARRAY);
  // The sets and the strings of the IR are in it as they are.
  ink_ir_t ir;
  check(compiler, ink_ir_init(compiler, &ir));
  for (long i = 0; i < RARRAY_LEN(sets); i++) {
    check(
      compiler,
      ink_code_range_array_array_push(compiler, ir.sets, ranges_from_ruby(compiler, rb_ary_entry(sets, i)))
    );
  }
  for (long i = 0; i < RARRAY_LEN(strs); i++) {
    check(compiler, ink_u8_array_array_push(compiler, ir.strs, bytes_from_ruby(compiler, rb_ary_entry(strs, i))));
  }
  ink_alphabet_nfa_state_array_t* states;
  check(compiler, ink_alphabet_nfa_state_array_new(compiler, &states));
  for (long i = 0; i < RARRAY_LEN(states_ary); i++) {
    VALUE state = rb_ary_entry(states_ary, i);
    Check_Type(state, T_ARRAY);
    ink_alphabet_nfa_state_t item = {
      .op = nfa_op_from_ruby(rb_ary_entry(state, 0)),
      .arg = code_from_ruby(rb_ary_entry(state, 1)),
      .next = code_from_ruby(rb_ary_entry(state, 2)),
      .alt = code_from_ruby(rb_ary_entry(state, 3)),
    };
    check(compiler, ink_alphabet_nfa_state_array_push(compiler, states, item));
  }
  ink_alphabet_classes_optional_t classes;
  check(compiler, ink_alphabet_of(compiler, &ir, states, &classes));
  return classes_to_ruby(classes);
}

// `Alphabet.of` of the states `states` (each `[op, arg, next, alt]`) of an
// IR whose sets and strings are `sets` and `strs`.
static VALUE compiler_c_s_alphabet(VALUE self, VALUE sets, VALUE strs, VALUE states) {
  call_t call = {.args = {sets, strs, states}};
  return with_compiler(alphabet_body, &call);
}

// A set of the bytes and of the end of the string as an Integer.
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
  ink_ir_t ir;
  replay_ir(compiler, call->args[0], &ir);
  ink_first_bytes_t first_bytes;
  check(compiler, ink_first_bytes_init(compiler, &first_bytes, &ir, naraku_encoding_get(call->args[1])));
  VALUE entries = rb_ary_new_capa((long)ir.blocks->len);
  VALUE after_ops = rb_ary_new_capa((long)ir.blocks->len);
  VALUE backward = rb_ary_new_capa((long)ir.blocks->len);
  for (size_t i = 0; i < ir.blocks->len; i++) {
    rb_ary_push(entries, byte_set_to_ruby(ink_first_bytes_at(&first_bytes, i)));
    ink_first_bytes_byte_set_array_t* values;
    check(compiler, ink_first_bytes_after_ops(compiler, &first_bytes, i, &values));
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
    check(compiler, ink_first_bytes_peek_bits(compiler, &first_bytes, i, &bits));
    rb_ary_push(peeks, byte_set_to_ruby(bits));
  }
  VALUE values[] = {entries, after_ops, peeks, backward};
  return rb_ary_new_from_values((long)(sizeof(values) / sizeof(values[0])), values);
}

// `[entries, after_ops, peek_bits, backward]` of `FirstBytes` of the IR of
// the calls `calls` (as `C.ir` takes them) in the encoding `enc`: the set of
// the entry of each block and those after each of its operations, the bits
// of each string as a table of PEEK, and whether each block is read
// backward.
static VALUE compiler_c_s_first_bytes(VALUE self, VALUE calls, VALUE enc) {
  call_t call = {.args = {calls, enc}};
  return with_compiler(first_bytes_body, &call);
}

// `[min, max]` of the least and the most bytes (`max` nil for no bound).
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

// The ways to read each code of the string after the case folding `fold_str`
// by `fold` (each `[n, bytes]`).
static VALUE fold_options_to_ruby(ink_compiler_t* compiler, ink_lengths_t* lengths, size_t fold_str, size_t fold) {
  size_t len = lengths->ir->fold_strs->items[fold_str]->len;
  VALUE codes = rb_ary_new_capa((long)len);
  for (size_t i = 0; i < len; i++) {
    ink_lengths_fold_option_array_t* options;
    check(compiler, ink_lengths_fold_options(compiler, lengths, fold_str, fold, i, &options));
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
  ink_ir_t ir;
  replay_ir(compiler, call->args[0], &ir);
  ink_lengths_t lengths = {0};
  check(compiler, ink_lengths_init(compiler, &lengths, &ir, naraku_encoding_get(call->args[1])));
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
      check(compiler, ink_lengths_op_length(compiler, &lengths, op, &length));
      rb_ary_push(block_lengths, length_to_ruby(length));
      VALUE options = Qnil;
      if (op.tag == INK_IR_OP_STR_FOLD) {
        options = fold_options_to_ruby(compiler, &lengths, op.as.str_fold.fold_str, op.as.str_fold.fold);
      } else if (op.tag == INK_IR_OP_STR_FOLD_BACK) {
        options = fold_options_to_ruby(compiler, &lengths, op.as.str_fold_back.fold_str, op.as.str_fold_back.fold);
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

// `[min, max, end_anchor, required_blocks, depths, distances, op_lengths,
// fold_options]` of `Lengths` of the IR of the calls `calls` (as `C.ir` takes
// them) in the encoding `enc`: the least and the most bytes to a match, the
// end that every match ends at, the blocks that every path to a match goes
// through, the depth and the distance of each block, the bytes of each
// operation of each block, and the ways to read each code of the string of
// each operation of a string under `i` (nil for the other operations).
static VALUE compiler_c_s_lengths(VALUE self, VALUE calls, VALUE enc) {
  call_t call = {.args = {calls, enc}};
  return with_compiler(lengths_body, &call);
}

static VALUE automaton_body(VALUE arg) {
  call_t* call = (call_t*)arg;
  ink_compiler_t* compiler = &call->compiler;
  ink_ir_t ir;
  replay_ir(compiler, call->args[0], &ir);
  VALUE contents = call->args[1];
  Check_Type(contents, T_ARRAY);
  for (long i = 0; i < RARRAY_LEN(contents); i++) {
    VALUE entry = rb_ary_entry(contents, i);
    Check_Type(entry, T_ARRAY);
    ink_ir_shortest_match_contents_t item = {
      .entry = size_from_ruby(rb_ary_entry(entry, 0)),
      .backward = RTEST(rb_ary_entry(entry, 1)),
    };
    check(compiler, ink_ir_shortest_match_contents_array_push(compiler, ir.shortest_match_contents, item));
  }
  ink_automaton_t automaton = {0};
  ink_automaton_init(&automaton, &ir, naraku_encoding_get(call->args[2]), size_from_ruby(call->args[3]));
  ink_automaton_nfa_optional_t nfa;
  check(compiler, ink_automaton_to_a(compiler, &automaton, &nfa));
  VALUE nfa_value = Qnil;
  if (nfa.present) {
    VALUE values[] = {
      nfa_states_to_ruby(nfa.value.states),
      UINT2NUM(nfa.value.start),
      UINT2NUM(nfa.value.search_start),
      nfa_states_to_ruby(nfa.value.reverse_states),
      UINT2NUM(nfa.value.reverse_start),
      classes_to_ruby(nfa.value.alphabet),
    };
    nfa_value = rb_ary_new_from_values((long)(sizeof(values) / sizeof(values[0])), values);
  }
  VALUE too_large = NK_RBOOL(ink_automaton_too_large(&automaton));
  // As the compiler makes them: for an IR with a shortest match.
  VALUE absences_value = Qnil;
  if (ir.num_shortest_matches > 0) {
    ink_automaton_absences_t absences;
    check(compiler, ink_automaton_absences(compiler, &automaton, &absences));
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
  VALUE values[] = {nfa_value, too_large, absences_value, ir_to_ruby(compiler, &ir)};
  return rb_ary_new_from_values((long)(sizeof(values) / sizeof(values[0])), values);
}

// `[to_a, too_large?, absences, state]` of `Automaton` of the IR of the calls
// `calls` (as `C.ir` takes them) and of the contents of its shortest matches
// `contents` (`IR#shortest_match_contents`, which the builder writes), in the
// encoding `enc`, of at most `max_states` states: the NFA, whether it is none
// for its limit, the automata of the absence operators (nil for an IR without
// a shortest match, as the compiler makes none), and the parts of the IR
// after them (the automata add sets to it), as `C.ir` gives them.
static VALUE compiler_c_s_automaton(VALUE self, VALUE calls, VALUE contents, VALUE enc, VALUE max_states) {
  call_t call = {.args = {calls, contents, enc, max_states}};
  return with_compiler(automaton_body, &call);
}

// The dependencies of a memo location, each `[kind, index, radix]`.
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
  ink_ir_t ir;
  replay_ir(compiler, call->args[0], &ir);
  ink_memo_locations_t memo;
  check(compiler, ink_memo_locations_init(compiler, &memo, &ir));
  VALUE places = rb_ary_new_capa((long)memo.places->len);
  for (size_t i = 0; i < memo.places->len; i++) {
    rb_ary_push(places, SIZET2NUM(memo.places->entries[i].key));
  }
  ink_usize_to_memo_locations_location_map_t* locations;
  check(compiler, ink_memo_locations_locations(compiler, &memo, &locations));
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

// `[places, locations, backward]` of `MemoLocations` of the IR of the calls
// `calls` (as `C.ir` takes them): the blocks of the places in their order,
// each location as `[block, deps, look, captures, keys]` in its order (with
// `MemoLocations.keys` of it), and `backward?` of the locations.
static VALUE compiler_c_s_memo_locations(VALUE self, VALUE calls) {
  call_t call = {.args = {calls}};
  return with_compiler(memo_locations_body, &call);
}

static VALUE memo_keys_body(VALUE arg) {
  call_t* call = (call_t*)arg;
  ink_compiler_t* compiler = &call->compiler;
  VALUE deps_ary = call->args[0];
  VALUE repeats_ary = call->args[2];
  Check_Type(deps_ary, T_ARRAY);
  Check_Type(repeats_ary, T_ARRAY);
  ink_memo_locations_dep_array_t* deps;
  check(compiler, ink_memo_locations_dep_array_new(compiler, &deps));
  for (long i = 0; i < RARRAY_LEN(deps_ary); i++) {
    VALUE dep = rb_ary_entry(deps_ary, i);
    ink_memo_locations_dep_t value = {
      .kind = code_from_ruby(rb_ary_entry(dep, 0)),
      .index = size_from_ruby(rb_ary_entry(dep, 1)),
      .radix = NUM2ULL(rb_ary_entry(dep, 2)),
    };
    check(compiler, ink_memo_locations_dep_array_push(compiler, deps, value));
  }
  ink_ir_repetition_array_t* repeats;
  check(compiler, ink_ir_repetition_array_new(compiler, &repeats));
  for (long i = 0; i < RARRAY_LEN(repeats_ary); i++) {
    VALUE repeat = rb_ary_entry(repeats_ary, i);
    VALUE max = rb_ary_entry(repeat, 1);
    ink_ir_repetition_t value = {
      .min = code_from_ruby(rb_ary_entry(repeat, 0)),
      .max = NIL_P(max) ? UINT64_MAX : code_from_ruby(max),
      .checks_empty = RTEST(rb_ary_entry(repeat, 2)),
    };
    check(compiler, ink_ir_repetition_array_push(compiler, repeats, value));
  }
  return ULL2NUM(ink_memo_locations_keys(deps, optional_size_from_ruby(call->args[1]), repeats));
}

// `MemoLocations.keys(deps, look, repeats)`: the keys of a location of the
// dependencies `deps` (each `[kind, index, radix]`) in the lookaround `look`
// (or nil), with the repetitions `repeats` (each `[min, max, checks_empty]`).
static VALUE compiler_c_s_memo_keys(VALUE self, VALUE deps, VALUE look, VALUE repeats) {
  call_t call = {.args = {deps, look, repeats}};
  return with_compiler(memo_keys_body, &call);
}

static VALUE prefilter_body(VALUE arg) {
  call_t* call = (call_t*)arg;
  ink_compiler_t* compiler = &call->compiler;
  ink_ir_t ir;
  replay_ir(compiler, call->args[0], &ir);
  const nk_encoding_t* enc = naraku_encoding_get(call->args[1]);
  ink_first_bytes_t first_bytes;
  check(compiler, ink_first_bytes_init(compiler, &first_bytes, &ir, enc));
  ink_prefilter_fields_t fields;
  check(compiler, ink_prefilter_of(compiler, &ir, enc, &first_bytes, &fields));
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
  };
  VALUE strs = rb_ary_new_capa((long)ir.strs->len);
  for (size_t i = 0; i < ir.strs->len; i++) {
    rb_ary_push(strs, bytes_to_ruby(ir.strs->items[i]));
  }
  VALUE result[] = {rb_ary_new_from_values((long)(sizeof(values) / sizeof(values[0])), values), strs};
  return rb_ary_new_from_values((long)(sizeof(result) / sizeof(result[0])), result);
}

// `[fields, strs]` of `Prefilter.of` on the IR of the calls `calls` (as `C.ir`
// takes them) in the encoding `enc`, with its `FirstBytes`: the fields of the
// prefilter, and the strings of the IR after it (with those that it adds).
static VALUE compiler_c_s_prefilter(VALUE self, VALUE calls, VALUE enc) {
  call_t call = {.args = {calls, enc}};
  return with_compiler(prefilter_body, &call);
}

// The states of an NFA of a program, each the kind, the argument, the next
// state and the other one in a row.
static VALUE program_nfa_states_to_ruby(const ink_nfa_t* nfa) {
  VALUE ary = rb_ary_new_capa((long)(4 * nfa->num_states));
  for (size_t i = 0; i < nfa->num_states; i++) {
    const ink_nfa_state_t* state = &nfa->states[i];
    rb_ary_push(ary, UINT2NUM(state->op));
    rb_ary_push(ary, UINT2NUM(state->arg));
    rb_ary_push(ary, UINT2NUM(state->next));
    rb_ary_push(ary, UINT2NUM(state->alt));
  }
  return ary;
}

// The alphabet of a program, `[num_classes, invalid, end, final_newline,
// ranges]`, or nil for none.
static VALUE program_alphabet_to_ruby(const ink_alphabet_t* alphabet) {
  if (alphabet->num_classes == 0) {
    return Qnil;
  }
  VALUE ranges = rb_ary_new_capa((long)(3 * alphabet->num_ranges));
  for (size_t i = 0; i < 3 * alphabet->num_ranges; i++) {
    rb_ary_push(ranges, UINT2NUM(alphabet->ranges[i]));
  }
  VALUE values[] = {
    UINT2NUM(alphabet->num_classes),
    UINT2NUM(alphabet->invalid),
    UINT2NUM(alphabet->end),
    UINT2NUM(alphabet->final_newline),
    ranges,
  };
  return rb_ary_new_from_values((long)(sizeof(values) / sizeof(values[0])), values);
}

// The memo locations of a program as `Naraku::Program.new` takes them:
// `[locations, deps, linear, backward, absences]`.
static VALUE program_memo_to_ruby(const ink_program_desc_t* desc) {
  VALUE locations = rb_ary_new_capa((long)(5 * desc->num_memo_locations));
  for (size_t i = 0; i < desc->num_memo_locations; i++) {
    const ink_memo_location_t* location = &desc->memo_locations[i];
    rb_ary_push(locations, UINT2NUM(location->pc));
    rb_ary_push(locations, UINT2NUM(location->dep_begin));
    rb_ary_push(locations, UINT2NUM(location->num_deps));
    rb_ary_push(locations, location->look_end == INK_NO_MEMO ? Qnil : UINT2NUM(location->look_end));
    rb_ary_push(locations, NK_RBOOL(location->look_captures));
  }
  VALUE deps = rb_ary_new_capa((long)(3 * desc->num_memo_deps));
  for (size_t i = 0; i < desc->num_memo_deps; i++) {
    rb_ary_push(deps, UINT2NUM(desc->memo_deps[i].kind));
    rb_ary_push(deps, UINT2NUM(desc->memo_deps[i].index));
    rb_ary_push(deps, UINT2NUM(desc->memo_deps[i].radix));
  }
  VALUE absences = Qnil;
  if (desc->absences != NULL) {
    VALUE fields = rb_ary_new_capa((long)(3 * desc->num_shortest_matches));
    for (size_t i = 0; i < desc->num_shortest_matches; i++) {
      rb_ary_push(fields, UINT2NUM(desc->absences[i].flags));
      rb_ary_push(fields, UINT2NUM(desc->absences[i].search));
      rb_ary_push(fields, UINT2NUM(desc->absences[i].start));
    }
    VALUE values[] = {
      fields,
      program_nfa_states_to_ruby(&desc->absences_nfa),
      program_nfa_states_to_ruby(&desc->absences_reverse_nfa),
      program_alphabet_to_ruby(&desc->absences_alphabet),
    };
    absences = rb_ary_new_from_values((long)(sizeof(values) / sizeof(values[0])), values);
  }
  VALUE values[] = {locations, deps, NK_RBOOL(desc->memo_linear), NK_RBOOL(desc->memo_backward), absences};
  return rb_ary_new_from_values((long)(sizeof(values) / sizeof(values[0])), values);
}

// The description of a program as the arguments of `Naraku::Program.new`
// after the encoding (see `Lowering#lower`).
static VALUE program_desc_to_ruby(const ink_program_desc_t* desc) {
  VALUE insns = rb_ary_new_capa((long)(4 * desc->num_insns));
  for (size_t i = 0; i < desc->num_insns; i++) {
    rb_ary_push(insns, UINT2NUM(desc->insns[i].op));
    for (size_t j = 0; j < 3; j++) {
      rb_ary_push(insns, UINT2NUM(desc->insns[i].args[j]));
    }
  }
  VALUE strs = rb_ary_new_capa((long)desc->num_strs);
  for (size_t i = 0; i < desc->num_strs; i++) {
    rb_ary_push(strs, rb_str_new((const char*)desc->strs[i].bytes, (long)desc->strs[i].len));
  }
  VALUE fold_strs = rb_ary_new_capa((long)desc->num_fold_strs);
  for (size_t i = 0; i < desc->num_fold_strs; i++) {
    VALUE codes = rb_ary_new_capa((long)desc->fold_strs[i].len);
    for (size_t j = 0; j < desc->fold_strs[i].len; j++) {
      rb_ary_push(codes, UINT2NUM(desc->fold_strs[i].codes[j]));
    }
    rb_ary_push(fold_strs, codes);
  }
  VALUE folds = rb_ary_new_capa((long)desc->num_folds);
  for (size_t i = 0; i < desc->num_folds; i++) {
    const ink_fold_t* fold = &desc->folds[i];
    rb_ary_push(
      folds,
      rb_ary_new_from_args(3, INT2NUM(fold->mode), INT2NUM(fold->case_fold.mode), INT2NUM(fold->case_fold.locale))
    );
  }
  VALUE sets = rb_ary_new_capa((long)desc->num_sets);
  for (size_t i = 0; i < desc->num_sets; i++) {
    VALUE ranges = rb_ary_new_capa((long)(2 * desc->sets[i].num_ranges));
    for (size_t j = 0; j < 2 * desc->sets[i].num_ranges; j++) {
      rb_ary_push(ranges, UINT2NUM(desc->sets[i].ranges[j]));
    }
    rb_ary_push(sets, ranges);
  }
  VALUE group_lists = rb_ary_new_capa((long)desc->num_group_lists);
  for (size_t i = 0; i < desc->num_group_lists; i++) {
    VALUE nums = rb_ary_new_capa((long)desc->group_lists[i].len);
    for (size_t j = 0; j < desc->group_lists[i].len; j++) {
      rb_ary_push(nums, UINT2NUM(desc->group_lists[i].nums[j]));
    }
    rb_ary_push(group_lists, nums);
  }
  VALUE repeats = rb_ary_new_capa((long)(3 * desc->num_repeats));
  for (size_t i = 0; i < desc->num_repeats; i++) {
    const ink_repeat_t* repeat = &desc->repeats[i];
    rb_ary_push(repeats, UINT2NUM(repeat->min));
    rb_ary_push(repeats, repeat->max == INK_REPEAT_INFINITE ? Qnil : ULL2NUM(repeat->max));
    rb_ary_push(repeats, NK_RBOOL(repeat->checks_empty));
  }
  const ink_prefilter_t* pf = &desc->prefilter;
  VALUE prefilter[] = {
    UINT2NUM(pf->kind),
    UINT2NUM(pf->str),
    UINT2NUM(pf->offset),
    UINT2NUM(pf->offset2),
    UINT2NUM(pf->min_distance),
    UINT2NUM(pf->max_distance),
    UINT2NUM(pf->flags),
    UINT2NUM(pf->head),
    UINT2NUM(pf->min_len),
    UINT2NUM(pf->max_to_end),
  };
  VALUE nfa = Qnil;
  if (desc->nfa.num_states > 0) {
    VALUE values[] = {
      program_nfa_states_to_ruby(&desc->nfa),
      UINT2NUM(desc->nfa.start),
      UINT2NUM(desc->nfa.search_start),
      program_nfa_states_to_ruby(&desc->reverse_nfa),
      UINT2NUM(desc->reverse_nfa.start),
      program_alphabet_to_ruby(&desc->alphabet),
    };
    nfa = rb_ary_new_from_values((long)(sizeof(values) / sizeof(values[0])), values);
  }
  VALUE values[] = {
    insns,
    strs,
    fold_strs,
    folds,
    sets,
    group_lists,
    repeats,
    SIZET2NUM(desc->num_atomics),
    SIZET2NUM(desc->num_looks),
    SIZET2NUM(desc->num_shortest_matches),
    SIZET2NUM(desc->num_captures),
    program_memo_to_ruby(desc),
    rb_ary_new_from_values((long)(sizeof(prefilter) / sizeof(prefilter[0])), prefilter),
    nfa,
  };
  return rb_ary_new_from_values((long)(sizeof(values) / sizeof(values[0])), values);
}

// The IR of the Builder in C of the tree of the parser of C, for the
// encoding (`call.args[0]`), with the optimizations or not
// (`call.args[1]`), and the options of its lowering (with the limit of the
// NFA of the parser).
static ink_ir_t* lowered_ir(parsed_call_t* parsed, ink_lowering_options_t* out_options) {
  ink_compiler_t* compiler = &parsed->call.compiler;
  ink_tree_t* tree;
  check(compiler, ink_tree_of(compiler, parsed->parser, parsed->root, &tree));
  ink_builder_t builder;
  const nk_encoding_t* enc = naraku_encoding_get(parsed->call.args[0]);
  bool optimize = RTEST(parsed->call.args[1]);
  check(compiler, ink_builder_init(compiler, &builder, tree, enc, optimize));
  ink_ir_t* ir;
  check(compiler, ink_builder_build_pattern(compiler, &builder, parsed->parser->num_capture_groups, &ir));
  *out_options = (ink_lowering_options_t){
    .optimize = optimize,
    .max_nfa_size = parsed->parser->limits.max_nfa_size,
    .max_linear_memo_keys_per_char = INK_LOWERING_DEFAULT_MAX_LINEAR_MEMO_KEYS_PER_CHAR,
  };
  return ir;
}

static VALUE lower_body(VALUE arg) {
  parsed_call_t* parsed = (parsed_call_t*)arg;
  ink_compiler_t* compiler = &parsed->call.compiler;
  ink_lowering_options_t options;
  ink_ir_t* ir = lowered_ir(parsed, &options);
  const nk_encoding_t* enc = naraku_encoding_get(parsed->call.args[0]);
  ink_program_desc_t desc;
  ink_lowering_t* lowering;
  check(compiler, ink_lower(compiler, ir, enc, &options, &desc, &lowering));
  ink_program_t* prog;
  check(compiler, ink_program_new(enc, &desc, &prog));
  ink_program_free(prog);
  return program_desc_to_ruby(&desc);
}

static VALUE lower_parsed(const nk_parser_t* parser, const nk_node_t* root, VALUE arg) {
  const VALUE* args = (const VALUE*)arg;
  parsed_call_t parsed = {.call = {.args = {args[0], args[1]}}, .parser = parser, .root = root};
  return with_compiler(lower_body, &parsed.call);
}

// The arguments of `Naraku::Program.new` after the encoding (as
// `Lowering#lower` makes them) of the description of the program that the
// Lowering in C makes (`ink_lower`) of the IR of the Builder in C, of the
// pattern of `parser` (a `Naraku::Parser` not parsed yet), which it parses in
// C, for `enc`, with the optimizations if `optimize`, and with the limit of
// the NFA of the parser; the program of the description is made (and
// freed), which checks it. Raises `Naraku::Compiler::PatternError` for an
// error of the pattern.
static VALUE compiler_c_s_lower(VALUE self, VALUE parser, VALUE enc, VALUE optimize) {
  VALUE args[2] = {enc, optimize};
  return naraku_parser_with_c_tree(parser, lower_parsed, (VALUE)args);
}

static VALUE program_of_body(VALUE arg) {
  parsed_call_t* parsed = (parsed_call_t*)arg;
  ink_compiler_t* compiler = &parsed->call.compiler;
  ink_lowering_options_t options;
  ink_ir_t* ir = lowered_ir(parsed, &options);
  const nk_encoding_t* enc = naraku_encoding_get(parsed->call.args[0]);
  uint32_t written = parsed->parser->execution_settings.written;
  ink_program_settings_t settings = {
    .no_backtrack = (written & NK_EXECUTION_SETTING_NO_BACKTRACK) != 0,
    .must_be_memoizable = (written & NK_EXECUTION_SETTING_MUST_BE_MEMOIZABLE) != 0,
    .pattern_length = (size_t)(parsed->parser->pattern_bytes_end - parsed->parser->pattern_bytes_begin),
  };
  ink_program_t* prog;
  nk_error_t err = ink_program_of(compiler, ir, enc, &options, &settings, &prog);
  if (err == NK_SUCCESS) {
    ink_program_free(prog);
    return Qnil;
  }
  if (nk_error_category(err) != NK_ERROR_CATEGORY_PATTERN && nk_error_category(err) != NK_ERROR_CATEGORY_LIMIT) {
    raise_compiler_error(compiler, err);
  }
  return rb_ary_new_from_args(3, INT2FIX(err), SIZET2NUM(compiler->error_offset), SIZET2NUM(compiler->error_length));
}

static VALUE program_of_parsed(const nk_parser_t* parser, const nk_node_t* root, VALUE arg) {
  const VALUE* args = (const VALUE*)arg;
  parsed_call_t parsed = {.call = {.args = {args[0], args[1]}}, .parser = parser, .root = root};
  return with_compiler(program_of_body, &parsed.call);
}

// The program in C (`ink_program_of`) of the IR of the Builder in C of the
// pattern of `parser` (a `Naraku::Parser` not parsed yet), which it parses in
// C, for `enc`, with the optimizations if `optimize`, with the execution
// settings written at its head that the compiler reads: nil if it is made
// (and freed), or `[error_code, offset, length]` of an error of the pattern
// or of a limit.
static VALUE compiler_c_s_program_of(VALUE self, VALUE parser, VALUE enc, VALUE optimize) {
  VALUE args[2] = {enc, optimize};
  return naraku_parser_with_c_tree(parser, program_of_parsed, (VALUE)args);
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
  rb_define_singleton_method(module, "tree_of", compiler_c_s_tree_of, 1);
  rb_define_singleton_method(module, "build", compiler_c_s_build, 3);
  rb_define_singleton_method(module, "nullable", compiler_c_s_nullable, 1);
  rb_define_singleton_method(module, "inlined_calls", compiler_c_s_inlined_calls, 1);
  rb_define_singleton_method(module, "recursion_at_same_position", compiler_c_s_recursion_at_same_position, 1);
  rb_define_singleton_method(module, "char_sets", compiler_c_s_char_sets, 4);
  rb_define_singleton_method(module, "tree_rewrites", compiler_c_s_tree_rewrites, 2);
  rb_define_singleton_method(module, "class_set_reader", compiler_c_s_class_set_reader, 3);
  rb_define_singleton_method(module, "ir", compiler_c_s_ir, 1);
  rb_define_singleton_method(module, "alphabet", compiler_c_s_alphabet, 3);
  rb_define_singleton_method(module, "first_bytes", compiler_c_s_first_bytes, 2);
  rb_define_singleton_method(module, "lengths", compiler_c_s_lengths, 2);
  rb_define_singleton_method(module, "automaton", compiler_c_s_automaton, 4);
  rb_define_singleton_method(module, "memo_locations", compiler_c_s_memo_locations, 1);
  rb_define_singleton_method(module, "memo_keys", compiler_c_s_memo_keys, 3);
  rb_define_singleton_method(module, "prefilter", compiler_c_s_prefilter, 2);
  rb_define_singleton_method(module, "lower", compiler_c_s_lower, 3);
  rb_define_singleton_method(module, "program_of", compiler_c_s_program_of, 3);
}
