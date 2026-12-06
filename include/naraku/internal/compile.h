/**
 * @file naraku/internal/compile.h
 *
 * The compiler in C around its parts translated from the Ruby of
 * lib/naraku/compiler (naraku/internal/compiler.h): the tree of the compiler
 * made from the tree of the parser.
 */

#ifndef NARAKU_INTERNAL_COMPILE_H
#define NARAKU_INTERNAL_COMPILE_H

#include <naraku/error.h>
#include <naraku/internal/compiler.h>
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

#endif  // NARAKU_INTERNAL_COMPILE_H
