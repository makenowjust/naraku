#include "naraku_ext.h"

#include <naraku/encoding.h>

#include <stdint.h>
#include <string.h>

// ============================================================================
//
// `Naraku::C`: the charset and encoding API (`naraku/encoding.h`).
//
// ============================================================================

#define SET(h, key, value) rb_hash_aset((h), ID2SYM(rb_intern(key)), (value))

// ----------------------------------------------------------------------------
// `Naraku::C::Encoding`: an `nk_encoding_t`
// ----------------------------------------------------------------------------

static const rb_data_type_t encoding_type = {
  .wrap_struct_name = "Naraku::C::Encoding",
  .function = {.dmark = NULL, .dfree = NULL, .dsize = NULL},
  .flags = RUBY_TYPED_FREE_IMMEDIATELY,
};

static VALUE c_cEncoding;

const nk_encoding_t* naraku_encoding_get(VALUE obj) {
  return (const nk_encoding_t*)rb_check_typeddata(obj, &encoding_type);
}

// ----------------------------------------------------------------------------
// `Naraku::C::PropCache`: an `nk_prop_cache_t`
// ----------------------------------------------------------------------------

typedef struct {
  // `NULL` after `prop_cache_free`.
  nk_prop_cache_t* cache;
} prop_cache_t;

static void prop_cache_free(void* ptr) {
  prop_cache_t* data = (prop_cache_t*)ptr;
  if (data->cache != NULL) {
    nk_prop_cache_free(data->cache);
  }
  xfree(data);
}

static const rb_data_type_t prop_cache_type = {
  .wrap_struct_name = "Naraku::C::PropCache",
  .function = {.dmark = NULL, .dfree = prop_cache_free, .dsize = NULL},
  .flags = RUBY_TYPED_FREE_IMMEDIATELY,
};

static VALUE c_cPropCache;

// The cache of a `Naraku::C::PropCache` that is not freed.
static nk_prop_cache_t* prop_cache_get(VALUE obj) {
  prop_cache_t* data = (prop_cache_t*)rb_check_typeddata(obj, &prop_cache_type);
  if (data->cache == NULL) {
    rb_raise(rb_eArgError, "the cache is freed");
  }
  return data->cache;
}

// ----------------------------------------------------------------------------
// `Naraku::C::GraphemeCache`: an `nk_grapheme_cache_t` and its storage
// ----------------------------------------------------------------------------

// The mode of a `grapheme_cache_t` that is not used yet.
#define GRAPHEME_CACHE_NO_MODE (-1)

typedef struct {
  nk_grapheme_cache_t cache;
  bool initialized;
  // A cache is valid only for one encoding, one mode and one text: the ones
  // that it was first used with (`NULL`, `GRAPHEME_CACHE_NO_MODE` and `Qnil`
  // before it), the text as a frozen String. The encodings are static.
  const nk_encoding_t* encoding;
  int mode;
  VALUE text;
} grapheme_cache_t;

static void grapheme_cache_mark(void* ptr) {
  rb_gc_mark(((grapheme_cache_t*)ptr)->text);
}

static void grapheme_cache_free(void* ptr) {
  grapheme_cache_t* data = (grapheme_cache_t*)ptr;
  xfree(data->cache.bits);
  xfree(data);
}

static const rb_data_type_t grapheme_cache_type = {
  .wrap_struct_name = "Naraku::C::GraphemeCache",
  .function = {.dmark = grapheme_cache_mark, .dfree = grapheme_cache_free, .dsize = NULL},
  .flags = RUBY_TYPED_FREE_IMMEDIATELY,
};

static VALUE grapheme_cache_alloc(VALUE klass) {
  grapheme_cache_t* data;
  VALUE obj = TypedData_Make_Struct(klass, grapheme_cache_t, &grapheme_cache_type, data);
  data->cache.bits = NULL;
  data->cache.bits_cap = 0;
  data->cache.origin = SIZE_MAX;
  data->cache.scanned_to = 0;
  data->cache.state.value = 0;
  data->initialized = false;
  data->encoding = NULL;
  data->mode = GRAPHEME_CACHE_NO_MODE;
  data->text = Qnil;
  return obj;
}

static grapheme_cache_t* grapheme_cache_get(VALUE obj) {
  return (grapheme_cache_t*)rb_check_typeddata(obj, &grapheme_cache_type);
}

// ----------------------------------------------------------------------------
// The encodings
// ----------------------------------------------------------------------------

/*
 * call-seq:
 *   encoding_t(enc) -> {scheme:}
 *
 * The fields of the `nk_encoding_t` of `enc` (a `Naraku::C::Encoding`), without
 * its charsets (which are opaque): its scheme, a `SCHEME_*`.
 */
static VALUE c_encoding_t(VALUE self, VALUE enc) {
  VALUE h = rb_hash_new();
  SET(h, "scheme", INT2FIX(naraku_encoding_get(enc)->scheme));
  return h;
}

// ----------------------------------------------------------------------------
// Character properties
// ----------------------------------------------------------------------------

VALUE naraku_c_prop_name_new(const nk_prop_name_t* prop) {
  VALUE h = rb_hash_new();
  SET(h, "kind", INT2FIX(prop->kind));
  SET(h, "char_prop", UINT2NUM(prop->char_prop));
  SET(h, "string_prop", UINT2NUM(prop->string_prop));
  return h;
}

/*
 * call-seq:
 *   prop_lookup(name) -> [err, char_prop]
 *
 * `nk_prop_lookup`: the error code, and the number of the property of
 * characters that `name` names (`out_char_prop`; `nil` on an error).
 */
static VALUE c_prop_lookup(VALUE self, VALUE name) {
  StringValue(name);
  nk_char_prop_t char_prop = 0;
  nk_error_t err = nk_prop_lookup(NARAKU_BYTES_PTR(name), NARAKU_BYTES_LEN(name), &char_prop);
  return rb_ary_new_from_args(2, INT2FIX(err), err == NK_SUCCESS ? UINT2NUM(char_prop) : Qnil);
}

/*
 * call-seq:
 *   prop_name_lookup(name) -> [err, {kind:, char_prop:, string_prop:}]
 *
 * `nk_prop_name_lookup`: the error code, and the property that `name` names,
 * as an `nk_prop_name_t` (`out_prop`; `nil` on an error). `kind` is a
 * `PROP_NAME_*`.
 */
static VALUE c_prop_name_lookup(VALUE self, VALUE name) {
  StringValue(name);
  nk_prop_name_t prop = {NK_PROP_NAME_CHAR, 0, 0};
  nk_error_t err = nk_prop_name_lookup(NARAKU_BYTES_PTR(name), NARAKU_BYTES_LEN(name), &prop);
  return rb_ary_new_from_args(2, INT2FIX(err), err == NK_SUCCESS ? naraku_c_prop_name_new(&prop) : Qnil);
}

/*
 * call-seq:
 *   encoding_prop_kind(enc, m, char_prop) -> integer
 *
 * `nk_encoding_prop_kind`: how the charset of the mode `m` (a `CHARSET_*`)
 * of `enc` has the property of characters `char_prop`, a `PROP_*`.
 */
static VALUE c_encoding_prop_kind(VALUE self, VALUE enc, VALUE m, VALUE char_prop) {
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  nk_charset_mode_t mode = naraku_c_charset_mode(m);
  return INT2FIX(nk_encoding_prop_kind(encoding, mode, NUM2UINT(char_prop)));
}

/*
 * call-seq:
 *   encoding_has(enc, m, code, char_prop) -> true or false
 *
 * `nk_encoding_has`: whether `code` has the property of characters
 * `char_prop` in the charset of the mode `m` of `enc`.
 */
