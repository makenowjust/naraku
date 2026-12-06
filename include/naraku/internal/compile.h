/**
 * @file naraku/internal/compile.h
 *
 * The compiler in C around its parts translated from the Ruby of
 * lib/naraku/compiler (naraku/internal/compiler.h): the tree of the compiler
 * made from the tree of the parser, and the program made of the IR.
 */

#ifndef NARAKU_INTERNAL_COMPILE_H
#define NARAKU_INTERNAL_COMPILE_H

#include <naraku/error.h>
#include <naraku/internal/compiler.h>
#include <naraku/internal/engine.h>
#include <naraku/limits.h>
#include <naraku/match_options.h>
#include <naraku/syntax.h>

// ==========================================================================
//
// src/compiler/tree_of.c
//
// ==========================================================================

/**
 * Makes the tree of the compiler (`Tree.of` of lib/naraku/compiler/tree.rb)
 * of the tree `root` of `parser`, parsed and postprocessed: its nodes in
 * pre-order, with the expressions of their classes, in the arena of
 * `compiler`. The tree of the parser is read with a stack, not a recursion.
 */
nk_error_t
ink_tree_of(ink_compiler_t* compiler, const nk_parser_t* parser, const nk_node_t* root, ink_tree_t** out_tree);

// ==========================================================================
//
// src/compiler/program_of.c
//
// ==========================================================================

/** The options of the lowering of the IR (those of `Lowering.new` of lib/naraku/compiler/lowering.rb). */
typedef struct {
  /**
   * Whether the program is made with the optimizations (without them, each
   * choice is pushed, and the heads of the loops are before their bodies).
   */
  bool optimize;
  /** The limit of the size of the NFA, in bytes (`max_nfa_size` of `nk_pattern_limits_t`). */
  size_t max_nfa_size;
  /**
   * The most keys of the memo locations for each position of a program
   * memoized so that `linear_time?` is true
   * (`INK_LOWERING_DEFAULT_MAX_LINEAR_MEMO_KEYS_PER_CHAR` by default).
   */
  uint64_t max_linear_memo_keys_per_char;
} ink_lowering_options_t;

/**
 * The settings of a program that the compiler reads (see
 * `nk_execution_settings_t`): the limits and the options of its matchings
 * (each NULL for the defaults, see `ink_program_desc_t`), whether it does not
 * backtrack (`(**no_backtrack)`), whether it must be memoized so that
 * `linear_time?` is true (`(**must_be_memoizable)`), and the length of the
 * pattern in bytes, the span of an error of these.
 */
typedef struct {
  const nk_match_limits_t* match_limits;
  const nk_match_options_t* match_options;
  bool no_backtrack;
  bool must_be_memoizable;
  size_t pattern_length;
} ink_program_settings_t;

/**
 * Lowers the IR `ir` for `enc` (`Lowering#lower` of
 * lib/naraku/compiler/lowering.rb): the description of the program, in the
 * arena of `compiler` (with its `match_limits` and `match_options` NULL, and
 * `no_backtrack` false), and the Lowering, which tells whether the NFA was
 * larger than its limit. The lowering adds strings and sets to the IR.
 */
nk_error_t ink_lower(
  ink_compiler_t* compiler,
  ink_ir_t* ir,
  const nk_encoding_t* enc,
  const ink_lowering_options_t* options,
  ink_program_desc_t* out_desc,
  ink_lowering_t** out_lowering
);

/**
 * The program of the IR `ir` for `enc` (`ink_lower`), with the settings
 * `settings`. A setting that the program does not meet is an error of the
 * pattern, over the whole of it (`ink_compiler_error`):
 * `NK_ERR_BACKTRACKING_REQUIRED`, or `NK_ERR_NFA_SIZE_LIMIT_EXCEEDED` if the
 * NFA was larger than its limit, for `no_backtrack` without an NFA, and
 * `NK_ERR_NOT_MEMOIZABLE` for `must_be_memoizable` on a program not memoized
 * so. The caller frees the program with `ink_program_free`.
 */
nk_error_t ink_program_of(
  ink_compiler_t* compiler,
  ink_ir_t* ir,
  const nk_encoding_t* enc,
  const ink_lowering_options_t* options,
  const ink_program_settings_t* settings,
  ink_program_t** out_prog
);

#endif  // NARAKU_INTERNAL_COMPILE_H
