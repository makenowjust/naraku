#include <naraku/onigmo.h>

#include <naraku/encoding.h>
#include <naraku/error.h>
#include <naraku/scheme.h>

#include <stdbool.h>
#include <stdint.h>

static nk_scheme_t scheme_of(OnigEncoding enc) {
  return enc->naraku_encoding->scheme;
}

static int precise_mbc_enc_len(const OnigUChar* p, const OnigUChar* e, OnigEncoding enc) {
  if (p >= e) {
    return ONIGENC_CONSTRUCT_MBCLEN_NEEDMORE(1);
  }
  int len = nk_scheme_length(scheme_of(enc), p, (size_t)(e - p));
  if (len > 0) {
    return ONIGENC_CONSTRUCT_MBCLEN_CHARFOUND(len);
  }
  return len == 0 ? ONIGENC_CONSTRUCT_MBCLEN_INVALID() : ONIGENC_CONSTRUCT_MBCLEN_NEEDMORE(-len);
}

static OnigCodePoint mbc_to_code(const OnigUChar* p, const OnigUChar* end, OnigEncoding enc) {
  if (p >= end) {
    return 0;
  }
  nk_char_t c = nk_scheme_next(scheme_of(enc), p, (size_t)(end - p));
  return c.status == NK_CHAR_VALID ? c.code : *p;
}

static int is_mbc_newline(const OnigUChar* p, const OnigUChar* end, OnigEncoding enc) {
  if (p >= end) {
    return 0;
  }
  nk_char_t c = nk_scheme_next(scheme_of(enc), p, (size_t)(end - p));
  return c.status == NK_CHAR_VALID && c.code == '\n';
}

static int code_to_mbclen(OnigCodePoint code, OnigEncoding enc) {
  uint8_t buf[NK_SCHEME_MAX_CHAR_LEN];
  nk_encode_t encoded = nk_scheme_encode(scheme_of(enc), code, buf, sizeof(buf));
  return encoded.status == NK_ENCODE_OK ? (int)encoded.written : ONIGERR_INVALID_CODE_POINT_VALUE;
}

static int code_to_mbc(OnigCodePoint code, OnigUChar* buf, OnigEncoding enc) {
  nk_encode_t encoded = nk_scheme_encode(scheme_of(enc), code, buf, ONIGENC_CODE_TO_MBC_MAXLEN);
  return encoded.status == NK_ENCODE_OK ? (int)encoded.written : ONIGERR_INVALID_CODE_POINT_VALUE;
}

static int
mbc_case_fold(OnigCaseFoldType flag, const OnigUChar** pp, const OnigUChar* end, OnigUChar* to, OnigEncoding enc) {
  (void)flag;
  (void)pp;
  (void)end;
  (void)to;
  (void)enc;
  return ONIG_NO_SUPPORT_CONFIG;
}

static int apply_all_case_fold(OnigCaseFoldType flag, OnigApplyAllCaseFoldFunc f, void* arg, OnigEncoding enc) {
  (void)flag;
  (void)f;
  (void)arg;
  (void)enc;
  return ONIG_NO_SUPPORT_CONFIG;
}

static int get_case_fold_codes_by_str(
  OnigCaseFoldType flag,
  const OnigUChar* p,
  const OnigUChar* end,
  OnigCaseFoldCodeItem acs[],
  OnigEncoding enc
) {
  (void)flag;
  (void)p;
  (void)end;
  (void)acs;
  (void)enc;
  return 0;
}

// The name is read as ASCII in the encoding.
static int property_name_to_ctype(OnigEncoding enc, const OnigUChar* p, const OnigUChar* end) {
  uint8_t name[64];
  size_t n = 0;
  while (p < end) {
    nk_char_t c = nk_scheme_next(scheme_of(enc), p, (size_t)(end - p));
    if (c.status != NK_CHAR_VALID || c.code >= 0x80 || n == sizeof(name)) {
      return ONIGERR_INVALID_CHAR_PROPERTY_NAME;
    }
    name[n++] = (uint8_t)c.code;
    p += c.len;
  }
  nk_char_prop_t prop;
  if (
    nk_prop_lookup(name, n, &prop) != NK_SUCCESS ||
    nk_encoding_prop_kind(enc->naraku_encoding, NK_CHARSET_COMPAT, prop) != NK_PROP_STATIC
  ) {
    return ONIGERR_INVALID_CHAR_PROPERTY_NAME;
  }
  return (int)prop;
}

