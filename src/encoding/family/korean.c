// The charsets and the encodings of the family "Korean" (EUC-KR, CP949).
//
// Include the generated consistent charsets of the family here (`#include
// "../../generated/charset_<name>_consistent.gen.h"`; the compat charsets are in
// src/encoding/charset/compat.c, and their case mapping of strings in
// src/encoding/charset/case_maps_compat.c, with the declarations in naraku_charset_internal.h),
// and define their encodings (`const nk_encoding_t nk_encoding_<name> = {...};`, declared in
// include/naraku_encoding.h). The Makefile builds every src/encoding/family/*.c with
// the generated headers as dependencies.

#include "naraku_charset_internal.h"
#include "naraku_encoding.h"

#include "../../generated/charset_cp949_consistent.gen.h"
#include "../../generated/charset_euc_kr_consistent.gen.h"

// EUC-KR: KS X 1001 in the EUC form (KSX1001.TXT, with the alignments
// euc-kr-0xa2e6-euro-sign and euc-kr-0xa2e7-registered-sign).
const nk_encoding_t nk_encoding_euc_kr = {
  .scheme = NK_SCHEME_EUC_KR,
  .compat_charset = &nk_charset_euc_kr_compat,
  .consistent_charset = &nk_charset_euc_kr_consistent,
  .case_map_table = &nk_charset_euc_kr_compat_case_maps,
};

// CP949 (Unified Hangul Code): Microsoft's CP949.TXT. The single byte 0x80 is
// a valid character without a Unicode mapping.
const nk_encoding_t nk_encoding_cp949 = {
  .scheme = NK_SCHEME_CP949,
  .compat_charset = &nk_charset_cp949_compat,
  .consistent_charset = &nk_charset_cp949_consistent,
  .case_map_table = &nk_charset_cp949_compat_case_maps,
};
