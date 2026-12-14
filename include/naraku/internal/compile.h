/**
 * @file naraku/internal/compile.h
 */

#ifndef NARAKU_INTERNAL_COMPILE_H
#define NARAKU_INTERNAL_COMPILE_H

#include <naraku/error.h>
#include <naraku/internal/compiler.h>
#include <naraku/internal/engine.h>
#include <naraku/limits.h>
#include <naraku/match_options.h>
#include <naraku/syntax.h>

/** The flat nodes of a parse result without an error, in arrays of `arena` that share their items. */
void ink_flat_nodes_of(
  ink_compiler_t* compiler,
  ink_arena_t* arena,
  const nk_parse_result_t* result,
  ink_flat_node_array_t** out_nodes,
  ink_flat_class_expr_array_t** out_exprs
);

/** The options of `Naraku::Compiler.new`. */
typedef struct {
  bool optimize;
  bool fast_compile;
  uint64_t max_linear_memo_keys_per_char;
  /** Those of the host, which the settings at the head of the pattern tighten; NULL for the defaults. */
  const nk_match_limits_t* match_limits;
  const nk_match_options_t* match_options;
  bool no_backtrack;
  bool must_be_memoizable;
  /** The bytes after the program of a fast compile, for the source of its full compile. */
  size_t program_tail_size;
} ink_compile_options_t;

/**
 * `Pipeline.check` and `Pipeline.compile` without the checks of the execution
 * settings, for the tests. The objects of the arenas of `compiler` before the
 * call are freed, and the description is in the first of the arenas after it.
 */
ink_program_desc_t ink_lower(
  ink_compiler_t* compiler,
  const nk_parse_result_t* result,
  const nk_encoding_t* enc,
  nk_encoding_cache_t* encoding_cache,
  const ink_compile_options_t* options
);

/** Whether `Pipeline.onepass` may give the program of a pattern of `settings` in `enc`. */
bool ink_onepass_allowed(const ink_pipeline_settings_t* settings, const nk_encoding_t* enc);

/**
 * The program of the onepass compile of `result`, as `ink_program_of_flat_nodes`;
 * `settings` are those of `ink_compile_settings_of` with `options`.
 */
nk_program_t* ink_program_of_onepass(
  ink_compiler_t* compiler,
  const nk_parse_result_t* result,
  const ink_pipeline_lowered_t* lowered,
  const nk_encoding_t* enc,
  const ink_compile_options_t* options,
  const ink_pipeline_settings_t* settings
);

/** The settings of the compile of `result` with `options`. */
ink_pipeline_settings_t ink_compile_settings_of(const nk_parse_result_t* result, const ink_compile_options_t* options);

/**
 * The program of the flat nodes of `result`, in the first of the arenas of
 * `compiler`, after `Pipeline.check`; the arenas are freed. The caller frees
 * the program with `nk_program_free`.
 */
nk_program_t* ink_program_of_flat_nodes(
  ink_compiler_t* compiler,
  const nk_parse_result_t* result,
  ink_flat_node_array_t* nodes,
  ink_flat_class_expr_array_t* exprs,
  const nk_encoding_t* enc,
  nk_encoding_cache_t* encoding_cache,
  const ink_compile_options_t* options
);

/**
 * `Pipeline.check` in `enc` and the program of the parse result, in
 * `ink_compiler_run`.
 */
nk_error_t ink_program_of(
  ink_compiler_t* compiler,
  const nk_parse_result_t* result,
  const nk_encoding_t* enc,
  nk_encoding_cache_t* encoding_cache,
  const ink_compile_options_t* options,
  nk_program_t** out_prog
);

/** The caller frees `*out_result`, which may be NULL, even on error. */
nk_error_t ink_pattern_new(
  const uint8_t* source,
  const uint8_t* source_end,
  const nk_encoding_t* enc,
  nk_pattern_options_t options,
  nk_encoding_cache_t* encoding_cache,
  nk_parser_error_t* out_error,
  nk_pattern_t** out_pattern,
  nk_program_t** out_program,
  nk_parse_result_t** out_result
);

/** The pattern made again from its source, with its first program, as `nk_pattern_new`. */
nk_error_t ink_pattern_copy(
  const nk_pattern_t* pattern,
  nk_encoding_cache_t* encoding_cache,
  nk_pattern_t** out_pattern,
  nk_program_t** out_program
);

#endif  // NARAKU_INTERNAL_COMPILE_H
