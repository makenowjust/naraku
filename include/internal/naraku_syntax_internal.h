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
 * Appends the contents of `buf2` to `buf1`, modifying `buf1` in place.
 */
nk_error_t ink_pbuf_append(nk_pbuf_t* buf1, const nk_pbuf_t* buf2);

/**
 * Encodes the given Unicode code point `code` into a multibyte sequence using
 * the specified encoding `enc`, and appends the resulting bytes to the pattern
 * buffer `buf`.
 */
nk_error_t ink_pbuf_append_code(nk_pbuf_t* buf, const nk_encoding_t* enc, uint32_t code);

/**
 * Checks that `code` can be encoded in the scheme of `enc`.
 */
nk_error_t ink_encode_code_check(const nk_encoding_t* enc, uint32_t code);

/**
 * Encodes `code` in the scheme of `enc` into `buf` of `cap` bytes.
 */
nk_error_t ink_encode_code(const nk_encoding_t* enc, uint32_t code, uint8_t* buf, size_t cap, size_t* out_len);

/**
 * Resizes the owned buffer in `buf` to fit its current length, if it is an owned buffer.
 */
nk_error_t ink_pbuf_resize(nk_pbuf_t* buf);

/**
 * Releases the allocated memory for regex AST nodes in the array `nodes` of length `len`.
 */
void ink_nodes_free(nk_node_t** nodes, size_t len);

/**
 * Releases the allocated memory for a character class union.
 */
void ink_char_class_union_free(nk_char_class_union_t* u);

/**
 * Releases the allocated memory for a character class item.
 */
void ink_char_class_item_free(nk_char_class_item_t* item);

// ==========================================================================
//
// src/syntax/postprocess.c
//
// ==========================================================================

typedef struct {
  bool in_use;
  nk_pbuf_t name_buf;  // owned
  size_t capture_entry_index;
} ink_capture_names_map_bucket_t;

struct nk_capture_names_map {
  ink_capture_names_map_bucket_t* buckets;
  size_t buckets_len;
  size_t buckets_used;
};

void ink_capture_names_map_free(nk_capture_names_map_t* map);

#endif  // NARAKU_SYNTAX_INTERNAL_H
