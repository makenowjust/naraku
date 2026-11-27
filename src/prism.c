// The encodings for prism (include/naraku_prism.h): their definitions,
// generated from tools/prism_encodings.rb by `tools/gen_prism_encodings.rb`,
// and the check of the constant names.

#include <naraku_charset_internal.h>
#include <naraku_prism.h>

#include ".gen/prism_encodings.gen.h"

bool nk_prism_encoding_starts_constant(const nk_prism_encoding_t* enc, uint32_t code, uint32_t unicode_version) {
  if (enc->compat_charset->kind == NK_CHARSET_KIND_UNICODE) {
    return nk_unicode_is_upper_or_titlecase(code, unicode_version);
  }
  return nk_charset_constant_start(enc->compat_charset, code);
}