static int is_code_ctype(OnigCodePoint code, OnigCtype ctype, OnigEncoding enc) {
  return nk_encoding_has(enc->naraku_encoding, NK_CHARSET_COMPAT, code, ctype);
}

static int
get_ctype_code_range(OnigCtype ctype, OnigCodePoint* sb_out, const OnigCodePoint* ranges[], OnigEncoding enc) {
  (void)ctype;
  (void)sb_out;
  (void)ranges;
  (void)enc;
  return ONIG_NO_SUPPORT_CONFIG;
}

static OnigUChar*
left_adjust_char_head(const OnigUChar* start, const OnigUChar* s, const OnigUChar* end, OnigEncoding enc) {
  if (s <= start || s >= end) {
    return (OnigUChar*)s;
  }
  return (OnigUChar*)start + nk_scheme_char_head(scheme_of(enc), start, (size_t)(end - start), (size_t)(s - start));
}

static int is_allowed_reverse_match(const OnigUChar* p, const OnigUChar* end, OnigEncoding enc) {
  return p < end && !nk_scheme_can_be_non_first_byte(scheme_of(enc), *p);
}

static int case_map(
  OnigCaseFoldType* flagP,
  const OnigUChar** pp,
  const OnigUChar* end,
  OnigUChar* to,
  OnigUChar* to_end,
  OnigEncoding enc
) {
  (void)flagP;
  (void)pp;
  (void)end;
  (void)to;
  (void)to_end;
  (void)enc;
  return ONIG_NO_SUPPORT_CONFIG;
}

#define ENCODING(onig_name, name, max_len, min_len, map, flags, nk_name) \
  const OnigEncodingType OnigEncoding##onig_name = {                     \
    precise_mbc_enc_len,                                                 \
    name,                                                                \
    max_len,                                                             \
    min_len,                                                             \
    is_mbc_newline,                                                      \
    mbc_to_code,                                                         \
    code_to_mbclen,                                                      \
    code_to_mbc,                                                         \
    mbc_case_fold,                                                       \
    apply_all_case_fold,                                                 \
    get_case_fold_codes_by_str,                                          \
    property_name_to_ctype,                                              \
    is_code_ctype,                                                       \
    get_ctype_code_range,                                                \
    left_adjust_char_head,                                               \
    is_allowed_reverse_match,                                            \
    map,                                                                 \
    0,                                                                   \
    flags,                                                               \
    &nk_encoding_##nk_name                                               \
  };

