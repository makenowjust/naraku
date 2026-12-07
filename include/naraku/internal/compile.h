/**
 * @file naraku/internal/compile.h
 *
 * The compiler in C around its parts translated from the Ruby of
 * lib/naraku/compiler (naraku/internal/compiler.h): the tree of the compiler
 * made from the tree of the parser, and the program made of the parts that
 * the translated flow lowers.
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
 * pre-order, with the expressions of their classes, in `arena`, one of the
 * arenas of `compiler`. The tree of the parser is read with a stack, not a
 * recursion.
 */
nk_error_t ink_tree_of(
  ink_compiler_t* compiler,
  nk_arena_t* arena,
  const nk_parser_t* parser,
  const nk_node_t* root,
  ink_tree_t** out_tree
);

// ==========================================================================
//
// src/compiler/program_of.c
//
// ==========================================================================

/**
 * The options of a compilation that the host gives (those of
 * `Naraku::Compiler.new` of lib/naraku/compiler.rb). The limits of compiling
 * are those that the parser keeps, and the execution settings those written
 * at the head of the pattern (see `Pipeline::Settings` of
 * lib/naraku/compiler/pipeline.rb).
 */
typedef struct {
  /**
   * Whether the program is made with the optimizations (without them, each
   * choice is pushed, and the heads of the loops are before their bodies).
   */
  bool optimize;
  /**
   * The most keys of the memo locations for each position of a program
   * memoized so that `linear_time?` is true
   * (`INK_LOWERING_DEFAULT_MAX_LINEAR_MEMO_KEYS_PER_CHAR` by default).
   */
  uint64_t max_linear_memo_keys_per_char;
  /**
   * The limits and the options of the matchings by the program, with those
   * written at the head of the pattern merged (each NULL for the defaults,
   * see `ink_program_desc_t`).
   */
  const nk_match_limits_t* match_limits;
  const nk_match_options_t* match_options;
} ink_compile_options_t;

/**
 * The description of the program of the tree `root` of `parser`, parsed and
 * postprocessed, for `enc` (`Pipeline.compile` of
 * lib/naraku/compiler/pipeline.rb on the tree of `ink_tree_of`), with the
 * ranges, the strings and the classes of case folding of `encoding_cache`
 * (which keeps those that it builds), in the first of the arenas of
 * `compiler`, without the checks of the execution settings
 * written at the head of the pattern (for the tests): its `match_limits` and
 * `match_options` NULL, and `no_backtrack` false.
 *
 * The stages of the flow run in arenas of their own: the objects of the arenas
 * of `compiler` before the call are freed with the tree, and the description
 * is in the first of the arenas of `compiler` after it (see
 * naraku/internal/compiler_runtime.h).
 */
nk_error_t ink_lower(
  ink_compiler_t* compiler,
  const nk_parser_t* parser,
  const nk_node_t* root,
  const nk_encoding_t* enc,
  nk_encoding_cache_t* encoding_cache,
  const ink_compile_options_t* options,
  ink_program_desc_t* out_desc
);

/**
 * The program of the tree `root` of `parser`, parsed and postprocessed, for
 * `enc` (`ink_lower`), with the checks of the execution settings written at
 * the head of the pattern (see `Pipeline.check_execution_settings`): a
 * setting that the program does not meet is an error of the pattern, over
 * the whole of it (`ink_compiler_error`). The caller frees the program with
 * `ink_program_free`, which is not in the arenas of `compiler` (whose objects
 * before the call are freed, as `ink_lower` frees them).
 */
nk_error_t ink_program_of(
  ink_compiler_t* compiler,
  const nk_parser_t* parser,
  const nk_node_t* root,
  const nk_encoding_t* enc,
  nk_encoding_cache_t* encoding_cache,
  const ink_compile_options_t* options,
  ink_program_t** out_prog
);

#endif  // NARAKU_INTERNAL_COMPILE_H
