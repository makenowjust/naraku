/**
 * @file naraku_prism.h
 *
 * What prism needs of Naraku: the encodings and the parse of the regexp
 * literals, without the charsets.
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

/** An encoding for prism: the scheme of the encoding of Naraku of the same name. */
typedef struct {
  nk_scheme_t scheme;
  /** NULL for Unicode. */
  const struct ink_constant_start_set* constant_start;
} nk_prism_encoding_t;

/**
 * Returns whether `code` begins a constant name of Ruby, as
 * `nk_encoding_starts_constant` with the compat charset of the same encoding.
 */
NARAKU_EXPORTED_FUNCTION
bool nk_prism_encoding_starts_constant(const nk_prism_encoding_t* enc, uint32_t code, uint32_t unicode_version);

/**
 * The callbacks of `nk_prism_parse_regexp`, each of which may be NULL. The bytes
 * given to a callback live only during the call.
 */
typedef struct {
  void* data;
  /** Called also before an error. */
  void (*warning)(void* data, nk_warning_t warning, size_t offset, size_t length);
  /**
   * On success only, in the order of the first groups of the names. The name is
   * unescaped; the offset is of the name as written in its first group.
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
   * With this callback, parsing goes on after an error that keeps the structure
   * of the pattern; without it, parsing stops at the first error.
   */
  void (*error)(void* data, nk_error_t error, size_t offset, size_t length);
} nk_prism_regexp_callbacks_t;

/** The result of `nk_prism_parse_regexp`. */
typedef struct {
  /** The first error found, which is not always the first in the pattern. */
  nk_error_t error;
  size_t error_offset;
  size_t error_length;
  uint32_t num_capture_groups;
  bool has_named_captures;
} nk_prism_regexp_result_t;

/**
 * Parses the pattern of a regexp literal without building the tree, deciding as
 * `nk_parser_parse` and `nk_parser_postprocess` do. Nothing is left to free.
 */
NARAKU_EXPORTED_FUNCTION
nk_prism_regexp_result_t nk_prism_parse_regexp(
  const uint8_t* pattern_bytes,
  const uint8_t* pattern_bytes_end,
  const nk_prism_encoding_t* enc,
  nk_parser_options_t options,
  const nk_prism_regexp_callbacks_t* callbacks
);

/**
 * Returns the message of an error that `nk_prism_parse_regexp` returns, or NULL
 * for `NK_SUCCESS`.
 */
NARAKU_EXPORTED_FUNCTION
const uint8_t* nk_prism_error_message(nk_error_t err);

#include <naraku/prism_encodings.h>

#ifdef __cplusplus
}
#endif

#endif  // NARAKU_PRISM_H
