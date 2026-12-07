#include <naraku/engine.h>
#include <naraku/internal/allocator.h>
#include <naraku/internal/compile.h>
#include <naraku/internal/compiler.h>

#include <string.h>

struct nk_pattern {
  uint8_t* source;
  size_t source_len;
  const nk_encoding_t* enc;
  nk_pattern_options_t options;
  nk_parser_warning_t* warnings;
  size_t num_warnings;
  nk_execution_settings_t execution_settings;
};

static nk_error_t set_error(nk_parser_error_t* out_error, nk_error_t err, size_t offset, size_t length) {
  if (out_error != NULL) {
    *out_error = (nk_parser_error_t){.error = err, .offset = offset, .length = length};
  }
  return err;
}

// The caller frees the parser, which `nk_parser_init` has initialized.
static nk_error_t parse(nk_parser_t* parser, nk_node_t** out_root, nk_parser_error_t* out_error) {
  nk_error_t err = nk_parser_parse(parser, out_root);
  if (err == NK_SUCCESS && *out_root != NULL) {
    err = nk_parser_postprocess(parser, *out_root);
  }
  if (err == NK_SUCCESS) {
    return NK_SUCCESS;
  }
  if (parser->error_bytes == NULL) {
    return set_error(out_error, err, 0, 0);
  }
  size_t length = parser->error_bytes_end != NULL && parser->error_bytes_end >= parser->error_bytes
                    ? (size_t)(parser->error_bytes_end - parser->error_bytes)
                    : 0;
  return set_error(out_error, err, (size_t)(parser->error_bytes - parser->pattern_bytes_begin), length);
}

static nk_error_t pattern_of(
  const nk_parser_t* parser,
  const uint8_t* source,
  size_t source_len,
  const nk_encoding_t* enc,
  nk_pattern_options_t options,
  nk_pattern_t** out_pattern
) {
  nk_pattern_t* pattern = NARAKU_XMALLOC(sizeof(nk_pattern_t));
  if (pattern == NULL) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  size_t num_warnings;
  const nk_parser_warning_t* warnings = nk_parser_warnings(parser, &num_warnings);
  pattern->source = NARAKU_XMALLOC(source_len > 0 ? source_len : 1);
  pattern->warnings = num_warnings > 0 ? NARAKU_XMALLOC(num_warnings * sizeof(nk_parser_warning_t)) : NULL;
  if (pattern->source == NULL || (num_warnings > 0 && pattern->warnings == NULL)) {
    NARAKU_XFREE_SIZED(pattern->source, source_len > 0 ? source_len : 1);
    NARAKU_XFREE_SIZED(pattern->warnings, num_warnings * sizeof(nk_parser_warning_t));
    NARAKU_XFREE_SIZED(pattern, sizeof(nk_pattern_t));
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  if (source_len > 0) {
    memcpy(pattern->source, source, source_len);
  }
  if (num_warnings > 0) {
    memcpy(pattern->warnings, warnings, num_warnings * sizeof(nk_parser_warning_t));
  }
  pattern->source_len = source_len;
  pattern->enc = enc;
  pattern->options = options;
  // The stack base of the caller is not where the source is parsed again.
  pattern->options.parser_options.stack_base = 0;
  pattern->num_warnings = num_warnings;
  pattern->execution_settings = *nk_parser_execution_settings(parser);
  *out_pattern = pattern;
  return NK_SUCCESS;
}

nk_error_t nk_pattern_new(
  const uint8_t* source,
  const uint8_t* source_end,
  const nk_encoding_t* enc,
  nk_pattern_options_t options,
  nk_parser_error_t* out_error,
  nk_pattern_t** out_pattern
) {
  *out_pattern = NULL;
  set_error(out_error, NK_SUCCESS, 0, 0);
  nk_parser_t parser;
  nk_error_t err = nk_parser_init(source, source_end, enc, options.parser_options, &parser);
  if (err != NK_SUCCESS) {
    return err;
  }
  nk_node_t* root;
  err = parse(&parser, &root, out_error);
  if (err == NK_SUCCESS) {
    err = pattern_of(&parser, source, (size_t)(source_end - source), enc, options, out_pattern);
  }
  nk_parser_free(&parser);
  return err;
}

void nk_pattern_free(nk_pattern_t* pattern) {
  if (pattern == NULL) {
    return;
  }
  NARAKU_XFREE_SIZED(pattern->source, pattern->source_len > 0 ? pattern->source_len : 1);
  NARAKU_XFREE_SIZED(pattern->warnings, pattern->num_warnings * sizeof(nk_parser_warning_t));
  NARAKU_XFREE_SIZED(pattern, sizeof(nk_pattern_t));
}

const nk_parser_warning_t* nk_pattern_warnings(const nk_pattern_t* pattern, size_t* out_len) {
  *out_len = pattern->num_warnings;
  return pattern->warnings;
}

const nk_execution_settings_t* nk_pattern_execution_settings(const nk_pattern_t* pattern) {
  return &pattern->execution_settings;
}

static nk_error_t compile(
  const nk_pattern_t* pattern,
  const nk_parser_t* parser,
  const nk_node_t* root,
  const nk_encoding_t* enc,
  nk_encoding_cache_t* encoding_cache,
  nk_parser_error_t* out_error,
  nk_program_t** out_program
) {
  ink_compile_options_t options = {
    .optimize = true,
    .max_linear_memo_keys_per_char = INK_LOWERING_DEFAULT_MAX_LINEAR_MEMO_KEYS_PER_CHAR,
    .match_limits = &pattern->options.match_limits,
    .match_options = &pattern->options.match_options,
    .no_backtrack = pattern->options.no_backtrack,
    .must_be_memoizable = pattern->options.must_be_memoizable,
  };
  ink_compiler_t compiler;
  ink_compiler_init(&compiler, parser->limits.max_parse_arena_size);
  nk_error_t err = ink_program_of(&compiler, parser, root, enc, encoding_cache, &options, out_program);
  if (err != NK_SUCCESS) {
    if (nk_error_category(err) == NK_ERROR_CATEGORY_PATTERN || err == compiler.error_code) {
      set_error(out_error, err, compiler.error_offset, compiler.error_length);
    }
  }
  ink_compiler_free(&compiler);
  return err;
}

nk_error_t nk_program_new(
  const nk_pattern_t* pattern,
  const nk_encoding_t* enc,
  nk_encoding_cache_t* encoding_cache,
  nk_parser_error_t* out_error,
  nk_program_t** out_program
) {
  *out_program = NULL;
  set_error(out_error, NK_SUCCESS, 0, 0);
  nk_parser_t parser;
  nk_error_t err = nk_parser_init(
    pattern->source,
    pattern->source + pattern->source_len,
    pattern->enc,
    pattern->options.parser_options,
    &parser
  );
  if (err != NK_SUCCESS) {
    return err;
  }
  nk_node_t* root;
  err = parse(&parser, &root, out_error);
  if (err == NK_SUCCESS) {
    err = compile(pattern, &parser, root, enc, encoding_cache, out_error, out_program);
  }
  nk_parser_free(&parser);
  return err;
}
