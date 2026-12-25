// The check of the fragments of a regexp literal. Each part between the
// interpolations is read alone, by its characters and escapes, and only the
// comments, the extended mode and the character classes are told apart.

#include <naraku/syntax.h>
#include <naraku/internal/arena.h>
#include <naraku/internal/lex.h>
#include <naraku/internal/syntax.h>

#include <stdint.h>
#include <string.h>

typedef struct {
  // One for all the parts, with its arena and its arrays.
  ink_parser_t parser;
  nk_scheme_t scheme;
  bool extended_mode;
  bool promotes_encoding;

  size_t group_depth;
  size_t char_class_depth;

  // The depths of the groups at whose ends the extended mode changes back.
  size_t* mode_depths INK_COUNTED_BY(mode_depths_cap);
  size_t mode_depths_len;
  size_t mode_depths_cap;

  // The error that stopped the reading, and how many errors of the parser are
  // before it in the order of the places.
  nk_parser_error_t stop;
  size_t stop_index;
} part_reader_t;

// ==========================================================================
//
// Reading a part
//
// ==========================================================================

static bool changes_mode_at_end(const part_reader_t* reader) {
  return reader->mode_depths_len > 0 && reader->mode_depths[reader->mode_depths_len - 1] == reader->group_depth;
}

static nk_error_t set_extended_mode(part_reader_t* reader, bool extended_mode) {
  ink_parser_t* parser = &reader->parser;
  if (parser->extended_mode == extended_mode) {
    return NK_SUCCESS;
  }
  parser->extended_mode = extended_mode;
  if (reader->group_depth == 0) {
    return NK_SUCCESS;
  }
  if (changes_mode_at_end(reader)) {
    reader->mode_depths_len--;
    return NK_SUCCESS;
  }

  if (reader->mode_depths_len == reader->mode_depths_cap) {
    size_t cap = reader->mode_depths_cap;
    size_t new_cap = cap == 0 ? 8 : cap * 2;
    if (new_cap > SIZE_MAX / sizeof(size_t)) {
      return NK_ERR_MEMORY_ALLOCATION_FAILED;
    }
    nk_error_t err =
      ink_arena_grow(&parser->arena, (void**)&reader->mode_depths, cap * sizeof(size_t), new_cap * sizeof(size_t));
    if (err != NK_SUCCESS) {
      return err;
    }
    reader->mode_depths_cap = new_cap;
  }
  reader->mode_depths[reader->mode_depths_len++] = reader->group_depth;
  return NK_SUCCESS;
}

static void close_group(part_reader_t* reader) {
  if (reader->group_depth == 0) {
    return;  // the group began before the part
  }
  if (changes_mode_at_end(reader)) {
    reader->mode_depths_len--;
    reader->parser.extended_mode = !reader->parser.extended_mode;
  }
  reader->group_depth--;
}

// `*out_code` is 0 at the end.
static nk_error_t peek_char(ink_parser_t* parser, uint32_t* out_code, const uint8_t** out_char_end) {
  *out_code = 0;
  *out_char_end = parser->pattern_bytes_cursor;
  if (ink_lex_at_end(parser)) {
    return NK_SUCCESS;
  }
  const uint8_t* bytes = parser->pattern_bytes_cursor;
  int8_t width;
  nk_error_t err = ink_lex_char(parser, &width, out_code);
  *out_char_end = parser->pattern_bytes_cursor;
  parser->pattern_bytes_cursor = bytes;
  return err;
}

// A text, such as a name, in which only the escapes have a meaning.
static nk_error_t read_text(ink_parser_t* parser, uint32_t terminator, lex_escape_place_t place) {
  while (!ink_lex_at_end(parser)) {
    int8_t width;
    uint32_t code;
    nk_error_t err = ink_lex_char(parser, &width, &code);
    if (err != NK_SUCCESS || code == terminator) {
      return err;
    }
    if (code == '\\') {
      lex_escaped_text_t ignored;
      err = ink_lex_escape(parser, parser->pattern_bytes_cursor - width, place, &ignored);
      if (err != NK_SUCCESS) {
        return err;
      }
    }
  }
  return NK_SUCCESS;
}

