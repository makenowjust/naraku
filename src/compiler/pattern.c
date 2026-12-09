#include <naraku/engine.h>
#include <naraku/internal/allocator.h>
#include <naraku/internal/char_name.h>
#include <naraku/internal/compile.h>
#include <naraku/internal/compiler.h>
#include <naraku/internal/syntax.h>

#include <stdlib.h>
#include <string.h>

struct nk_pattern {
  uint8_t* source;
  size_t source_len;
  // The encoding that the source is parsed in.
  const nk_encoding_t* source_enc;
  const nk_encoding_t* enc;
  bool fixed_encoding;
  nk_pattern_options_t options;
  nk_parser_warning_t* warnings;
  size_t num_warnings;
  nk_execution_settings_t execution_settings;
  nk_group_name_t* names;
  size_t num_names;
  // The names sorted by their bytes, for the lookup.
  const nk_group_name_t** sorted_names;
  uint8_t* name_bytes;
  size_t name_bytes_len;
  uint32_t* group_nums;
  size_t num_group_nums;
};

static nk_error_t set_error(nk_parser_error_t* out_error, nk_error_t err, size_t offset, size_t length) {
  if (out_error != NULL) {
    *out_error = (nk_parser_error_t){.error = err, .offset = offset, .length = length};
  }
  return err;
}

static bool ascii_compatible(const nk_encoding_t* enc) {
  return (nk_scheme_info(enc->scheme)->flags & NK_SCHEME_FLAG_ASCII_COMPATIBLE) != 0;
}

static nk_error_t parse_in(
  const uint8_t* source,
  const uint8_t* source_end,
  const nk_encoding_t* enc,
  nk_parser_options_t options,
  ink_parser_t* parser,
  nk_node_t** out_root,
  nk_parser_error_t* out_error
) {
  nk_error_t err = ink_parser_init(source, source_end, enc, enc->scheme, options, parser);
  if (err != NK_SUCCESS) {
    return err;
  }
  return ink_parse(parser, out_root, out_error);
}

// Whether the characters that the pattern writes and the names of its groups
// are in ASCII, and US-ASCII has the properties that it names.
static nk_error_t ascii_only(const ink_parser_t* parser, const nk_node_t* root, bool* out_ascii_only) {
  *out_ascii_only = ink_group_names_in_ascii(parser);
  if (root == NULL || !*out_ascii_only) {
    return NK_SUCCESS;
  }
  ink_compiler_t compiler;
  ink_compiler_init(&compiler, parser->limits.max_parse_arena_size);
  ink_tree_t* tree;
  nk_error_t err = ink_tree_of(&compiler, &compiler.arenas[0], parser, root, &tree);
  for (size_t i = 0; err == NK_SUCCESS && *out_ascii_only && i < tree->nodes->len; i++) {
    const ink_tree_node_t* node = &tree->nodes->items[i];
    switch (node->type) {
      case NK_NODE_TYPE_LITERAL:
        for (size_t k = 0; k < node->buf->len; k++) {
          if (node->buf->items[k] >= 0x80) {
            *out_ascii_only = false;
          }
        }
        break;
      case NK_NODE_TYPE_CHAR_CLASS:
      case NK_NODE_TYPE_CHAR_NAME:
      case NK_NODE_TYPE_CHAR_PROP:
        for (size_t e = node->expr; *out_ascii_only && e < tree->exprs->items[node->expr].subtree_end; e++) {
          const ink_tree_class_expr_t* expr = &tree->exprs->items[e];
          if (expr->type == NK_CLASS_EXPR_CODE) {
            *out_ascii_only = expr->code < 0x80;
          } else if (expr->type == NK_CLASS_EXPR_CHAR_NAME) {
            *out_ascii_only =
              node->charset_mode == NK_CHARSET_CONSISTENT && ink_char_name_in_ascii(expr->name->items, expr->name->len);
          } else if (expr->type == NK_CLASS_EXPR_CHAR_PROP) {
            nk_pbuf_t name = {.bytes = expr->name->items, .bytes_end = expr->name->items + expr->name->len};
            nk_prop_name_t prop;
            *out_ascii_only = ink_lookup_prop_name(
                                &nk_encoding_us_ascii,
                                node->charset_mode,
                                node->class_sets,
                                node->string_escapes,
                                &name,
                                &prop
                              ) == NK_SUCCESS;
          }
        }
        break;
      default:
        break;
    }
  }
  ink_compiler_free(&compiler);
  return err;
}