static VALUE c_encoding_has(VALUE self, VALUE enc, VALUE m, VALUE code, VALUE char_prop) {
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  nk_charset_mode_t mode = naraku_c_charset_mode(m);
  return NK_RBOOL(nk_encoding_has(encoding, mode, NUM2UINT(code), NUM2UINT(char_prop)));
}

/*
 * call-seq:
 *   unicode_is_upper_or_titlecase(code, unicode_version) -> true or false
 *
 * `nk_unicode_is_upper_or_titlecase`: whether the code point `code` is
 * uppercase or titlecase in the version `unicode_version` of Unicode.
 */
static VALUE c_unicode_is_upper_or_titlecase(VALUE self, VALUE code, VALUE unicode_version) {
  return NK_RBOOL(nk_unicode_is_upper_or_titlecase(NUM2UINT(code), NUM2UINT(unicode_version)));
}

/*
 * call-seq:
 *   encoding_starts_constant(enc, m, code, unicode_version) -> true or false
 *
 * `nk_encoding_starts_constant`: whether `code` begins a constant name of
 * Ruby with the charset of the mode `m` of `enc`.
 */
static VALUE c_encoding_starts_constant(VALUE self, VALUE enc, VALUE m, VALUE code, VALUE unicode_version) {
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  nk_charset_mode_t mode = naraku_c_charset_mode(m);
  return NK_RBOOL(nk_encoding_starts_constant(encoding, mode, NUM2UINT(code), NUM2UINT(unicode_version)));
}

/*
 * call-seq:
 *   prop_cache_new -> cache or nil
 *
 * `nk_prop_cache_new`: an empty cache of the derived ranges and strings of
 * the properties (a `Naraku::C::PropCache`), or `nil` (`NULL`) if the
 * allocation fails. A cache that is not freed is freed with its object.
 */
static VALUE c_prop_cache_new(VALUE self) {
  prop_cache_t* data;
  VALUE obj = TypedData_Make_Struct(c_cPropCache, prop_cache_t, &prop_cache_type, data);
  data->cache = nk_prop_cache_new();
  return data->cache != NULL ? obj : Qnil;
}

/*
 * call-seq:
 *   prop_cache_free(cache) -> nil
 *
 * `nk_prop_cache_free`: frees `cache` (a `Naraku::C::PropCache`), which no
 * function takes after it (`ArgumentError`).
 */
static VALUE c_prop_cache_free(VALUE self, VALUE cache) {
  prop_cache_t* data = (prop_cache_t*)rb_check_typeddata(cache, &prop_cache_type);
  nk_prop_cache_free(prop_cache_get(cache));
  data->cache = NULL;
  return Qnil;
}

/*
 * call-seq:
 *   encoding_prop_ranges_cached(enc, m, char_prop, cache) -> [err, ranges]
 *
 * `nk_encoding_prop_ranges_cached`: the error code, and the ranges of the
 * codes that have the property of characters `char_prop` in the charset of
 * the mode `m` of `enc` (the `nk_ranges_t` of `out_ranges`, copied; `nil` on
 * an error), each as an inclusive Range of its first and last codes. `cache`
 * is a `Naraku::C::PropCache`.
 */
static VALUE c_encoding_prop_ranges_cached(VALUE self, VALUE enc, VALUE m, VALUE char_prop, VALUE cache) {
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  nk_charset_mode_t mode = naraku_c_charset_mode(m);
  nk_char_prop_t prop = NUM2UINT(char_prop);
  nk_ranges_t ranges = {0, NULL};
  nk_error_t err = nk_encoding_prop_ranges_cached(encoding, mode, prop, prop_cache_get(cache), &ranges);
  if (err != NK_SUCCESS) {
    return rb_ary_new_from_args(2, INT2FIX(err), Qnil);
  }
  VALUE ary = rb_ary_new_capa((long)ranges.len);
  for (size_t i = 0; i < ranges.len; i++) {
    rb_ary_push(ary, rb_range_new(UINT2NUM(ranges.intervals[i * 2]), UINT2NUM(ranges.intervals[i * 2 + 1]), 0));
  }
  RB_GC_GUARD(cache);
  return rb_ary_new_from_args(2, INT2FIX(err), ary);
}

// ----------------------------------------------------------------------------
// Properties of strings
// ----------------------------------------------------------------------------

// The strings of an `nk_strings_t`, each as an Array of its codes.
static VALUE strings_new(const nk_strings_t* strings) {
  VALUE ary = rb_ary_new_capa((long)strings->count);
  for (size_t i = 0; i < strings->size; i += 1 + strings->data[i]) {
    rb_ary_push(ary, naraku_c_codes_new(&strings->data[i + 1], strings->data[i]));
  }
  return ary;
}

/*
 * call-seq:
 *   encoding_string_prop_kind(enc, m, string_prop) -> integer
 *
 * `nk_encoding_string_prop_kind`: how the charset of the mode `m` of `enc`
 * has the property of strings `string_prop`, a `PROP_*`.
 */
static VALUE c_encoding_string_prop_kind(VALUE self, VALUE enc, VALUE m, VALUE string_prop) {
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  nk_charset_mode_t mode = naraku_c_charset_mode(m);
  return INT2FIX(nk_encoding_string_prop_kind(encoding, mode, NUM2UINT(string_prop)));
}

/*
 * call-seq:
 *   encoding_string_prop_strings_cached(enc, m, string_prop, cache) -> [err, strings]
 *
 * `nk_encoding_string_prop_strings_cached`: the error code, and the strings
 * of the property of strings `string_prop` in the codes of `enc` with the
 * charset of the mode `m` (the `nk_strings_t` of `out_strings`, copied; `nil`
 * on an error), each as an Array of its codes. `cache` is a
 * `Naraku::C::PropCache`.
 */
static VALUE c_encoding_string_prop_strings_cached(VALUE self, VALUE enc, VALUE m, VALUE string_prop, VALUE cache) {
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  nk_charset_mode_t mode = naraku_c_charset_mode(m);
  nk_string_prop_t prop = NUM2UINT(string_prop);
  nk_strings_t strings = {0, 0, NULL};
  nk_error_t err = nk_encoding_string_prop_strings_cached(encoding, mode, prop, prop_cache_get(cache), &strings);
  if (err != NK_SUCCESS) {
    return rb_ary_new_from_args(2, INT2FIX(err), Qnil);
  }
  VALUE ary = strings_new(&strings);
  RB_GC_GUARD(cache);
  return rb_ary_new_from_args(2, INT2FIX(err), ary);
}

// ----------------------------------------------------------------------------
// Names of characters
// ----------------------------------------------------------------------------

// An `nk_char_name_t`, with `string` as an Array of its
// `1 + NK_MAX_CHAR_NAME_CODES` elements.
static VALUE char_name_new(const nk_char_name_t* char_name) {
  VALUE h = rb_hash_new();
  SET(h, "kind", INT2FIX(char_name->kind));
  SET(h, "string", naraku_c_codes_new(char_name->string, 1 + NK_MAX_CHAR_NAME_CODES));
  return h;
}

static nk_char_name_t char_name_get(VALUE value) {
  VALUE hash = naraku_c_struct(value, 2);
  nk_char_name_t char_name;
  char_name.kind = (nk_char_name_kind_t)NUM2INT(NARAKU_C_FIELD(hash, "kind"));
  VALUE string = NARAKU_C_FIELD(hash, "string");
  Check_Type(string, T_ARRAY);
  if (RARRAY_LEN(string) != 1 + NK_MAX_CHAR_NAME_CODES) {
    rb_raise(rb_eArgError, "string is %d elements", 1 + NK_MAX_CHAR_NAME_CODES);
  }
  for (long i = 0; i < 1 + NK_MAX_CHAR_NAME_CODES; i++) {
    char_name.string[i] = NUM2UINT(rb_ary_entry(string, i));
  }
  // The first element is the number of the codes after it.
  if (char_name.string[0] > NK_MAX_CHAR_NAME_CODES) {
    rb_raise(rb_eArgError, "too many codes of a name");
  }
  return char_name;
}

