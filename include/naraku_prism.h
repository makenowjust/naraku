/**
 * @file naraku_prism.h
 *
 * What prism, the parser of Ruby, needs of Naraku: the encodings for prism and
 * the parse of the regexp literals, without the charsets.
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
 * An encoding for prism: the scheme of the encoding of Naraku of the same name,
 * and the set of the codes that begin a constant name of its compat charset.
 */
typedef struct {
  nk_scheme_t scheme;
  /** The set of the codes that begin a constant name, or NULL for Unicode. */
  const struct ink_constant_start_set* constant_start;
} nk_prism_encoding_t;

/**
 * Returns whether the character `code` begins a constant name of Ruby, as
 * `nk_encoding_starts_constant` with the compat charset of the encoding of
 * Naraku of the same name.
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
   * A name of the captures and the numbers of its groups, in the order of the
   * first groups of the names; on success only. The name is unescaped;
   * `name_offset` and `name_length` are the place of the name as written in
   * its first group.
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
   * places. The error of the result is the first one found, which is not
   * always the first in the pattern. With this callback, parsing goes on after
   * an error that keeps the structure of the pattern; without it, parsing
   * stops at the first error.
   */
  void (*error)(void* data, nk_error_t error, size_t offset, size_t length);
} nk_prism_regexp_callbacks_t;

/** The result of `nk_prism_parse_regexp`. */
typedef struct {
  /** `NK_SUCCESS`, or the first error. */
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
 * without building the tree. It decides as `nk_parser_parse` and
 * `nk_parser_postprocess` with the encoding of the same name do. Nothing is
 * left to free.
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
 * Returns the message of an error that `nk_prism_parse_regexp` returns, as
 * `nk_error_message`, or NULL for `NK_SUCCESS`. For any other error, it
 * returns a message of a bug.
 */
NARAKU_EXPORTED_FUNCTION
const uint8_t* nk_prism_error_message(nk_error_t err);

#include <naraku/prism_encodings.h>

#ifdef __cplusplus
}
#endif

#endif  // NARAKU_PRISM_H