static nk_error_t
warnings_of(const ink_pattern_checks_warning_array_t* places, nk_parser_warning_t** out_warnings, size_t* out_len) {
  if (places->len == 0) {
    return NK_SUCCESS;
  }
  nk_parser_warning_t* warnings = NARAKU_XMALLOC(places->len * sizeof(nk_parser_warning_t));
  if (warnings == NULL) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  for (size_t i = 0; i < places->len; i++) {
    warnings[i] = (nk_parser_warning_t){
      .warning = places->items[i].warning,
      .offset = places->items[i].offset,
      .length = places->items[i].length,
    };
  }
  *out_warnings = warnings;
  *out_len = places->len;
  return NK_SUCCESS;
}

// `Pipeline.check` in `enc` and its warnings into `*out_warnings` unless it is
// NULL; the tree is left in the first of the arenas of `compiler`.
static nk_error_t check_tree(
  ink_compiler_t* compiler,
  const ink_parser_t* parser,
  const nk_node_t* root,
  const nk_encoding_t* enc,
  nk_encoding_cache_t* encoding_cache,
  ink_tree_t** out_tree,
  nk_parser_warning_t** out_warnings,
  size_t* out_num_warnings
) {
  nk_error_t err = ink_tree_of(compiler, &compiler->arenas[0], parser, root, out_tree);
  ink_pattern_checks_warning_array_t* places = NULL;
  if (err == NK_SUCCESS) {
    err =
      ink_pipeline_check(compiler, &compiler->arenas[0], *out_tree, enc, encoding_cache, out_warnings != NULL, &places);
  }
  if (err == NK_SUCCESS && out_warnings != NULL) {
    err = warnings_of(places, out_warnings, out_num_warnings);
  }
  return err;
}

// No warnings when `out_warnings` is NULL.
static nk_error_t compile(
  const nk_pattern_options_t* pattern_options,
  const ink_parser_t* parser,
  const nk_node_t* root,
  const nk_encoding_t* enc,
  nk_encoding_cache_t* encoding_cache,
  nk_parser_error_t* out_error,
  nk_program_t** out_program,
  nk_parser_warning_t** out_warnings,
  size_t* out_num_warnings
) {
  ink_compile_options_t options = {
    .optimize = true,
    .max_linear_memo_keys_per_char = INK_LOWERING_DEFAULT_MAX_LINEAR_MEMO_KEYS_PER_CHAR,
    .match_limits = &pattern_options->match_limits,
    .match_options = &pattern_options->match_options,
    .no_backtrack = pattern_options->no_backtrack,
    .must_be_memoizable = pattern_options->must_be_memoizable,
  };
  ink_compiler_t compiler;
  ink_compiler_init(&compiler, parser->limits.max_parse_arena_size);
  ink_tree_t* tree;
  nk_error_t err = check_tree(&compiler, parser, root, enc, encoding_cache, &tree, out_warnings, out_num_warnings);
  if (err == NK_SUCCESS) {
    err = ink_program_of_tree(&compiler, parser, tree, enc, encoding_cache, &options, out_program);
    if (err != NK_SUCCESS && out_warnings != NULL) {
      NARAKU_XFREE_SIZED(*out_warnings, *out_num_warnings * sizeof(nk_parser_warning_t));
      *out_warnings = NULL;
      *out_num_warnings = 0;
    }
  }
  if (nk_error_category(err) == NK_ERROR_CATEGORY_PATTERN || err == compiler.error_code) {
    set_error(out_error, err, compiler.error_offset, compiler.error_length);
  }
  ink_compiler_free(&compiler);
  return err;
}

// Those of `compile` without compiling. An error of compiling the pattern
// leaves no warnings; compiling it reports the error.
static nk_error_t duplicate_warnings(
  const ink_parser_t* parser,
  const nk_node_t* root,
  const nk_encoding_t* enc,
  nk_encoding_cache_t* encoding_cache,
  nk_parser_warning_t** out_warnings,
  size_t* out_len
) {
  const uint8_t* source = parser->pattern_bytes_begin;
  size_t source_len = (size_t)(parser->pattern_bytes_end - source);
  if (root == NULL || source_len == 0 || memchr(source, '[', source_len) == NULL) {
    return NK_SUCCESS;
  }
  ink_compiler_t compiler;
  ink_compiler_init(&compiler, parser->limits.max_parse_arena_size);
  ink_tree_t* tree;
  nk_error_t err = check_tree(&compiler, parser, root, enc, encoding_cache, &tree, out_warnings, out_len);
  ink_compiler_free(&compiler);
  nk_error_category_t category = nk_error_category(err);
  return category == NK_ERROR_CATEGORY_PATTERN || category == NK_ERROR_CATEGORY_LIMIT ? NK_SUCCESS : err;
}