// In a switch, `\` is a character as any other.
static nk_error_t skip_switch(ink_parser_t* parser) {
  while (!ink_lex_at_end(parser)) {
    int8_t width;
    uint32_t code;
    nk_error_t err = ink_lex_char(parser, &width, &code);
    if (err != NK_SUCCESS || code == ')') {
      return err;
    }
  }
  return NK_SUCCESS;
}

static nk_error_t read_inline_flags(part_reader_t* reader) {
  ink_parser_t* parser = &reader->parser;
  bool extended_mode = parser->extended_mode;
  bool is_on = true;
  while (true) {
    uint32_t code;
    const uint8_t* char_end;
    nk_error_t err = peek_char(parser, &code, &char_end);
    if (err != NK_SUCCESS) {
      return err;
    }
    if (code == ':' || code == ')') {
      parser->pattern_bytes_cursor = char_end;
      reader->group_depth += code == ':' ? 1 : 0;
      return set_extended_mode(reader, extended_mode);
    }
    if (code == '-') {
      is_on = false;
    } else if (code == 'x') {
      extended_mode = is_on;
    } else if (!(('a' <= code && code <= 'z') || ('A' <= code && code <= 'Z'))) {
      reader->group_depth++;
      return NK_SUCCESS;
    }
    parser->pattern_bytes_cursor = char_end;
  }
}

static nk_error_t open_group(part_reader_t* reader) {
  ink_parser_t* parser = &reader->parser;
  uint32_t code;
  const uint8_t* char_end;
  nk_error_t err = peek_char(parser, &code, &char_end);
  if (err != NK_SUCCESS) {
    return err;
  }
  if (code == '*') {
    parser->pattern_bytes_cursor = char_end;
    return skip_switch(parser);
  }
  if (code != '?') {
    reader->group_depth++;
    return NK_SUCCESS;
  }

  parser->pattern_bytes_cursor = char_end;
  err = peek_char(parser, &code, &char_end);
  if (err != NK_SUCCESS) {
    return err;
  }
  switch (code) {
    case '#':
    {
      parser->pattern_bytes_cursor = char_end;
      bool is_closed;
      return ink_lex_skip_comment_group(parser, &is_closed);
    }
    case '(':
      parser->pattern_bytes_cursor = char_end;
      reader->group_depth++;
      return read_text(parser, ')', ESCAPE_IN_NAME);
    case '\'':
      parser->pattern_bytes_cursor = char_end;
      reader->group_depth++;
      return read_text(parser, '\'', ESCAPE_IN_NAME);
    case '<':
      parser->pattern_bytes_cursor = char_end;
      reader->group_depth++;
      err = peek_char(parser, &code, &char_end);
      if (err != NK_SUCCESS || code == '=' || code == '!') {
        return err;
      }
      return read_text(parser, '>', ESCAPE_IN_NAME);
    default:
      return read_inline_flags(reader);
  }
}

// `]` at the head of a character class is a character.
static nk_error_t open_char_class(part_reader_t* reader) {
  ink_parser_t* parser = &reader->parser;
  reader->char_class_depth++;
  uint32_t code;
  const uint8_t* char_end;
  nk_error_t err = peek_char(parser, &code, &char_end);
  if (err == NK_SUCCESS && code == '^') {
    parser->pattern_bytes_cursor = char_end;
    err = peek_char(parser, &code, &char_end);
  }
  if (err == NK_SUCCESS && code == ']') {
    parser->pattern_bytes_cursor = char_end;
  }
  return err;
}

