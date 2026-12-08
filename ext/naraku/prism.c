#include "naraku_ext.h"

#include <naraku_prism.h>

// ============================================================================
//
// `Naraku::C`: what prism needs of Naraku (`naraku_prism.h`).
//
// ============================================================================

static const rb_data_type_t prism_encoding_type = {
  .wrap_struct_name = "Naraku::C::PrismEncoding",
  .function = {.dmark = NULL, .dfree = NULL, .dsize = NULL},
  .flags = RUBY_TYPED_FREE_IMMEDIATELY,
};

static VALUE c_cPrismEncoding;

static VALUE c_prism_parse_regexp(
  VALUE self,
  VALUE pattern_bytes,
  VALUE enc,
  VALUE options,
  VALUE fixed_encoding,
  VALUE no_encoding,
  VALUE callbacks
) {
  const nk_prism_encoding_t* encoding = (const nk_prism_encoding_t*)rb_check_typeddata(enc, &prism_encoding_type);
  naraku_c_light_parse_t parse;
  naraku_c_light_parse_begin(&parse, pattern_bytes, options, callbacks);
  const nk_prism_regexp_callbacks_t prism_callbacks = {
    .data = parse.callbacks.data,
    .warning = parse.callbacks.warning,
    .named_capture = parse.callbacks.named_capture,
    .error = parse.callbacks.error,
  };
  nk_prism_regexp_result_t result = nk_prism_parse_regexp(
    parse.pattern_bytes,
    parse.pattern_bytes_end,
    encoding,
    parse.options,
    RTEST(fixed_encoding),
    RTEST(no_encoding),
    &prism_callbacks
  );
  const nk_parse_light_result_t light_result = {
    .error = result.error,
    .error_offset = result.error_offset,
    .error_length = result.error_length,
    .num_capture_groups = result.num_capture_groups,
    .has_named_captures = result.has_named_captures,
    .encoding = result.encoding,
  };
  return naraku_c_light_parse_end(&parse, &light_result);
}

static VALUE c_prism_parse_regexp_fragments(
  VALUE self,
  VALUE fragments,
  VALUE enc,
  VALUE options,
  VALUE fixed_encoding,
  VALUE no_encoding,
  VALUE callbacks
) {
  const nk_prism_encoding_t* encoding = (const nk_prism_encoding_t*)rb_check_typeddata(enc, &prism_encoding_type);
  naraku_c_fragments_parse_t parse;
  naraku_c_fragments_parse_begin(&parse, fragments, options, callbacks);
  const nk_prism_fragments_callbacks_t prism_callbacks = {
    .data = parse.callbacks.data,
    .error = parse.callbacks.error,
  };
  nk_prism_fragments_result_t result = nk_prism_parse_regexp_fragments(
    parse.fragments,
    parse.fragments_len,
    encoding,
    parse.options,
    RTEST(fixed_encoding),
    RTEST(no_encoding),
    &prism_callbacks
  );
  const nk_parse_fragments_result_t fragments_result = {
    .error = result.error,
    .error_fragment_index = result.error_fragment_index,
    .error_offset = result.error_offset,
    .error_length = result.error_length,
  };
  return naraku_c_fragments_parse_end(&parse, &fragments_result);
}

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
  c_cPrismEncoding = rb_define_class_under(mC, "PrismEncoding", rb_cObject);
  rb_undef_alloc_func(c_cPrismEncoding);

  rb_define_module_function(mC, "prism_parse_regexp", c_prism_parse_regexp, 6);
  rb_define_module_function(mC, "prism_parse_regexp_fragments", c_prism_parse_regexp_fragments, 6);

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
