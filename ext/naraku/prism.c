#include "naraku_ext.h"

#include <ruby/encoding.h>

#include <naraku_prism.h>

// ============================================================================
//
// `Naraku::C`: what prism needs of Naraku (`naraku_prism.h`).
//
// ============================================================================

#define SET(h, key, value) rb_hash_aset((h), ID2SYM(rb_intern(key)), (value))

// ----------------------------------------------------------------------------
// `Naraku::C::PrismEncoding`: an `nk_prism_encoding_t`
// ----------------------------------------------------------------------------

static const rb_data_type_t prism_encoding_type = {
  .wrap_struct_name = "Naraku::C::PrismEncoding",
  .function = {.dmark = NULL, .dfree = NULL, .dsize = NULL},
  .flags = RUBY_TYPED_FREE_IMMEDIATELY,
};

static VALUE c_cPrismEncoding;

// ----------------------------------------------------------------------------
// The callbacks
// ----------------------------------------------------------------------------

// The callbacks of a call of `prism_parse_regexp`, and the exception that one
// of them raised (the state of `rb_protect`, 0 without one): the exception is
// raised again after the function in C returns, so that it leaves nothing to
// free, and no callback is called after it.
typedef struct {
  VALUE data;
  VALUE warning;
  VALUE named_capture;
  VALUE error;
  // The Ruby encoding of the pattern: the names are in it.
  int encindex;
  int state;
} callbacks_t;

// A callback of the Hash of the callbacks: `nil`, or what answers `call`.
static VALUE get_callback(VALUE hash, VALUE key, const char* name) {
  VALUE callback = naraku_c_field(hash, key, name);
  if (!NIL_P(callback) && !rb_respond_to(callback, rb_intern("call"))) {
    rb_raise(rb_eTypeError, "a callback is nil or answers call: %s", name);
  }
  return callback;
}

typedef struct {
  callbacks_t* callbacks;
  VALUE callback;
  int code;
  size_t offset;
  size_t length;
} report_t;

// `callback.call(data, code, offset, length)`, of a warning or of an error.
static VALUE call_report(VALUE arg) {
  report_t* report = (report_t*)arg;
  VALUE args[4] = {
    report->callbacks->data,
    INT2FIX(report->code),
    SIZET2NUM(report->offset),
    SIZET2NUM(report->length),
  };
  return rb_funcallv(report->callback, rb_intern("call"), 4, args);
}

static void report(callbacks_t* callbacks, VALUE callback, int code, size_t offset, size_t length) {
  if (callbacks->state != 0) {
    return;
  }
  report_t arg = {callbacks, callback, code, offset, length};
  rb_protect(call_report, (VALUE)&arg, &callbacks->state);
}

static void on_warning(void* data, nk_warning_t warning, size_t offset, size_t length) {
  callbacks_t* callbacks = data;
  report(callbacks, callbacks->warning, (int)warning, offset, length);
}

static void on_error(void* data, nk_error_t error, size_t offset, size_t length) {
  callbacks_t* callbacks = data;
  report(callbacks, callbacks->error, (int)error, offset, length);
}

typedef struct {
  callbacks_t* callbacks;
  const uint8_t* name_bytes;
  const uint8_t* name_bytes_end;
  size_t name_offset;
  size_t name_length;
  const uint32_t* capture_nums;
  size_t capture_nums_len;
} named_capture_t;

// `named_capture.call(data, name_bytes, name_offset, name_length, capture_nums)`.
static VALUE call_named_capture(VALUE arg) {
  named_capture_t* capture = (named_capture_t*)arg;
  VALUE name = rb_str_new((const char*)capture->name_bytes, (long)(capture->name_bytes_end - capture->name_bytes));
  rb_enc_associate_index(name, capture->callbacks->encindex);
  VALUE args[5] = {
    capture->callbacks->data,
    name,
    SIZET2NUM(capture->name_offset),
    SIZET2NUM(capture->name_length),
    naraku_c_codes_new(capture->capture_nums, capture->capture_nums_len),
  };
  return rb_funcallv(capture->callbacks->named_capture, rb_intern("call"), 5, args);
}

static void on_named_capture(
  void* data,
  const uint8_t* name_bytes,
  const uint8_t* name_bytes_end,
  size_t name_offset,
  size_t name_length,
  const uint32_t* capture_nums,
  size_t capture_nums_len
) {
  callbacks_t* callbacks = data;
  if (callbacks->state != 0) {
    return;
  }
  named_capture_t arg = {
    callbacks,
    name_bytes,
    name_bytes_end,
    name_offset,
    name_length,
    capture_nums,
    capture_nums_len,
  };
  rb_protect(call_named_capture, (VALUE)&arg, &callbacks->state);
}

