// The charsets and the encodings of the family "Special" (MacJapanese, Emacs-Mule).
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

// ---- MacJapanese
// MacJapanese (a replica of Shift_JIS in Ruby): the compat charset of
// Shift_JIS (as Onigmo's), and its own consistent charset from Apple's
// JAPANESE.TXT (MacJapanese has no converter in Ruby; tools/compat/special.rb).
#include "../../generated/charset_mac_japanese_consistent.gen.h"

const nk_encoding_t nk_encoding_mac_japanese = {
  .scheme = NK_SCHEME_SHIFT_JIS,
  .compat_charset = &nk_charset_shift_jis_compat,
  .consistent_charset = &nk_charset_mac_japanese_consistent,
  .case_map_table = &nk_charset_shift_jis_compat_case_maps,
};

// ---- Emacs-Mule
// Emacs-Mule: the compat charset (emacs-mule-multibyte-word-graph-print-only),
// and the consistent charset of the slots of its leading codes, filled with
// the charset components of the other encodings (Emacs-Mule has no mapping
// table of its own: a leading code tells the character set of the bytes after it).
#include "../../generated/charset_emacs_mule_consistent.gen.h"

const nk_encoding_t nk_encoding_emacs_mule = {
  .scheme = NK_SCHEME_EMACS_MULE,
  .compat_charset = &nk_charset_emacs_mule_compat,
  .consistent_charset = &nk_charset_emacs_mule_consistent,
  .case_map_table = &nk_charset_emacs_mule_compat_case_maps,
};

// stateless-ISO-2022-JP (a replica of Emacs-Mule in Ruby): the compat charset
// of Emacs-Mule, and its own consistent charset (ASCII and JIS X 0208, as
// Ruby's converters).
#include "../../generated/charset_stateless_iso_2022_jp_consistent.gen.h"

const nk_encoding_t nk_encoding_stateless_iso_2022_jp = {
  .scheme = NK_SCHEME_EMACS_MULE,
  .compat_charset = &nk_charset_emacs_mule_compat,
  .consistent_charset = &nk_charset_stateless_iso_2022_jp_consistent,
  .case_map_table = &nk_charset_emacs_mule_compat_case_maps,
};

// stateless-ISO-2022-JP-KDDI (a replica of stateless-ISO-2022-JP in Ruby): the
// compat charset of Emacs-Mule, and its own consistent charset (SJIS-KDDI in
// the JIS form, with the emoji of KDDI at the JIS rows 85..91 by KDDI's list).
#include "../../generated/charset_stateless_iso_2022_jp_kddi_consistent.gen.h"

const nk_encoding_t nk_encoding_stateless_iso_2022_jp_kddi = {
  .scheme = NK_SCHEME_EMACS_MULE,
  .compat_charset = &nk_charset_emacs_mule_compat,
  .consistent_charset = &nk_charset_stateless_iso_2022_jp_kddi_consistent,
  .case_map_table = &nk_charset_emacs_mule_compat_case_maps,
};
