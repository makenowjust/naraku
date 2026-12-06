/**
 * @file naraku_prism.h
 *
 * What prism, the parser of Ruby, needs of Naraku: the encodings for prism,
 * to read the characters of a source in its encoding apart from
 * `nk_encoding_t`, and the parse of the regexp literals
 * (`nk_prism_parse_regexp`), without the charsets. An
 * encoding for prism has the scheme (for the widths of the characters, by the
 * scheme API of `naraku/scheme.h`) of the encoding of Naraku of the same name,
 * and the set of the codes that begin a constant name of its compat charset,
 * without the charset. The sources that prism compiles, listed by
 * `NARAKU_PRISM_BUILD_SOURCES` of prism_sources.mk, compile them without the
 * charsets; those listed by `NARAKU_PRISM_MINIMAL_BUILD_SOURCES` compile only
 * the encodings of prism's minimal build (`NK_PRISM_MINIMAL_ENCODING_NAMES`).
 */

#ifndef NARAKU_PRISM_H
#define NARAKU_PRISM_H

#include <stdbool.h>
#include <stdint.h>

#include <naraku/common.h>
#include <naraku/scheme.h>
#include <naraku/syntax.h>
#include <naraku/unicode_versions.h>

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
 * (`naraku/unicode_versions.h`); with the others, an uppercase code, or a code
 * neither uppercase nor lowercase that the case folding changes
 * (`unicode_version` is not used). It answers as `nk_encoding_starts_constant`
 * with the compat charset of the encoding of Naraku of the same name.
 */
NARAKU_EXPORTED_FUNCTION
bool nk_prism_encoding_starts_constant(const nk_prism_encoding_t* enc, uint32_t code, uint32_t unicode_version);

/**
 * The callbacks of `nk_prism_parse_regexp`, each of which may be NULL, and the data
 * given to them. The bytes given to a callback live only during the call.
 */
typedef struct {
  void* data;
  /** A warning and its place in the pattern (in bytes), in their order; also before an error. */
  void (*warning)(void* data, nk_warning_t warning, size_t offset, size_t length);
  /**
   * A name of the captures and the numbers of its groups (in their order), in
   * the order of the first groups of the names; on success only. The name is
   * read (e.g., `ab` for `(?<a\u0062>x)`); `name_offset` and `name_length` are
   * the place of the name as written in the first group of the name (in bytes,
   * e.g., `a\u0062`).
   */
  void (*named_capture)(
    void* data,
    const uint8_t* name_bytes,
    const uint8_t* name_bytes_end,
    size_t name_offset,
    size_t name_length,
    const uint32_t* capture_nums,
    size_t capture_nums_len
  );
  /**
   * Each error and its place in the pattern (in bytes), in the order of their
   * places (`offset`; at the same place, in the order they are found). The
   * error of the result is one of them: the first one found, which is not
   * always the first in the pattern (e.g., the errors of the references are
   * found after parsing, as a reference may be to a later group). With this
   * callback, parsing goes on after an error that keeps the structure of the
   * pattern (e.g., `)` without its group, an empty group name, a range out of
   * order, a reference to no group) and reports all of them; an error that
   * breaks it (e.g., what is not closed) ends them. Without it, parsing stops
   * at the first error.
   */
  void (*error)(void* data, nk_error_t error, size_t offset, size_t length);
} nk_prism_regexp_callbacks_t;

/** The result of `nk_prism_parse_regexp`. */
typedef struct {
  /** `NK_SUCCESS`, or the error (the first error). */
  nk_error_t error;
  /** The place of the error in the pattern (in bytes). */
  size_t error_offset;
  size_t error_length;
  /** The number of the capture groups (on success). */
  uint32_t num_capture_groups;
  /** Whether the groups have names (on success). */
  bool has_named_captures;
} nk_prism_regexp_result_t;

/**
 * Parses the pattern of a regexp literal in the encoding for prism `enc`
 * without building the tree, reading the characters by the scheme of the
 * encoding. It decides as `nk_parser_parse` and `nk_parser_postprocess` with
 * the encoding of the same name do, which leave the names of `\p{...}` and
 * `\N{...}` as they are written. It has no limit of the size of the tree
 * (`NK_ERR_ARENA_SIZE_LIMIT_EXCEEDED` only for its own records).
 *
 * The same as the parser: the error and its place, the warnings, the number of
 * the capture groups, whether they have names, and the names with the numbers
 * of their groups. Nothing is left to free.
 */
NARAKU_EXPORTED_FUNCTION
nk_prism_regexp_result_t nk_prism_parse_regexp(
  const nk_prism_encoding_t* enc,
  const uint8_t* pattern_bytes,
  const uint8_t* pattern_bytes_end,
  nk_parser_options_t options,
  const nk_prism_regexp_callbacks_t* callbacks
);

/**
 * Returns the message of an error that `nk_prism_parse_regexp` returns (the
 * same as `nk_error_message`), or NULL for `NK_SUCCESS`. It has the messages
 * of these errors only, so that prism compiles no others; for any other error,
 * it returns a message of a bug.
 */
NARAKU_EXPORTED_FUNCTION
const uint8_t* nk_prism_error_message(nk_error_t err);

#include <naraku/prism_encodings.h>

#ifdef __cplusplus
}
#endif

#endif  // NARAKU_PRISM_H