/*
 * call-seq:
 *   char_name_strings(char_name) -> strings
 *
 * `nk_char_name_strings`: the codes of `char_name` (an `nk_char_name_t`, as
 * `encoding_char_name_lookup` returns it) as a list of one string (an
 * `nk_strings_t`): an Array of one Array of the codes.
 */
static VALUE c_char_name_strings(VALUE self, VALUE char_name) {
  nk_char_name_t value = char_name_get(char_name);
  nk_strings_t strings = nk_char_name_strings(&value);
  return strings_new(&strings);
}

/*
 * call-seq:
 *   encoding_char_name_lookup(enc, m, name) -> [err, {kind:, string:}]
 *
 * `nk_encoding_char_name_lookup`: the error code, and the characters that
 * `name` names as codes of `enc` with the charset of the mode `m`, as an
 * `nk_char_name_t` (`out_char_name`; `nil` on an error). `kind` is a
 * `CHAR_NAME_*`, and `string` an Array of the number of the codes and the
 * codes (`1 + MAX_CHAR_NAME_CODES` elements, 0 after the codes).
 */
static VALUE c_encoding_char_name_lookup(VALUE self, VALUE enc, VALUE m, VALUE name) {
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  nk_charset_mode_t mode = naraku_c_charset_mode(m);
  StringValue(name);
  nk_char_name_t char_name = {NK_CHAR_NAME_CHAR, {0}};
  nk_error_t err =
    nk_encoding_char_name_lookup(encoding, mode, NARAKU_BYTES_PTR(name), NARAKU_BYTES_LEN(name), &char_name);
  return rb_ary_new_from_args(2, INT2FIX(err), err == NK_SUCCESS ? char_name_new(&char_name) : Qnil);
}

// ----------------------------------------------------------------------------
// Case folding
// ----------------------------------------------------------------------------

/*
 * call-seq:
 *   case_fold_valid(case_fold) -> true or false
 *
 * `nk_case_fold_valid`: whether `case_fold` (an `nk_case_fold_t`,
 * `{kind:, locale:}`) is valid, that is, its kind is `CASE_FOLD_FULL` or
 * `CASE_FOLD_SIMPLE`, and its locale a `CASE_FOLD_LOCALE_*`.
 */
static VALUE c_case_fold_valid(VALUE self, VALUE case_fold) {
  return NK_RBOOL(nk_case_fold_valid(naraku_c_case_fold_get(case_fold)));
}

/*
 * call-seq:
 *   encoding_fold(enc, m, case_fold, code) -> codes
 *
 * `nk_encoding_fold`: the case folding of `code` by `case_fold` (an
 * `nk_case_fold_t`, `{kind:, locale:}`) in the charset of the mode `m` of
 * `enc`: the codes written to `out_codes`, as many as the function returns
 * (none for an invalid `case_fold`).
 */
static VALUE c_encoding_fold(VALUE self, VALUE enc, VALUE m, VALUE case_fold, VALUE code) {
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  nk_charset_mode_t mode = naraku_c_charset_mode(m);
  nk_case_fold_t fold = naraku_c_case_fold_get(case_fold);
  uint32_t folded[NK_MAX_FOLD_LEN];
  size_t len = nk_encoding_fold(encoding, mode, fold, NUM2UINT(code), folded);
  return naraku_c_codes_new(folded, len);
}

typedef size_t
unfold_t(const nk_encoding_t*, nk_charset_mode_t, nk_case_fold_t, const uint32_t*, size_t, nk_unfold_item_t*, size_t);

// `nk_encoding_unfold` or `nk_encoding_unfold_exact`: `[total, items]`.
static VALUE unfold(unfold_t* function, VALUE enc, VALUE m, VALUE case_fold, VALUE codes, VALUE cap) {
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  nk_charset_mode_t mode = naraku_c_charset_mode(m);
  nk_case_fold_t fold = naraku_c_case_fold_get(case_fold);
  Check_Type(codes, T_ARRAY);
  long len = RARRAY_LEN(codes);
  if (len < 1 || len > NK_MAX_FOLD_LEN) {
    rb_raise(rb_eArgError, "invalid length of codes");
  }
  uint32_t folded[NK_MAX_FOLD_LEN];
  for (long i = 0; i < len; i++) {
    folded[i] = NUM2UINT(rb_ary_entry(codes, i));
  }
  size_t capacity = NUM2SIZET(cap);

  // The items of any charset fit in NK_MAX_UNFOLD_ITEMS, so a larger capacity
  // writes the same items.
  nk_unfold_item_t items[NK_MAX_UNFOLD_ITEMS];
  if (capacity > NK_MAX_UNFOLD_ITEMS) {
    capacity = NK_MAX_UNFOLD_ITEMS;
  }
  size_t total = function(encoding, mode, fold, folded, (size_t)len, items, capacity);
  size_t written = total < capacity ? total : capacity;
  VALUE ary = rb_ary_new_capa((long)written);
  for (size_t i = 0; i < written; i++) {
    VALUE h = rb_hash_new();
    SET(h, "folded_len", SIZET2NUM(items[i].folded_len));
    SET(h, "code", UINT2NUM(items[i].code));
    rb_ary_push(ary, h);
  }
  return rb_ary_new_from_args(2, SIZET2NUM(total), ary);
}

/*
 * call-seq:
 *   encoding_unfold(enc, m, case_fold, codes, cap) -> [total, items]
 *
 * `nk_encoding_unfold`: the total number of the codes, other than `codes[0]`
 * itself, that fold to a prefix of `codes` (an Array of 1 to `MAX_FOLD_LEN`
 * folded codes), and the items written to `out_items` of `cap` items (at most
 * `cap` of them), each an `nk_unfold_item_t`, `{folded_len:, code:}`.
 */
static VALUE c_encoding_unfold(VALUE self, VALUE enc, VALUE m, VALUE case_fold, VALUE codes, VALUE cap) {
  return unfold(nk_encoding_unfold, enc, m, case_fold, codes, cap);
}

/*
 * call-seq:
 *   encoding_unfold_exact(enc, m, case_fold, codes, cap) -> [total, items]
 *
 * `nk_encoding_unfold_exact`: `encoding_unfold` for the codes that fold to
 * all of `codes`.
 */
static VALUE c_encoding_unfold_exact(VALUE self, VALUE enc, VALUE m, VALUE case_fold, VALUE codes, VALUE cap) {
  return unfold(nk_encoding_unfold_exact, enc, m, case_fold, codes, cap);
}

/*
 * call-seq:
 *   encoding_fold_classes(enc, m, case_fold, cap) -> [total, elements]
 *
 * `nk_encoding_fold_classes`: the number of the elements of all the classes
 * of case folding of the charset of the mode `m` of `enc`, and the elements
 * written to `out` of `cap` elements (at most `cap` of them), an Array of
 * Integers: for each class, the number of its folded codes, these codes, the
 * number of the codes that fold to them, and these codes.
 */
