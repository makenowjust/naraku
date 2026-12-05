#include "naraku_ext.h"

#include <naraku/encoding.h>
#include <naraku/internal/syntax.h>  // for ink_lookup_prop_name and ink_lookup_char_name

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
// `Naraku::C::EncodingCache`: an `nk_encoding_cache_t`
// ----------------------------------------------------------------------------

typedef struct {
  // `NULL` after `encoding_cache_free`.
  nk_encoding_cache_t* cache;
} encoding_cache_t;

static void encoding_cache_free(void* ptr) {
  encoding_cache_t* data = (encoding_cache_t*)ptr;
  if (data->cache != NULL) {
    nk_encoding_cache_free(data->cache);
  }
  xfree(data);
}

static const rb_data_type_t encoding_cache_type = {
  .wrap_struct_name = "Naraku::C::EncodingCache",
  .function = {.dmark = NULL, .dfree = encoding_cache_free, .dsize = NULL},
  .flags = RUBY_TYPED_FREE_IMMEDIATELY,
};

static VALUE c_cEncodingCache;

// The cache of a `Naraku::C::EncodingCache` that is not freed.
static nk_encoding_cache_t* encoding_cache_get(VALUE obj) {
  encoding_cache_t* data = (encoding_cache_t*)rb_check_typeddata(obj, &encoding_cache_type);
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

static VALUE c_prop_lookup(VALUE self, VALUE name) {
  StringValue(name);
  nk_char_prop_t char_prop = 0;
  naraku_c_check_error(nk_prop_lookup(NARAKU_BYTES_PTR(name), NARAKU_BYTES_LEN(name), &char_prop));
  return UINT2NUM(char_prop);
}

static VALUE c_prop_name_lookup(VALUE self, VALUE name) {
  StringValue(name);
  nk_prop_name_t prop = {NK_PROP_NAME_CHAR, 0, 0};
  naraku_c_check_error(nk_prop_name_lookup(NARAKU_BYTES_PTR(name), NARAKU_BYTES_LEN(name), &prop));
  return naraku_c_prop_name_new(&prop);
}

static VALUE c_encoding_prop_kind(VALUE self, VALUE enc, VALUE m, VALUE char_prop) {
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  nk_charset_mode_t mode = naraku_c_charset_mode(m);
  return INT2FIX(nk_encoding_prop_kind(encoding, mode, NUM2UINT(char_prop)));
}

static VALUE c_encoding_has(VALUE self, VALUE enc, VALUE m, VALUE code, VALUE char_prop) {
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  nk_charset_mode_t mode = naraku_c_charset_mode(m);
  return NK_RBOOL(nk_encoding_has(encoding, mode, NUM2UINT(code), NUM2UINT(char_prop)));
}

static VALUE c_unicode_is_upper_or_titlecase(VALUE self, VALUE code, VALUE unicode_version) {
  return NK_RBOOL(nk_unicode_is_upper_or_titlecase(NUM2UINT(code), NUM2UINT(unicode_version)));
}

static VALUE c_encoding_starts_constant(VALUE self, VALUE enc, VALUE m, VALUE code, VALUE unicode_version) {
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  nk_charset_mode_t mode = naraku_c_charset_mode(m);
  return NK_RBOOL(nk_encoding_starts_constant(encoding, mode, NUM2UINT(code), NUM2UINT(unicode_version)));
}

static VALUE c_encoding_cache_new(VALUE self) {
  encoding_cache_t* data;
  VALUE obj = TypedData_Make_Struct(c_cEncodingCache, encoding_cache_t, &encoding_cache_type, data);
  data->cache = nk_encoding_cache_new();
  return data->cache != NULL ? obj : Qnil;
}

static VALUE c_encoding_cache_free(VALUE self, VALUE cache) {
  encoding_cache_t* data = (encoding_cache_t*)rb_check_typeddata(cache, &encoding_cache_type);
  nk_encoding_cache_free(encoding_cache_get(cache));
  data->cache = NULL;
  return Qnil;
}

static VALUE c_encoding_prop_ranges_cached(VALUE self, VALUE enc, VALUE m, VALUE char_prop, VALUE cache) {
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  nk_charset_mode_t mode = naraku_c_charset_mode(m);
  nk_char_prop_t prop = NUM2UINT(char_prop);
  nk_ranges_t ranges = {0, NULL};
  naraku_c_check_error(nk_encoding_prop_ranges_cached(encoding, mode, prop, encoding_cache_get(cache), &ranges));
  VALUE ary = rb_ary_new_capa((long)ranges.len);
  for (size_t i = 0; i < ranges.len; i++) {
    rb_ary_push(ary, rb_obj_freeze(rb_range_new(UINT2NUM(ranges.ranges[i].first), UINT2NUM(ranges.ranges[i].last), 0)));
  }
  RB_GC_GUARD(cache);
  return rb_obj_freeze(ary);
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

static VALUE c_encoding_string_prop_kind(VALUE self, VALUE enc, VALUE m, VALUE string_prop) {
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  nk_charset_mode_t mode = naraku_c_charset_mode(m);
  return INT2FIX(nk_encoding_string_prop_kind(encoding, mode, NUM2UINT(string_prop)));
}

static VALUE c_encoding_string_prop_strings_cached(VALUE self, VALUE enc, VALUE m, VALUE string_prop, VALUE cache) {
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  nk_charset_mode_t mode = naraku_c_charset_mode(m);
  nk_string_prop_t prop = NUM2UINT(string_prop);
  nk_strings_t strings = {0, 0, NULL};
  naraku_c_check_error(
    nk_encoding_string_prop_strings_cached(encoding, mode, prop, encoding_cache_get(cache), &strings)
  );
  VALUE ary = strings_new(&strings);
  for (long i = 0; i < RARRAY_LEN(ary); i++) {
    rb_obj_freeze(RARRAY_AREF(ary, i));
  }
  RB_GC_GUARD(cache);
  return rb_obj_freeze(ary);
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

static VALUE c_char_name_strings(VALUE self, VALUE char_name) {
  nk_char_name_t value = char_name_get(char_name);
  nk_strings_t strings = nk_char_name_strings(&value);
  return strings_new(&strings);
}

static VALUE c_encoding_char_name_lookup(VALUE self, VALUE enc, VALUE m, VALUE name) {
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  nk_charset_mode_t mode = naraku_c_charset_mode(m);
  StringValue(name);
  nk_char_name_t char_name = {NK_CHAR_NAME_CHAR, {0}};
  naraku_c_check_error(
    nk_encoding_char_name_lookup(encoding, mode, NARAKU_BYTES_PTR(name), NARAKU_BYTES_LEN(name), &char_name)
  );
  return char_name_new(&char_name);
}

// `[:char, codes]` for a character, or `[:sequence, codes]` for a named
// character sequence.
static VALUE char_name_to_ruby(const nk_char_name_t* char_name) {
  // The codes are the one string of `nk_char_name_strings`.
  nk_strings_t strings = nk_char_name_strings(char_name);
  VALUE codes = codes_to_array(&strings.data[1], strings.data[0]);
  VALUE kind = ID2SYM(rb_intern(char_name->kind == NK_CHAR_NAME_CHAR ? "char" : "sequence"));
  return rb_ary_new_from_args(2, kind, codes);
}

// The name `name` (a String of the bytes in the encoding) as a buffer of the
// parser.
static nk_pbuf_t name_buf_of(VALUE name) {
  nk_pbuf_t name_buf = {
    .type = NK_PBUF_VIEW,
    .bytes = BYTES_PTR(name),
    .bytes_end = BYTES_PTR(name) + BYTES_LEN(name),
  };
  return name_buf;
}

// Returns `[:char, char_prop]` or `[:string, string_prop]`: the property that
// the name of `\p{...}` (in the encoding) names at a place of the charset of
// `mode` in a pattern, under `(*class_sets)` if `class_sets` and under
// `(*string_escapes)` if `string_escapes` (`ink_lookup_prop_name`). Raises
// the error of the pattern otherwise.
static VALUE encoding_lookup_prop_name(VALUE self, VALUE name, VALUE mode, VALUE class_sets, VALUE string_escapes) {
  StringValue(name);
  nk_pbuf_t name_buf = name_buf_of(name);
  nk_prop_name_t prop;
  nk_error_t err = ink_lookup_prop_name(
    naraku_encoding_get(self),
    get_mode(mode),
    RTEST(class_sets),
    RTEST(string_escapes),
    &name_buf,
    &prop
  );
  RB_GC_GUARD(name);
  if (err != NK_SUCCESS) {
    naraku_raise_error(err);
  }
  if (prop.kind == NK_PROP_NAME_CHAR) {
    return rb_ary_new_from_args(2, ID2SYM(rb_intern("char")), UINT2NUM(prop.char_prop));
  }
  return rb_ary_new_from_args(2, ID2SYM(rb_intern("string")), UINT2NUM(prop.string_prop));
}

// Returns `[:char, [code]]` or `[:sequence, codes]`: the characters that the
// name of `\N{...}` (in the encoding) names at a place of the charset of
// `mode` in a pattern, under `(*string_escapes)` if `string_escapes`
// (`ink_lookup_char_name`). Raises the error of the pattern otherwise.
static VALUE encoding_lookup_char_name(VALUE self, VALUE name, VALUE mode, VALUE string_escapes) {
  StringValue(name);
  nk_pbuf_t name_buf = name_buf_of(name);
  nk_char_name_t char_name;
  nk_error_t err =
    ink_lookup_char_name(naraku_encoding_get(self), get_mode(mode), RTEST(string_escapes), &name_buf, &char_name);
  RB_GC_GUARD(name);
  if (err != NK_SUCCESS) {
    naraku_raise_error(err);
  }
  return char_name_to_ruby(&char_name);
}

// ----------------------------------------------------------------------------
// Case folding
// ----------------------------------------------------------------------------

static VALUE c_case_fold_valid(VALUE self, VALUE case_fold) {
  return NK_RBOOL(nk_case_fold_valid(naraku_c_case_fold_get(case_fold)));
}

static VALUE c_encoding_fold(VALUE self, VALUE enc, VALUE m, VALUE case_fold, VALUE code) {
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  nk_charset_mode_t mode = naraku_c_charset_mode(m);
  nk_case_fold_t fold = naraku_c_case_fold_get(case_fold);
  uint32_t folded[NK_MAX_FOLD_LEN];
  size_t len = nk_encoding_fold(encoding, mode, fold, NUM2UINT(code), folded);
  return naraku_c_codes_new(folded, len);
}

typedef size_t
unfold_t(const nk_encoding_t*, nk_charset_mode_t, nk_case_fold_t, const uint32_t*, size_t, nk_unfold_item_t*);

// `nk_encoding_unfold` or `nk_encoding_unfold_exact`: the items.
static VALUE unfold(unfold_t* function, VALUE enc, VALUE m, VALUE case_fold, VALUE codes) {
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
  nk_unfold_item_t items[NK_MAX_UNFOLD_ITEMS];
  size_t written = function(encoding, mode, fold, folded, (size_t)len, items);
  VALUE ary = rb_ary_new_capa((long)written);
  for (size_t i = 0; i < written; i++) {
    VALUE h = rb_hash_new();
    SET(h, "folded_len", SIZET2NUM(items[i].folded_len));
    SET(h, "code", UINT2NUM(items[i].code));
    rb_ary_push(ary, h);
  }
  return ary;
}

static VALUE c_encoding_unfold(VALUE self, VALUE enc, VALUE m, VALUE case_fold, VALUE codes) {
  return unfold(nk_encoding_unfold, enc, m, case_fold, codes);
}

static VALUE c_encoding_unfold_exact(VALUE self, VALUE enc, VALUE m, VALUE case_fold, VALUE codes) {
  return unfold(nk_encoding_unfold_exact, enc, m, case_fold, codes);
}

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

static VALUE c_encoding_fold_classes_cached(VALUE self, VALUE enc, VALUE m, VALUE case_fold, VALUE cache) {
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  nk_charset_mode_t mode = naraku_c_charset_mode(m);
  nk_case_fold_t fold = naraku_c_case_fold_get(case_fold);
  const uint32_t* classes = NULL;
  size_t len = 0;
  naraku_c_check_error(
    nk_encoding_fold_classes_cached(encoding, mode, fold, encoding_cache_get(cache), &classes, &len)
  );
  VALUE ary = rb_obj_freeze(naraku_c_codes_new(classes, len));
  RB_GC_GUARD(cache);
  return ary;
}

static VALUE
c_encoding_folded_from_others_cached(VALUE self, VALUE enc, VALUE m, VALUE case_fold, VALUE cache, VALUE code) {
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  nk_charset_mode_t mode = naraku_c_charset_mode(m);
  nk_case_fold_t fold = naraku_c_case_fold_get(case_fold);
  uint32_t c = NUM2UINT(code);
  bool folded = false;
  naraku_c_check_error(
    nk_encoding_folded_from_others_cached(encoding, mode, fold, encoding_cache_get(cache), c, &folded)
  );
  RB_GC_GUARD(cache);
  return NK_RBOOL(folded);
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

static VALUE c_encoding_case_map_bound(VALUE self, VALUE enc, VALUE op, VALUE n) {
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  nk_case_map_op_t operation = get_case_map_op(op);
  return SIZET2NUM(nk_encoding_case_map_bound(encoding, operation, NUM2SIZET(n)));
}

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

static VALUE c_encoding_normalize_bound(VALUE self, VALUE enc, VALUE form, VALUE n) {
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  nk_normalization_form_t f = (nk_normalization_form_t)NUM2INT(form);
  return SIZET2NUM(nk_encoding_normalize_bound(encoding, f, NUM2SIZET(n)));
}

static VALUE c_encoding_is_normalized(VALUE self, VALUE enc, VALUE m, VALUE form, VALUE src) {
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  nk_charset_mode_t mode = naraku_c_charset_mode(m);
  nk_normalization_form_t f = (nk_normalization_form_t)NUM2INT(form);
  StringValue(src);
  bool normalized = false;
  naraku_c_check_error(
    nk_encoding_is_normalized(encoding, mode, f, NARAKU_BYTES_PTR(src), NARAKU_BYTES_LEN(src), &normalized)
  );
  return NK_RBOOL(normalized);
}

static VALUE c_encoding_normalized_span(VALUE self, VALUE enc, VALUE m, VALUE form, VALUE src) {
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  nk_charset_mode_t mode = naraku_c_charset_mode(m);
  nk_normalization_form_t f = (nk_normalization_form_t)NUM2INT(form);
  StringValue(src);
  size_t span = 0;
  naraku_c_check_error(
    nk_encoding_normalized_span(encoding, mode, f, NARAKU_BYTES_PTR(src), NARAKU_BYTES_LEN(src), &span)
  );
  return SIZET2NUM(span);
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

static VALUE c_encoding_grapheme_count(VALUE self, VALUE enc, VALUE m, VALUE bytes) {
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  nk_charset_mode_t mode = naraku_c_charset_mode(m);
  StringValue(bytes);
  return SIZET2NUM(nk_encoding_grapheme_count(encoding, mode, NARAKU_BYTES_PTR(bytes), NARAKU_BYTES_LEN(bytes)));
}

static VALUE c_grapheme_cache_t(VALUE self, VALUE cache) {
  grapheme_cache_t* data = grapheme_cache_get(cache);
  VALUE h = rb_hash_new();
  SET(h, "bits_cap", SIZET2NUM(data->cache.bits_cap));
  SET(h, "origin", SIZET2NUM(data->cache.origin));
  SET(h, "scanned_to", SIZET2NUM(data->cache.scanned_to));
  SET(h, "state", grapheme_state_new(data->cache.state));
  return h;
}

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

#define DEFINE_CONSTANT(name) rb_define_const(mC, &(#name)[sizeof("NK_") - 1], INT2FIX(name))

static void define_encoding(const char* const_name, const nk_encoding_t* enc) {
  rb_define_const(c_cEncoding, const_name, TypedData_Wrap_Struct(c_cEncoding, &encoding_type, (void*)enc));
}

void Init_naraku_encoding(void) {
  VALUE mNaraku = rb_define_module("Naraku");
  VALUE mC = rb_define_module_under(mNaraku, "C");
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

  c_cEncodingCache = rb_define_class_under(mC, "EncodingCache", rb_cObject);
  rb_undef_alloc_func(c_cEncodingCache);

  VALUE cGraphemeCache = rb_define_class_under(mC, "GraphemeCache", rb_cObject);
  rb_define_alloc_func(cGraphemeCache, grapheme_cache_alloc);

  rb_define_module_function(mC, "encoding_t", c_encoding_t, 1);
  rb_define_module_function(mC, "prop_lookup", c_prop_lookup, 1);
  rb_define_module_function(mC, "prop_name_lookup", c_prop_name_lookup, 1);
  rb_define_module_function(mC, "encoding_prop_kind", c_encoding_prop_kind, 3);
  rb_define_module_function(mC, "encoding_has", c_encoding_has, 4);
  rb_define_module_function(mC, "unicode_is_upper_or_titlecase", c_unicode_is_upper_or_titlecase, 2);
  rb_define_module_function(mC, "encoding_starts_constant", c_encoding_starts_constant, 4);
  rb_define_module_function(mC, "encoding_cache_new", c_encoding_cache_new, 0);
  rb_define_module_function(mC, "encoding_cache_free", c_encoding_cache_free, 1);
  rb_define_module_function(mC, "encoding_prop_ranges_cached", c_encoding_prop_ranges_cached, 4);
  rb_define_module_function(mC, "encoding_string_prop_kind", c_encoding_string_prop_kind, 3);
  rb_define_module_function(mC, "encoding_string_prop_strings_cached", c_encoding_string_prop_strings_cached, 4);
  rb_define_module_function(mC, "char_name_strings", c_char_name_strings, 1);
  rb_define_module_function(mC, "encoding_char_name_lookup", c_encoding_char_name_lookup, 3);
  rb_define_method(c_cEncoding, "_lookup_prop_name", encoding_lookup_prop_name, 4);
  rb_define_method(c_cEncoding, "_lookup_char_name", encoding_lookup_char_name, 3);
  rb_define_module_function(mC, "case_fold_valid", c_case_fold_valid, 1);
  rb_define_module_function(mC, "encoding_fold", c_encoding_fold, 4);
  rb_define_module_function(mC, "encoding_unfold", c_encoding_unfold, 4);
  rb_define_module_function(mC, "encoding_unfold_exact", c_encoding_unfold_exact, 4);
  rb_define_module_function(mC, "encoding_fold_classes", c_encoding_fold_classes, 4);
  rb_define_module_function(mC, "encoding_fold_classes_cached", c_encoding_fold_classes_cached, 4);
  rb_define_module_function(mC, "encoding_folded_from_others_cached", c_encoding_folded_from_others_cached, 5);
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

  DEFINE_CONSTANT(NK_CHARSET_COMPAT);
  DEFINE_CONSTANT(NK_CHARSET_CONSISTENT);

  DEFINE_CONSTANT(NK_PROP_NAME_CHAR);
  DEFINE_CONSTANT(NK_PROP_NAME_STRING);

  DEFINE_CONSTANT(NK_PROP_UNSUPPORTED);
  DEFINE_CONSTANT(NK_PROP_STATIC);
  DEFINE_CONSTANT(NK_PROP_DERIVED);

  DEFINE_CONSTANT(NK_CHAR_NAME_CHAR);
  DEFINE_CONSTANT(NK_CHAR_NAME_SEQUENCE);

  rb_define_const(mC, "MAX_CHAR_NAME_CODES", INT2FIX(NK_MAX_CHAR_NAME_CODES));

  DEFINE_CONSTANT(NK_CASE_FOLD_FULL);
  DEFINE_CONSTANT(NK_CASE_FOLD_SIMPLE);

  DEFINE_CONSTANT(NK_CASE_FOLD_LOCALE_NONE);
  DEFINE_CONSTANT(NK_CASE_FOLD_LOCALE_TURKIC);
  DEFINE_CONSTANT(NK_CASE_FOLD_LOCALE_LITHUANIAN);
  DEFINE_CONSTANT(NK_CASE_FOLD_LOCALE_ASCII);

  rb_define_const(mC, "MAX_FOLD_LEN", INT2FIX(NK_MAX_FOLD_LEN));
  rb_define_const(mC, "MAX_UNFOLD_ITEMS", INT2FIX(NK_MAX_UNFOLD_ITEMS));

  DEFINE_CONSTANT(NK_CASE_MAP_UPCASE);
  DEFINE_CONSTANT(NK_CASE_MAP_DOWNCASE);
  DEFINE_CONSTANT(NK_CASE_MAP_CAPITALIZE);
  DEFINE_CONSTANT(NK_CASE_MAP_SWAPCASE);
  DEFINE_CONSTANT(NK_CASE_MAP_FOLD);

  DEFINE_CONSTANT(NK_CASE_MAP_LOCALE_NONE);
  DEFINE_CONSTANT(NK_CASE_MAP_LOCALE_TURKIC);
  DEFINE_CONSTANT(NK_CASE_MAP_LOCALE_LITHUANIAN);
  DEFINE_CONSTANT(NK_CASE_MAP_LOCALE_ASCII);

  rb_define_const(mC, "MAX_CASE_MAP_LEN", INT2FIX(NK_MAX_CASE_MAP_LEN));
  rb_define_const(mC, "CASE_MAP_STATE_INIT", case_map_state_init());

  DEFINE_CONSTANT(NK_NORMALIZATION_NFC);
  DEFINE_CONSTANT(NK_NORMALIZATION_NFD);
  DEFINE_CONSTANT(NK_NORMALIZATION_NFKC);
  DEFINE_CONSTANT(NK_NORMALIZATION_NFKD);

  rb_define_const(mC, "GRAPHEME_STATE_INIT", grapheme_state_init());

  rb_define_const(mC, "UNICODE_VERSION", UINT2NUM(NK_UNICODE_VERSION));
  rb_define_const(mC, "UNICODE_OLDEST_VERSION", UINT2NUM(NK_UNICODE_OLDEST_VERSION));
  // The properties of the character types and of the POSIX brackets.
  rb_define_const(c_cEncoding, "CHAR_PROP_ALPHA", UINT2NUM(NK_CHAR_PROP_ALPHA));
  rb_define_const(c_cEncoding, "CHAR_PROP_BLANK", UINT2NUM(NK_CHAR_PROP_BLANK));
  rb_define_const(c_cEncoding, "CHAR_PROP_CNTRL", UINT2NUM(NK_CHAR_PROP_CNTRL));
  rb_define_const(c_cEncoding, "CHAR_PROP_DIGIT", UINT2NUM(NK_CHAR_PROP_DIGIT));
  rb_define_const(c_cEncoding, "CHAR_PROP_GRAPH", UINT2NUM(NK_CHAR_PROP_GRAPH));
  rb_define_const(c_cEncoding, "CHAR_PROP_LOWER", UINT2NUM(NK_CHAR_PROP_LOWER));
  rb_define_const(c_cEncoding, "CHAR_PROP_PRINT", UINT2NUM(NK_CHAR_PROP_PRINT));
  rb_define_const(c_cEncoding, "CHAR_PROP_XPOSIXPUNCT", UINT2NUM(NK_CHAR_PROP_XPOSIXPUNCT));
  rb_define_const(c_cEncoding, "CHAR_PROP_SPACE", UINT2NUM(NK_CHAR_PROP_SPACE));
  rb_define_const(c_cEncoding, "CHAR_PROP_UPPER", UINT2NUM(NK_CHAR_PROP_UPPER));
  rb_define_const(c_cEncoding, "CHAR_PROP_XDIGIT", UINT2NUM(NK_CHAR_PROP_XDIGIT));
  rb_define_const(c_cEncoding, "CHAR_PROP_WORD", UINT2NUM(NK_CHAR_PROP_WORD));
  rb_define_const(c_cEncoding, "CHAR_PROP_ALNUM", UINT2NUM(NK_CHAR_PROP_ALNUM));
  rb_define_const(c_cEncoding, "CHAR_PROP_ASCII", UINT2NUM(NK_CHAR_PROP_ASCII));
}
