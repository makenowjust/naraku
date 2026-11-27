// The charsets and the encodings of the family "Traditional Chinese" (Big5, CP950, Big5-HKSCS, CP951, Big5-UAO,
// EUC-TW). The tables of each charset are in tools/compat/traditional_chinese.rb.

#include "naraku_charset_internal.h"
#include "naraku_encoding.h"

#include ".gen/charset_big5_compat.gen.h"
#include ".gen/charset_big5_consistent.gen.h"
#include ".gen/charset_cp950_consistent.gen.h"
#include ".gen/charset_big5_hkscs_compat.gen.h"
#include ".gen/charset_big5_hkscs_consistent.gen.h"
#include ".gen/charset_cp951_consistent.gen.h"
#include ".gen/charset_big5_uao_compat.gen.h"
#include ".gen/charset_big5_uao_consistent.gen.h"
#include ".gen/charset_euc_tw_compat.gen.h"
#include ".gen/charset_euc_tw_consistent.gen.h"

// ---- Big5
const nk_encoding_t nk_encoding_big5 = {
  .scheme = NK_SCHEME_BIG5,
  .charset = &nk_charset_big5_compat,
  .charset_v = &nk_charset_big5_consistent,
  .case_map_table = &nk_charset_big5_compat_case_maps,
};

// CP950 (a replica of Big5 in Ruby): the compat charset of Big5 (as Onigmo's),
// and its own consistent charset (Microsoft's CP950).
const nk_encoding_t nk_encoding_cp950 = {
  .scheme = NK_SCHEME_BIG5,
  .charset = &nk_charset_big5_compat,
  .charset_v = &nk_charset_cp950_consistent,
  .case_map_table = &nk_charset_big5_compat_case_maps,
};

// ---- Big5-HKSCS
const nk_encoding_t nk_encoding_big5_hkscs = {
  .scheme = NK_SCHEME_BIG5_HKSCS,
  .charset = &nk_charset_big5_hkscs_compat,
  .charset_v = &nk_charset_big5_hkscs_consistent,
  .case_map_table = &nk_charset_big5_hkscs_compat_case_maps,
};

// CP951 (a replica of Big5-HKSCS in Ruby): the compat charset of Big5-HKSCS
// (as Onigmo's), and its own consistent charset (CP950 with the characters of
// HKSCS-2001 that ISO/IEC 10646-1:2000 has).
const nk_encoding_t nk_encoding_cp951 = {
  .scheme = NK_SCHEME_BIG5_HKSCS,
  .charset = &nk_charset_big5_hkscs_compat,
  .charset_v = &nk_charset_cp951_consistent,
  .case_map_table = &nk_charset_big5_hkscs_compat_case_maps,
};

// ---- Big5-UAO
const nk_encoding_t nk_encoding_big5_uao = {
  .scheme = NK_SCHEME_BIG5_UAO,
  .charset = &nk_charset_big5_uao_compat,
  .charset_v = &nk_charset_big5_uao_consistent,
  .case_map_table = &nk_charset_big5_uao_compat_case_maps,
};

// ---- EUC-TW
const nk_encoding_t nk_encoding_euc_tw = {
  .scheme = NK_SCHEME_EUC_TW,
  .charset = &nk_charset_euc_tw_compat,
  .charset_v = &nk_charset_euc_tw_consistent,
  .case_map_table = &nk_charset_euc_tw_compat_case_maps,
};