static VALUE c_encoding_fold_classes(VALUE self, VALUE enc, VALUE m, VALUE case_fold, VALUE cap) {
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  nk_charset_mode_t mode = naraku_c_charset_mode(m);
  nk_case_fold_t fold = naraku_c_case_fold_get(case_fold);
  size_t capacity = NUM2SIZET(cap);
  // The buffer is of the elements that are written: the capacity, or all the
  // elements when the capacity is larger.
  size_t total = nk_encoding_fold_classes(encoding, mode, fold, NULL, 0);
  if (capacity > total) {
    capacity = total;
  }
  VALUE ary = rb_ary_new();
  if (capacity > 0) {
    VALUE heap = 0;
    uint32_t* data = ALLOCV_N(uint32_t, heap, capacity);
    total = nk_encoding_fold_classes(encoding, mode, fold, data, capacity);
    ary = naraku_c_codes_new(data, total < capacity ? total : capacity);
    ALLOCV_END(heap);
  }
  return rb_ary_new_from_args(2, SIZET2NUM(total), ary);
}

// ----------------------------------------------------------------------------
// Case mapping
// ----------------------------------------------------------------------------

static VALUE case_map_state_new(nk_case_map_state_t state) {
  VALUE h = rb_hash_new();
  SET(h, "bits", UINT2NUM(state.bits));
  return h;
}

static VALUE case_map_state_init(void) {
  nk_case_map_state_t state = NK_CASE_MAP_STATE_INIT;
  return rb_obj_freeze(case_map_state_new(state));
}

// An operation of case mapping (`nk_case_map_op_t`).
static nk_case_map_op_t get_case_map_op(VALUE op) {
  int value = NUM2INT(op);
  if (value < NK_CASE_MAP_UPCASE || value > NK_CASE_MAP_FOLD) {
    rb_raise(rb_eArgError, "invalid operation of case mapping");
  }
  return (nk_case_map_op_t)value;
}

/*
 * call-seq:
 *   encoding_case_map(enc, m, op, locale, state, src, cap) -> [{read:, written:, error:, no_room:, modified:}, state,
 * dst]
 *
 * `nk_encoding_case_map`: maps the case of the bytes `src` by the operation
 * `op` (a `CASE_MAP_*`) and the locale `locale` (a `CASE_MAP_LOCALE_*`) with
 * the charset of the mode `m` of `enc`, into a buffer of `cap` bytes. Returns
 * the `nk_case_map_t`, the state after it, and the written bytes. `state` is
 * an `nk_case_map_state_t` (`{bits:}`, `{bits: 0}` at the start of the text),
 * or `nil` (`NULL`, then also returned as `nil`).
 */
static VALUE
c_encoding_case_map(VALUE self, VALUE enc, VALUE m, VALUE op, VALUE locale, VALUE state, VALUE src, VALUE cap) {
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  nk_charset_mode_t mode = naraku_c_charset_mode(m);
  nk_case_map_op_t operation = get_case_map_op(op);
  nk_case_map_locale_t map_locale = (nk_case_map_locale_t)NUM2INT(locale);
  nk_case_map_state_t st = NK_CASE_MAP_STATE_INIT;
  if (!NIL_P(state)) {
    st.bits = NUM2UINT(NARAKU_C_FIELD(naraku_c_struct(state, 1), "bits"));
  }
  StringValue(src);
  size_t capacity;
  VALUE dst = naraku_c_buffer_new(cap, &capacity);
  nk_case_map_t r = nk_encoding_case_map(
    encoding,
    mode,
    operation,
    map_locale,
    NIL_P(state) ? NULL : &st,
    NARAKU_BYTES_PTR(src),
    NARAKU_BYTES_LEN(src),
    (uint8_t*)RSTRING_PTR(dst),
    capacity
  );
  rb_str_set_len(dst, (long)r.written);

  VALUE h = rb_hash_new();
  SET(h, "read", SIZET2NUM(r.read));
  SET(h, "written", SIZET2NUM(r.written));
  SET(h, "error", INT2NUM(r.error));
  SET(h, "no_room", NK_RBOOL(r.no_room));
  SET(h, "modified", NK_RBOOL(r.modified));
  return rb_ary_new_from_args(3, h, NIL_P(state) ? Qnil : case_map_state_new(st), dst);
}

/*
 * call-seq:
 *   encoding_case_map_bound(enc, op, n) -> integer
 *
 * `nk_encoding_case_map_bound`: an upper bound of the number of the bytes
 * that `encoding_case_map` writes for `n` bytes of input.
 */
static VALUE c_encoding_case_map_bound(VALUE self, VALUE enc, VALUE op, VALUE n) {
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  nk_case_map_op_t operation = get_case_map_op(op);
  return SIZET2NUM(nk_encoding_case_map_bound(encoding, operation, NUM2SIZET(n)));
}

/*
 * call-seq:
 *   encoding_case_map_code(enc, m, op, locale, code) -> codes
 *
 * `nk_encoding_case_map_code`: the case mapping of the code `code` alone by
 * the operation `op` and the locale `locale` in the charset of the mode `m`
 * of `enc`: the codes written to `out_codes`, as many as the function returns
 * (none for an invalid locale).
 */
static VALUE c_encoding_case_map_code(VALUE self, VALUE enc, VALUE m, VALUE op, VALUE locale, VALUE code) {
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  nk_charset_mode_t mode = naraku_c_charset_mode(m);
  nk_case_map_op_t operation = get_case_map_op(op);
  nk_case_map_locale_t map_locale = (nk_case_map_locale_t)NUM2INT(locale);
  uint32_t codes[NK_MAX_CASE_MAP_LEN];
  size_t len = nk_encoding_case_map_code(encoding, mode, operation, map_locale, NUM2UINT(code), codes);
  return naraku_c_codes_new(codes, len);
}

// ----------------------------------------------------------------------------
// Unicode normalization
// ----------------------------------------------------------------------------

/*
 * call-seq:
 *   encoding_normalize(enc, m, form, src, cap) -> [{read:, written:, error:, no_room:, modified:}, dst]
 *
 * `nk_encoding_normalize`: normalizes the bytes `src` to the normalization
 * form `form` (a `NORMALIZATION_*`) with the charset of the mode `m` of
 * `enc`, into a buffer of `cap` bytes. Returns the `nk_normalize_t` and the
 * written bytes.
 */
static VALUE c_encoding_normalize(VALUE self, VALUE enc, VALUE m, VALUE form, VALUE src, VALUE cap) {
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  nk_charset_mode_t mode = naraku_c_charset_mode(m);
  nk_normalization_form_t f = (nk_normalization_form_t)NUM2INT(form);
  StringValue(src);
  size_t capacity;
  VALUE dst = naraku_c_buffer_new(cap, &capacity);
  nk_normalize_t r = nk_encoding_normalize(
    encoding,
    mode,
    f,
    NARAKU_BYTES_PTR(src),
    NARAKU_BYTES_LEN(src),
    (uint8_t*)RSTRING_PTR(dst),
    capacity
  );
  rb_str_set_len(dst, (long)r.written);

  VALUE h = rb_hash_new();
  SET(h, "read", SIZET2NUM(r.read));
  SET(h, "written", SIZET2NUM(r.written));
  SET(h, "error", INT2NUM(r.error));
  SET(h, "no_room", NK_RBOOL(r.no_room));
  SET(h, "modified", NK_RBOOL(r.modified));
  return rb_ary_new_from_args(2, h, dst);
}

/*
 * call-seq:
 *   encoding_normalize_bound(enc, form, n) -> integer
 *
 * `nk_encoding_normalize_bound`: an upper bound of the number of the bytes
 * that `encoding_normalize` writes for `n` bytes of input (`SIZE_MAX` when
 * it does not fit).
 */
static VALUE c_encoding_normalize_bound(VALUE self, VALUE enc, VALUE form, VALUE n) {
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  nk_normalization_form_t f = (nk_normalization_form_t)NUM2INT(form);
  return SIZET2NUM(nk_encoding_normalize_bound(encoding, f, NUM2SIZET(n)));
}

