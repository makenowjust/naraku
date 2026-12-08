#include <naraku/encoding.h>
#include <naraku/error.h>
#include <naraku/internal/onigmo_encoding.h>
#include <naraku/scheme.h>

#include <stdbool.h>
#include <stdint.h>

static nk_scheme_t scheme_of(OnigEncoding enc) {
  return enc->naraku_encoding->scheme;
}

int ink_onigmo_mbc_enc_len(const OnigUChar* p, const OnigUChar* e, OnigEncoding enc) {
  if (p >= e) {
    return ONIGENC_CONSTRUCT_MBCLEN_NEEDMORE(1);
  }
  int len = nk_scheme_length(scheme_of(enc), p, (size_t)(e - p));
  if (len > 0) {
    return ONIGENC_CONSTRUCT_MBCLEN_CHARFOUND(len);
  }
  return len == 0 ? ONIGENC_CONSTRUCT_MBCLEN_INVALID() : ONIGENC_CONSTRUCT_MBCLEN_NEEDMORE(-len);
}

int ink_onigmo_is_mbc_newline(const OnigUChar* p, const OnigUChar* end, OnigEncoding enc) {
  if (p >= end) {
    return 0;
  }
  nk_char_t c = nk_scheme_next(scheme_of(enc), p, (size_t)(end - p));
  return c.status == NK_CHAR_VALID && c.code == '\n';
}

OnigCodePoint ink_onigmo_mbc_to_code(const OnigUChar* p, const OnigUChar* end, OnigEncoding enc) {
  if (p >= end) {
    return 0;
  }
  nk_char_t c = nk_scheme_next(scheme_of(enc), p, (size_t)(end - p));
  return c.status == NK_CHAR_VALID ? c.code : *p;
}

int ink_onigmo_code_to_mbclen(OnigCodePoint code, OnigEncoding enc) {
  uint8_t buf[NK_SCHEME_MAX_CHAR_LEN];
  nk_encode_t encoded = nk_scheme_encode(scheme_of(enc), code, buf, sizeof(buf));
  return encoded.status == NK_ENCODE_OK ? (int)encoded.written : ONIGERR_INVALID_CODE_POINT_VALUE;
}

int ink_onigmo_code_to_mbc(OnigCodePoint code, OnigUChar* buf, OnigEncoding enc) {
  nk_encode_t encoded = nk_scheme_encode(scheme_of(enc), code, buf, ONIGENC_CODE_TO_MBC_MAXLEN);
  return encoded.status == NK_ENCODE_OK ? (int)encoded.written : ONIGERR_INVALID_CODE_POINT_VALUE;
}

int ink_onigmo_mbc_case_fold(
  OnigCaseFoldType flag,
  const OnigUChar** pp,
  const OnigUChar* end,
  OnigUChar* to,
  OnigEncoding enc
) {
  (void)flag;
  (void)pp;
  (void)end;
  (void)to;
  (void)enc;
  return ONIG_NO_SUPPORT_CONFIG;
}

int ink_onigmo_apply_all_case_fold(OnigCaseFoldType flag, OnigApplyAllCaseFoldFunc f, void* arg, OnigEncoding enc) {
  (void)flag;
  (void)f;
  (void)arg;
  (void)enc;
  return ONIG_NO_SUPPORT_CONFIG;
}

int ink_onigmo_get_case_fold_codes_by_str(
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

int ink_onigmo_property_name_to_ctype(OnigEncoding enc, const OnigUChar* p, const OnigUChar* end) {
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

int ink_onigmo_is_code_ctype(OnigCodePoint code, OnigCtype ctype, OnigEncoding enc) {
  return nk_encoding_has(enc->naraku_encoding, NK_CHARSET_COMPAT, code, ctype);
}

int ink_onigmo_get_ctype_code_range(
  OnigCtype ctype,
  OnigCodePoint* sb_out,
  const OnigCodePoint* ranges[],
  OnigEncoding enc
) {
  (void)ctype;
  (void)sb_out;
  (void)ranges;
  (void)enc;
  return ONIG_NO_SUPPORT_CONFIG;
}

OnigUChar*
ink_onigmo_left_adjust_char_head(const OnigUChar* start, const OnigUChar* s, const OnigUChar* end, OnigEncoding enc) {
  if (s <= start || s >= end) {
    return (OnigUChar*)s;
  }
  return (OnigUChar*)start + nk_scheme_char_head(scheme_of(enc), start, (size_t)(end - start), (size_t)(s - start));
}

int ink_onigmo_is_allowed_reverse_match(const OnigUChar* p, const OnigUChar* end, OnigEncoding enc) {
  return p < end && !nk_scheme_can_be_non_first_byte(scheme_of(enc), *p);
}

int ink_onigmo_case_map(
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