static int compare_names(const void* a, const void* b) {
  const nk_group_name_t* x = *(const nk_group_name_t* const*)a;
  const nk_group_name_t* y = *(const nk_group_name_t* const*)b;
  size_t n = x->name_len < y->name_len ? x->name_len : y->name_len;
  int c = n == 0 ? 0 : memcmp(x->name, y->name, n);
  if (c != 0) {
    return c;
  }
  return x->name_len < y->name_len ? -1 : x->name_len > y->name_len ? 1 : 0;
}

static int compare_nums(const void* a, const void* b) {
  uint32_t x = *(const uint32_t*)a;
  uint32_t y = *(const uint32_t*)b;
  return x < y ? -1 : x > y ? 1 : 0;
}

static void free_names(nk_pattern_t* pattern) {
  NARAKU_XFREE_SIZED(pattern->names, pattern->num_names * sizeof(nk_group_name_t));
  NARAKU_XFREE_SIZED(pattern->sorted_names, pattern->num_names * sizeof(nk_group_name_t*));
  NARAKU_XFREE_SIZED(pattern->name_bytes, pattern->name_bytes_len);
  NARAKU_XFREE_SIZED(pattern->group_nums, pattern->num_group_nums * sizeof(uint32_t));
}

static nk_error_t names_of(const ink_parser_t* parser, nk_pattern_t* pattern) {
  if (!parser->has_named_captures || parser->capture_entries_len == 0) {
    return NK_SUCCESS;
  }
  size_t n = parser->capture_entries_len;
  for (size_t i = 0; i < n; i++) {
    const ink_capture_entry_t* entry = &parser->capture_entries[i];
    pattern->name_bytes_len += (size_t)(entry->name_buf.bytes_end - entry->name_buf.bytes);
    pattern->num_group_nums += entry->capture_nums_len;
  }
  pattern->num_names = n;
  pattern->names = NARAKU_XMALLOC(n * sizeof(nk_group_name_t));
  pattern->sorted_names = NARAKU_XMALLOC(n * sizeof(nk_group_name_t*));
  pattern->name_bytes = pattern->name_bytes_len > 0 ? NARAKU_XMALLOC(pattern->name_bytes_len) : NULL;
  pattern->group_nums = pattern->num_group_nums > 0 ? NARAKU_XMALLOC(pattern->num_group_nums * sizeof(uint32_t)) : NULL;
  if (
    pattern->names == NULL || pattern->sorted_names == NULL ||
    (pattern->name_bytes_len > 0 && pattern->name_bytes == NULL) ||
    (pattern->num_group_nums > 0 && pattern->group_nums == NULL)
  ) {
    free_names(pattern);
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  uint8_t* bytes = pattern->name_bytes;
  uint32_t* nums = pattern->group_nums;
  for (size_t i = 0; i < n; i++) {
    const ink_capture_entry_t* entry = &parser->capture_entries[i];
    size_t len = (size_t)(entry->name_buf.bytes_end - entry->name_buf.bytes);
    if (len > 0) {
      memcpy(bytes, entry->name_buf.bytes, len);
    }
    if (entry->capture_nums_len > 0) {
      memcpy(nums, entry->capture_nums, entry->capture_nums_len * sizeof(uint32_t));
      qsort(nums, entry->capture_nums_len, sizeof(uint32_t), compare_nums);
    }
    pattern->names[i] =
      (nk_group_name_t){.name = bytes, .name_len = len, .group_nums = nums, .num_groups = entry->capture_nums_len};
    pattern->sorted_names[i] = &pattern->names[i];
    bytes += len;
    nums += entry->capture_nums_len;
  }
  qsort(pattern->sorted_names, n, sizeof(nk_group_name_t*), compare_names);
  return NK_SUCCESS;
}

// The warnings of the parser, and then `more`.
static nk_error_t pattern_of(
  const ink_parser_t* parser,
  const uint8_t* source,
  size_t source_len,
  nk_pattern_options_t options,
  const nk_parser_warning_t* more,
  size_t num_more,
  nk_pattern_t** out_pattern
) {
  nk_pattern_t* pattern = NARAKU_XMALLOC(sizeof(nk_pattern_t));
  if (pattern == NULL) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  memset(pattern, 0, sizeof(*pattern));
  size_t num_parser_warnings;
  const nk_parser_warning_t* warnings = ink_parser_warnings(parser, &num_parser_warnings);
  size_t num_warnings = num_parser_warnings + num_more;
  pattern->source = NARAKU_XMALLOC(source_len > 0 ? source_len : 1);
  pattern->warnings = num_warnings > 0 ? NARAKU_XMALLOC(num_warnings * sizeof(nk_parser_warning_t)) : NULL;
  nk_error_t err = pattern->source == NULL || (num_warnings > 0 && pattern->warnings == NULL)
                     ? NK_ERR_MEMORY_ALLOCATION_FAILED
                     : names_of(parser, pattern);
  if (err != NK_SUCCESS) {
    NARAKU_XFREE_SIZED(pattern->source, source_len > 0 ? source_len : 1);
    NARAKU_XFREE_SIZED(pattern->warnings, num_warnings * sizeof(nk_parser_warning_t));
    NARAKU_XFREE_SIZED(pattern, sizeof(nk_pattern_t));
    return err;
  }
  if (source_len > 0) {
    memcpy(pattern->source, source, source_len);
  }
  if (num_parser_warnings > 0) {
    memcpy(pattern->warnings, warnings, num_parser_warnings * sizeof(nk_parser_warning_t));
  }
  if (num_more > 0) {
    memcpy(pattern->warnings + num_parser_warnings, more, num_more * sizeof(nk_parser_warning_t));
  }
  pattern->source_len = source_len;
  pattern->source_enc = parser->enc;
  pattern->options = options;
  // The stack base of the caller is not where the source is parsed again.
  pattern->options.parser_options.stack_base = 0;
  pattern->num_warnings = num_warnings;
  pattern->execution_settings = *ink_parser_execution_settings(parser);
  *out_pattern = pattern;
  return NK_SUCCESS;
}

nk_error_t ink_pattern_new(
  const uint8_t* source,
  const uint8_t* source_end,
  const nk_encoding_t* enc,
  nk_pattern_options_t options,
  nk_encoding_cache_t* encoding_cache,
  nk_parser_error_t* out_error,
  nk_pattern_t** out_pattern,
  nk_program_t** out_program,
  ink_parser_t* parser
) {
  *out_pattern = NULL;
  if (out_program != NULL) {
    *out_program = NULL;
  }
  set_error(out_error, NK_SUCCESS, 0, 0);
  *parser = (ink_parser_t){0};
  nk_node_t* root;
  nk_parser_error_t error = {.error = NK_SUCCESS};
  bool fixed = options.fixed_encoding || !ascii_compatible(enc);
  nk_error_t err = parse_in(source, source_end, enc, options.parser_options, parser, &root, &error);
  if (!options.fixed_encoding && !options.no_encoding && err != NK_SUCCESS) {
    nk_parse_light_encoding_t switched;
    nk_error_t switch_err =
      ink_switched_encoding(source, source_end, enc->scheme, err, options.parser_options, NULL, &switched);
    if (switch_err != NK_SUCCESS) {
      return switch_err;
    }
    if (switched != NK_PARSE_LIGHT_ENCODING_GIVEN) {
      ink_parser_free(parser);
      enc = switched == NK_PARSE_LIGHT_ENCODING_UTF_8 ? &nk_encoding_utf_8 : &nk_encoding_ascii_8bit;
      fixed = true;
      error = (nk_parser_error_t){.error = NK_SUCCESS};
      err = parse_in(source, source_end, enc, options.parser_options, parser, &root, &error);
    }
  }
  if (err != NK_SUCCESS) {
    if (out_error != NULL) {
      *out_error = error;
    }
    return err;
  }
  nk_program_t* program = NULL;
  nk_parser_warning_t* duplicates = NULL;
  size_t num_duplicates = 0;
  if (!fixed) {
    bool ascii;
    err = ascii_only(parser, root, &ascii);
    fixed = !ascii;
  }
  if (err == NK_SUCCESS) {
    const nk_encoding_t* compiled = fixed ? enc : &nk_encoding_us_ascii;
    err =
      out_program != NULL
        ? compile(&options, parser, root, compiled, encoding_cache, out_error, &program, &duplicates, &num_duplicates)
        : duplicate_warnings(parser, root, compiled, encoding_cache, &duplicates, &num_duplicates);
  }
  if (err == NK_SUCCESS) {
    err = pattern_of(parser, source, (size_t)(source_end - source), options, duplicates, num_duplicates, out_pattern);
  }
  NARAKU_XFREE_SIZED(duplicates, num_duplicates * sizeof(nk_parser_warning_t));
  if (err != NK_SUCCESS) {
    nk_program_free(program);
    return err;
  }
  (*out_pattern)->enc = fixed ? enc : &nk_encoding_us_ascii;
  (*out_pattern)->fixed_encoding = fixed;
  if (out_program != NULL) {
    *out_program = program;
  } else {
    nk_program_free(program);
  }
  return NK_SUCCESS;
}

nk_error_t nk_pattern_new(
  const uint8_t* source,
  const uint8_t* source_end,
  const nk_encoding_t* enc,
  nk_pattern_options_t options,
  nk_encoding_cache_t* encoding_cache,
  nk_parser_error_t* out_error,
  nk_pattern_t** out_pattern,
  nk_program_t** out_program
) {
  ink_parser_t parser;
  nk_error_t err =
    ink_pattern_new(source, source_end, enc, options, encoding_cache, out_error, out_pattern, out_program, &parser);
  ink_parser_free(&parser);
  return err;
}

nk_error_t
ink_pattern_copy(const nk_pattern_t* pattern, nk_encoding_cache_t* encoding_cache, nk_pattern_t** out_pattern) {
  const uint8_t* source = pattern->source;
  nk_error_t err = nk_pattern_new(
    source,
    source + pattern->source_len,
    pattern->source_enc,
    pattern->options,
    encoding_cache,
    NULL,
    out_pattern,
    NULL
  );
  if (err == NK_SUCCESS) {
    (*out_pattern)->enc = pattern->enc;
    (*out_pattern)->fixed_encoding = pattern->fixed_encoding;
  }
  return err;
}

void nk_pattern_free(nk_pattern_t* pattern) {
  if (pattern == NULL) {
    return;
  }
  free_names(pattern);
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

const nk_encoding_t* nk_pattern_encoding(const nk_pattern_t* pattern) {
  return pattern->enc;
}

bool nk_pattern_fixed_encoding(const nk_pattern_t* pattern) {
  return pattern->fixed_encoding;
}

nk_error_t nk_pattern_matching_encoding(
  const nk_pattern_t* pattern,
  const nk_encoding_t* str_enc,
  bool ascii_only,
  const nk_encoding_t** out_enc
) {
  if (str_enc == pattern->enc || (!pattern->fixed_encoding && ascii_compatible(str_enc))) {
    *out_enc = str_enc;
    return NK_SUCCESS;
  }
  if (ascii_compatible(pattern->enc) && ascii_compatible(str_enc) && ascii_only) {
    *out_enc = pattern->enc;
    return NK_SUCCESS;
  }
  *out_enc = NULL;
  return NK_ERR_INCOMPATIBLE_ENCODING;
}

const nk_group_name_t* nk_pattern_group_names(const nk_pattern_t* pattern, size_t* out_len) {
  *out_len = pattern->num_names;
  return pattern->names;
}

uint32_t nk_pattern_group_number(
  const nk_pattern_t* pattern,
  const uint8_t* name,
  const uint8_t* name_end,
  const nk_match_t* match
) {
  nk_group_name_t key = {.name = name, .name_len = (size_t)(name_end - name)};
  const nk_group_name_t* key_ptr = &key;
  const nk_group_name_t* const* found =
    pattern->num_names == 0
      ? NULL
      : bsearch(&key_ptr, pattern->sorted_names, pattern->num_names, sizeof(nk_group_name_t*), compare_names);
  if (found == NULL) {
    return 0;
  }
  const nk_group_name_t* entry = *found;
  if (entry->num_groups == 0) {
    return 0;
  }
  if (match != NULL) {
    for (size_t i = entry->num_groups; i-- > 0;) {
      if (match->captures[2 * entry->group_nums[i]] != NK_UNSET) {
        return entry->group_nums[i];
      }
    }
  }
  return entry->group_nums[entry->num_groups - 1];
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
  ink_parser_t parser = {0};
  nk_node_t* root;
  nk_error_t err = parse_in(
    pattern->source,
    pattern->source + pattern->source_len,
    pattern->source_enc,
    pattern->options.parser_options,
    &parser,
    &root,
    out_error
  );
  if (err == NK_SUCCESS) {
    err = compile(&pattern->options, &parser, root, enc, encoding_cache, out_error, out_program, NULL, NULL);
  }
  ink_parser_free(&parser);
  return err;
}
