// The charsets and the encodings of the family "Single-byte" (the remaining single-byte encodings).
//
// - The encodings with Onigmo's own tables (ISO-8859-*, Windows-125*, KOI8-*)
//   have their compat charsets (tools/compat/single_byte.rb). Windows-1255,
//   Windows-1256 and Windows-874 have their own ones too (in Ruby they borrow
//   the tables of ISO-8859-8, ISO-8859-6 and ISO-8859-11, which disagree with
//   their characters), and TIS-620 has the one of ISO-8859-11
//   (a replica in Ruby).
// - The replicas of ASCII-8BIT in Ruby (IBM*, CP85*, mac*, Windows-1258,
//   GB1988) have the compat charset of ASCII-8BIT (no property above 0x7F, as
//   in Ruby).
// - Every encoding has its consistent charset from its original table.

#include "naraku_charset_internal.h"
#include "naraku_encoding.h"

#include "../../generated/charset_iso_8859_2_consistent.gen.h"
#include "../../generated/charset_iso_8859_3_consistent.gen.h"
#include "../../generated/charset_iso_8859_4_consistent.gen.h"
#include "../../generated/charset_iso_8859_5_consistent.gen.h"
#include "../../generated/charset_iso_8859_6_consistent.gen.h"
#include "../../generated/charset_iso_8859_7_consistent.gen.h"
#include "../../generated/charset_iso_8859_8_consistent.gen.h"
#include "../../generated/charset_iso_8859_9_consistent.gen.h"
#include "../../generated/charset_iso_8859_10_consistent.gen.h"
#include "../../generated/charset_iso_8859_11_consistent.gen.h"
#include "../../generated/charset_iso_8859_13_consistent.gen.h"
#include "../../generated/charset_iso_8859_14_consistent.gen.h"
#include "../../generated/charset_iso_8859_15_consistent.gen.h"
#include "../../generated/charset_iso_8859_16_consistent.gen.h"
#include "../../generated/charset_windows_1250_consistent.gen.h"
#include "../../generated/charset_windows_1251_consistent.gen.h"
#include "../../generated/charset_windows_1252_consistent.gen.h"
#include "../../generated/charset_windows_1253_consistent.gen.h"
#include "../../generated/charset_windows_1254_consistent.gen.h"
#include "../../generated/charset_windows_1255_consistent.gen.h"
#include "../../generated/charset_windows_1256_consistent.gen.h"
#include "../../generated/charset_windows_1257_consistent.gen.h"
#include "../../generated/charset_windows_1258_consistent.gen.h"
#include "../../generated/charset_windows_874_consistent.gen.h"
#include "../../generated/charset_koi8_r_consistent.gen.h"
#include "../../generated/charset_koi8_u_consistent.gen.h"
#include "../../generated/charset_tis_620_consistent.gen.h"
#include "../../generated/charset_ibm437_consistent.gen.h"
#include "../../generated/charset_ibm720_consistent.gen.h"
#include "../../generated/charset_ibm737_consistent.gen.h"
#include "../../generated/charset_ibm775_consistent.gen.h"
#include "../../generated/charset_cp850_consistent.gen.h"
#include "../../generated/charset_ibm852_consistent.gen.h"
#include "../../generated/charset_cp852_consistent.gen.h"
#include "../../generated/charset_ibm855_consistent.gen.h"
#include "../../generated/charset_cp855_consistent.gen.h"
#include "../../generated/charset_ibm857_consistent.gen.h"
#include "../../generated/charset_ibm860_consistent.gen.h"
#include "../../generated/charset_ibm861_consistent.gen.h"
#include "../../generated/charset_ibm862_consistent.gen.h"
#include "../../generated/charset_ibm863_consistent.gen.h"
#include "../../generated/charset_ibm864_consistent.gen.h"
#include "../../generated/charset_ibm865_consistent.gen.h"
#include "../../generated/charset_ibm866_consistent.gen.h"
#include "../../generated/charset_ibm869_consistent.gen.h"
#include "../../generated/charset_mac_cent_euro_consistent.gen.h"
#include "../../generated/charset_mac_croatian_consistent.gen.h"
#include "../../generated/charset_mac_cyrillic_consistent.gen.h"
#include "../../generated/charset_mac_greek_consistent.gen.h"
#include "../../generated/charset_mac_iceland_consistent.gen.h"
#include "../../generated/charset_mac_roman_consistent.gen.h"
#include "../../generated/charset_mac_romania_consistent.gen.h"
#include "../../generated/charset_mac_thai_consistent.gen.h"
#include "../../generated/charset_mac_turkish_consistent.gen.h"
#include "../../generated/charset_mac_ukraine_consistent.gen.h"
#include "../../generated/charset_gb1988_consistent.gen.h"

