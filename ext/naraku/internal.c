#include "naraku_ext.h"

#include <naraku/internal/encoding_cache.h>
#include <naraku/internal/charset.h>
#include <naraku/internal/compiler_runtime.h>
#include <naraku/internal/syntax.h>

static VALUE
c_internal_lookup_prop_name(VALUE self, VALUE enc, VALUE mode, VALUE class_sets, VALUE string_escapes, VALUE name_buf) {
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  nk_charset_mode_t m = naraku_c_charset_mode(mode);
  StringValue(name_buf);
  nk_pbuf_t name = {
    .type = NK_PBUF_VIEW,
    .cap = 0,
    .bytes = NARAKU_BYTES_PTR(name_buf),
    .bytes_end = NARAKU_BYTES_PTR(name_buf) + NARAKU_BYTES_LEN(name_buf),
  };
  nk_prop_name_t prop = {NK_PROP_NAME_CHAR, 0, 0};
  nk_error_t err = ink_lookup_prop_name(encoding, m, RTEST(class_sets), RTEST(string_escapes), &name, &prop);
  RB_GC_GUARD(name_buf);
  naraku_c_check_error(err);
  return naraku_c_prop_name_new(&prop);
}

static VALUE c_internal_lookup_char_name(VALUE self, VALUE enc, VALUE mode, VALUE string_escapes, VALUE name_buf) {
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  nk_charset_mode_t m = naraku_c_charset_mode(mode);
  StringValue(name_buf);
  nk_pbuf_t name = {
    .type = NK_PBUF_VIEW,
    .cap = 0,
    .bytes = NARAKU_BYTES_PTR(name_buf),
    .bytes_end = NARAKU_BYTES_PTR(name_buf) + NARAKU_BYTES_LEN(name_buf),
  };
  nk_char_name_t char_name = {NK_CHAR_NAME_CHAR, {0}, 0};
  nk_error_t err = ink_lookup_char_name(encoding, m, RTEST(string_escapes), &name, &char_name);
  RB_GC_GUARD(name_buf);
  naraku_c_check_error(err);
  return naraku_c_char_name_new(&char_name);
}

static size_t codes_len(VALUE ary) {
  Check_Type(ary, T_ARRAY);
  return (size_t)RARRAY_LEN(ary);
}

static void codes_fill(VALUE ary, uint32_t* codes, size_t len) {
  for (size_t i = 0; i < len; i++) {
    codes[i] = NUM2UINT(rb_ary_entry(ary, (long)i));
  }
}

static VALUE c_internal_encoding_fold_members_cached(VALUE self, VALUE enc, VALUE m, VALUE case_fold, VALUE cache) {
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  nk_charset_mode_t mode = naraku_c_charset_mode(m);
  nk_case_fold_t fold = naraku_c_case_fold_get(case_fold);
  const uint32_t* members = NULL;
  size_t len = 0;
  naraku_c_check_error(
    ink_encoding_fold_members_cached(encoding, mode, fold, naraku_c_encoding_cache_get(cache), &members, &len)
  );
  VALUE ary = rb_obj_freeze(naraku_c_codes_new(members, len));
  RB_GC_GUARD(cache);
  return ary;
}

static VALUE c_internal_encoding_cached_alphabet(VALUE self, VALUE enc, VALUE cache, VALUE key) {
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  nk_encoding_cache_t* c = naraku_c_encoding_cache_get(cache);
  VALUE store = 0;
  size_t key_len = codes_len(key);
  uint32_t* codes = ALLOCV_N(uint32_t, store, key_len + 1);
  codes_fill(key, codes, key_len);
  const uint32_t* classes = NULL;
  size_t len = 0;
  nk_error_t err = ink_encoding_cached_alphabet(encoding, c, codes, key_len, &classes, &len);
  ALLOCV_END(store);
  naraku_c_check_error(err);
  VALUE ary = rb_obj_freeze(naraku_c_codes_new(classes, len));
  RB_GC_GUARD(cache);
  return ary;
}

static VALUE c_internal_encoding_cache_alphabet(VALUE self, VALUE enc, VALUE cache, VALUE key, VALUE classes) {
  const nk_encoding_t* encoding = naraku_encoding_get(enc);
  nk_encoding_cache_t* c = naraku_c_encoding_cache_get(cache);
  VALUE key_store = 0;
  VALUE classes_store = 0;
  size_t key_len = codes_len(key);
  size_t classes_len = codes_len(classes);
  uint32_t* key_codes = ALLOCV_N(uint32_t, key_store, key_len + 1);
  uint32_t* class_codes = ALLOCV_N(uint32_t, classes_store, classes_len + 1);
  codes_fill(key, key_codes, key_len);
  codes_fill(classes, class_codes, classes_len);
  nk_error_t err = ink_encoding_cache_alphabet(encoding, c, key_codes, key_len, class_codes, classes_len);
  ALLOCV_END(key_store);
  ALLOCV_END(classes_store);
  naraku_c_check_error(err);
  RB_GC_GUARD(cache);
  return Qnil;
}

static VALUE c_internal_unicode_is_upper_or_titlecase(VALUE self, VALUE code, VALUE unicode_version) {
  return NK_RBOOL(ink_unicode_is_upper_or_titlecase(NUM2UINT(code), NUM2UINT(unicode_version)));
}

#define PEEK_TABLE_WORDS ((INK_PEEK_TABLE_LEN + 63) / 64)

static void bits_words(VALUE bits, uint64_t* words) {
  rb_integer_pack(
    bits,
    words,
    PEEK_TABLE_WORDS,
    sizeof(uint64_t),
    0,
    INTEGER_PACK_LSWORD_FIRST | INTEGER_PACK_NATIVE_BYTE_ORDER
  );
}

static VALUE c_internal_peek_table(VALUE self, VALUE first, VALUE rest) {
  uint64_t first_words[PEEK_TABLE_WORDS];
  uint64_t rest_words[PEEK_TABLE_WORDS];
  bits_words(first, first_words);
  bits_words(rest, rest_words);
  uint8_t table[INK_PEEK_TABLE_LEN];
  size_t len = ink_peek_table(first_words, PEEK_TABLE_WORDS, rest_words, PEEK_TABLE_WORDS, table);
  return rb_str_new((const char*)table, (long)len);
}

void Init_naraku_internal(void) {
  VALUE mNaraku = rb_define_module("Naraku");
  /*
   * Not a part of the API: it may change.
   *
   * :nodoc:
   */
  VALUE mInternal = rb_define_module_under(mNaraku, "Internal");

  rb_define_module_function(mInternal, "lookup_prop_name", c_internal_lookup_prop_name, 5);
  rb_define_module_function(mInternal, "lookup_char_name", c_internal_lookup_char_name, 4);
  rb_define_module_function(mInternal, "encoding_fold_members_cached", c_internal_encoding_fold_members_cached, 4);
  rb_define_module_function(mInternal, "encoding_cached_alphabet", c_internal_encoding_cached_alphabet, 3);
  rb_define_module_function(mInternal, "encoding_cache_alphabet", c_internal_encoding_cache_alphabet, 4);
  rb_define_module_function(mInternal, "unicode_is_upper_or_titlecase", c_internal_unicode_is_upper_or_titlecase, 2);
  rb_define_module_function(mInternal, "peek_table", c_internal_peek_table, 2);
}
