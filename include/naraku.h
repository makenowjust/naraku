/**
 * @file naraku.h
 *
 * The API of Naraku: the public headers but the ones for prism.
 */

/**
 * @defgroup compile Compiling patterns
 * A pattern is read and checked once; a program is its compiled form for the
 * encoding of the strings that it matches.
 */

/** @defgroup match Matching */

/**
 * @defgroup limits Limits and options
 * The limits of parsing, compiling and matching, and the options of matching,
 * which the switches at the head of a pattern may lower or change.
 */

/** @defgroup limits.bounds Limits */

/** @defgroup limits.options Options of matching */

/** @defgroup limits.settings Settings at the head of a pattern */

/** @defgroup errors Errors and warnings */

/**
 * @defgroup parse Parsing
 * The parser alone, without compiling: the tree of a pattern, the light parser
 * that builds no tree, and the check of the fragments of a regexp literal.
 */

/** @defgroup parse.tree Parsing into a tree */

/** @defgroup parse.light Light parsing */

/** @defgroup parse.fragments Fragments of regexp literals */

/** @defgroup ast The AST */

/** @defgroup ast.nodes Nodes */

/** @defgroup ast.class_exprs Expressions of character classes */

/**
 * @defgroup encodings Encodings
 * An encoding is a scheme and two charsets: the compat charset, as Onigmo, and
 * the consistent charset, as Unicode.
 */

/**
 * @defgroup scheme Schemes
 * The characters of the byte sequences of a scheme, without the tables of a
 * charset.
 */

/** @defgroup scheme.chars Reading characters */

/** @defgroup scheme.scan Whole byte sequences */

/** @defgroup scheme.heads Heads of characters */

/** @defgroup scheme.encode Writing characters */

/** @defgroup unicode Properties and names of characters */

/** @defgroup unicode.props Properties */

/** @defgroup unicode.names Names of characters */

/** @defgroup unicode.versions Versions of Unicode */

/** @defgroup case Case folding and case mapping */

/** @defgroup case.fold Case folding */

/** @defgroup case.map Case mapping */

/** @defgroup normalize Unicode normalization */

/** @defgroup graphemes Grapheme clusters */

/** @defgroup macros Linking and compiler macros */

#ifndef NARAKU_H
#define NARAKU_H

#include <naraku/case_fold.h>
#include <naraku/common.h>
#include <naraku/encoding.h>
#include <naraku/engine.h>
#include <naraku/error.h>
#include <naraku/limits.h>
#include <naraku/match_options.h>
#include <naraku/parser_options.h>
#include <naraku/prop_names.h>
#include <naraku/regexp_literal.h>
#include <naraku/scheme.h>
#include <naraku/syntax.h>
#include <naraku/unfold_limit.h>
#include <naraku/unicode_versions.h>

#endif  // NARAKU_H
