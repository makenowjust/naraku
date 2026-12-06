#include "naraku_ext.h"

#include <naraku/scheme.h>

#include <string.h>

// ============================================================================
//
// `Naraku::C`: the scheme API (`naraku/scheme.h`).
//
// ============================================================================

#define SET(h, key, value) rb_hash_aset((h), ID2SYM(rb_intern(key)), (value))

// ----------------------------------------------------------------------------
// `Naraku::C::HeadCache`: an `nk_head_cache_t` and its storage
// ----------------------------------------------------------------------------

// The scheme of a `head_cache_t` that is not used yet.
#define HEAD_CACHE_NO_SCHEME (-1)

typedef struct {
  nk_head_cache_t cache;
  bool initialized;
  // A cache is valid only for one scheme and one text: the ones that it was
  // first used with (`HEAD_CACHE_NO_SCHEME` and `Qnil` before it), the text
  // as a frozen String.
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

// ----------------------------------------------------------------------------
// The information of a scheme
// ----------------------------------------------------------------------------

// An Integer of 0 to `max`, the field `name` of a struct.
static unsigned int get_field_uint(VALUE value, unsigned int max, const char* name) {
  unsigned long n = NUM2ULONG(value);
  if (n > max) {
    rb_raise(rb_eArgError, "field out of range: %s", name);
  }
  return (unsigned int)n;
}

static nk_scheme_info_t scheme_info_get(VALUE value) {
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

/*
 * call-seq:
 *   scheme_info_is_single_byte_char(info, b) -> true or false
 *
 * `nk_scheme_info_is_single_byte_char`: whether the byte `b` (0 to 255) is a
 * single-byte character by itself in the scheme of `info`, an
 * `nk_scheme_info_t` as `scheme_info` returns it.
 */
static VALUE c_scheme_info_is_single_byte_char(VALUE self, VALUE info, VALUE b) {
  nk_scheme_info_t value = scheme_info_get(info);
  return NK_RBOOL(nk_scheme_info_is_single_byte_char(&value, naraku_c_byte(b)));
}

/*
 * call-seq:
 *   scheme_info(s) -> {min_len:, max_len:, single_byte_below:, flags:, single_byte_chars:}
 *
 * `nk_scheme_info`: the `nk_scheme_info_t` of the scheme `s` (a
 * `SCHEME_*`), with `single_byte_chars` as an Array of its 4 words.
 */
static VALUE c_scheme_info(VALUE self, VALUE s) {
  const nk_scheme_info_t* info = nk_scheme_info(naraku_c_scheme(s));
  VALUE chars = rb_ary_new_capa(4);
  for (int i = 0; i < 4; i++) {
    rb_ary_push(chars, ULL2NUM(info->single_byte_chars[i]));
  }
  VALUE h = rb_hash_new();
  SET(h, "min_len", INT2FIX(info->min_len));
  SET(h, "max_len", INT2FIX(info->max_len));
  SET(h, "single_byte_below", INT2FIX(info->single_byte_below));
  SET(h, "flags", UINT2NUM(info->flags));
  SET(h, "single_byte_chars", chars);
  return h;
}

/*
 * call-seq:
 *   scheme_can_be_non_first_byte(s, b) -> true or false
 *
 * `nk_scheme_can_be_non_first_byte`: whether the byte `b` (0 to 255) can be a
 * byte other than the first byte of a character in the scheme `s`.
 */
static VALUE c_scheme_can_be_non_first_byte(VALUE self, VALUE s, VALUE b) {
  nk_scheme_t scheme = naraku_c_scheme(s);
  return NK_RBOOL(nk_scheme_can_be_non_first_byte(scheme, naraku_c_byte(b)));
}

// ----------------------------------------------------------------------------
// Reading one character
// ----------------------------------------------------------------------------

/*
 * call-seq:
 *   scheme_next(s, bytes) -> {code:, len:, status:, missing:}
 *
 * `nk_scheme_next`: the character at the head of `bytes` in the scheme `s`,
 * as an `nk_char_t` (`status` is a `CHAR_*`). `bytes` is not empty.
 */
static VALUE c_scheme_next(VALUE self, VALUE s, VALUE bytes) {
  nk_scheme_t scheme = naraku_c_scheme(s);
  StringValue(bytes);
  naraku_c_check_nonempty(bytes);
  nk_char_t r = nk_scheme_next(scheme, NARAKU_BYTES_PTR(bytes), NARAKU_BYTES_LEN(bytes));
  VALUE h = rb_hash_new();
  SET(h, "code", UINT2NUM(r.code));
  SET(h, "len", INT2FIX(r.len));
  SET(h, "status", INT2FIX(r.status));
  SET(h, "missing", INT2FIX(r.missing));
  return h;
}

/*
 * call-seq:
 *   scheme_next_valid(s, bytes) -> [code, len]
 *
 * `nk_scheme_next_valid`: the code and the length (`out_len`) of the
 * character at the head of `bytes`, which is a valid character. `bytes` is
 * not empty.
 */
static VALUE c_scheme_next_valid(VALUE self, VALUE s, VALUE bytes) {
  nk_scheme_t scheme = naraku_c_scheme(s);
  StringValue(bytes);
  naraku_c_check_nonempty(bytes);
  size_t len = 0;
  uint32_t code = nk_scheme_next_valid(scheme, NARAKU_BYTES_PTR(bytes), NARAKU_BYTES_LEN(bytes), &len);
  return rb_ary_new_from_args(2, UINT2NUM(code), SIZET2NUM(len));
}

// ----------------------------------------------------------------------------
// Operations on a whole byte sequence
// ----------------------------------------------------------------------------

/*
 * call-seq:
 *   scheme_scan(s, bytes) -> {kind:, first_invalid:}
 *
 * `nk_scheme_scan`: the kind of the whole `bytes` (a `RANGE_*`) and the
 * offset of the first invalid or incomplete character, as an `nk_scan_t`.
 */
static VALUE c_scheme_scan(VALUE self, VALUE s, VALUE bytes) {
  nk_scheme_t scheme = naraku_c_scheme(s);
  StringValue(bytes);
  nk_scan_t r = nk_scheme_scan(scheme, NARAKU_BYTES_PTR(bytes), NARAKU_BYTES_LEN(bytes));
  VALUE h = rb_hash_new();
  SET(h, "kind", INT2FIX(r.kind));
  SET(h, "first_invalid", SIZET2NUM(r.first_invalid));
  return h;
}

/*
 * call-seq:
 *   scheme_count(s, bytes) -> integer
 *
 * `nk_scheme_count`: the number of the characters of `bytes`, an invalid unit
 * counted as one character.
 */
static VALUE c_scheme_count(VALUE self, VALUE s, VALUE bytes) {
  nk_scheme_t scheme = naraku_c_scheme(s);
  StringValue(bytes);
  return SIZET2NUM(nk_scheme_count(scheme, NARAKU_BYTES_PTR(bytes), NARAKU_BYTES_LEN(bytes)));
}

/*
 * call-seq:
 *   scheme_offset_of(s, bytes, index) -> integer
 *
 * `nk_scheme_offset_of`: the offset of the character at the index `index` of
 * `bytes`, or the length of `bytes`.
 */
static VALUE c_scheme_offset_of(VALUE self, VALUE s, VALUE bytes, VALUE index) {
  nk_scheme_t scheme = naraku_c_scheme(s);
  StringValue(bytes);
  size_t i = NUM2SIZET(index);
  return SIZET2NUM(nk_scheme_offset_of(scheme, NARAKU_BYTES_PTR(bytes), NARAKU_BYTES_LEN(bytes), i));
}

/*
 * call-seq:
 *   scheme_count_valid(s, bytes) -> integer
 *
 * `nk_scheme_count_valid`: `scheme_count` for `bytes` whose characters are
 * all valid.
 */
static VALUE c_scheme_count_valid(VALUE self, VALUE s, VALUE bytes) {
  nk_scheme_t scheme = naraku_c_scheme(s);
  StringValue(bytes);
  return SIZET2NUM(nk_scheme_count_valid(scheme, NARAKU_BYTES_PTR(bytes), NARAKU_BYTES_LEN(bytes)));
}

/*
 * call-seq:
 *   scheme_offset_of_valid(s, bytes, index) -> integer
 *
 * `nk_scheme_offset_of_valid`: `scheme_offset_of` for `bytes` whose
 * characters are all valid.
 */
static VALUE c_scheme_offset_of_valid(VALUE self, VALUE s, VALUE bytes, VALUE index) {
  nk_scheme_t scheme = naraku_c_scheme(s);
  StringValue(bytes);
  size_t i = NUM2SIZET(index);
  return SIZET2NUM(nk_scheme_offset_of_valid(scheme, NARAKU_BYTES_PTR(bytes), NARAKU_BYTES_LEN(bytes), i));
}

/*
 * call-seq:
 *   scheme_invalid_span(s, bytes) -> integer
 *
 * `nk_scheme_invalid_span`: the length of the maximal invalid subpart at the
 * head of `bytes`, or 0 when the character there is valid. `bytes` is not
 * empty.
 */
static VALUE c_scheme_invalid_span(VALUE self, VALUE s, VALUE bytes) {
  nk_scheme_t scheme = naraku_c_scheme(s);
  StringValue(bytes);
  naraku_c_check_nonempty(bytes);
  return SIZET2NUM(nk_scheme_invalid_span(scheme, NARAKU_BYTES_PTR(bytes), NARAKU_BYTES_LEN(bytes)));
}

// ----------------------------------------------------------------------------
// Backward scanning
// ----------------------------------------------------------------------------

/*
 * call-seq:
 *   scheme_char_head(s, bytes, pos) -> integer
 *
 * `nk_scheme_char_head`: the offset of the head of the character that covers
 * the byte at the position `pos` of `bytes`. `pos` is at most the length of
 * `bytes`.
 */
static VALUE c_scheme_char_head(VALUE self, VALUE s, VALUE bytes, VALUE pos) {
  nk_scheme_t scheme = naraku_c_scheme(s);
  StringValue(bytes);
  size_t p = naraku_c_position(bytes, pos);
  return SIZET2NUM(nk_scheme_char_head(scheme, NARAKU_BYTES_PTR(bytes), NARAKU_BYTES_LEN(bytes), p));
}

/*
 * call-seq:
 *   head_cache_t(cache) -> {bits_cap:, filled_to:}
 *
 * The fields of the `nk_head_cache_t` of `cache` (a
 * `Naraku::C::HeadCache`), without its storage (`bits`).
 */
static VALUE c_head_cache_t(VALUE self, VALUE cache) {
  head_cache_t* data = head_cache_get(cache);
  VALUE h = rb_hash_new();
  SET(h, "bits_cap", SIZET2NUM(data->cache.bits_cap));
  SET(h, "filled_to", SIZET2NUM(data->cache.filled_to));
  return h;
}

/*
 * call-seq:
 *   head_cache_init(cache, bits_cap) -> nil
 *
 * `nk_head_cache_init`: initializes `cache` (a
 * `Naraku::C::HeadCache`, as `allocate` makes it) with a storage of
 * `bits_cap` words. The cache owns the storage, so `bits` is not an argument.
 * A cache that is initialized again is a new cache.
 */
static VALUE c_head_cache_init(VALUE self, VALUE cache, VALUE bits_cap) {
  head_cache_t* data = head_cache_get(cache);
  long words = NUM2LONG(bits_cap);
  if (words < 0) {
    rb_raise(rb_eArgError, "negative capacity");
  }
  uint64_t* bits = words > 0 ? ALLOC_N(uint64_t, (size_t)words) : NULL;
  xfree(data->cache.bits);
  nk_head_cache_init(&data->cache, bits, (size_t)words);
  data->initialized = true;
  data->scheme = HEAD_CACHE_NO_SCHEME;
  data->text = Qnil;
  return Qnil;
}

// A cache that is initialized, and that is not of another scheme or of other
// bytes than `scheme` and `bytes`.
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

/*
 * call-seq:
 *   scheme_char_head_cached(s, bytes, pos, cache) -> integer
 *
 * `nk_scheme_char_head_cached`: `scheme_char_head` with the cache `cache` (a
 * `Naraku::C::HeadCache` that `head_cache_init` initialized). A cache
 * is valid only for the scheme and the bytes that it was first used with:
 * `ArgumentError` with another scheme or other bytes.
 */
static VALUE c_scheme_char_head_cached(VALUE self, VALUE s, VALUE bytes, VALUE pos, VALUE cache) {
  head_cache_t* data = head_cache_get(cache);
  nk_scheme_t scheme = naraku_c_scheme(s);
  StringValue(bytes);
  check_head_cache(data, scheme, bytes);
  size_t p = NUM2SIZET(pos);
  // Again: the conversion of `pos` may have run a method, which may have
  // changed the cache or the bytes.
  check_head_cache(data, scheme, bytes);
  if (p > NARAKU_BYTES_LEN(bytes)) {
    rb_raise(rb_eArgError, "position out of range");
  }
  if (data->scheme == HEAD_CACHE_NO_SCHEME) {
    data->text = rb_str_new_frozen(bytes);
    data->scheme = (int)scheme;
  }
  // The bytes of the cache, which do not change (as long as `bytes` are).
  VALUE text = data->text;
  size_t head = nk_scheme_char_head_cached(scheme, NARAKU_BYTES_PTR(text), NARAKU_BYTES_LEN(text), p, &data->cache);
  RB_GC_GUARD(text);
  return SIZET2NUM(head);
}

// ----------------------------------------------------------------------------
// Encoding
// ----------------------------------------------------------------------------

/*
 * call-seq:
 *   scheme_encode(s, code, cap) -> [{len:, status:}, bytes]
 *
 * `nk_scheme_encode`: encodes `code` in the scheme `s` into a buffer of `cap`
 * bytes (at most `SCHEME_MAX_CHAR_LEN`). Returns the `nk_encode_t` (`status`
 * is an `ENCODE_*`) and the written bytes. With `cap` `nil`, the buffer is
 * `NULL` (`len` is the length that the code would take), and the bytes are
 * `nil`.
 */
static VALUE c_scheme_encode(VALUE self, VALUE s, VALUE code, VALUE cap) {
  nk_scheme_t scheme = naraku_c_scheme(s);
  uint32_t c = NUM2UINT(code);
  uint8_t buf[NK_SCHEME_MAX_CHAR_LEN];
  nk_encode_t r;
  if (NIL_P(cap)) {
    r = nk_scheme_encode(scheme, c, NULL, 0);
  } else {
    long capacity = NUM2LONG(cap);
    if (capacity < 0 || capacity > NK_SCHEME_MAX_CHAR_LEN) {
      rb_raise(rb_eArgError, "invalid capacity");
    }
    r = nk_scheme_encode(scheme, c, buf, (size_t)capacity);
  }
  VALUE h = rb_hash_new();
  SET(h, "len", INT2FIX(r.len));
  SET(h, "status", INT2FIX(r.status));
  return rb_ary_new_from_args(2, h, NIL_P(cap) ? Qnil : rb_str_new((const char*)buf, r.len));
}

// ============================================================================
//
// Init
//
// ============================================================================

/*
 * Defines the constant of `Naraku::C` of an enumerator of the scheme API, by
 * its name without `NK_`.
 */
#define DEFINE_CONSTANT(name) rb_define_const(mC, &(#name)[sizeof("NK_") - 1], INT2FIX(name))

void Init_naraku_scheme(void) {
  VALUE mNaraku = rb_define_module("Naraku");
  VALUE mC = rb_define_module_under(mNaraku, "C");
  /*
   * A cache of the heads of the characters of a text (an `nk_head_cache_t`
   * and its storage), which `Naraku::C.scheme_char_head_cached` takes:
   * `allocate` makes one, and `Naraku::C.head_cache_init` initializes it.
   * `Naraku::C.head_cache_t` reads its fields.
   */
  VALUE cHeadCache = rb_define_class_under(mC, "HeadCache", rb_cObject);
  rb_define_alloc_func(cHeadCache, head_cache_alloc);

  rb_define_module_function(mC, "scheme_info_is_single_byte_char", c_scheme_info_is_single_byte_char, 2);
  rb_define_module_function(mC, "scheme_info", c_scheme_info, 1);
  rb_define_module_function(mC, "scheme_can_be_non_first_byte", c_scheme_can_be_non_first_byte, 2);
  rb_define_module_function(mC, "scheme_next", c_scheme_next, 2);
  rb_define_module_function(mC, "scheme_next_valid", c_scheme_next_valid, 2);
  rb_define_module_function(mC, "scheme_scan", c_scheme_scan, 2);
  rb_define_module_function(mC, "scheme_count", c_scheme_count, 2);
  rb_define_module_function(mC, "scheme_offset_of", c_scheme_offset_of, 3);
  rb_define_module_function(mC, "scheme_count_valid", c_scheme_count_valid, 2);
  rb_define_module_function(mC, "scheme_offset_of_valid", c_scheme_offset_of_valid, 3);
  rb_define_module_function(mC, "scheme_invalid_span", c_scheme_invalid_span, 2);
  rb_define_module_function(mC, "scheme_char_head", c_scheme_char_head, 3);
  rb_define_module_function(mC, "head_cache_t", c_head_cache_t, 1);
  rb_define_module_function(mC, "head_cache_init", c_head_cache_init, 2);
  rb_define_module_function(mC, "scheme_char_head_cached", c_scheme_char_head_cached, 4);
  rb_define_module_function(mC, "scheme_encode", c_scheme_encode, 3);

  /* The schemes (`nk_scheme_t`). */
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

  /* The number of the schemes (`NK_SCHEME_COUNT`), the largest `SCHEME_*` plus one. */
  rb_define_const(mC, "SCHEME_COUNT", INT2FIX(NK_SCHEME_COUNT));
  /* The maximum length of a character in any scheme, in bytes (`NK_SCHEME_MAX_CHAR_LEN`). */
  rb_define_const(mC, "SCHEME_MAX_CHAR_LEN", INT2FIX(NK_SCHEME_MAX_CHAR_LEN));

  /* The flags of a scheme (`nk_scheme_flag_t`), the bits of `flags` of `scheme_info`. */
  DEFINE_CONSTANT(NK_SCHEME_FLAG_ASCII_COMPATIBLE);
  DEFINE_CONSTANT(NK_SCHEME_FLAG_UNICODE_CODES);
  DEFINE_CONSTANT(NK_SCHEME_FLAG_FIXED_WIDTH);
  DEFINE_CONSTANT(NK_SCHEME_FLAG_SELF_SYNC);
  DEFINE_CONSTANT(NK_SCHEME_FLAG_BACK_NEEDS_START);
  DEFINE_CONSTANT(NK_SCHEME_FLAG_BACK_LINEAR);
  DEFINE_CONSTANT(NK_SCHEME_FLAG_COMPAT_JIS_SCRIPT_NAMES);
  DEFINE_CONSTANT(NK_SCHEME_FLAG_UNIMPLEMENTED);

  /* The statuses of a character that `scheme_next` reads (`nk_char_status_t`). */
  DEFINE_CONSTANT(NK_CHAR_VALID);
  DEFINE_CONSTANT(NK_CHAR_INVALID);
  DEFINE_CONSTANT(NK_CHAR_INCOMPLETE);

  /* The kinds of the bytes that `scheme_scan` tells (`nk_range_kind_t`). */
  DEFINE_CONSTANT(NK_RANGE_7BIT);
  DEFINE_CONSTANT(NK_RANGE_VALID);
  DEFINE_CONSTANT(NK_RANGE_BROKEN);

  /* The statuses of `scheme_encode` (`nk_encode_status_t`). */
  DEFINE_CONSTANT(NK_ENCODE_OK);
  DEFINE_CONSTANT(NK_ENCODE_INVALID_CODE);
  DEFINE_CONSTANT(NK_ENCODE_OUT_OF_RANGE);
  DEFINE_CONSTANT(NK_ENCODE_NO_ROOM);
}
