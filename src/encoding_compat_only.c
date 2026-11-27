// The encodings with only their compat charset (include/naraku_compat_only_encodings.h),
// generated from the encodings of src/encoding.c and src/family_*.c by
// `tools/gen_compat_only_encodings.rb`: the ones whose compat charset is a
// table charset or the Unicode charset (the others are in
// src/encoding_compat_only_mapped.c). They are in a file of their own, so
// that a host using only them neither compiles nor links the encodings that
// refer to the consistent charsets and to the case mapping of strings.

#include <naraku_charset_internal.h>
#include <naraku_compat_only_encodings.h>

#include ".gen/compat_only_encodings.gen.h"