static nk_error_t read_escape(part_reader_t* reader, const uint8_t* escape_bytes) {
  lex_escape_place_t place = reader->char_class_depth > 0 ? ESCAPE_IN_CHAR_CLASS : ESCAPE_OUT_OF_CHAR_CLASS;
  lex_escaped_text_t text;
  nk_error_t err = ink_lex_escape(&reader->parser, escape_bytes, place, &text);
  if (err != NK_SUCCESS || text.terminator == 0) {
    return err;
  }
  return read_text(&reader->parser, text.terminator, text.place);
}

static inline bool is_plain_byte(uint8_t c) {
  return c < 0x80 && c != '\\' && c != '(' && c != ')' && c != '[' && c != ']' && c != '#';
}

static nk_error_t read_chars(part_reader_t* reader) {
  ink_parser_t* parser = &reader->parser;
  while (true) {
    if (parser->ascii_compatible) {
      while (parser->pattern_bytes_cursor < parser->pattern_bytes_end && is_plain_byte(*parser->pattern_bytes_cursor)) {
        parser->pattern_bytes_cursor++;
      }
    }
    if (ink_lex_at_end(parser)) {
      return NK_SUCCESS;
    }

    int8_t width;
    uint32_t code;
    nk_error_t err = ink_lex_char(parser, &width, &code);
    if (err != NK_SUCCESS) {
      return err;
    }
    bool in_char_class = reader->char_class_depth > 0;
    if (code == '\\') {
      err = read_escape(reader, parser->pattern_bytes_cursor - width);
    } else if (code == '[') {
      err = open_char_class(reader);
    } else if (in_char_class) {
      reader->char_class_depth -= code == ']' ? 1 : 0;
    } else if (code == '(') {
      err = open_group(reader);
    } else if (code == ')') {
      close_group(reader);
    } else if (code == '#' && parser->extended_mode) {
      err = ink_lex_skip_extended_comment(parser);
    }
    if (err != NK_SUCCESS) {
      return err;
    }
  }
}

// ==========================================================================
//
// The errors of a part
//
// ==========================================================================

// Only an error that is not of the pattern is returned.
static nk_error_t read_part(part_reader_t* reader, const uint8_t* bytes, const uint8_t* bytes_end, nk_scheme_t scheme) {
  ink_parser_t* parser = &reader->parser;
  if (parser->scheme != scheme) {
    ink_parser_set_scheme(parser, scheme);
  }
  ink_parser_set_pattern(parser, bytes, bytes_end);
  parser->extended_mode = reader->extended_mode;
  reader->group_depth = 0;
  reader->char_class_depth = 0;
  reader->mode_depths_len = 0;
  reader->stop.error = NK_SUCCESS;
  reader->stop_index = SIZE_MAX;

  nk_error_t err = read_chars(reader);
  if (err == NK_SUCCESS) {
    return NK_SUCCESS;
  }
  nk_error_category_t category = nk_error_category(err);
  if (category != NK_ERROR_CATEGORY_PATTERN && category != NK_ERROR_CATEGORY_LIMIT) {
    return err;
  }

  const uint8_t* error_bytes = parser->error_bytes != NULL ? parser->error_bytes : parser->pattern_bytes_cursor;
  const uint8_t* error_bytes_end = parser->error_bytes_end != NULL ? parser->error_bytes_end : error_bytes;
  reader->stop = (nk_parser_error_t){
    .error = err,
    .offset = (size_t)(error_bytes - bytes),
    .length = (size_t)(error_bytes_end - error_bytes),
  };
  // Braces that are not closed are found after the errors in them.
  reader->stop_index = parser->errors_len;
  while (reader->stop_index > 0 && parser->errors[reader->stop_index - 1].offset > reader->stop.offset) {
    reader->stop_index--;
  }
  return NK_SUCCESS;
}

static size_t part_errors_len(const part_reader_t* reader) {
  return reader->parser.errors_len + (reader->stop.error != NK_SUCCESS ? 1 : 0);
}