/*
 * call-seq:
 *   encoding_is_normalized(enc, m, form, src) -> [err, normalized]
 *
 * `nk_encoding_is_normalized`: the error code, and whether the bytes `src`
 * are in the normalization form `form` (`out_normalized`; `nil` on an error).
 */
static VALUE c_encoding_is_normalized(VALUE self, VALUE enc, VALUE m, VALUE form, VALUE src) {
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  nk_charset_mode_t mode = naraku_c_charset_mode(m);
  nk_normalization_form_t f = (nk_normalization_form_t)NUM2INT(form);
  StringValue(src);
  bool normalized = false;
  nk_error_t err =
    nk_encoding_is_normalized(encoding, mode, f, NARAKU_BYTES_PTR(src), NARAKU_BYTES_LEN(src), &normalized);
  return rb_ary_new_from_args(2, INT2FIX(err), err == NK_SUCCESS ? NK_RBOOL(normalized) : Qnil);
}

/*
 * call-seq:
 *   encoding_normalized_span(enc, m, form, src) -> [err, span]
 *
 * `nk_encoding_normalized_span`: the error code, and the length of the bytes
 * `src` before the first piece that the normalization to `form` changes
 * (`out_span`; `nil` on an error).
 */
static VALUE c_encoding_normalized_span(VALUE self, VALUE enc, VALUE m, VALUE form, VALUE src) {
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  nk_charset_mode_t mode = naraku_c_charset_mode(m);
  nk_normalization_form_t f = (nk_normalization_form_t)NUM2INT(form);
  StringValue(src);
  size_t span = 0;
  nk_error_t err = nk_encoding_normalized_span(encoding, mode, f, NARAKU_BYTES_PTR(src), NARAKU_BYTES_LEN(src), &span);
  return rb_ary_new_from_args(2, INT2FIX(err), err == NK_SUCCESS ? SIZET2NUM(span) : Qnil);
}

// ----------------------------------------------------------------------------
// Grapheme clusters
// ----------------------------------------------------------------------------

static VALUE grapheme_state_new(nk_grapheme_state_t state) {
  VALUE h = rb_hash_new();
  SET(h, "value", UINT2NUM(state.value));
  return h;
}

static VALUE grapheme_state_init(void) {
  nk_grapheme_state_t state = NK_GRAPHEME_STATE_INIT;
  return rb_obj_freeze(grapheme_state_new(state));
}

/*
 * call-seq:
 *   encoding_grapheme_next(enc, m, state, bytes) -> [len, state]
 *
 * `nk_encoding_grapheme_next`: the length of the grapheme cluster at the
 * head of `bytes` (the text from a boundary to its end; 0 for no bytes) with
 * the charset of the mode `m` of `enc`, and the state at the next boundary.
 * `state` is an `nk_grapheme_state_t` (`{value:}`, `{value: 0}` at the start
 * of the text), or `nil` (`NULL`, then also returned as `nil`).
 */
static VALUE c_encoding_grapheme_next(VALUE self, VALUE enc, VALUE m, VALUE state, VALUE bytes) {
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  nk_charset_mode_t mode = naraku_c_charset_mode(m);
  nk_grapheme_state_t st = NK_GRAPHEME_STATE_INIT;
  if (!NIL_P(state)) {
    st.value = NUM2UINT(NARAKU_C_FIELD(naraku_c_struct(state, 1), "value"));
  }
  StringValue(bytes);
  size_t len = nk_encoding_grapheme_next(
    encoding,
    mode,
    NIL_P(state) ? NULL : &st,
    NARAKU_BYTES_PTR(bytes),
    NARAKU_BYTES_LEN(bytes)
  );
  return rb_ary_new_from_args(2, SIZET2NUM(len), NIL_P(state) ? Qnil : grapheme_state_new(st));
}

/*
 * call-seq:
 *   encoding_grapheme_count(enc, m, bytes) -> integer
 *
 * `nk_encoding_grapheme_count`: the number of the grapheme clusters of the
 * whole text `bytes` with the charset of the mode `m` of `enc`.
 */
static VALUE c_encoding_grapheme_count(VALUE self, VALUE enc, VALUE m, VALUE bytes) {
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  nk_charset_mode_t mode = naraku_c_charset_mode(m);
  StringValue(bytes);
  return SIZET2NUM(nk_encoding_grapheme_count(encoding, mode, NARAKU_BYTES_PTR(bytes), NARAKU_BYTES_LEN(bytes)));
}

/*
 * call-seq:
 *   grapheme_cache_t(cache) -> {bits_cap:, origin:, scanned_to:, state:}
 *
 * The fields of the `nk_grapheme_cache_t` of `cache` (a
 * `Naraku::C::GraphemeCache`), without its storage (`bits`). `state` is an
 * `nk_grapheme_state_t` (`{value:}`).
 */
static VALUE c_grapheme_cache_t(VALUE self, VALUE cache) {
  grapheme_cache_t* data = grapheme_cache_get(cache);
  VALUE h = rb_hash_new();
  SET(h, "bits_cap", SIZET2NUM(data->cache.bits_cap));
  SET(h, "origin", SIZET2NUM(data->cache.origin));
  SET(h, "scanned_to", SIZET2NUM(data->cache.scanned_to));
  SET(h, "state", grapheme_state_new(data->cache.state));
  return h;
}

/*
 * call-seq:
 *   grapheme_cache_init(cache, bits_cap) -> nil
 *
 * `nk_grapheme_cache_init`: initializes `cache` (a
 * `Naraku::C::GraphemeCache`, as `allocate` makes it) with a storage of
 * `bits_cap` words. The cache owns the storage, so `bits` is not an argument.
 * A cache that is initialized again is a new cache.
 */
static VALUE c_grapheme_cache_init(VALUE self, VALUE cache, VALUE bits_cap) {
  grapheme_cache_t* data = grapheme_cache_get(cache);
  long words = NUM2LONG(bits_cap);
  if (words < 0) {
    rb_raise(rb_eArgError, "negative capacity");
  }
  uint64_t* bits = words > 0 ? ALLOC_N(uint64_t, (size_t)words) : NULL;
  xfree(data->cache.bits);
  nk_grapheme_cache_init(&data->cache, bits, (size_t)words);
  data->initialized = true;
  data->encoding = NULL;
  data->mode = GRAPHEME_CACHE_NO_MODE;
  data->text = Qnil;
  return Qnil;
}

// The cache of the argument `cache` of a question about `bytes` with
// `encoding` and `mode`: `NULL` for `nil`, or the cache of a
// `Naraku::C::GraphemeCache` that is initialized and that is not of another
// encoding, another mode or other bytes. Called after the conversions of the
// other arguments (which may run methods that change the cache or the bytes),
// just before the question. A cache that is not used yet takes the encoding,
// the mode and the bytes. `*text` is the bytes that the question reads:
// `bytes` without a cache, and the bytes of the cache with one (the same as
// `bytes`, and they do not change).
static nk_grapheme_cache_t*
grapheme_cache_of(VALUE cache, const nk_encoding_t* encoding, nk_charset_mode_t mode, VALUE bytes, VALUE* text) {
  *text = bytes;
  if (NIL_P(cache)) {
    return NULL;
  }
  grapheme_cache_t* data = grapheme_cache_get(cache);
  if (!data->initialized) {
    rb_raise(rb_eArgError, "the cache is not initialized");
  }
  if (data->mode == GRAPHEME_CACHE_NO_MODE) {
    data->text = rb_str_new_frozen(bytes);
    data->encoding = encoding;
    data->mode = (int)mode;
  } else if (data->encoding != encoding) {
    rb_raise(rb_eArgError, "the cache is of another encoding");
  } else if (data->mode != (int)mode) {
    rb_raise(rb_eArgError, "the cache is of another mode");
  } else if (
    data->text != bytes && (RSTRING_LEN(data->text) != RSTRING_LEN(bytes) ||
                            memcmp(RSTRING_PTR(data->text), RSTRING_PTR(bytes), (size_t)RSTRING_LEN(bytes)) != 0)
  ) {
    rb_raise(rb_eArgError, "the cache is of other bytes");
  }
  *text = data->text;
  return &data->cache;
}