// ISO-8859-2
const nk_encoding_t nk_encoding_iso_8859_2 = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_iso_8859_2_compat,
  .consistent_charset = &nk_charset_iso_8859_2_consistent,
  .case_map_table = &nk_charset_iso_8859_2_compat_case_maps,
};

// ISO-8859-3
const nk_encoding_t nk_encoding_iso_8859_3 = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_iso_8859_3_compat,
  .consistent_charset = &nk_charset_iso_8859_3_consistent,
  .case_map_table = &nk_charset_iso_8859_3_compat_case_maps,
};

// ISO-8859-4
const nk_encoding_t nk_encoding_iso_8859_4 = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_iso_8859_4_compat,
  .consistent_charset = &nk_charset_iso_8859_4_consistent,
  .case_map_table = &nk_charset_iso_8859_4_compat_case_maps,
};

// ISO-8859-5
const nk_encoding_t nk_encoding_iso_8859_5 = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_iso_8859_5_compat,
  .consistent_charset = &nk_charset_iso_8859_5_consistent,
  .case_map_table = &nk_charset_iso_8859_5_compat_case_maps,
};

// ISO-8859-6
const nk_encoding_t nk_encoding_iso_8859_6 = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_iso_8859_6_compat,
  .consistent_charset = &nk_charset_iso_8859_6_consistent,
  .case_map_table = &nk_charset_iso_8859_6_compat_case_maps,
};

// ISO-8859-7
const nk_encoding_t nk_encoding_iso_8859_7 = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_iso_8859_7_compat,
  .consistent_charset = &nk_charset_iso_8859_7_consistent,
  .case_map_table = &nk_charset_iso_8859_7_compat_case_maps,
};

// ISO-8859-8
const nk_encoding_t nk_encoding_iso_8859_8 = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_iso_8859_8_compat,
  .consistent_charset = &nk_charset_iso_8859_8_consistent,
  .case_map_table = &nk_charset_iso_8859_8_compat_case_maps,
};

// ISO-8859-9
const nk_encoding_t nk_encoding_iso_8859_9 = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_iso_8859_9_compat,
  .consistent_charset = &nk_charset_iso_8859_9_consistent,
  .case_map_table = &nk_charset_iso_8859_9_compat_case_maps,
};

// ISO-8859-10
const nk_encoding_t nk_encoding_iso_8859_10 = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_iso_8859_10_compat,
  .consistent_charset = &nk_charset_iso_8859_10_consistent,
  .case_map_table = &nk_charset_iso_8859_10_compat_case_maps,
};

// ISO-8859-11
const nk_encoding_t nk_encoding_iso_8859_11 = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_iso_8859_11_compat,
  .consistent_charset = &nk_charset_iso_8859_11_consistent,
  .case_map_table = &nk_charset_iso_8859_11_compat_case_maps,
};

// ISO-8859-13
const nk_encoding_t nk_encoding_iso_8859_13 = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_iso_8859_13_compat,
  .consistent_charset = &nk_charset_iso_8859_13_consistent,
  .case_map_table = &nk_charset_iso_8859_13_compat_case_maps,
};

// ISO-8859-14
const nk_encoding_t nk_encoding_iso_8859_14 = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_iso_8859_14_compat,
  .consistent_charset = &nk_charset_iso_8859_14_consistent,
  .case_map_table = &nk_charset_iso_8859_14_compat_case_maps,
};

// ISO-8859-15
const nk_encoding_t nk_encoding_iso_8859_15 = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_iso_8859_15_compat,
  .consistent_charset = &nk_charset_iso_8859_15_consistent,
  .case_map_table = &nk_charset_iso_8859_15_compat_case_maps,
};

// ISO-8859-16
const nk_encoding_t nk_encoding_iso_8859_16 = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_iso_8859_16_compat,
  .consistent_charset = &nk_charset_iso_8859_16_consistent,
  .case_map_table = &nk_charset_iso_8859_16_compat_case_maps,
};

// Windows-1250
const nk_encoding_t nk_encoding_windows_1250 = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_windows_1250_compat,
  .consistent_charset = &nk_charset_windows_1250_consistent,
  .case_map_table = &nk_charset_windows_1250_compat_case_maps,
};

// Windows-1251
const nk_encoding_t nk_encoding_windows_1251 = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_windows_1251_compat,
  .consistent_charset = &nk_charset_windows_1251_consistent,
  .case_map_table = &nk_charset_windows_1251_compat_case_maps,
};

