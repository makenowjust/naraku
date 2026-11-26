// The charsets and the encodings of the family "Special" (MacJapanese, Emacs-Mule).
//
// Include the generated charsets of the family here (`#include ".gen/charset_<name>_compat.gen.h"`
// and `#include ".gen/charset_<name>_consistent.gen.h"`), and define their
// encodings (`const nk_encoding_t nk_encoding_<name> = {...};`, declared in
// include/naraku_encoding.h). The Makefile builds every src/family_*.c with
// the generated headers as dependencies.

#include "naraku_charset_internal.h"
#include "naraku_encoding.h"

// ---- MacJapanese
// MacJapanese (a replica of Shift_JIS in Ruby): the compat charset of
// Shift_JIS (as Onigmo's). Its consistent charset is not made yet
// (sources-for-encodings-without-converters: from Apple's JAPANESE.TXT, with
// the case pairs of its sequences); it is not the one of Shift_JIS.
const nk_encoding_t nk_encoding_mac_japanese = {
  .scheme = NK_SCHEME_SHIFT_JIS,
  .charset = &nk_charset_shift_jis_compat,
  .charset_v = NULL,
};
