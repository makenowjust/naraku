/**
 * @file naraku_prism.h
 *
 * The encodings for prism, the parser of Ruby: what it needs to read the
 * characters of a source in its encoding, apart from `nk_encoding_t`. An
 * encoding for prism has the scheme (for the widths of the characters, by the
 * scheme API of `naraku_scheme.h`) and the compat charset of the encoding of
 * Naraku of the same name, and answers whether a character begins a constant
 * name. The sources of the profile `prism` (profiles/prism.txt) compile them
 * without the consistent charsets and the case mapping of strings.
 */

#ifndef NARAKU_PRISM_H
#define NARAKU_PRISM_H

#include <stdbool.h>
#include <stdint.h>

#include <naraku_common.h>
#include <naraku_scheme.h>
#include <naraku_unicode_versions.h>

#ifdef __cplusplus
extern "C" {
#endif

/**
 * An encoding for prism: the scheme and the compat charset of the encoding of
 * Naraku of the same name (`nk_prism_encoding_NAME` of `nk_encoding_NAME`).
 */
typedef struct {
  nk_scheme_t scheme;
  /** The compat charset (opaque: `nk_charset_t` of `naraku_encoding.h`). */
  const struct nk_charset* compat_charset;
} nk_prism_encoding_t;

/**
 * Returns whether the character `code` begins a constant name of Ruby (as
 * Ruby's `rb_sym_constant_char_p`): with the Unicode charset, an uppercase or
 * titlecase letter in the version `unicode_version` of Unicode
 * (`naraku_unicode_versions.h`); with the others, an uppercase code, or a code
 * neither uppercase nor lowercase that the case folding changes
 * (`unicode_version` is not used). It answers as `nk_encoding_starts_constant`
 * with the compat charset of the encoding of Naraku of the same name.
 */
NARAKU_EXPORTED_FUNCTION
bool nk_prism_encoding_starts_constant(const nk_prism_encoding_t* enc, uint32_t code, uint32_t unicode_version);

#include <naraku_prism_encodings.h>

#ifdef __cplusplus
}
#endif

#endif  // NARAKU_PRISM_H
