/**
 * @file naraku_syntax_internal.h
 */

#ifndef NARAKU_SYNTAX_INTERNAL_H
#define NARAKU_SYNTAX_INTERNAL_H

#include <naraku_encoding.h>
#include <naraku_syntax.h>

// ==========================================================================
//
// src/syntax/node.c
//
// ==========================================================================

/**
 * Appends the contents of `buf2` to `buf1`, modifying `buf1` in place. A new
 * buffer, if needed, is allocated from `arena`.
 */
nk_error_t ink_pbuf_append(nk_arena_t* arena, nk_pbuf_t* buf1, const nk_pbuf_t* buf2);

/**
 * Encodes the code `code` in the scheme `scheme`, and appends the resulting
 * bytes to the pattern buffer `buf`.
 */
nk_error_t ink_pbuf_append_code(nk_arena_t* arena, nk_pbuf_t* buf, nk_scheme_t scheme, uint32_t code);

/**
 * Checks that `code` can be encoded in the scheme `scheme`.
 */
nk_error_t ink_encode_code_check(nk_scheme_t scheme, uint32_t code);

/**
 * Encodes `code` in the scheme `scheme` into `buf` of `cap` bytes.
 */
nk_error_t ink_encode_code(nk_scheme_t scheme, uint32_t code, uint8_t* buf, size_t cap, size_t* out_len);

// ==========================================================================
//
// src/syntax/parse.c
//
// ==========================================================================

/**
 * Appends a warning to the warnings of `parser`.
 */
nk_error_t ink_parser_add_warning(nk_parser_t* parser, nk_warning_t warning, size_t offset, size_t length);

// ==========================================================================
//
// src/syntax/postprocess.c
//
// ==========================================================================

typedef struct {
  bool in_use;
  nk_pbuf_t name_buf;  // a view of the name of a node, which lives as long as the parser
  size_t capture_entry_index;
} ink_capture_names_map_bucket_t;

struct nk_capture_names_map {
  ink_capture_names_map_bucket_t* buckets;
  size_t buckets_len;
  size_t buckets_used;
};

#endif  // NARAKU_SYNTAX_INTERNAL_H
