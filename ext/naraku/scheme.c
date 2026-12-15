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

VALUE naraku_adapt_head_cache_init(naraku_adapt_head_cache_init_fn* call, VALUE cache, VALUE bits_cap) {
  head_cache_t* data = head_cache_get(cache);
  long words = NUM2LONG(bits_cap);
  if (words < 0) {
    rb_raise(rb_eArgError, "negative capacity");
  }
  uint64_t* bits = words > 0 ? ALLOC_N(uint64_t, (size_t)words) : NULL;
  xfree(data->cache.bits);
  call(&data->cache, bits, (size_t)words);
  data->initialized = true;
  data->scheme = HEAD_CACHE_NO_SCHEME;
  data->text = Qnil;
  return Qnil;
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

VALUE naraku_adapt_scheme_char_head_cached(
  naraku_adapt_scheme_char_head_cached_fn* call,
  VALUE s,
  VALUE bytes,
  VALUE pos,
  VALUE cache
) {
  head_cache_t* data = head_cache_get(cache);
  nk_scheme_t scheme = naraku_c_scheme(s);
  StringValue(bytes);
  check_head_cache(data, scheme, bytes);
  size_t p = NUM2SIZET(pos);
  // Again: the conversion of `pos` may have changed the cache or the bytes.
  check_head_cache(data, scheme, bytes);
  if (p > NARAKU_BYTES_LEN(bytes)) {
    rb_raise(rb_eArgError, "position out of range");
  }
  if (data->scheme == HEAD_CACHE_NO_SCHEME) {
    data->text = rb_str_new_frozen(bytes);
    data->scheme = (int)scheme;
  }
  // The bytes of the cache, which do not change.
  VALUE text = data->text;
  size_t head = call(scheme, NARAKU_BYTES_PTR(text), NARAKU_BYTES_LEN(text), p, &data->cache);
  RB_GC_GUARD(text);
  return SIZET2NUM(head);
}

VALUE naraku_adapt_scheme_encode(naraku_adapt_scheme_encode_fn* call, VALUE s, VALUE code, VALUE cap) {
  nk_scheme_t scheme = naraku_c_scheme(s);
  uint32_t c = NUM2UINT(code);
  uint8_t buf[NK_SCHEME_MAX_CHAR_LEN];
  nk_encode_t r;
  if (NIL_P(cap)) {
    r = call(scheme, c, NULL, 0);
  } else {
    long capacity = NUM2LONG(cap);
    if (capacity < 0 || capacity > NK_SCHEME_MAX_CHAR_LEN) {
      rb_raise(rb_eArgError, "invalid capacity");
    }
    r = call(scheme, c, buf, (size_t)capacity);
  }
  VALUE h = rb_hash_new();
  SET(h, "written", INT2FIX(r.written));
  SET(h, "status", INT2FIX(r.status));
  return rb_ary_new_from_args(2, h, NIL_P(cap) ? Qnil : rb_str_new((const char*)buf, r.written));
}

#define DEFINE_CONSTANT(name) rb_define_const(mC, &(#name)[sizeof("NK_") - 1], INT2FIX(name))

void Init_naraku_scheme(void) {
  VALUE mNaraku = rb_define_module("Naraku");
  VALUE mC = rb_define_module_under(mNaraku, "C");
  VALUE cHeadCache = rb_define_class_under(mC, "HeadCache", rb_cObject);
  rb_define_alloc_func(cHeadCache, head_cache_alloc);

  rb_define_module_function(mC, "head_cache_t", c_head_cache_t, 1);

  DEFINE_CONSTANT(NK_SCHEME_SINGLE_BYTE);
  DEFINE_CONSTANT(NK_SCHEME_US_ASCII);
  DEFINE_CONSTANT(NK_SCHEME_UTF_8);
  DEFINE_CONSTANT(NK_SCHEME_WTF_8);
  DEFINE_CONSTANT(NK_SCHEME_CESU_8);
  DEFINE_CONSTANT(NK_SCHEME_UTF_16LE);
  DEFINE_CONSTANT(NK_SCHEME_UTF_16BE);
  DEFINE_CONSTANT(NK_SCHEME_WTF_16LE);
  DEFINE_CONSTANT(NK_SCHEME_WTF_16BE);
  DEFINE_CONSTANT(NK_SCHEME_UTF_32LE);
  DEFINE_CONSTANT(NK_SCHEME_UTF_32BE);
  DEFINE_CONSTANT(NK_SCHEME_SHIFT_JIS);
  DEFINE_CONSTANT(NK_SCHEME_EUC_JP);
  DEFINE_CONSTANT(NK_SCHEME_EUC_KR);
  DEFINE_CONSTANT(NK_SCHEME_EUC_TW);
  DEFINE_CONSTANT(NK_SCHEME_BIG5);
  DEFINE_CONSTANT(NK_SCHEME_BIG5_HKSCS);
  DEFINE_CONSTANT(NK_SCHEME_BIG5_UAO);
  DEFINE_CONSTANT(NK_SCHEME_GBK);
  DEFINE_CONSTANT(NK_SCHEME_CP949);
  DEFINE_CONSTANT(NK_SCHEME_GB18030);
  DEFINE_CONSTANT(NK_SCHEME_EMACS_MULE);

  rb_define_const(mC, "SCHEME_COUNT", INT2FIX(NK_SCHEME_COUNT));
  rb_define_const(mC, "SCHEME_MAX_CHAR_LEN", INT2FIX(NK_SCHEME_MAX_CHAR_LEN));

  DEFINE_CONSTANT(NK_SCHEME_FLAG_ASCII_COMPATIBLE);
  DEFINE_CONSTANT(NK_SCHEME_FLAG_UNICODE_CODES);
  DEFINE_CONSTANT(NK_SCHEME_FLAG_FIXED_WIDTH);
  DEFINE_CONSTANT(NK_SCHEME_FLAG_SELF_SYNC);
  DEFINE_CONSTANT(NK_SCHEME_FLAG_BACK_NEEDS_START);
  DEFINE_CONSTANT(NK_SCHEME_FLAG_BACK_LINEAR);
  DEFINE_CONSTANT(NK_SCHEME_FLAG_COMPAT_JIS_SCRIPT_NAMES);
  DEFINE_CONSTANT(NK_SCHEME_FLAG_UNIMPLEMENTED);

  DEFINE_CONSTANT(NK_CHAR_VALID);
  DEFINE_CONSTANT(NK_CHAR_INVALID);
  DEFINE_CONSTANT(NK_CHAR_INCOMPLETE);

  DEFINE_CONSTANT(NK_RANGE_7BIT);
  DEFINE_CONSTANT(NK_RANGE_VALID);
  DEFINE_CONSTANT(NK_RANGE_BROKEN);

  DEFINE_CONSTANT(NK_ENCODE_OK);
  DEFINE_CONSTANT(NK_ENCODE_INVALID_CODE);
  DEFINE_CONSTANT(NK_ENCODE_OUT_OF_RANGE);
  DEFINE_CONSTANT(NK_ENCODE_NO_ROOM);
}