ENCODING(ASCII, "ASCII-8BIT", 1, 1, onigenc_ascii_only_case_map, ONIGENC_FLAG_NONE, ascii_8bit)
ENCODING(ISO_8859_1, "ISO-8859-1", 1, 1, case_map, ONIGENC_FLAG_NONE, iso_8859_1)
ENCODING(ISO_8859_2, "ISO-8859-2", 1, 1, case_map, ONIGENC_FLAG_NONE, iso_8859_2)
ENCODING(ISO_8859_3, "ISO-8859-3", 1, 1, case_map, ONIGENC_FLAG_NONE, iso_8859_3)
ENCODING(ISO_8859_4, "ISO-8859-4", 1, 1, case_map, ONIGENC_FLAG_NONE, iso_8859_4)
ENCODING(ISO_8859_5, "ISO-8859-5", 1, 1, case_map, ONIGENC_FLAG_NONE, iso_8859_5)
ENCODING(ISO_8859_6, "ISO-8859-6", 1, 1, case_map, ONIGENC_FLAG_NONE, iso_8859_6)
ENCODING(ISO_8859_7, "ISO-8859-7", 1, 1, case_map, ONIGENC_FLAG_NONE, iso_8859_7)
ENCODING(ISO_8859_8, "ISO-8859-8", 1, 1, case_map, ONIGENC_FLAG_NONE, iso_8859_8)
ENCODING(ISO_8859_9, "ISO-8859-9", 1, 1, case_map, ONIGENC_FLAG_NONE, iso_8859_9)
ENCODING(ISO_8859_10, "ISO-8859-10", 1, 1, case_map, ONIGENC_FLAG_NONE, iso_8859_10)
ENCODING(ISO_8859_11, "ISO-8859-11", 1, 1, case_map, ONIGENC_FLAG_NONE, iso_8859_11)
ENCODING(ISO_8859_13, "ISO-8859-13", 1, 1, case_map, ONIGENC_FLAG_NONE, iso_8859_13)
ENCODING(ISO_8859_14, "ISO-8859-14", 1, 1, case_map, ONIGENC_FLAG_NONE, iso_8859_14)
ENCODING(ISO_8859_15, "ISO-8859-15", 1, 1, case_map, ONIGENC_FLAG_NONE, iso_8859_15)
ENCODING(ISO_8859_16, "ISO-8859-16", 1, 1, case_map, ONIGENC_FLAG_NONE, iso_8859_16)
ENCODING(UTF_8, "UTF-8", 4, 1, case_map, ONIGENC_FLAG_UNICODE, utf_8)
ENCODING(UTF_16BE, "UTF-16BE", 4, 2, case_map, ONIGENC_FLAG_UNICODE, utf_16be)
ENCODING(UTF_16LE, "UTF-16LE", 4, 2, case_map, ONIGENC_FLAG_UNICODE, utf_16le)
ENCODING(UTF_32BE, "UTF-32BE", 4, 4, case_map, ONIGENC_FLAG_UNICODE, utf_32be)
ENCODING(UTF_32LE, "UTF-32LE", 4, 4, case_map, ONIGENC_FLAG_UNICODE, utf_32le)
ENCODING(EUC_JP, "EUC-JP", 3, 1, case_map, ONIGENC_FLAG_NONE, euc_jp)
ENCODING(EUC_TW, "EUC-TW", 4, 1, case_map, ONIGENC_FLAG_NONE, euc_tw)
ENCODING(EUC_KR, "EUC-KR", 2, 1, case_map, ONIGENC_FLAG_NONE, euc_kr)
ENCODING(EUC_CN, "EUC-CN", 2, 1, case_map, ONIGENC_FLAG_NONE, gb2312)
ENCODING(Shift_JIS, "Shift_JIS", 2, 1, case_map, ONIGENC_FLAG_NONE, shift_jis)
ENCODING(Windows_31J, "Windows-31J", 2, 1, case_map, ONIGENC_FLAG_NONE, windows_31j)
ENCODING(KOI8_R, "KOI8-R", 1, 1, case_map, ONIGENC_FLAG_NONE, koi8_r)
ENCODING(KOI8_U, "KOI8-U", 1, 1, case_map, ONIGENC_FLAG_NONE, koi8_u)
ENCODING(Windows_1250, "Windows-1250", 1, 1, case_map, ONIGENC_FLAG_NONE, windows_1250)
ENCODING(Windows_1251, "Windows-1251", 1, 1, case_map, ONIGENC_FLAG_NONE, windows_1251)
ENCODING(Windows_1252, "Windows-1252", 1, 1, case_map, ONIGENC_FLAG_NONE, windows_1252)
ENCODING(Windows_1253, "Windows-1253", 1, 1, case_map, ONIGENC_FLAG_NONE, windows_1253)
ENCODING(Windows_1254, "Windows-1254", 1, 1, case_map, ONIGENC_FLAG_NONE, windows_1254)
ENCODING(Windows_1257, "Windows-1257", 1, 1, case_map, ONIGENC_FLAG_NONE, windows_1257)
ENCODING(BIG5, "Big5", 2, 1, case_map, ONIGENC_FLAG_NONE, big5)
ENCODING(GB18030, "GB18030", 4, 1, case_map, ONIGENC_FLAG_NONE, gb18030)