static nk_parser_error_t part_error_at(const part_reader_t* reader, size_t index) {
  if (index == reader->stop_index) {
    return reader->stop;
  }
  return reader->parser.errors[index < reader->stop_index ? index : index - 1];
}

// As `read_part`, in the encoding that the part is promoted to, if any.
static nk_error_t read_part_promoted(part_reader_t* reader, const uint8_t* bytes, const uint8_t* bytes_end) {
  nk_scheme_t scheme = reader->scheme;
  nk_error_t err = read_part(reader, bytes, bytes_end, scheme);
  if (err != NK_SUCCESS || !reader->promotes_encoding || part_errors_len(reader) == 0) {
    return err;
  }
  nk_error_t first_error = part_error_at(reader, 0).error;
  if (!ink_may_promote_encoding(bytes, bytes_end, scheme, first_error)) {
    return NK_SUCCESS;
  }

  if (scheme != NK_SCHEME_US_ASCII) {
    err = read_part(reader, bytes, bytes_end, NK_SCHEME_US_ASCII);
    if (err != NK_SUCCESS) {
      return err;
    }
  }
  nk_parse_light_encoding_t promoted =
    ink_promoted_encoding_of(scheme, first_error, reader->parser.errors, reader->parser.errors_len);
  if (promoted == NK_PARSE_LIGHT_ENCODING_UTF_8) {
    scheme = NK_SCHEME_UTF_8;
  } else if (promoted == NK_PARSE_LIGHT_ENCODING_ASCII_8BIT) {
    scheme = NK_SCHEME_SINGLE_BYTE;
  }
  return scheme == NK_SCHEME_US_ASCII ? NK_SUCCESS : read_part(reader, bytes, bytes_end, scheme);
}

// ==========================================================================
//
// The entry
//
// ==========================================================================

typedef struct {
  const nk_fragment_t* fragments INK_COUNTED_BY(len);
  size_t index;  // of the first fragment
  size_t len;
} part_t;

// A part with the bytes of one fragment is read in place.
static nk_error_t
join_part(const part_t* part, ink_arena_t* arena, const uint8_t** out_bytes, const uint8_t** out_bytes_end) {
  static const uint8_t no_bytes[1] = {0};
  *out_bytes = no_bytes;
  size_t bytes_len = 0;
  bool joins = false;
  for (size_t i = 0; i < part->len; i++) {
    const nk_fragment_t* fragment = &part->fragments[i];
    if (fragment->bytes_len == 0) {
      continue;
    }
    if (fragment->bytes_len > SIZE_MAX - bytes_len) {
      return NK_ERR_MEMORY_ALLOCATION_FAILED;
    }
    joins = bytes_len > 0;
    *out_bytes = fragment->bytes;
    bytes_len += fragment->bytes_len;
  }

  if (joins) {
    uint8_t* joined;
    nk_error_t err = ink_arena_alloc(arena, bytes_len, (void**)&joined);
    if (err != NK_SUCCESS) {
      return err;
    }
    *out_bytes = joined;
    for (size_t i = 0; i < part->len; i++) {
      if (part->fragments[i].bytes_len > 0) {
        memcpy(joined, part->fragments[i].bytes, part->fragments[i].bytes_len);
        joined += part->fragments[i].bytes_len;
      }
    }
  }
  *out_bytes_end = *out_bytes + bytes_len;
  return NK_SUCCESS;
}

typedef struct {
  part_t part;
  size_t fragment;  // in the part, that of the last error
  size_t fragment_offset;
  const nk_parse_fragments_callbacks_t* callbacks;
  nk_parse_fragments_result_t* result;
} reporter_t;

