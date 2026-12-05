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

/** The address of the stack of the caller. */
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
 * Sets the stack base of `parser` to here, at the beginning of parsing, unless
 * it has one: also without a limit of the stack, which the head of the pattern
 * may write.
 */
static inline void ink_stack_base_init(nk_parser_t* parser) {
  if (parser->stack_base == 0) {
    parser->stack_base = ink_stack_address();
  }
}

/** Returns whether parsing has used more stack than `max_parse_stack_size` from the stack base. */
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

/**
 * Appends an error to the errors of `parser` (when it recovers from them).
 */
nk_error_t ink_parser_add_error(nk_parser_t* parser, nk_error_t error, size_t offset, size_t length);

/**
 * Writes the setting `setting` into the execution settings of `parser`: a
 * limit of `value` (within the type of its field), which lowers the limit of
 * parsing of `parser` (with the size limit of the arena) to `value` if it is
 * one and is smaller, or a setting without a value (`value` is not read).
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

/**
 * Initializes a parser of the pattern: with the charset of `enc` and its
 * scheme, or by `scheme` alone with `enc` NULL (the light parser).
 */
nk_error_t ink_parser_init(
  const nk_encoding_t* enc,
  nk_scheme_t scheme,
  const uint8_t* pattern_bytes,
  const uint8_t* pattern_bytes_end,
  nk_parser_options_t options,
  nk_parser_t* out_parser
);

/**
 * Parses the pattern of `parser` without building the tree (the light parser
 * of `nk_prism_parse_regexp`): the error
 * and its place, the warnings, and on success `num_capture_groups`,
 * `has_named_captures`, and with the names the table of the captures. When
 * recovering from the errors (`recovers_errors`), the error is the first one
 * found (the one the parser stops at without recovering), and `errors` has
 * all of them in the order of their places (`offset`; at the same place, in
 * the order they are found).
 */
nk_error_t ink_parse_light(nk_parser_t* parser);

/**
 * Looks up the name of `\p{...}` (`name_buf`, in the scheme of `enc`) at a
 * place whose charset is of `mode`: a property of characters that the charset
 * may name (as Ruby does), or, under both `string_escapes` and `class_sets`, a
 * property of strings that the charset has.
 * `NK_ERR_INVALID_CHAR_PROP_NAME_IN_PATTERN`,
 * `NK_ERR_UNSUPPORTED_CHAR_PROPERTY_IN_PATTERN`,
 * `NK_ERR_STRING_ESCAPES_REQUIRED` (a property of strings without
 * `string_escapes`) or `NK_ERR_CLASS_SETS_REQUIRED` (one with `string_escapes`
 * but without `class_sets`) otherwise. The parser does not look up the names;
 * this is for the stage after it.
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
 * Looks up the name of `\N{...}` (`name_buf`, in the scheme of `enc`) at a
 * place whose charset is of `mode`: a character, or, under `string_escapes`,
 * a named character sequence. `NK_ERR_INVALID_CHAR_NAME_IN_PATTERN`,
 * `NK_ERR_CHAR_NAME_NOT_IN_ENCODING_IN_PATTERN`,
 * `NK_ERR_UNSUPPORTED_CHAR_NAME_IN_PATTERN` or
 * `NK_ERR_STRING_ESCAPES_REQUIRED` otherwise. The parser does not look up the
 * names; this is for the stage after it.
 */
nk_error_t ink_lookup_char_name(
  const nk_encoding_t* enc,
  nk_charset_mode_t mode,
  bool string_escapes,
  const nk_pbuf_t* name_buf,
  nk_char_name_t* out_char_name
);

/**
 * Clears the table of the captures of `parser` (the entries and the map of
 * the names).
 */
void ink_clear_capture_data(nk_parser_t* parser);

/**
 * Appends an empty entry to the table of the captures, at `*out_index`.
 */
nk_error_t ink_append_capture_entry(nk_parser_t* parser, size_t* out_index);

/**
 * Appends the number of a group to an entry.
 */
nk_error_t ink_append_capture_num(nk_arena_t* arena, nk_capture_entry_t* entry, uint32_t capture_num);

/**
 * Finds the entry of the name, or appends one for it, at `*out_index`.
 */
nk_error_t ink_capture_entry_for_name(nk_parser_t* parser, const nk_pbuf_t* name_buf, size_t* out_index);

/**
 * Finds the entry of the name (`NK_ERR_UNDEFINED_GROUP` if none).
 */
nk_error_t ink_find_capture_entry(nk_parser_t* parser, const nk_pbuf_t* name_buf, size_t* out_index);

#endif  // NARAKU_INTERNAL_SYNTAX_H