// Windows-1252
const nk_encoding_t nk_encoding_windows_1252 = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_windows_1252_compat,
  .consistent_charset = &nk_charset_windows_1252_consistent,
  .case_map_table = &nk_charset_windows_1252_compat_case_maps,
};

// Windows-1253
const nk_encoding_t nk_encoding_windows_1253 = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_windows_1253_compat,
  .consistent_charset = &nk_charset_windows_1253_consistent,
  .case_map_table = &nk_charset_windows_1253_compat_case_maps,
};

// Windows-1254
const nk_encoding_t nk_encoding_windows_1254 = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_windows_1254_compat,
  .consistent_charset = &nk_charset_windows_1254_consistent,
  .case_map_table = &nk_charset_windows_1254_compat_case_maps,
};

// Windows-1255
const nk_encoding_t nk_encoding_windows_1255 = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_windows_1255_compat,
  .consistent_charset = &nk_charset_windows_1255_consistent,
  .case_map_table = &nk_charset_windows_1255_compat_case_maps,
};

// Windows-1256
const nk_encoding_t nk_encoding_windows_1256 = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_windows_1256_compat,
  .consistent_charset = &nk_charset_windows_1256_consistent,
  .case_map_table = &nk_charset_windows_1256_compat_case_maps,
};

// Windows-1257
const nk_encoding_t nk_encoding_windows_1257 = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_windows_1257_compat,
  .consistent_charset = &nk_charset_windows_1257_consistent,
  .case_map_table = &nk_charset_windows_1257_compat_case_maps,
};

// Windows-1258
const nk_encoding_t nk_encoding_windows_1258 = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_ascii,
  .consistent_charset = &nk_charset_windows_1258_consistent,
  .case_map_table = &nk_charset_ascii_case_maps,
};

// Windows-874
const nk_encoding_t nk_encoding_windows_874 = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_windows_874_compat,
  .consistent_charset = &nk_charset_windows_874_consistent,
  .case_map_table = &nk_charset_windows_874_compat_case_maps,
};

// KOI8-R
const nk_encoding_t nk_encoding_koi8_r = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_koi8_r_compat,
  .consistent_charset = &nk_charset_koi8_r_consistent,
  .case_map_table = &nk_charset_koi8_r_compat_case_maps,
};

// KOI8-U
const nk_encoding_t nk_encoding_koi8_u = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_koi8_u_compat,
  .consistent_charset = &nk_charset_koi8_u_consistent,
  .case_map_table = &nk_charset_koi8_u_compat_case_maps,
};

// TIS-620
const nk_encoding_t nk_encoding_tis_620 = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_iso_8859_11_compat,
  .consistent_charset = &nk_charset_tis_620_consistent,
  .case_map_table = &nk_charset_iso_8859_11_compat_case_maps,
};

// IBM437
const nk_encoding_t nk_encoding_ibm437 = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_ascii,
  .consistent_charset = &nk_charset_ibm437_consistent,
  .case_map_table = &nk_charset_ascii_case_maps,
};

// IBM720
const nk_encoding_t nk_encoding_ibm720 = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_ascii,
  .consistent_charset = &nk_charset_ibm720_consistent,
  .case_map_table = &nk_charset_ascii_case_maps,
};

// IBM737
const nk_encoding_t nk_encoding_ibm737 = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_ascii,
  .consistent_charset = &nk_charset_ibm737_consistent,
  .case_map_table = &nk_charset_ascii_case_maps,
};

// IBM775
const nk_encoding_t nk_encoding_ibm775 = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_ascii,
  .consistent_charset = &nk_charset_ibm775_consistent,
  .case_map_table = &nk_charset_ascii_case_maps,
};

// CP850
const nk_encoding_t nk_encoding_cp850 = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_ascii,
  .consistent_charset = &nk_charset_cp850_consistent,
  .case_map_table = &nk_charset_ascii_case_maps,
};

// IBM852
const nk_encoding_t nk_encoding_ibm852 = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_ascii,
  .consistent_charset = &nk_charset_ibm852_consistent,
  .case_map_table = &nk_charset_ascii_case_maps,
};

// CP852
const nk_encoding_t nk_encoding_cp852 = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_ascii,
  .consistent_charset = &nk_charset_cp852_consistent,
  .case_map_table = &nk_charset_ascii_case_maps,
};

// IBM855
const nk_encoding_t nk_encoding_ibm855 = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_ascii,
  .consistent_charset = &nk_charset_ibm855_consistent,
  .case_map_table = &nk_charset_ascii_case_maps,
};

// CP855
const nk_encoding_t nk_encoding_cp855 = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_ascii,
  .consistent_charset = &nk_charset_cp855_consistent,
  .case_map_table = &nk_charset_ascii_case_maps,
};

