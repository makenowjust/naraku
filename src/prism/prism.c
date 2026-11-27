// The encodings for prism (include/naraku_prism.h): the check of the constant
// names, and the encodings of prism's minimal build (generated from
// tools/prism_encodings.rb by `tools/gen_prism_encodings.rb --minimal`), which
// point to the sets of the codes that begin a constant name of their compat
// charsets (src/encoding/charset/generated/constant_start_*.gen.c). The other
// encodings are in src/prism/others.c.

#include <internal/naraku_charset_internal.h>
#include <naraku_prism.h>

#include "generated/prism_encodings_minimal.gen.h"

bool nk_prism_encoding_starts_constant(const nk_prism_encoding_t* enc, uint32_t code, uint32_t unicode_version) {
  if (enc->constant_start == NULL) {
    return nk_unicode_is_upper_or_titlecase(code, unicode_version);
  }
  return ink_constant_start_set_contains(enc->constant_start, code);
}
