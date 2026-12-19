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

nk_encoding_cache_t* naraku_c_encoding_cache_or_null(VALUE obj) {
  return NIL_P(obj) ? NULL : naraku_c_encoding_cache_get(obj);
}

// ----------------------------------------------------------------------------
// `Naraku::C::GraphemeCache`: an `nk_grapheme_cache_t` and its storage
// ----------------------------------------------------------------------------

#define GRAPHEME_CACHE_NO_MODE (-1)

typedef struct {
  nk_grapheme_cache_t cache;
  bool initialized;
  // Valid only for the encoding, the mode and the text that it was first used
  // with. The encodings are static.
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
  return naraku_c_freeze_value(h);
}

// ----------------------------------------------------------------------------
// Character properties
// ----------------------------------------------------------------------------

VALUE naraku_c_code_ranges_new(VALUE arg) {
  const nk_code_ranges_t* ranges = (const nk_code_ranges_t*)arg;
  VALUE ary = rb_ary_new_capa((long)ranges->len);
  for (size_t i = 0; i < ranges->len; i++) {
    rb_ary_push(
      ary,
      rb_obj_freeze(rb_range_new(UINT2NUM(ranges->ranges[i].first), UINT2NUM(ranges->ranges[i].last), 0))
    );
  }
  return rb_obj_freeze(ary);
}

// ----------------------------------------------------------------------------
// Properties of strings
// ----------------------------------------------------------------------------

static VALUE strings_new(const nk_strings_t* strings) {
  VALUE ary = rb_ary_new_capa((long)strings->count);
  for (size_t i = 0; i < strings->size; i += 1 + strings->data[i]) {
    rb_ary_push(ary, naraku_c_codes_new(&strings->data[i + 1], strings->data[i]));
  }
  return ary;
}

VALUE naraku_c_strings_new(VALUE arg) {
  VALUE ary = strings_new((const nk_strings_t*)arg);
  for (long i = 0; i < RARRAY_LEN(ary); i++) {
    rb_obj_freeze(RARRAY_AREF(ary, i));
  }
  return rb_obj_freeze(ary);
}

// ----------------------------------------------------------------------------
// Case folding
// ----------------------------------------------------------------------------

size_t naraku_c_folded_codes_get(VALUE codes, uint32_t* out_codes, size_t capacity) {
  Check_Type(codes, T_ARRAY);
  long len = RARRAY_LEN(codes);
  if (len < 1 || (size_t)len > capacity) {
    rb_raise(rb_eArgError, "invalid length of codes");
  }
  for (long i = 0; i < len; i++) {
    out_codes[i] = NUM2UINT(rb_ary_entry(codes, i));
  }
  return (size_t)len;
}

VALUE naraku_c_fold_classes_new(VALUE arg) {
  const nk_fold_classes_t* classes = (const nk_fold_classes_t*)arg;
  return rb_obj_freeze(naraku_c_codes_new(classes->elements, classes->len));
}

// ----------------------------------------------------------------------------
// Case mapping
// ----------------------------------------------------------------------------

static VALUE case_map_state_init(void) {
  nk_case_map_state_t state = NK_CASE_MAP_STATE_INIT;
  return naraku_c_case_map_state_new(&state);
}

nk_case_map_op_t naraku_c_case_map_op(VALUE op) {
  int value = NUM2INT(op);
  if (value < NK_CASE_MAP_UPCASE || value > NK_CASE_MAP_FOLD) {
    rb_raise(rb_eArgError, "invalid operation of case mapping");
  }
  return (nk_case_map_op_t)value;
}

// ----------------------------------------------------------------------------
// Grapheme clusters
// ----------------------------------------------------------------------------

static VALUE grapheme_state_init(void) {
  nk_grapheme_state_t state = NK_GRAPHEME_STATE_INIT;
  return naraku_c_grapheme_state_new(&state);
}

static VALUE c_grapheme_cache_t(VALUE self, VALUE cache) {
  grapheme_cache_t* data = grapheme_cache_get(cache);
  VALUE h = rb_hash_new();
  SET(h, "bits_cap", SIZET2NUM(data->cache.bits_cap));
  SET(h, "origin", SIZET2NUM(data->cache.origin));
  SET(h, "scanned_to", SIZET2NUM(data->cache.scanned_to));
  SET(h, "state", naraku_c_grapheme_state_new(&data->cache.state));
  return naraku_c_freeze_value(h);
}

nk_grapheme_cache_t* naraku_c_grapheme_cache_reset(VALUE cache, size_t words) {
  grapheme_cache_t* data = grapheme_cache_get(cache);
  uint64_t* bits = words > 0 ? ALLOC_N(uint64_t, words) : NULL;
  xfree(data->cache.bits);
  data->cache.bits = bits;
  data->initialized = true;
  data->encoding = NULL;
  data->mode = GRAPHEME_CACHE_NO_MODE;
  data->text = Qnil;
  return &data->cache;
}

