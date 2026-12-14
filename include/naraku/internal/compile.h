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

/** Whether the onepass compile may take a pattern of `settings` in `enc`. */
bool ink_onepass_allowed(const ink_pipeline_settings_t* settings, const nk_encoding_t* enc);

/**
 * The program of the onepass compile of `result`, as `ink_program_of`, and
 * the warnings of its checks if `out_warnings` is not NULL; `*out_program`
 * is NULL if the onepass compile does not take the pattern.
 */
nk_error_t ink_onepass_program(
  const nk_parse_result_t* result,
  const nk_encoding_t* enc,
  const ink_compile_options_t* options,
  nk_parser_warning_t** out_warnings,
  size_t* out_num_warnings,
  nk_program_t** out_program
);

/**
 * The program of `walked`, of the walk in `parts`, whose arrays of the program
 * are in `block`, of `block_size` bytes, where `bound` places them; takes `block`.
 */
nk_error_t ink_onepass_program_of_walk(
  const nk_parse_result_t* result,
  const nk_encoding_t* enc,
  const ink_compile_options_t* options,
  uint8_t* block,
  size_t block_size,
  const ink_program_body_layout_t* bound,
  const ink_onepass_parts_t* parts,
  ink_onepass_walked_t walked,
  nk_program_t** out_program
);

/**
 * The program of `lowering`, whose instructions are the first units of
 * `block`, of `block_size` bytes, which this takes over.
 */
nk_error_t ink_program_of_lowering(
  const nk_parse_result_t* result,
  const nk_encoding_t* enc,
  const ink_compile_options_t* options,
  bool no_backtrack,
  uint8_t* block,
  size_t block_size,
  const ink_lowering_t* lowering,
  nk_program_t** out
);

/**
 * As `ink_program_of_lowering`, of a fast compile without the IR, whose
 * instructions, strings and ranges `parts` has in `block` where `bound`
 * places them.
 */
nk_error_t ink_program_of_tree_lowering(
  const nk_parse_result_t* result,
  const nk_encoding_t* enc,
  const ink_compile_options_t* options,
  uint8_t* block,
  const ink_program_body_layout_t* bound,
  const ink_tree_lowering_t* lowering,
  const ink_tree_lowering_parts_t* parts,
  nk_program_t** out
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
