#ifndef NARAKU_INTERNAL_SYNTAX_LEX_TOKENS_H
#define NARAKU_INTERNAL_SYNTAX_LEX_TOKENS_H

#include <naraku/internal/syntax/lex_cursor.h>

nk_error_t ink_lex_switch(ink_parser_t* parser, const uint8_t* switch_begin, token_t* out_token);

nk_error_t ink_lex_named_group(
  ink_parser_t* parser,
  const uint8_t* group_specifier_begin,
  uint32_t name_terminator,
  token_t* out_token
);
nk_error_t ink_lex_condition(
  ink_parser_t* parser,
  const uint8_t* group_specifier_begin,
  const uint8_t* condition_bytes,
  token_t* out_token
);
nk_error_t ink_lex_reference(ink_parser_t* parser, uint32_t letter, uint32_t name_terminator, token_t* out_token);

nk_error_t ink_lex_name(
  ink_parser_t* parser,
  uint32_t terminator,
  const uint8_t* limit,
  bool is_group_name,
  ink_pbuf_t* out_name_buf,
  nk_error_t unterminated_error
);
nk_error_t ink_lex_escape_in_name(ink_parser_t* parser, const uint8_t* escape_bytes, ink_pbuf_t* out_name_buf);
nk_error_t ink_lex_escape_in_char_class(ink_parser_t* parser, const uint8_t* escape_bytes, token_t* out_token);
nk_error_t ink_lex_escaped_token(
  ink_parser_t* parser,
  const uint8_t* escape_bytes,
  token_t* out_token,
  lex_escaped_text_t* out_text
);
nk_error_t ink_lex_pending_code(ink_parser_t* parser, token_t* out_token);

#endif