// Called after the conversions of the other arguments, which may change the
// cache or the bytes. `*text` is the bytes to read: the cache's own, if any.
nk_grapheme_cache_t* naraku_c_grapheme_cache_for(
  VALUE cache,
  const nk_encoding_t* encoding,
  nk_charset_mode_t mode,
  VALUE bytes,
  VALUE* text
) {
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

// ============================================================================
//
// Init
//
// ============================================================================

#define DEFINE_CONSTANT(name) rb_define_const(mC, &(#name)[sizeof("NK_") - 1], INT2FIX(name))

#define MAX_ENCODINGS 128

// The constants of `Naraku::C::Encoding`, which keep their objects.
static struct {
  const nk_encoding_t* enc;
  VALUE obj;
} defined_encodings[MAX_ENCODINGS];
static size_t num_defined_encodings;

static void define_encoding(const char* const_name, const nk_encoding_t* enc) {
  if (num_defined_encodings == MAX_ENCODINGS) {
    rb_raise(rb_eRuntimeError, "too many encodings");
  }
  VALUE obj = TypedData_Wrap_Struct(c_cEncoding, &encoding_type, (void*)enc);
  rb_define_const(c_cEncoding, const_name, obj);
  defined_encodings[num_defined_encodings].enc = enc;
  defined_encodings[num_defined_encodings].obj = obj;
  num_defined_encodings++;
}

VALUE naraku_encoding_value(const nk_encoding_t* enc) {
  for (size_t i = 0; i < num_defined_encodings; i++) {
    if (defined_encodings[i].enc == enc) {
      return defined_encodings[i].obj;
    }
  }
  rb_raise(rb_eArgError, "an encoding without its constant");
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

  define_encoding("EUC_KR", &nk_encoding_euc_kr);
  define_encoding("CP949", &nk_encoding_cp949);

  define_encoding("GB2312", &nk_encoding_gb2312);
  define_encoding("GB12345", &nk_encoding_gb12345);
  define_encoding("GBK", &nk_encoding_gbk);
  define_encoding("GB18030", &nk_encoding_gb18030);

  define_encoding("BIG5", &nk_encoding_big5);
  define_encoding("CP950", &nk_encoding_cp950);
  define_encoding("BIG5_HKSCS", &nk_encoding_big5_hkscs);
  define_encoding("CP951", &nk_encoding_cp951);
  define_encoding("BIG5_UAO", &nk_encoding_big5_uao);
  define_encoding("EUC_TW", &nk_encoding_euc_tw);

  define_encoding("MAC_JAPANESE", &nk_encoding_mac_japanese);
  define_encoding("EMACS_MULE", &nk_encoding_emacs_mule);
  define_encoding("STATELESS_ISO_2022_JP", &nk_encoding_stateless_iso_2022_jp);
  define_encoding("STATELESS_ISO_2022_JP_KDDI", &nk_encoding_stateless_iso_2022_jp_kddi);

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

  VALUE cGraphemeCache = rb_define_class_under(mC, "GraphemeCache", rb_cObject);
  rb_define_alloc_func(cGraphemeCache, grapheme_cache_alloc);

  rb_define_module_function(mC, "encoding_t", c_encoding_t, 1);
  rb_define_module_function(mC, "grapheme_cache_t", c_grapheme_cache_t, 1);

  DEFINE_CONSTANT(NK_CHAR_PROP_ALPHA);
  DEFINE_CONSTANT(NK_CHAR_PROP_BLANK);
  DEFINE_CONSTANT(NK_CHAR_PROP_CNTRL);
  DEFINE_CONSTANT(NK_CHAR_PROP_DIGIT);
  DEFINE_CONSTANT(NK_CHAR_PROP_GRAPH);
  DEFINE_CONSTANT(NK_CHAR_PROP_LOWER);
  DEFINE_CONSTANT(NK_CHAR_PROP_PRINT);
  DEFINE_CONSTANT(NK_CHAR_PROP_XPOSIXPUNCT);
  DEFINE_CONSTANT(NK_CHAR_PROP_SPACE);
  DEFINE_CONSTANT(NK_CHAR_PROP_UPPER);
  DEFINE_CONSTANT(NK_CHAR_PROP_XDIGIT);
  DEFINE_CONSTANT(NK_CHAR_PROP_WORD);
  DEFINE_CONSTANT(NK_CHAR_PROP_ALNUM);
  DEFINE_CONSTANT(NK_CHAR_PROP_ASCII);

  rb_define_const(mC, "CHAR_NAME_MAX_CODES", INT2FIX(NK_CHAR_NAME_MAX_CODES));

  rb_define_const(mC, "MAX_FOLD_LEN", INT2FIX(NK_MAX_FOLD_LEN));
  rb_define_const(mC, "MAX_UNFOLD_LEN", INT2FIX(NK_MAX_UNFOLD_LEN));
  rb_define_const(mC, "MAX_UNFOLD_PREFIXES", INT2FIX(NK_MAX_UNFOLD_PREFIXES));

  rb_define_const(mC, "MAX_CASE_MAP_LEN", INT2FIX(NK_MAX_CASE_MAP_LEN));
  rb_define_const(mC, "CASE_MAP_STATE_INIT", case_map_state_init());

  rb_define_const(mC, "GRAPHEME_STATE_INIT", grapheme_state_init());

  rb_define_const(mC, "UNICODE_VERSION", UINT2NUM(NK_UNICODE_VERSION));
  rb_define_const(mC, "UNICODE_OLDEST_VERSION", UINT2NUM(NK_UNICODE_OLDEST_VERSION));
}
