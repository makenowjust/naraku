/**
 * @file naraku_prism.h
 *
 * The encodings for prism, the parser of Ruby: what it needs to read the
 * characters of a source in its encoding, apart from `nk_encoding_t`. An
 * encoding for prism has the scheme (for the widths of the characters, by the
 * scheme API of `naraku_scheme.h`) of the encoding of Naraku of the same name,
 * and the set of the codes that begin a constant name of its compat charset,
 * without the charset. The sources that prism compiles, listed by
 * `ruby tools/prism_encodings.rb --sources`, compile them without the
 * charsets; those listed by `--minimal-sources` compile only the encodings of
 * prism's minimal build (`NK_PRISM_MINIMAL_ENCODING_NAMES`).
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
 * An encoding for prism: the scheme of the encoding of Naraku of the same name
 * (`nk_prism_encoding_NAME` of `nk_encoding_NAME`), and the set of the codes
 * that begin a constant name of its compat charset.
 */
typedef struct {
  nk_scheme_t scheme;
  /**
   * The set of the codes that begin a constant name (opaque), or NULL for the
   * Unicode charset, which answers by the versions of Unicode.
   */
  const struct ink_constant_start_set* constant_start;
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
