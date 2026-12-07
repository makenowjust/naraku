/**
 * @file naraku/internal/syntax.h
 */

#ifndef NARAKU_INTERNAL_SYNTAX_H
#define NARAKU_INTERNAL_SYNTAX_H

#include <naraku/encoding.h>
#include <naraku/syntax.h>

#include <stdint.h>

#if defined(_MSC_VER)
#include <intrin.h>
#endif

// ==========================================================================
//
// The stack (src/syntax/parse.c, src/syntax/parse_light.c)
//
// ==========================================================================

static inline uintptr_t ink_stack_address(void) {
#if defined(__GNUC__) || defined(__clang__)
  return (uintptr_t)__builtin_frame_address(0);
#elif defined(_MSC_VER)
  return (uintptr_t)_AddressOfReturnAddress();
#else
  volatile char here = 0;
  return (uintptr_t)&here;
#endif
}

/**
 * Sets the stack base to here unless it has one, also without a limit of the
 * stack, which the head of the pattern may write.
 */
static inline void ink_stack_base_init(nk_parser_t* parser) {
  if (parser->stack_base == 0) {
    parser->stack_base = ink_stack_address();
  }
}

static inline bool ink_stack_exhausted(const nk_parser_t* parser) {
  if (parser->limits.max_parse_stack_size == SIZE_MAX) {
    return false;
  }
  uintptr_t here = ink_stack_address();
  uintptr_t used = here < parser->stack_base ? parser->stack_base - here : here - parser->stack_base;
  return used > parser->limits.max_parse_stack_size;
}

// ==========================================================================
//
// src/syntax/node.c
//
// ==========================================================================

/** A new buffer, if needed, is allocated from `arena`. */
nk_error_t ink_pbuf_append(nk_arena_t* arena, nk_pbuf_t* buf1, const nk_pbuf_t* buf2);

nk_error_t ink_pbuf_append_code(nk_arena_t* arena, nk_pbuf_t* buf, nk_scheme_t scheme, uint32_t code);

nk_error_t ink_encode_code_check(nk_scheme_t scheme, uint32_t code);

nk_error_t ink_encode_code(nk_scheme_t scheme, uint32_t code, uint8_t* buf, size_t cap, size_t* out_len);

// ==========================================================================
//
// src/syntax/parse.c
//
// ==========================================================================

nk_error_t ink_parser_add_warning(nk_parser_t* parser, nk_warning_t warning, size_t offset, size_t length);

nk_error_t ink_parser_add_error(nk_parser_t* parser, nk_error_t error, size_t offset, size_t length);

/**
 * A limit lowers the limit of parsing, with the size limit of the arena, to
 * `value` if it is one and is smaller. A setting without a value does not
 * read `value`.
 */
void ink_parser_write_setting(nk_parser_t* parser, nk_execution_setting_t setting, uint64_t value);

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

// ==========================================================================
//
// src/syntax/captures.c
//
// ==========================================================================

/** By `scheme` alone with `enc` NULL, for the light parser. */
nk_error_t ink_parser_init(
  const uint8_t* pattern_bytes,
  const uint8_t* pattern_bytes_end,
  const nk_encoding_t* enc,
  nk_scheme_t scheme,
  nk_parser_options_t options,
  nk_parser_t* out_parser
);

/**
 * Parses without building the tree: the error and its place, the warnings,
 * and on success `num_capture_groups`, `has_named_captures`, and the table of
 * the captures. When recovering from the errors, the error is the first one
 * found, and `errors` has all of them in the order of their places.
 */
nk_error_t ink_parse_light(nk_parser_t* parser);

/**
 * Looks up the name of `\p{...}`: a property of characters that the charset
 * may name (as Ruby does), or, under both `string_escapes` and `class_sets`, a
 * property of strings that the charset has. The parser does not look up the
 * names; this is for the stage after it.
 */
nk_error_t ink_lookup_prop_name(
  const nk_encoding_t* enc,
  nk_charset_mode_t mode,
  bool class_sets,
  bool string_escapes,
  const nk_pbuf_t* name_buf,
  nk_prop_name_t* out_prop
);

/**
 * Looks up the name of `\N{...}`: a character, or, under `string_escapes`, a
 * named character sequence. The parser does not look up the names; this is
 * for the stage after it.
 */
nk_error_t ink_lookup_char_name(
  const nk_encoding_t* enc,
  nk_charset_mode_t mode,
  bool string_escapes,
  const nk_pbuf_t* name_buf,
  nk_char_name_t* out_char_name
);

void ink_clear_capture_data(nk_parser_t* parser);

nk_error_t ink_append_capture_entry(nk_parser_t* parser, size_t* out_index);

nk_error_t ink_append_capture_num(nk_arena_t* arena, nk_capture_entry_t* entry, uint32_t capture_num);

/** Finds the entry of the name, or appends one for it. */
nk_error_t ink_capture_entry_for_name(nk_parser_t* parser, const nk_pbuf_t* name_buf, size_t* out_index);

/** `NK_ERR_UNDEFINED_GROUP` if none. */
nk_error_t ink_find_capture_entry(nk_parser_t* parser, const nk_pbuf_t* name_buf, size_t* out_index);

#endif  // NARAKU_INTERNAL_SYNTAX_H