/*
 * call-seq:
 *   encoding_grapheme_is_boundary(enc, m, bytes, pos, cache) -> true or false
 *
 * `nk_encoding_grapheme_is_boundary`: whether the position `pos` (at most
 * the length of `bytes`) of the whole text `bytes` is a boundary of the
 * grapheme clusters. `cache` is `nil` (`NULL`) or a
 * `Naraku::C::GraphemeCache` that `grapheme_cache_init` initialized. A cache
 * is valid only for the encoding, the mode and the bytes that it was first
 * used with: `ArgumentError` with another encoding, another mode or other
 * bytes.
 */
static VALUE c_encoding_grapheme_is_boundary(VALUE self, VALUE enc, VALUE m, VALUE bytes, VALUE pos, VALUE cache) {
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  nk_charset_mode_t mode = naraku_c_charset_mode(m);
  StringValue(bytes);
  size_t p = naraku_c_position(bytes, pos);
  VALUE text;
  nk_grapheme_cache_t* c = grapheme_cache_of(cache, encoding, mode, bytes, &text);
  bool boundary =
    nk_encoding_grapheme_is_boundary(encoding, mode, NARAKU_BYTES_PTR(text), NARAKU_BYTES_LEN(text), p, c);
  RB_GC_GUARD(text);
  return NK_RBOOL(boundary);
}

/*
 * call-seq:
 *   encoding_grapheme_next_boundary(enc, m, bytes, pos, cache) -> integer
 *
 * `nk_encoding_grapheme_next_boundary`: the first boundary of the grapheme
 * clusters of the whole text `bytes` after the position `pos` (the length of
 * `bytes` when `pos` is it or more). `cache` is `nil` (`NULL`) or a
 * `Naraku::C::GraphemeCache`, as for `encoding_grapheme_is_boundary`.
 */
static VALUE c_encoding_grapheme_next_boundary(VALUE self, VALUE enc, VALUE m, VALUE bytes, VALUE pos, VALUE cache) {
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  nk_charset_mode_t mode = naraku_c_charset_mode(m);
  StringValue(bytes);
  size_t p = NUM2SIZET(pos);
  VALUE text;
  nk_grapheme_cache_t* c = grapheme_cache_of(cache, encoding, mode, bytes, &text);
  size_t boundary =
    nk_encoding_grapheme_next_boundary(encoding, mode, NARAKU_BYTES_PTR(text), NARAKU_BYTES_LEN(text), p, c);
  RB_GC_GUARD(text);
  return SIZET2NUM(boundary);
}

/*
 * call-seq:
 *   encoding_grapheme_prev_boundary(enc, m, bytes, pos, cache) -> integer
 *
 * `nk_encoding_grapheme_prev_boundary`: the last boundary of the grapheme
 * clusters of the whole text `bytes` before the position `pos` (at most the
 * length of `bytes`). `cache` is `nil` (`NULL`) or a
 * `Naraku::C::GraphemeCache`, as for `encoding_grapheme_is_boundary`.
 */
static VALUE c_encoding_grapheme_prev_boundary(VALUE self, VALUE enc, VALUE m, VALUE bytes, VALUE pos, VALUE cache) {
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  nk_charset_mode_t mode = naraku_c_charset_mode(m);
  StringValue(bytes);
  size_t p = naraku_c_position(bytes, pos);
  VALUE text;
  nk_grapheme_cache_t* c = grapheme_cache_of(cache, encoding, mode, bytes, &text);
  size_t boundary =
    nk_encoding_grapheme_prev_boundary(encoding, mode, NARAKU_BYTES_PTR(text), NARAKU_BYTES_LEN(text), p, c);
  RB_GC_GUARD(text);
  return SIZET2NUM(boundary);
}

// ============================================================================
//
// Init
//
// ============================================================================

/*
 * Defines the constant of `Naraku::C` of an enumerator of
 * `naraku/encoding.h`, by its name without `NK_`.
 */
#define DEFINE_CONSTANT(name) rb_define_const(mC, &(#name)[sizeof("NK_") - 1], INT2FIX(name))

/*
 * Defines the encoding `enc` (`nk_encoding_NAME`) as the constant
 * `const_name` of `Naraku::C::Encoding`.
 */
static void define_encoding(const char* const_name, const nk_encoding_t* enc) {
  rb_define_const(c_cEncoding, const_name, TypedData_Wrap_Struct(c_cEncoding, &encoding_type, (void*)enc));
}