// The errors of a part are reported in the order of their places.
static void report_error(reporter_t* reporter, nk_parser_error_t error) {
  const part_t* part = &reporter->part;
  while (reporter->fragment + 1 < part->len &&
         error.offset - reporter->fragment_offset >= part->fragments[reporter->fragment].bytes_len) {
    reporter->fragment_offset += part->fragments[reporter->fragment].bytes_len;
    reporter->fragment++;
  }
  size_t fragment_index = part->index + reporter->fragment;
  size_t offset = error.offset - reporter->fragment_offset;

  nk_parse_fragments_result_t* result = reporter->result;
  if (result->error == NK_SUCCESS) {
    *result = (nk_parse_fragments_result_t){
      .error = error.error,
      .error_fragment_index = fragment_index,
      .error_offset = offset,
      .error_length = error.length,
    };
  }
  const nk_parse_fragments_callbacks_t* callbacks = reporter->callbacks;
  if (callbacks != NULL && callbacks->error != NULL) {
    callbacks->error(callbacks->data, error.error, fragment_index, offset, error.length);
  }
}

static nk_error_t check_part(reporter_t* reporter, part_reader_t* reader) {
  const uint8_t* bytes;
  const uint8_t* bytes_end;
  nk_error_t err = join_part(&reporter->part, &reader->parser.arena, &bytes, &bytes_end);
  if (err == NK_ERR_ARENA_SIZE_LIMIT_EXCEEDED) {
    report_error(reporter, (nk_parser_error_t){.error = err});
    return err;
  }
  if (err == NK_SUCCESS) {
    err = read_part_promoted(reader, bytes, bytes_end);
  }
  if (err != NK_SUCCESS) {
    *reporter->result = (nk_parse_fragments_result_t){.error = err};
    return err;
  }
  size_t errors_len = part_errors_len(reader);
  for (size_t i = 0; i < errors_len; i++) {
    report_error(reporter, part_error_at(reader, i));
  }
  return reader->stop.error == NK_ERR_ARENA_SIZE_LIMIT_EXCEEDED ? reader->stop.error : NK_SUCCESS;
}

nk_parse_fragments_result_t ink_parse_fragments_by_scheme(
  const nk_fragment_t* fragments,
  size_t fragments_len,
  nk_scheme_t scheme,
  nk_parser_options_t options,
  bool fixed_encoding,
  bool no_encoding,
  const nk_parse_fragments_callbacks_t* callbacks
) {
  nk_parse_fragments_result_t result = {.error = NK_SUCCESS};
  part_reader_t reader;
  result.error = ink_parser_init(NULL, NULL, NULL, scheme, options, &reader.parser);
  if (result.error != NK_SUCCESS) {
    return result;
  }
  reader.parser.recovers_errors = true;
  reader.parser.records_warnings = false;
  reader.scheme = scheme;
  reader.extended_mode = options.extended_mode;
  reader.promotes_encoding = !fixed_encoding && !no_encoding;
  reader.mode_depths = NULL;
  reader.mode_depths_cap = 0;
  reader.stop = (nk_parser_error_t){.error = NK_SUCCESS};

  bool reports_all = callbacks != NULL && callbacks->error != NULL;
  for (size_t index = 0, end; index < fragments_len && (reports_all || result.error == NK_SUCCESS); index = end) {
    end = index + 1;
    while (end < fragments_len && !fragments[end].after_interpolation) {
      end++;
    }
    reporter_t reporter = {
      .part = {.fragments = &fragments[index], .index = index, .len = end - index},
      .callbacks = callbacks,
      .result = &result,
    };
    // An error here stops the check: no memory is left for the parts after it.
    if (check_part(&reporter, &reader) != NK_SUCCESS) {
      break;
    }
  }
  ink_parser_free(&reader.parser);
  return result;
}

nk_parse_fragments_result_t nk_parse_fragments(
  const nk_fragment_t* fragments,
  size_t fragments_len,
  const nk_encoding_t* enc,
  nk_parser_options_t options,
  bool fixed_encoding,
  bool no_encoding,
  const nk_parse_fragments_callbacks_t* callbacks
) {
  return ink_parse_fragments_by_scheme(
    fragments,
    fragments_len,
    enc->scheme,
    options,
    fixed_encoding,
    no_encoding,
    callbacks
  );
}