// ----------------------------------------------------------------------------
// The light parser
// ----------------------------------------------------------------------------

/*
 * call-seq:
 *   prism_parse_regexp(enc, pattern_bytes, options, callbacks) -> {error:, error_offset:, error_length:,
 * num_capture_groups:, has_named_captures:}
 *
 * `nk_prism_parse_regexp`: parses the pattern `pattern_bytes` in the encoding
 * for prism `enc` (a `Naraku::C::PrismEncoding`) with `options` (an
 * `nk_parser_options_t`, as `parser_init` takes it) without the tree, and
 * returns the `nk_prism_regexp_result_t`.
 *
 * `callbacks` is an `nk_prism_regexp_callbacks_t`,
 * `{data:, warning:, named_capture:, error:}`: `data` is any object, and each
 * of the others is `nil` (`NULL`) or what answers `call`, called with the
 * arguments of the callback in C: `warning.call(data, warning, offset,
 * length)`, `named_capture.call(data, name_bytes, name_offset, name_length,
 * capture_nums)` (the name is a String in the encoding of `pattern_bytes`,
 * and the numbers an Array) and `error.call(data, error, offset, length)`.
 * An exception that a callback raises is raised after the function in C
 * returns, and no callback is called after it.
 */
static VALUE c_prism_parse_regexp(VALUE self, VALUE enc, VALUE pattern_bytes, VALUE options, VALUE callbacks) {
  const nk_prism_encoding_t* encoding = (const nk_prism_encoding_t*)rb_check_typeddata(enc, &prism_encoding_type);
  StringValue(pattern_bytes);
  nk_parser_options_t opts = naraku_c_parser_options_get(options);
  VALUE hash = naraku_c_struct(callbacks, 4);
  callbacks_t data = {
    .data = NARAKU_C_FIELD(hash, "data"),
    .warning = get_callback(hash, ID2SYM(rb_intern("warning")), "warning"),
    .named_capture = get_callback(hash, ID2SYM(rb_intern("named_capture")), "named_capture"),
    .error = get_callback(hash, ID2SYM(rb_intern("error")), "error"),
    .encindex = rb_enc_get_index(pattern_bytes),
    .state = 0,
  };
  nk_prism_regexp_callbacks_t c_callbacks = {
    .data = &data,
    .warning = NIL_P(data.warning) ? NULL : on_warning,
    .named_capture = NIL_P(data.named_capture) ? NULL : on_named_capture,
    .error = NIL_P(data.error) ? NULL : on_error,
  };

  // The bytes that the parser reads, which a callback cannot change.
  VALUE pattern = rb_str_new_frozen(pattern_bytes);
  const uint8_t* bytes = NARAKU_BYTES_PTR(pattern);
  nk_prism_regexp_result_t result =
    nk_prism_parse_regexp(encoding, bytes, bytes + NARAKU_BYTES_LEN(pattern), opts, &c_callbacks);
  RB_GC_GUARD(pattern);
  if (data.state != 0) {
    rb_jump_tag(data.state);
  }

  VALUE h = rb_hash_new();
  SET(h, "error", INT2FIX(result.error));
  SET(h, "error_offset", SIZET2NUM(result.error_offset));
  SET(h, "error_length", SIZET2NUM(result.error_length));
  SET(h, "num_capture_groups", UINT2NUM(result.num_capture_groups));
  SET(h, "has_named_captures", NK_RBOOL(result.has_named_captures));
  return h;
}

// ============================================================================
//
// Init
//
// ============================================================================

/*
 * Defines the encoding for prism `enc` (`nk_prism_encoding_NAME`) as the
 * constant `const_name` of `Naraku::C::PrismEncoding`, the name of the
 * constant of `Naraku::C::Encoding` of the encoding of the same name
 * (`nk_encoding_NAME`).
 */
static void define_prism_encoding(const char* const_name, const nk_prism_encoding_t* enc) {
  rb_define_const(
    c_cPrismEncoding,
    const_name,
    TypedData_Wrap_Struct(c_cPrismEncoding, &prism_encoding_type, (void*)enc)
  );
}