void Init_naraku_encoding(void) {
  VALUE mNaraku = rb_define_module("Naraku");
  VALUE mC = rb_define_module_under(mNaraku, "C");
  /*
   * An encoding (an `nk_encoding_t`), which the functions of the encodings
   * take as `enc`: the ones of Naraku (`naraku/encoding.h`) are its
   * constants, and it has no other objects. `Naraku::C.encoding_t` reads its
   * fields.
   */
  c_cEncoding = rb_define_class_under(mC, "Encoding", rb_cObject);
  rb_undef_alloc_func(c_cEncoding);

  define_encoding("ASCII_8BIT", &nk_encoding_ascii_8bit);
  define_encoding("US_ASCII", &nk_encoding_us_ascii);
  define_encoding("UTF_8", &nk_encoding_utf_8);
  define_encoding("ISO_8859_1", &nk_encoding_iso_8859_1);
  define_encoding("SHIFT_JIS", &nk_encoding_shift_jis);
  define_encoding("EUC_JP", &nk_encoding_euc_jp);
  define_encoding("WINDOWS_31J", &nk_encoding_windows_31j);
  define_encoding("SJIS_DOCOMO", &nk_encoding_sjis_docomo);
  define_encoding("SJIS_KDDI", &nk_encoding_sjis_kddi);
  define_encoding("SJIS_SOFTBANK", &nk_encoding_sjis_softbank);
  define_encoding("CP51932", &nk_encoding_cp51932);
  define_encoding("EUCJP_MS", &nk_encoding_eucjp_ms);
  define_encoding("EUC_JIS_2004", &nk_encoding_euc_jis_2004);
  define_encoding("SHIFT_JIS_2004", &nk_encoding_shift_jis_2004);
  define_encoding("UTF_16LE", &nk_encoding_utf_16le);
  define_encoding("UTF_16BE", &nk_encoding_utf_16be);
  define_encoding("UTF_32LE", &nk_encoding_utf_32le);
  define_encoding("UTF_32BE", &nk_encoding_utf_32be);
  define_encoding("CESU_8", &nk_encoding_cesu_8);
  define_encoding("WTF_8", &nk_encoding_wtf_8);
  define_encoding("WTF_16LE", &nk_encoding_wtf_16le);
  define_encoding("WTF_16BE", &nk_encoding_wtf_16be);
  define_encoding("UTF8_MAC", &nk_encoding_utf8_mac);
  define_encoding("UTF8_DOCOMO", &nk_encoding_utf8_docomo);
  define_encoding("UTF8_KDDI", &nk_encoding_utf8_kddi);
  define_encoding("UTF8_SOFTBANK", &nk_encoding_utf8_softbank);

  // ---- Korean (EUC-KR, CP949)
  define_encoding("EUC_KR", &nk_encoding_euc_kr);
  define_encoding("CP949", &nk_encoding_cp949);

  // ---- Simplified Chinese (GB2312, GB12345, GBK, GB18030)
  define_encoding("GB2312", &nk_encoding_gb2312);
  define_encoding("GB12345", &nk_encoding_gb12345);
  define_encoding("GBK", &nk_encoding_gbk);
  define_encoding("GB18030", &nk_encoding_gb18030);

  // ---- Traditional Chinese (Big5, CP950, Big5-HKSCS, CP951, Big5-UAO, EUC-TW)
  define_encoding("BIG5", &nk_encoding_big5);
  define_encoding("CP950", &nk_encoding_cp950);
  define_encoding("BIG5_HKSCS", &nk_encoding_big5_hkscs);
  define_encoding("CP951", &nk_encoding_cp951);
  define_encoding("BIG5_UAO", &nk_encoding_big5_uao);
  define_encoding("EUC_TW", &nk_encoding_euc_tw);

  // ---- Special (MacJapanese, Emacs-Mule)
  define_encoding("MAC_JAPANESE", &nk_encoding_mac_japanese);
  define_encoding("EMACS_MULE", &nk_encoding_emacs_mule);
  define_encoding("STATELESS_ISO_2022_JP", &nk_encoding_stateless_iso_2022_jp);
  define_encoding("STATELESS_ISO_2022_JP_KDDI", &nk_encoding_stateless_iso_2022_jp_kddi);

  // ---- Single-byte (the remaining single-byte encodings)
  define_encoding("ISO_8859_2", &nk_encoding_iso_8859_2);
  define_encoding("ISO_8859_3", &nk_encoding_iso_8859_3);
  define_encoding("ISO_8859_4", &nk_encoding_iso_8859_4);
  define_encoding("ISO_8859_5", &nk_encoding_iso_8859_5);
  define_encoding("ISO_8859_6", &nk_encoding_iso_8859_6);
  define_encoding("ISO_8859_7", &nk_encoding_iso_8859_7);
  define_encoding("ISO_8859_8", &nk_encoding_iso_8859_8);
  define_encoding("ISO_8859_9", &nk_encoding_iso_8859_9);
  define_encoding("ISO_8859_10", &nk_encoding_iso_8859_10);
  define_encoding("ISO_8859_11", &nk_encoding_iso_8859_11);
  define_encoding("ISO_8859_13", &nk_encoding_iso_8859_13);
  define_encoding("ISO_8859_14", &nk_encoding_iso_8859_14);
  define_encoding("ISO_8859_15", &nk_encoding_iso_8859_15);
  define_encoding("ISO_8859_16", &nk_encoding_iso_8859_16);
  define_encoding("WINDOWS_1250", &nk_encoding_windows_1250);
  define_encoding("WINDOWS_1251", &nk_encoding_windows_1251);
  define_encoding("WINDOWS_1252", &nk_encoding_windows_1252);
  define_encoding("WINDOWS_1253", &nk_encoding_windows_1253);
  define_encoding("WINDOWS_1254", &nk_encoding_windows_1254);
  define_encoding("WINDOWS_1255", &nk_encoding_windows_1255);
  define_encoding("WINDOWS_1256", &nk_encoding_windows_1256);
  define_encoding("WINDOWS_1257", &nk_encoding_windows_1257);
  define_encoding("WINDOWS_1258", &nk_encoding_windows_1258);
  define_encoding("WINDOWS_874", &nk_encoding_windows_874);
  define_encoding("KOI8_R", &nk_encoding_koi8_r);
  define_encoding("KOI8_U", &nk_encoding_koi8_u);
  define_encoding("TIS_620", &nk_encoding_tis_620);
  define_encoding("IBM437", &nk_encoding_ibm437);
  define_encoding("IBM720", &nk_encoding_ibm720);
  define_encoding("IBM737", &nk_encoding_ibm737);
  define_encoding("IBM775", &nk_encoding_ibm775);
  define_encoding("CP850", &nk_encoding_cp850);
  define_encoding("IBM852", &nk_encoding_ibm852);
  define_encoding("CP852", &nk_encoding_cp852);
  define_encoding("IBM855", &nk_encoding_ibm855);
  define_encoding("CP855", &nk_encoding_cp855);
  define_encoding("IBM857", &nk_encoding_ibm857);
  define_encoding("IBM860", &nk_encoding_ibm860);
  define_encoding("IBM861", &nk_encoding_ibm861);
  define_encoding("IBM862", &nk_encoding_ibm862);
  define_encoding("IBM863", &nk_encoding_ibm863);
  define_encoding("IBM864", &nk_encoding_ibm864);
  define_encoding("IBM865", &nk_encoding_ibm865);
  define_encoding("IBM866", &nk_encoding_ibm866);
  define_encoding("IBM869", &nk_encoding_ibm869);
  define_encoding("MAC_CENT_EURO", &nk_encoding_mac_cent_euro);
  define_encoding("MAC_CROATIAN", &nk_encoding_mac_croatian);
  define_encoding("MAC_CYRILLIC", &nk_encoding_mac_cyrillic);
  define_encoding("MAC_GREEK", &nk_encoding_mac_greek);
  define_encoding("MAC_ICELAND", &nk_encoding_mac_iceland);
  define_encoding("MAC_ROMAN", &nk_encoding_mac_roman);
  define_encoding("MAC_ROMANIA", &nk_encoding_mac_romania);
  define_encoding("MAC_THAI", &nk_encoding_mac_thai);
  define_encoding("MAC_TURKISH", &nk_encoding_mac_turkish);
  define_encoding("MAC_UKRAINE", &nk_encoding_mac_ukraine);
  define_encoding("GB1988", &nk_encoding_gb1988);

  /*
   * A cache of the derived ranges and strings of the properties (an
   * `nk_prop_cache_t`), which `Naraku::C.prop_cache_new` makes and
   * `Naraku::C.prop_cache_free` frees (it is also freed with its object).
   */
  c_cPropCache = rb_define_class_under(mC, "PropCache", rb_cObject);
  rb_undef_alloc_func(c_cPropCache);

  /*
   * A cache of the boundaries of the grapheme clusters of a text (an
   * `nk_grapheme_cache_t` and its storage), which the functions of the
   * boundaries (`Naraku::C.encoding_grapheme_is_boundary` and the others)
   * take: `allocate` makes one, and `Naraku::C.grapheme_cache_init`
   * initializes it. `Naraku::C.grapheme_cache_t` reads its fields.
   */
  VALUE cGraphemeCache = rb_define_class_under(mC, "GraphemeCache", rb_cObject);
  rb_define_alloc_func(cGraphemeCache, grapheme_cache_alloc);

  rb_define_module_function(mC, "encoding_t", c_encoding_t, 1);
  rb_define_module_function(mC, "prop_lookup", c_prop_lookup, 1);
  rb_define_module_function(mC, "prop_name_lookup", c_prop_name_lookup, 1);
  rb_define_module_function(mC, "encoding_prop_kind", c_encoding_prop_kind, 3);
  rb_define_module_function(mC, "encoding_has", c_encoding_has, 4);
  rb_define_module_function(mC, "unicode_is_upper_or_titlecase", c_unicode_is_upper_or_titlecase, 2);
  rb_define_module_function(mC, "encoding_starts_constant", c_encoding_starts_constant, 4);
  rb_define_module_function(mC, "prop_cache_new", c_prop_cache_new, 0);
  rb_define_module_function(mC, "prop_cache_free", c_prop_cache_free, 1);
  rb_define_module_function(mC, "encoding_prop_ranges_cached", c_encoding_prop_ranges_cached, 4);
  rb_define_module_function(mC, "encoding_string_prop_kind", c_encoding_string_prop_kind, 3);
  rb_define_module_function(mC, "encoding_string_prop_strings_cached", c_encoding_string_prop_strings_cached, 4);
  rb_define_module_function(mC, "char_name_strings", c_char_name_strings, 1);
  rb_define_module_function(mC, "encoding_char_name_lookup", c_encoding_char_name_lookup, 3);
  rb_define_module_function(mC, "case_fold_valid", c_case_fold_valid, 1);
  rb_define_module_function(mC, "encoding_fold", c_encoding_fold, 4);
  rb_define_module_function(mC, "encoding_unfold", c_encoding_unfold, 5);
  rb_define_module_function(mC, "encoding_unfold_exact", c_encoding_unfold_exact, 5);
  rb_define_module_function(mC, "encoding_fold_classes", c_encoding_fold_classes, 4);
  rb_define_module_function(mC, "encoding_case_map", c_encoding_case_map, 7);
  rb_define_module_function(mC, "encoding_case_map_bound", c_encoding_case_map_bound, 3);
  rb_define_module_function(mC, "encoding_case_map_code", c_encoding_case_map_code, 5);
  rb_define_module_function(mC, "encoding_normalize", c_encoding_normalize, 5);
  rb_define_module_function(mC, "encoding_normalize_bound", c_encoding_normalize_bound, 3);
  rb_define_module_function(mC, "encoding_is_normalized", c_encoding_is_normalized, 4);
  rb_define_module_function(mC, "encoding_normalized_span", c_encoding_normalized_span, 4);
  rb_define_module_function(mC, "encoding_grapheme_next", c_encoding_grapheme_next, 4);
  rb_define_module_function(mC, "encoding_grapheme_count", c_encoding_grapheme_count, 3);
  rb_define_module_function(mC, "grapheme_cache_t", c_grapheme_cache_t, 1);
  rb_define_module_function(mC, "grapheme_cache_init", c_grapheme_cache_init, 2);
  rb_define_module_function(mC, "encoding_grapheme_is_boundary", c_encoding_grapheme_is_boundary, 5);
  rb_define_module_function(mC, "encoding_grapheme_next_boundary", c_encoding_grapheme_next_boundary, 5);
  rb_define_module_function(mC, "encoding_grapheme_prev_boundary", c_encoding_grapheme_prev_boundary, 5);

  /* The charsets of an encoding (`nk_charset_mode_t`), the `m` of the functions. */
  DEFINE_CONSTANT(NK_CHARSET_COMPAT);
  DEFINE_CONSTANT(NK_CHARSET_CONSISTENT);

  /* The kinds of property that a name names (`nk_prop_name_kind_t`), the `kind` of an `nk_prop_name_t`. */
  DEFINE_CONSTANT(NK_PROP_NAME_CHAR);
  DEFINE_CONSTANT(NK_PROP_NAME_STRING);

  /* How a charset has a property (`nk_prop_kind_t`). */
  DEFINE_CONSTANT(NK_PROP_UNSUPPORTED);
  DEFINE_CONSTANT(NK_PROP_STATIC);
  DEFINE_CONSTANT(NK_PROP_DERIVED);

  /* What a name of a character names (`nk_char_name_kind_t`), the `kind` of an `nk_char_name_t`. */
  DEFINE_CONSTANT(NK_CHAR_NAME_CHAR);
  DEFINE_CONSTANT(NK_CHAR_NAME_SEQUENCE);

  /* The largest number of the characters that a name names (`NK_MAX_CHAR_NAME_CODES`). */
  rb_define_const(mC, "MAX_CHAR_NAME_CODES", INT2FIX(NK_MAX_CHAR_NAME_CODES));

  /* The kinds of case folding (`nk_case_fold_kind_t`), the `kind` of an `nk_case_fold_t`. */
  DEFINE_CONSTANT(NK_CASE_FOLD_FULL);
  DEFINE_CONSTANT(NK_CASE_FOLD_SIMPLE);

  /* The locales of case folding (`nk_case_fold_locale_t`), the `locale` of an `nk_case_fold_t`. */
  DEFINE_CONSTANT(NK_CASE_FOLD_LOCALE_NONE);
  DEFINE_CONSTANT(NK_CASE_FOLD_LOCALE_TURKIC);
  DEFINE_CONSTANT(NK_CASE_FOLD_LOCALE_LITHUANIAN);
  DEFINE_CONSTANT(NK_CASE_FOLD_LOCALE_ASCII);

  /* The maximum number of the codes that a code folds to (`NK_MAX_FOLD_LEN`). */
  rb_define_const(mC, "MAX_FOLD_LEN", INT2FIX(NK_MAX_FOLD_LEN));
  /*
   * The maximum number of the items of `encoding_unfold` for any charset
   * (`NK_MAX_UNFOLD_ITEMS`, `naraku/unfold_limit.h`).
   */
  rb_define_const(mC, "MAX_UNFOLD_ITEMS", INT2FIX(NK_MAX_UNFOLD_ITEMS));

  /* The operations of case mapping (`nk_case_map_op_t`). */
  DEFINE_CONSTANT(NK_CASE_MAP_UPCASE);
  DEFINE_CONSTANT(NK_CASE_MAP_DOWNCASE);
  DEFINE_CONSTANT(NK_CASE_MAP_CAPITALIZE);
  DEFINE_CONSTANT(NK_CASE_MAP_SWAPCASE);
  DEFINE_CONSTANT(NK_CASE_MAP_FOLD);

  /* The locales of case mapping (`nk_case_map_locale_t`). */
  DEFINE_CONSTANT(NK_CASE_MAP_LOCALE_NONE);
  DEFINE_CONSTANT(NK_CASE_MAP_LOCALE_TURKIC);
  DEFINE_CONSTANT(NK_CASE_MAP_LOCALE_LITHUANIAN);
  DEFINE_CONSTANT(NK_CASE_MAP_LOCALE_ASCII);

  /* The maximum number of the codes that one code maps to (`NK_MAX_CASE_MAP_LEN`). */
  rb_define_const(mC, "MAX_CASE_MAP_LEN", INT2FIX(NK_MAX_CASE_MAP_LEN));
  /*
   * The state of a case mapping at the start of the text
   * (`NK_CASE_MAP_STATE_INIT`), an `nk_case_map_state_t`.
   */
  rb_define_const(mC, "CASE_MAP_STATE_INIT", case_map_state_init());

  /* The normalization forms of Unicode (`nk_normalization_form_t`). */
  DEFINE_CONSTANT(NK_NORMALIZATION_NFC);
  DEFINE_CONSTANT(NK_NORMALIZATION_NFD);
  DEFINE_CONSTANT(NK_NORMALIZATION_NFKC);
  DEFINE_CONSTANT(NK_NORMALIZATION_NFKD);

  /*
   * The state of a scan of the grapheme clusters at the start of the text
   * (`NK_GRAPHEME_STATE_INIT`), an `nk_grapheme_state_t`.
   */
  rb_define_const(mC, "GRAPHEME_STATE_INIT", grapheme_state_init());

  /*
   * The version of Unicode of the Unicode charset (`NK_UNICODE_VERSION`,
   * `naraku/unicode_versions.h`), as `(major << 16) | (minor << 8) | update`.
   */
  rb_define_const(mC, "UNICODE_VERSION", UINT2NUM(NK_UNICODE_VERSION));
  /*
   * The oldest version of Unicode that `unicode_is_upper_or_titlecase`
   * answers for (`NK_UNICODE_OLDEST_VERSION`), in the form of
   * `UNICODE_VERSION`.
   */
  rb_define_const(mC, "UNICODE_OLDEST_VERSION", UINT2NUM(NK_UNICODE_OLDEST_VERSION));
}
