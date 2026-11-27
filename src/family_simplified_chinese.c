// The charsets and the encodings of the family "Simplified Chinese" (GB2312, GB12345, GBK, GB18030).
//
// The Makefile builds every src/family_*.c with the generated headers as
// dependencies. The charsets are made by tools/compat/simplified_chinese.rb.

#include "naraku_charset_internal.h"
#include "naraku_encoding.h"

#include ".gen/charset_gb2312_compat.gen.h"
#include ".gen/charset_gb2312_consistent.gen.h"
#include ".gen/charset_gb12345_compat.gen.h"
#include ".gen/charset_gb12345_consistent.gen.h"
#include ".gen/charset_gbk_compat.gen.h"
#include ".gen/charset_gbk_consistent.gen.h"
#include ".gen/charset_gb18030_compat.gen.h"
#include ".gen/charset_gb18030_consistent.gen.h"

// GB2312 (EUC-CN) and GB12345: replicas of EUC-KR in Ruby (the EUC-KR
// scheme, and the compat charset of the CJK quirk on it); their consistent
// charsets are from GB2312.TXT and GB12345.TXT.
const nk_encoding_t nk_encoding_gb2312 = {
  .scheme = NK_SCHEME_EUC_KR,
  .charset = &nk_charset_gb2312_compat,
  .charset_v = &nk_charset_gb2312_consistent,
  .case_map_table = &nk_charset_gb2312_compat_case_maps,
};

const nk_encoding_t nk_encoding_gb12345 = {
  .scheme = NK_SCHEME_EUC_KR,
  .charset = &nk_charset_gb12345_compat,
  .charset_v = &nk_charset_gb12345_consistent,
  .case_map_table = &nk_charset_gb12345_compat_case_maps,
};

// GBK (CP936): CP936.TXT, separate from GB18030 (as Ruby's GBK converter).
const nk_encoding_t nk_encoding_gbk = {
  .scheme = NK_SCHEME_GBK,
  .charset = &nk_charset_gbk_compat,
  .charset_v = &nk_charset_gbk_consistent,
  .case_map_table = &nk_charset_gbk_compat_case_maps,
};

// GB18030: GB 18030-2022 with the UTC recommendation L2/23-003; the four-byte codes
// by the linear ranges.
const nk_encoding_t nk_encoding_gb18030 = {
  .scheme = NK_SCHEME_GB18030,
  .charset = &nk_charset_gb18030_compat,
  .charset_v = &nk_charset_gb18030_consistent,
  .case_map_table = &nk_charset_gb18030_compat_case_maps,
};
