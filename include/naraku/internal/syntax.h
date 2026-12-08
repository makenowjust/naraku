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

/** Also without a limit of the stack, which the head of the pattern may write. */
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

/** A new buffer, if needed, is allocated from `arena`. */
nk_error_t ink_pbuf_append(nk_arena_t* arena, nk_pbuf_t* buf1, const nk_pbuf_t* buf2);

nk_error_t ink_pbuf_append_code(nk_arena_t* arena, nk_pbuf_t* buf, nk_scheme_t scheme, uint32_t code);

nk_error_t ink_encode_code_check(nk_scheme_t scheme, uint32_t code);

nk_error_t ink_encode_code(nk_scheme_t scheme, uint32_t code, uint8_t* buf, size_t cap, size_t* out_len);

nk_error_t ink_parser_add_warning(nk_parser_t* parser, nk_warning_t warning, size_t offset, size_t length);

nk_error_t ink_parser_add_error(nk_parser_t* parser, nk_error_t error, size_t offset, size_t length);

/** A limit only lowers the limits of parsing and of the arena. */
void ink_parser_write_setting(nk_parser_t* parser, nk_execution_setting_t setting, uint64_t value);

typedef struct {
  bool in_use;
  nk_pbuf_t name_buf;  // a view, which lives as long as the parser
  size_t capture_entry_index;
} ink_capture_names_map_bucket_t;

struct nk_capture_names_map {
  ink_capture_names_map_bucket_t* buckets;
  size_t buckets_len;
  size_t buckets_used;
};

/** By `scheme` alone with `enc` NULL, for the light parser. */
nk_error_t ink_parser_init(
  const uint8_t* pattern_bytes,
  const uint8_t* pattern_bytes_end,
  const nk_encoding_t* enc,
  nk_scheme_t scheme,
  nk_parser_options_t options,
  nk_parser_t* out_parser
);

typedef struct {
  const uint8_t* const* bytes;
  size_t len;
} ink_interpolations_t;

bool ink_is_fragment_error(nk_error_t err);

void ink_parser_set_interpolations(nk_parser_t* parser, const ink_interpolations_t* interpolations);

/** When recovering from the errors, the error is the first one found. */
nk_error_t ink_parse_light(nk_parser_t* parser);

/** `nk_parse_light` by `scheme` alone. */
nk_parse_light_result_t ink_parse_light_by_scheme(
  const uint8_t* pattern_bytes,
  const uint8_t* pattern_bytes_end,
  nk_scheme_t scheme,
  nk_parser_options_t options,
  bool fixed_encoding,
  bool no_encoding,
  const ink_interpolations_t* interpolations,
  const nk_parse_light_callbacks_t* callbacks
);

nk_parse_fragments_result_t ink_parse_fragments_by_scheme(
  const nk_fragment_t* fragments,
  size_t fragments_len,
  nk_scheme_t scheme,
  nk_parser_options_t options,
  bool fixed_encoding,
  bool no_encoding,
  const nk_parse_fragments_callbacks_t* callbacks
);

/**
 * The encoding that a pattern whose encoding is neither fixed nor none
 * switches to after `error` of reading it in `scheme`, or
 * `NK_PARSE_LIGHT_ENCODING_GIVEN`.
 */
nk_error_t ink_switched_encoding(
  const uint8_t* pattern_bytes,
  const uint8_t* pattern_bytes_end,
  nk_scheme_t scheme,
  nk_error_t error,
  nk_parser_options_t options,
  const ink_interpolations_t* interpolations,
  nk_parse_light_encoding_t* out_encoding
);

bool ink_group_names_in_ascii(const nk_parser_t* parser);

/** A property of strings only under both `string_escapes` and `class_sets`. */
nk_error_t ink_lookup_prop_name(
  const nk_encoding_t* enc,
  nk_charset_mode_t mode,
  bool class_sets,
  bool string_escapes,
  const nk_pbuf_t* name_buf,
  nk_prop_name_t* out_prop
);

/** A named character sequence only under `string_escapes`. */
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

nk_error_t ink_capture_entry_for_name(nk_parser_t* parser, const nk_pbuf_t* name_buf, size_t* out_index);

/** `NK_ERR_UNDEFINED_GROUP` if none. */
nk_error_t ink_find_capture_entry(nk_parser_t* parser, const nk_pbuf_t* name_buf, size_t* out_index);

#endif  // NARAKU_INTERNAL_SYNTAX_H
