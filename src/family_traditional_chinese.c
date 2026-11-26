// The charsets and the encodings of the family "Traditional Chinese" (Big5, CP950, Big5-HKSCS, CP951, Big5-UAO,
// EUC-TW).
//
// Include the generated charsets of the family here (`#include ".gen/charset_<name>_compat.gen.h"`
// and `#include ".gen/charset_<name>_consistent.gen.h"`), and define their
// encodings (`const nk_encoding_t nk_encoding_<name> = {...};`, declared in
// include/naraku_encoding.h). The Makefile builds every src/family_*.c with
// the generated headers as dependencies.

#include "naraku_charset_internal.h"
#include "naraku_encoding.h"

// (C99 requires a declaration in a translation unit; remove when the family has one.)
typedef int nk_family_traditional_chinese_placeholder_t;