// IBM857
const nk_encoding_t nk_encoding_ibm857 = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_ascii,
  .consistent_charset = &nk_charset_ibm857_consistent,
  .case_map_table = &nk_charset_ascii_case_maps,
};

// IBM860
const nk_encoding_t nk_encoding_ibm860 = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_ascii,
  .consistent_charset = &nk_charset_ibm860_consistent,
  .case_map_table = &nk_charset_ascii_case_maps,
};

// IBM861
const nk_encoding_t nk_encoding_ibm861 = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_ascii,
  .consistent_charset = &nk_charset_ibm861_consistent,
  .case_map_table = &nk_charset_ascii_case_maps,
};

// IBM862
const nk_encoding_t nk_encoding_ibm862 = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_ascii,
  .consistent_charset = &nk_charset_ibm862_consistent,
  .case_map_table = &nk_charset_ascii_case_maps,
};

// IBM863
const nk_encoding_t nk_encoding_ibm863 = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_ascii,
  .consistent_charset = &nk_charset_ibm863_consistent,
  .case_map_table = &nk_charset_ascii_case_maps,
};

// IBM864
const nk_encoding_t nk_encoding_ibm864 = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_ascii,
  .consistent_charset = &nk_charset_ibm864_consistent,
  .case_map_table = &nk_charset_ascii_case_maps,
};

// IBM865
const nk_encoding_t nk_encoding_ibm865 = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_ascii,
  .consistent_charset = &nk_charset_ibm865_consistent,
  .case_map_table = &nk_charset_ascii_case_maps,
};

// IBM866
const nk_encoding_t nk_encoding_ibm866 = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_ascii,
  .consistent_charset = &nk_charset_ibm866_consistent,
  .case_map_table = &nk_charset_ascii_case_maps,
};

// IBM869
const nk_encoding_t nk_encoding_ibm869 = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_ascii,
  .consistent_charset = &nk_charset_ibm869_consistent,
  .case_map_table = &nk_charset_ascii_case_maps,
};

// macCentEuro
const nk_encoding_t nk_encoding_mac_cent_euro = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_ascii,
  .consistent_charset = &nk_charset_mac_cent_euro_consistent,
  .case_map_table = &nk_charset_ascii_case_maps,
};

// macCroatian
const nk_encoding_t nk_encoding_mac_croatian = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_ascii,
  .consistent_charset = &nk_charset_mac_croatian_consistent,
  .case_map_table = &nk_charset_ascii_case_maps,
};

// macCyrillic
const nk_encoding_t nk_encoding_mac_cyrillic = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_ascii,
  .consistent_charset = &nk_charset_mac_cyrillic_consistent,
  .case_map_table = &nk_charset_ascii_case_maps,
};

// macGreek
const nk_encoding_t nk_encoding_mac_greek = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_ascii,
  .consistent_charset = &nk_charset_mac_greek_consistent,
  .case_map_table = &nk_charset_ascii_case_maps,
};

// macIceland
const nk_encoding_t nk_encoding_mac_iceland = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_ascii,
  .consistent_charset = &nk_charset_mac_iceland_consistent,
  .case_map_table = &nk_charset_ascii_case_maps,
};

// macRoman
const nk_encoding_t nk_encoding_mac_roman = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_ascii,
  .consistent_charset = &nk_charset_mac_roman_consistent,
  .case_map_table = &nk_charset_ascii_case_maps,
};

// macRomania
const nk_encoding_t nk_encoding_mac_romania = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_ascii,
  .consistent_charset = &nk_charset_mac_romania_consistent,
  .case_map_table = &nk_charset_ascii_case_maps,
};

// macThai
const nk_encoding_t nk_encoding_mac_thai = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_ascii,
  .consistent_charset = &nk_charset_mac_thai_consistent,
  .case_map_table = &nk_charset_ascii_case_maps,
};

// macTurkish
const nk_encoding_t nk_encoding_mac_turkish = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_ascii,
  .consistent_charset = &nk_charset_mac_turkish_consistent,
  .case_map_table = &nk_charset_ascii_case_maps,
};

// macUkraine
const nk_encoding_t nk_encoding_mac_ukraine = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_ascii,
  .consistent_charset = &nk_charset_mac_ukraine_consistent,
  .case_map_table = &nk_charset_ascii_case_maps,
};

// GB1988
const nk_encoding_t nk_encoding_gb1988 = {
  .scheme = NK_SCHEME_SINGLE_BYTE,
  .compat_charset = &nk_charset_ascii,
  .consistent_charset = &nk_charset_gb1988_consistent,
  .case_map_table = &nk_charset_ascii_case_maps,
};