void Init_naraku_prism(void) {
  VALUE mNaraku = rb_define_module("Naraku");
  VALUE mC = rb_define_module_under(mNaraku, "C");
  /*
   * An encoding for prism (an `nk_prism_encoding_t`), which
   * `Naraku::C.prism_parse_regexp` takes: the ones of Naraku
   * (`naraku/prism_encodings.h`) are its constants.
   */
  c_cPrismEncoding = rb_define_class_under(mC, "PrismEncoding", rb_cObject);
  rb_undef_alloc_func(c_cPrismEncoding);

  rb_define_module_function(mC, "prism_parse_regexp", c_prism_parse_regexp, 4);

  define_prism_encoding("ASCII_8BIT", &nk_prism_encoding_ascii_8bit);
  define_prism_encoding("US_ASCII", &nk_prism_encoding_us_ascii);
  define_prism_encoding("UTF_8", &nk_prism_encoding_utf_8);
  define_prism_encoding("ISO_8859_1", &nk_prism_encoding_iso_8859_1);
  define_prism_encoding("SHIFT_JIS", &nk_prism_encoding_shift_jis);
  define_prism_encoding("EUC_JP", &nk_prism_encoding_euc_jp);
  define_prism_encoding("WINDOWS_31J", &nk_prism_encoding_windows_31j);
  define_prism_encoding("SJIS_DOCOMO", &nk_prism_encoding_sjis_docomo);
  define_prism_encoding("SJIS_KDDI", &nk_prism_encoding_sjis_kddi);
  define_prism_encoding("SJIS_SOFTBANK", &nk_prism_encoding_sjis_softbank);
  define_prism_encoding("CP51932", &nk_prism_encoding_cp51932);
  define_prism_encoding("EUCJP_MS", &nk_prism_encoding_eucjp_ms);
  define_prism_encoding("EUC_JIS_2004", &nk_prism_encoding_euc_jis_2004);
  define_prism_encoding("CESU_8", &nk_prism_encoding_cesu_8);
  define_prism_encoding("UTF8_MAC", &nk_prism_encoding_utf8_mac);
  define_prism_encoding("UTF8_DOCOMO", &nk_prism_encoding_utf8_docomo);
  define_prism_encoding("UTF8_KDDI", &nk_prism_encoding_utf8_kddi);
  define_prism_encoding("UTF8_SOFTBANK", &nk_prism_encoding_utf8_softbank);
  define_prism_encoding("EUC_KR", &nk_prism_encoding_euc_kr);
  define_prism_encoding("CP949", &nk_prism_encoding_cp949);
  define_prism_encoding("GB2312", &nk_prism_encoding_gb2312);
  define_prism_encoding("GB12345", &nk_prism_encoding_gb12345);
  define_prism_encoding("GBK", &nk_prism_encoding_gbk);
  define_prism_encoding("GB18030", &nk_prism_encoding_gb18030);
  define_prism_encoding("ISO_8859_2", &nk_prism_encoding_iso_8859_2);
  define_prism_encoding("ISO_8859_3", &nk_prism_encoding_iso_8859_3);
  define_prism_encoding("ISO_8859_4", &nk_prism_encoding_iso_8859_4);
  define_prism_encoding("ISO_8859_5", &nk_prism_encoding_iso_8859_5);
  define_prism_encoding("ISO_8859_6", &nk_prism_encoding_iso_8859_6);
  define_prism_encoding("ISO_8859_7", &nk_prism_encoding_iso_8859_7);
  define_prism_encoding("ISO_8859_8", &nk_prism_encoding_iso_8859_8);
  define_prism_encoding("ISO_8859_9", &nk_prism_encoding_iso_8859_9);
  define_prism_encoding("ISO_8859_10", &nk_prism_encoding_iso_8859_10);
  define_prism_encoding("ISO_8859_11", &nk_prism_encoding_iso_8859_11);
  define_prism_encoding("ISO_8859_13", &nk_prism_encoding_iso_8859_13);
  define_prism_encoding("ISO_8859_14", &nk_prism_encoding_iso_8859_14);
  define_prism_encoding("ISO_8859_15", &nk_prism_encoding_iso_8859_15);
  define_prism_encoding("ISO_8859_16", &nk_prism_encoding_iso_8859_16);
  define_prism_encoding("WINDOWS_1250", &nk_prism_encoding_windows_1250);
  define_prism_encoding("WINDOWS_1251", &nk_prism_encoding_windows_1251);
  define_prism_encoding("WINDOWS_1252", &nk_prism_encoding_windows_1252);
  define_prism_encoding("WINDOWS_1253", &nk_prism_encoding_windows_1253);
  define_prism_encoding("WINDOWS_1254", &nk_prism_encoding_windows_1254);
  define_prism_encoding("WINDOWS_1255", &nk_prism_encoding_windows_1255);
  define_prism_encoding("WINDOWS_1256", &nk_prism_encoding_windows_1256);
  define_prism_encoding("WINDOWS_1257", &nk_prism_encoding_windows_1257);
  define_prism_encoding("WINDOWS_1258", &nk_prism_encoding_windows_1258);
  define_prism_encoding("WINDOWS_874", &nk_prism_encoding_windows_874);
  define_prism_encoding("KOI8_R", &nk_prism_encoding_koi8_r);
  define_prism_encoding("KOI8_U", &nk_prism_encoding_koi8_u);
  define_prism_encoding("TIS_620", &nk_prism_encoding_tis_620);
  define_prism_encoding("IBM437", &nk_prism_encoding_ibm437);
  define_prism_encoding("IBM720", &nk_prism_encoding_ibm720);
  define_prism_encoding("IBM737", &nk_prism_encoding_ibm737);
  define_prism_encoding("IBM775", &nk_prism_encoding_ibm775);
  define_prism_encoding("CP850", &nk_prism_encoding_cp850);
  define_prism_encoding("IBM852", &nk_prism_encoding_ibm852);
  define_prism_encoding("CP852", &nk_prism_encoding_cp852);
  define_prism_encoding("IBM855", &nk_prism_encoding_ibm855);
  define_prism_encoding("CP855", &nk_prism_encoding_cp855);
  define_prism_encoding("IBM857", &nk_prism_encoding_ibm857);
  define_prism_encoding("IBM860", &nk_prism_encoding_ibm860);
  define_prism_encoding("IBM861", &nk_prism_encoding_ibm861);
  define_prism_encoding("IBM862", &nk_prism_encoding_ibm862);
  define_prism_encoding("IBM863", &nk_prism_encoding_ibm863);
  define_prism_encoding("IBM864", &nk_prism_encoding_ibm864);
  define_prism_encoding("IBM865", &nk_prism_encoding_ibm865);
  define_prism_encoding("IBM866", &nk_prism_encoding_ibm866);
  define_prism_encoding("IBM869", &nk_prism_encoding_ibm869);
  define_prism_encoding("MAC_CENT_EURO", &nk_prism_encoding_mac_cent_euro);
  define_prism_encoding("MAC_CROATIAN", &nk_prism_encoding_mac_croatian);
  define_prism_encoding("MAC_CYRILLIC", &nk_prism_encoding_mac_cyrillic);
  define_prism_encoding("MAC_GREEK", &nk_prism_encoding_mac_greek);
  define_prism_encoding("MAC_ICELAND", &nk_prism_encoding_mac_iceland);
  define_prism_encoding("MAC_ROMAN", &nk_prism_encoding_mac_roman);
  define_prism_encoding("MAC_ROMANIA", &nk_prism_encoding_mac_romania);
  define_prism_encoding("MAC_THAI", &nk_prism_encoding_mac_thai);
  define_prism_encoding("MAC_TURKISH", &nk_prism_encoding_mac_turkish);
  define_prism_encoding("MAC_UKRAINE", &nk_prism_encoding_mac_ukraine);
  define_prism_encoding("GB1988", &nk_prism_encoding_gb1988);
  define_prism_encoding("MAC_JAPANESE", &nk_prism_encoding_mac_japanese);
  define_prism_encoding("EMACS_MULE", &nk_prism_encoding_emacs_mule);
  define_prism_encoding("STATELESS_ISO_2022_JP", &nk_prism_encoding_stateless_iso_2022_jp);
  define_prism_encoding("STATELESS_ISO_2022_JP_KDDI", &nk_prism_encoding_stateless_iso_2022_jp_kddi);
  define_prism_encoding("BIG5", &nk_prism_encoding_big5);
  define_prism_encoding("CP950", &nk_prism_encoding_cp950);
  define_prism_encoding("BIG5_HKSCS", &nk_prism_encoding_big5_hkscs);
  define_prism_encoding("CP951", &nk_prism_encoding_cp951);
  define_prism_encoding("BIG5_UAO", &nk_prism_encoding_big5_uao);
  define_prism_encoding("EUC_TW", &nk_prism_encoding_euc_tw);
}
