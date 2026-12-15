#include "naraku_ext.h"

#include <naraku/scheme.h>

#include <string.h>

// ============================================================================
//
// `Naraku::C`: the scheme API (`naraku/scheme.h`).
//
// ============================================================================

#define SET(h, key, value) rb_hash_aset((h), ID2SYM(rb_intern(key)), (value))

#define HEAD_CACHE_NO_SCHEME (-1)

typedef struct {
  nk_head_cache_t cache;
  bool initialized;
  // Valid only for the scheme and the text that it was first used with.
  int scheme;
  VALUE text;
} head_cache_t;

static void head_cache_mark(void* ptr) {
  rb_gc_mark(((head_cache_t*)ptr)->text);
}

static void head_cache_free(void* ptr) {
  head_cache_t* data = (head_cache_t*)ptr;
  xfree(data->cache.bits);
  xfree(data);
}

static const rb_data_type_t head_cache_type = {
  .wrap_struct_name = "Naraku::C::HeadCache",
  .function = {.dmark = head_cache_mark, .dfree = head_cache_free, .dsize = NULL},
  .flags = RUBY_TYPED_FREE_IMMEDIATELY,
};

static VALUE head_cache_alloc(VALUE klass) {
  head_cache_t* data;
  VALUE obj = TypedData_Make_Struct(klass, head_cache_t, &head_cache_type, data);
  data->cache.bits = NULL;
  data->cache.bits_cap = 0;
  data->cache.filled_to = 0;
  data->initialized = false;
  data->scheme = HEAD_CACHE_NO_SCHEME;
  data->text = Qnil;
  return obj;
}

static head_cache_t* head_cache_get(VALUE obj) {
  return (head_cache_t*)rb_check_typeddata(obj, &head_cache_type);
}

static unsigned int get_field_uint(VALUE value, unsigned int max, const char* name) {
  unsigned long n = NUM2ULONG(value);
  if (n > max) {
    rb_raise(rb_eArgError, "field out of range: %s", name);
  }
  return (unsigned int)n;
}

nk_scheme_info_t naraku_c_scheme_info_get(VALUE value) {
  VALUE hash = naraku_c_struct(value, 5);
  nk_scheme_info_t info;
  info.min_len = (uint8_t)get_field_uint(NARAKU_C_FIELD(hash, "min_len"), UINT8_MAX, "min_len");
  info.max_len = (uint8_t)get_field_uint(NARAKU_C_FIELD(hash, "max_len"), UINT8_MAX, "max_len");
  info.single_byte_below =
    (uint16_t)get_field_uint(NARAKU_C_FIELD(hash, "single_byte_below"), UINT16_MAX, "single_byte_below");
  info.flags = (nk_scheme_flag_t)NUM2UINT(NARAKU_C_FIELD(hash, "flags"));
  VALUE chars = NARAKU_C_FIELD(hash, "single_byte_chars");
  Check_Type(chars, T_ARRAY);
  if (RARRAY_LEN(chars) != 4) {
    rb_raise(rb_eArgError, "single_byte_chars is 4 words");
  }
  for (long i = 0; i < 4; i++) {
    info.single_byte_chars[i] = NUM2ULL(rb_ary_entry(chars, i));
  }
  return info;
}

static VALUE c_head_cache_t(VALUE self, VALUE cache) {
  head_cache_t* data = head_cache_get(cache);
  VALUE h = rb_hash_new();
  SET(h, "bits_cap", SIZET2NUM(data->cache.bits_cap));
  SET(h, "filled_to", SIZET2NUM(data->cache.filled_to));
  return naraku_c_freeze_value(h);
}

nk_head_cache_t* naraku_c_head_cache_reset(VALUE cache, size_t words) {
  head_cache_t* data = head_cache_get(cache);
  uint64_t* bits = words > 0 ? ALLOC_N(uint64_t, words) : NULL;
  xfree(data->cache.bits);
  data->cache.bits = bits;
  data->initialized = true;
  data->scheme = HEAD_CACHE_NO_SCHEME;
  data->text = Qnil;
  return &data->cache;
}

static void check_head_cache(const head_cache_t* data, nk_scheme_t scheme, VALUE bytes) {
  if (!data->initialized) {
    rb_raise(rb_eArgError, "the cache is not initialized");
  }
  if (data->scheme == HEAD_CACHE_NO_SCHEME) {
    return;
  }
  if (data->scheme != (int)scheme) {
    rb_raise(rb_eArgError, "the cache is of another scheme");
  }
  if (
    data->text != bytes && (RSTRING_LEN(data->text) != RSTRING_LEN(bytes) ||
                            memcmp(RSTRING_PTR(data->text), RSTRING_PTR(bytes), (size_t)RSTRING_LEN(bytes)) != 0)
  ) {
    rb_raise(rb_eArgError, "the cache is of other bytes");
  }
}

nk_head_cache_t* naraku_c_head_cache_for(VALUE cache, nk_scheme_t scheme, VALUE bytes, VALUE* text) {
  head_cache_t* data = head_cache_get(cache);
  check_head_cache(data, scheme, bytes);
  if (data->scheme == HEAD_CACHE_NO_SCHEME) {
    data->text = rb_str_new_frozen(bytes);
    data->scheme = (int)scheme;
  }
  // The bytes of the cache, which do not change.
  *text = data->text;
  return &data->cache;
}

void Init_naraku_scheme(void) {
  VALUE mNaraku = rb_define_module("Naraku");
  VALUE mC = rb_define_module_under(mNaraku, "C");
  VALUE cHeadCache = rb_define_class_under(mC, "HeadCache", rb_cObject);
  rb_define_alloc_func(cHeadCache, head_cache_alloc);

  rb_define_module_function(mC, "head_cache_t", c_head_cache_t, 1);

  rb_define_const(mC, "SCHEME_COUNT", INT2FIX(NK_SCHEME_COUNT));
  rb_define_const(mC, "SCHEME_MAX_CHAR_LEN", INT2FIX(NK_SCHEME_MAX_CHAR_LEN));
}
