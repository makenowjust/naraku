/**
 * @file naraku/syntax.h
 */

#ifndef NARAKU_SYNTAX_H
#define NARAKU_SYNTAX_H

#include <naraku/arena.h>
#include <naraku/common.h>
#include <naraku/encoding.h>
#include <naraku/error.h>
#include <naraku/limits.h>
#include <naraku/match_options.h>

#ifdef __cplusplus
extern "C" {
#endif

// ============================================================================
//
// Pattern buffer:
//
// ============================================================================

/**
 * Enumeration of pattern buffer types.
 */
typedef enum {
  NK_PBUF_VIEW,
  NK_PBUF_OWNED,
} nk_pbuf_type_t;

/**
 * Structure representing a pattern buffer.
 *
 * A pattern buffer is a contiguous sequence of bytes that represents a portion
 * of the regex pattern. It can either be a view into the original pattern
 * string (i.e., `NK_PBUF_VIEW`) or a buffer allocated from the arena of the
 * parser (i.e., `NK_PBUF_OWNED`), e.g., for a name with escapes. Both live as
 * long as the parser (and the pattern string). The `bytes` and `bytes_end`
 * fields indicate the range of bytes in the buffer.
 */
typedef struct {
  nk_pbuf_type_t type;
  size_t cap;  // capacity of the buffer (only used for buffers in the arena)
  const uint8_t* bytes;
  const uint8_t* bytes_end;
} nk_pbuf_t;

// ============================================================================
//
// Node types:
//
// ============================================================================

// Forward declarations of typedefs.

typedef struct nk_node_base nk_node_base_t;
typedef struct nk_literal_node nk_literal_node_t;
typedef struct nk_char_class_node nk_char_class_node_t;
typedef struct nk_char_type_node nk_char_type_node_t;
typedef struct nk_char_prop_node nk_char_prop_node_t;
typedef struct nk_char_name_node nk_char_name_node_t;
typedef struct nk_dot_node nk_dot_node_t;
typedef struct nk_newline_node nk_newline_node_t;
typedef struct nk_grapheme_cluster_node nk_grapheme_cluster_node_t;
typedef struct nk_keep_node nk_keep_node_t;
typedef struct nk_back_ref_node nk_back_ref_node_t;
typedef struct nk_call_node nk_call_node_t;
typedef struct nk_assertion_node nk_assertion_node_t;
typedef struct nk_quantifier_node nk_quantifier_node_t;
typedef struct nk_capture_node nk_capture_node_t;
typedef struct nk_group_node nk_group_node_t;
typedef struct nk_atomic_node nk_atomic_node_t;
typedef struct nk_absence_node nk_absence_node_t;
typedef struct nk_conditional_node nk_conditional_node_t;
typedef struct nk_concat_node nk_concat_node_t;
typedef struct nk_alt_node nk_alt_node_t;
typedef struct nk_capture_names_map nk_capture_names_map_t;
typedef union nk_node nk_node_t;

/**
 * Enumeration of node types.
 *
 * The `type` field in `nk_node_base_t` indicates the actual type of the node,
 * which determines which member of the `nk_node` union is valid.
 */
typedef enum {
  NK_NODE_TYPE_UNKNOWN = 0,
  NK_NODE_TYPE_LITERAL,
  NK_NODE_TYPE_CHAR_CLASS,
  NK_NODE_TYPE_CHAR_TYPE,
  NK_NODE_TYPE_CHAR_PROP,
  NK_NODE_TYPE_CHAR_NAME,
  NK_NODE_TYPE_DOT,
  NK_NODE_TYPE_NEWLINE,
  NK_NODE_TYPE_GRAPHEME_CLUSTER,
  NK_NODE_TYPE_KEEP,
  NK_NODE_TYPE_BACK_REF,
  NK_NODE_TYPE_CALL,
  NK_NODE_TYPE_ASSERTION,
  NK_NODE_TYPE_QUANTIFIER,
  NK_NODE_TYPE_CAPTURE,
  NK_NODE_TYPE_GROUP,
  NK_NODE_TYPE_ATOMIC,
  NK_NODE_TYPE_ABSENCE,
  NK_NODE_TYPE_CONDITIONAL,
  NK_NODE_TYPE_CONCAT,
  NK_NODE_TYPE_ALT
} nk_node_type_t;

/**
 * Base structure for all regex AST nodes.
 */
struct nk_node_base {
  nk_node_type_t type;  // indicates the actual type of the node
  size_t span_offset;   // byte offset from the beginning of the pattern
  size_t span_length;   // byte length of this node in the pattern
};

/**
 * Structure representing how a node reads characters, by the settings at its
 * position. The nodes that read characters (literals, character classes,
 * character types, character properties and back references) have it.
 */
typedef struct {
  bool ignore_case;                // `i`
  nk_case_fold_t case_fold;        // `(*case_fold=...)` and `(*case_fold_locale=...)`
  nk_charset_mode_t charset_mode;  // `NK_CHARSET_CONSISTENT` under `(*unicode_consistent)`
} nk_char_settings_t;

/**
 * Structure representing a literal node in the regex AST: the characters
 * written in a row, without a quantifier, are one literal. Under
 * `(*string_escapes)`, the codes of one `\u{...}` or `\x{...}` (e.g.,
 * `\u{61 62}`) are one literal, which a quantifier repeats as a whole
 * (`\u{61 62}+` is a quantifier of the literal `ab`); without a quantifier, it
 * joins the literals next to it as the other characters.
 */
struct nk_literal_node {
  nk_node_base_t base;
  nk_pbuf_t buf;
  nk_char_settings_t char_settings;
};

/**
 * Enumeration of character types (e.g., `\w`, `\d`, `\s`, `\h`).
 */
typedef enum {
  NK_CHAR_TYPE_WORD = 0,   // `\w`, `\W`
  NK_CHAR_TYPE_DIGIT,      // `\d`, `\D`
  NK_CHAR_TYPE_SPACE,      // `\s`, `\S`
  NK_CHAR_TYPE_HEX_DIGIT,  // `\h`, `\H`
} nk_char_type_t;

/**
 * Enumeration of POSIX character classes (e.g., `[[:digit:]]`).
 */
typedef enum {
  NK_POSIX_CHAR_CLASS_ALNUM = 0,  // `[[:alnum:]]`
  NK_POSIX_CHAR_CLASS_ALPHA,      // `[[:alpha:]]`
  NK_POSIX_CHAR_CLASS_BLANK,      // `[[:blank:]]`
  NK_POSIX_CHAR_CLASS_CNTRL,      // `[[:cntrl:]]`
  NK_POSIX_CHAR_CLASS_DIGIT,      // `[[:digit:]]`
  NK_POSIX_CHAR_CLASS_GRAPH,      // `[[:graph:]]`
  NK_POSIX_CHAR_CLASS_LOWER,      // `[[:lower:]]`
  NK_POSIX_CHAR_CLASS_PRINT,      // `[[:print:]]`
  NK_POSIX_CHAR_CLASS_PUNCT,      // `[[:punct:]]`
  NK_POSIX_CHAR_CLASS_SPACE,      // `[[:space:]]`
  NK_POSIX_CHAR_CLASS_UPPER,      // `[[:upper:]]`
  NK_POSIX_CHAR_CLASS_XDIGIT,     // `[[:xdigit:]]`
  NK_POSIX_CHAR_CLASS_ASCII,      // `[[:ascii:]]`
  NK_POSIX_CHAR_CLASS_WORD,       // `[[:word:]]`
} nk_posix_char_class_t;

/**
 * Structure representing a name of `\N{...}` (e.g., `\N{LATIN SMALL LETTER A}`)
 * under `(*character_names)`, as it is written: the parser does not look it up.
 */
typedef struct {
  nk_pbuf_t name_buf;  // the name in the braces
  size_t name_offset;  // the span of the name in the pattern
  size_t name_length;
} nk_char_name_ref_t;

/**
 * Enumeration of the kinds of the expressions in a character class: the
 * leaves are the items, and the inner nodes are the operations.
 */
typedef enum {
  // Leaves:
  NK_CLASS_EXPR_CODE = 0,     // `a`, `\x61`, `\u{E9}`
  NK_CLASS_EXPR_RANGE,        // `a-z`
  NK_CLASS_EXPR_CHAR_TYPE,    // `\w`, `\D`
  NK_CLASS_EXPR_POSIX_CLASS,  // `[:alpha:]`, `[:^alpha:]`
  NK_CLASS_EXPR_CHAR_PROP,    // `\p{Lu}`, `\P{Lu}`, `\p{RGI_Emoji}`
  NK_CLASS_EXPR_CHAR_NAME,    // `\N{LATIN SMALL LETTER A}`
  // A string under `(*string_escapes)`, of its characters (`CODE` and
  // `CHAR_NAME` leaves) as children: none (the empty string, `\q{}`) or two or
  // more (`\u{61 62}`, `\q{ab}`).
  NK_CLASS_EXPR_STRING,
  // Inner nodes:
  NK_CLASS_EXPR_UNION,                 // the items written in a row (`ab`, `a-z\d`); two or more children
  NK_CLASS_EXPR_INTERSECTION,          // `&&`; two or more children
  NK_CLASS_EXPR_DIFFERENCE,            // `--` under `(*class_sets)`; two or more children, folded from the left
  NK_CLASS_EXPR_SYMMETRIC_DIFFERENCE,  // `~~` under `(*class_sets)`; two or more children
  NK_CLASS_EXPR_COMPLEMENT,            // `[^...]` (the outer one and a nested one)
} nk_class_expr_type_t;

typedef struct nk_class_expr nk_class_expr_t;

/**
 * Structure representing an expression in a character class.
 *
 * The items written in a row bind tighter than the operators (`[a-z--aeiou]`
 * is `DIFFERENCE(a-z, UNION(a, e, i, o, u))`), and a chain of one operator is
 * one node (`[a&&b&&c]` is `INTERSECTION(a, b, c)`). Different operators
 * cannot be mixed without brackets (`NK_ERR_MIXED_CHAR_CLASS_OPERATORS`).
 *
 * A nested class is the expression of its contents, whose span is widened to
 * the brackets (`[a[bc]]` is `UNION(a, UNION(b, c))`, the second union
 * spanning `[bc]`); a negated one is a `COMPLEMENT` spanning the brackets.
 * `\P{...}`, `\W` and `[:^alpha:]` are leaves with `is_positive` false.
 *
 * Under `(*string_escapes)`, a class has strings (`STRING`):
 *
 * - `\u{...}` and `\x{...}` of two or more codes are a string of them, each
 *   code a `CODE` spanning its part of the escape (`[a\u{61 62}]` is
 *   `UNION(a, STRING(a, b))`, the string spanning `\u{61 62}`, its codes
 *   `\u{61` and ` 62}`). An escape of one code is a `CODE`.
 * - `\q{...}` is the `UNION` of its alternatives, spanning `\q{...}`. An
 *   alternative of one character is the character (a `CODE` or a
 *   `CHAR_NAME`), and the others are a `STRING` of the characters, spanning
 *   them: an empty one is a `STRING` of no children, spanning nothing where it
 *   ends (at `|` or `}`). An escape of codes in it gives all of them, and a
 *   name one piece (`\q{\u{61 62}c|\N{...}}` is
 *   `UNION(STRING(a, b, c), CHAR_NAME)`). One alternative alone is itself,
 *   spanning `\q{...}` as a nested class (`\q{a}` is a `CODE`, `\q{}` an empty
 *   `STRING`).
 * - A named character sequence is a `CHAR_NAME`, as the other names.
 *
 * A string is not an end of a range, nor is `\q{...}`, even of one character
 * (`NK_ERR_INVALID_CHAR_CLASS_RANGE`).
 *
 * The names of `\p{...}` and `\N{...}` are left as they are written: what they
 * name (a property of characters or of strings, a character or a named
 * character sequence), whether the charset has it, and whether a negated set
 * may have strings (e.g., `[^\p{RGI_Emoji}]`, `[^\q{ab}]`, or `[^ß]` under
 * `i`, whose case folding makes a string) are decided by the meaning of the
 * matching, as are the order in which a class with strings tries its
 * characters and strings (by `class_sets` of the class) and what a named
 * character sequence at an end of a range is.
 */
struct nk_class_expr {
  nk_class_expr_type_t type;
  size_t span_offset;  // byte offset from the beginning of the pattern
  size_t span_length;  // byte length of this expression in the pattern
  union {
    // e.g., `[a]`
    struct {
      uint32_t code;
    } code;
    // e.g., `[a-z]`; an end of `\N{...}` has its name (`NULL` otherwise), and
    // then its code is 0
    struct {
      uint32_t begin_code;
      uint32_t end_code;
      const nk_char_name_ref_t* begin_name;
      const nk_char_name_ref_t* end_name;
    } range;
    // e.g., `\w`, `\d`
    struct {
      bool is_positive;
      bool is_ascii_only;
      nk_char_type_t char_type;
    } char_type;
    // e.g., `[[:digit:]]`, `[[:^digit:]]`
    struct {
      bool is_positive;
      bool is_ascii_only;
      nk_posix_char_class_t posix_class;
    } posix_class;
    // e.g., `\p{Lu}`, `\P{Lu}`; the name may be of a property of strings
    // (e.g., `\p{RGI_Emoji}`)
    struct {
      bool is_positive;
      nk_pbuf_t name_buf;  // the name in the braces (without `^`)
      size_t name_offset;  // the span of the name in the pattern
      size_t name_length;
    } char_prop;
    // e.g., `\N{LATIN SMALL LETTER A}`; the name may be of a named character
    // sequence
    nk_char_name_ref_t char_name;
    // STRING (of `CODE` and `CHAR_NAME` children), UNION, INTERSECTION,
    // DIFFERENCE and SYMMETRIC_DIFFERENCE
    struct {
      size_t children_len;
      nk_class_expr_t** children;
    } nary;
    // COMPLEMENT
    struct {
      nk_class_expr_t* child;
    } complement;
  } data;
};

/**
 * Structure representing a character class node in the regex AST.
 */
struct nk_char_class_node {
  nk_node_base_t base;
  nk_char_settings_t char_settings;
  bool class_sets;        // under `(*class_sets)`
  bool string_escapes;    // under `(*string_escapes)`
  nk_class_expr_t* expr;  // `[^...]` is a `COMPLEMENT` at the root
};

/**
 * Structure representing a character type node in the regex AST
 * (e.g., `\w`, `\d`, `\s`, `\h`).
 */
struct nk_char_type_node {
  nk_node_base_t base;
  nk_char_settings_t char_settings;
  bool is_positive;
  bool is_ascii_only;
  nk_char_type_t char_type;
};

/**
 * Structure representing a property node in the regex AST (e.g., `\p{Lu}`,
 * `\P{Lu}`, `\p{^Lu}`), with its name as it is written. The name may be of a
 * property of strings (e.g., `\p{RGI_Emoji}`), which is only under both
 * `(*string_escapes)` and `(*class_sets)`.
 */
struct nk_char_prop_node {
  nk_node_base_t base;
  nk_char_settings_t char_settings;
  bool class_sets;      // under `(*class_sets)`
  bool string_escapes;  // under `(*string_escapes)`
  bool is_positive;
  nk_pbuf_t name_buf;  // the name in the braces (without `^`)
  size_t name_offset;  // the span of the name in the pattern
  size_t name_length;
};

/**
 * Structure representing a name of a character in the regex AST (e.g.,
 * `\N{LATIN SMALL LETTER A}` under `(*character_names)`), with the name as it
 * is written. The name may be of a named character sequence, which is only
 * under `(*string_escapes)`: a string, which a quantifier repeats as a whole
 * (e.g., `\N{KEYCAP DIGIT ONE}+`).
 */
struct nk_char_name_node {
  nk_node_base_t base;
  nk_char_settings_t char_settings;
  bool string_escapes;  // under `(*string_escapes)`
  nk_char_name_ref_t name;
};

/**
 * Structure representing a dot node in the regex AST (i.e., `.`).
 */
struct nk_dot_node {
  nk_node_base_t base;
  bool allows_newline;
};

/**
 * Structure representing a newline node in the regex AST (i.e., `\R`).
 */
struct nk_newline_node {
  nk_node_base_t base;
};

/**
 * Structure representing a grapheme cluster node in the regex AST (i.e., `\X`).
 */
struct nk_grapheme_cluster_node {
  nk_node_base_t base;
  nk_charset_mode_t charset_mode;  // `NK_CHARSET_CONSISTENT` under `(*unicode_consistent)`
};

/**
 * Structure representing a keep node in the regex AST (i.e., `\K`).
 */
struct nk_keep_node {
  nk_node_base_t base;
};

/**
 * Enumeration of reference target kinds used by back references and
 * conditionals.
 */
typedef enum {
  NK_REF_TARGET_KIND_CAPTURE_NUM = 0,  // numeric target (e.g., `\1`, `(?(1)...)`)
  NK_REF_TARGET_KIND_NAME,             // named target (e.g., `\k<name>`, `(?(<name>)...)`)
} nk_ref_target_kind_t;

/**
 * Structure representing a back reference node in the regex AST (e.g., `\1`,
 * `\k<name>`).
 */
struct nk_back_ref_node {
  nk_node_base_t base;
  nk_char_settings_t char_settings;
  nk_ref_target_kind_t target_kind;
  nk_pbuf_t name_buf;    // valid when `target_kind == NK_REF_TARGET_KIND_NAME`
  uint32_t capture_num;  // valid (`capture_num > 0`) when `target_kind == NK_REF_TARGET_KIND_CAPTURE_NUM`
  size_t resolved_capture_name_map_entry_index;
  size_t resolved_capture_num_count;
  bool has_depth;
  int32_t depth;  // valid when `has_depth == true`
};

/**
 * Structure representing a call node in the regex AST (e.g., `\g<name>`).
 */
typedef enum {
  NK_CALL_TARGET_KIND_ROOT = 0,     // `\g<0>`
  NK_CALL_TARGET_KIND_CAPTURE_NUM,  // `\g<1>`
  NK_CALL_TARGET_KIND_NAME,         // `\g<name>`
} nk_call_target_kind_t;

struct nk_call_node {
  nk_node_base_t base;
  nk_call_target_kind_t target_kind;
  nk_pbuf_t name_buf;             // valid when `target_kind == NK_CALL_TARGET_KIND_NAME`
  uint32_t capture_num;           // valid (`capture_num > 0`) when `target_kind == NK_CALL_TARGET_KIND_CAPTURE_NUM`
  uint32_t resolved_capture_num;  // resolved target; `0` means root (`target_kind == NK_CALL_TARGET_KIND_ROOT`)
};

/**
 * Enumeration of assertion types (e.g., `^`, `$`, `\b`, `(?=...)`).
 */
typedef enum {
  NK_ASSERTION_TYPE_BEGIN_OF_LINE = 0,      // `^`
  NK_ASSERTION_TYPE_END_OF_LINE,            // `$`
  NK_ASSERTION_TYPE_BEGIN_OF_STRING,        // `\A`
  NK_ASSERTION_TYPE_END_OF_STRING_STRICT,   // `\z`
  NK_ASSERTION_TYPE_END_OF_STRING_LOOSE,    // `\Z`
  NK_ASSERTION_TYPE_BEGIN_OF_MATCHING,      // `\G`
  NK_ASSERTION_TYPE_WORD_BOUNDARY,          // `\b`
  NK_ASSERTION_TYPE_NON_WORD_BOUNDARY,      // `\B`
  NK_ASSERTION_TYPE_GRAPHEME_BOUNDARY,      // `\y` under `(*grapheme_cluster_boundaries)`
  NK_ASSERTION_TYPE_NON_GRAPHEME_BOUNDARY,  // `\Y` under `(*grapheme_cluster_boundaries)`
  NK_ASSERTION_TYPE_POSITIVE_LOOKAHEAD,     // `(?=...)`
  NK_ASSERTION_TYPE_NEGATIVE_LOOKAHEAD,     // `(?!...)`
  NK_ASSERTION_TYPE_POSITIVE_LOOKBEHIND,    // `(?<=...)`
  NK_ASSERTION_TYPE_NEGATIVE_LOOKBEHIND,    // `(?<!...)`
} nk_assertion_type_t;

/**
 * Structure representing an assertion node in the regex AST
 * (e.g., `^`, `$`, `\b`, `(?=...)`, `(?<!...)`).
 */
struct nk_assertion_node {
  nk_node_base_t base;
  nk_assertion_type_t type;
  // For the boundaries (`\b`, `\B`, `\y`, `\Y`): the charset whose
  // properties decide them (`NK_CHARSET_CONSISTENT` under
  // `(*unicode_consistent)`), and, for `\b` and `\B`, whether the word
  // characters are ASCII only (under `a`).
  nk_charset_mode_t charset_mode;
  bool is_ascii_only;
  nk_node_t* child;  // nullable, used for lookaround assertions
};

/**
 * Enumeration of quantifier types.
 */
typedef enum {
  NK_QUANTIFIER_TYPE_GREEDY = 0,  // e.g., `a*`
  NK_QUANTIFIER_TYPE_RELUCTANT,   // e.g., `a*?`
  NK_QUANTIFIER_TYPE_POSSESSIVE,  // e.g., `a*+`
} nk_quantifier_type_t;

/**
 * Structure representing a quantifier node in the regex AST (e.g., `a*`, `a+`,
 * `a?`).
 */
struct nk_quantifier_node {
  nk_node_base_t base;
  nk_node_t* child;
  uint32_t min;
  bool has_max;
  uint32_t max;  // only meaningful when `has_max == true`
  nk_quantifier_type_t type;
};

/**
 * Structure representing a capturing group node in the regex AST
 * (e.g., `(abc)`, `(?<name>abc)`).
 */
struct nk_capture_node {
  nk_node_base_t base;
  bool has_name;
  nk_pbuf_t name_buf;  // valid when `has_name == true`
  size_t name_offset;  // the span of the name as written in the pattern (when `has_name == true`)
  size_t name_length;
  uint32_t capture_num;  // capture number (`capture_num > 0`) for numbered captures; otherwise 0
  nk_node_t* child;
};

/**
 * Structure representing a non-capturing group node in the regex AST
 * (e.g., `(?:abc)`, `(?imx:abc)`, `(?imx)abc`).
 */
struct nk_group_node {
  nk_node_base_t base;
  nk_node_t* child;
};

/**
 * Structure representing an atomic group node in the regex AST (e.g.,
 * `(?>abc)`).
 */
struct nk_atomic_node {
  nk_node_base_t base;
  nk_node_t* child;
};

/**
 * Structure representing an absence node in the regex AST (e.g., `(?~abc)`).
 */
struct nk_absence_node {
  nk_node_base_t base;
  nk_node_t* child;
};

/**
 * Structure representing a conditional node in the regex AST (e.g.,
 * `(?(condition)yes|no)`).
 */
struct nk_conditional_node {
  nk_node_base_t base;
  nk_ref_target_kind_t target_kind;
  nk_pbuf_t name_buf;    // valid when `target_kind == NK_REF_TARGET_KIND_NAME`
  uint32_t capture_num;  // valid (`capture_num > 0`) when `target_kind == NK_REF_TARGET_KIND_CAPTURE_NUM`
  size_t resolved_capture_name_map_entry_index;
  size_t resolved_capture_num_count;
  bool has_depth;
  int32_t depth;  // valid when `has_depth == true`
  nk_node_t* yes_child;
  nk_node_t* no_child;  // nullable
};

/**
 * Structure representing a concatenation node in the regex AST (e.g., `abc`).
 */
struct nk_concat_node {
  nk_node_base_t base;
  size_t children_len;
  nk_node_t** children;
};

/**
 * Structure representing an alternation node in the regex AST (e.g., `a|b|c`).
 */
struct nk_alt_node {
  nk_node_base_t base;
  size_t children_len;
  nk_node_t** children;
};

/**
 * Type representing a regex AST node.
 */
union nk_node {
  nk_node_base_t base;
  nk_literal_node_t literal;
  nk_char_class_node_t char_class;
  nk_char_type_node_t char_type;
  nk_char_prop_node_t char_prop;
  nk_char_name_node_t char_name;
  nk_dot_node_t dot;
  nk_newline_node_t newline;
  nk_grapheme_cluster_node_t grapheme_cluster;
  nk_keep_node_t keep;
  nk_back_ref_node_t back_ref;
  nk_call_node_t call;
  nk_assertion_node_t assertion;
  nk_quantifier_node_t quantifier;
  nk_capture_node_t capture;
  nk_group_node_t group;
  nk_atomic_node_t atomic;
  nk_absence_node_t absence;
  nk_conditional_node_t conditional;
  nk_concat_node_t concat;
  nk_alt_node_t alt;
};

// ==========================================================================
//
// src/syntax/parse.c
//
// ==========================================================================

/**
 * Type representing a regex parser.
 */
typedef struct nk_parser nk_parser_t;

/**
 * Structure representing a warning of the parser: its kind and its place in
 * the pattern (in bytes).
 */
typedef struct {
  nk_warning_t warning;
  size_t offset;
  size_t length;
} nk_parser_warning_t;

/**
 * Structure representing an error of the parser: its code and its place in
 * the pattern (in bytes).
 */
typedef struct {
  nk_error_t error;
  size_t offset;
  size_t length;
} nk_parser_error_t;

/**
 * Enumeration of the execution settings that the switches at the head of a
 * pattern write, one bit for each (the bits of `nk_execution_settings_t`'s
 * `written`), with the switch that writes it.
 *
 * A switch of the specification, `(*name=value)`, is one that every engine
 * follows. A setting of the implementation, `(**name)` or `(**name=value)`,
 * is one of Naraku's engine, which another engine may ignore; Naraku ignores
 * one of a name it does not know, with `NK_WARN_UNKNOWN_IMPLEMENTATION_SETTING`.
 * The name is ASCII letters, digits and `_`, at least one; without such a name
 * (e.g., `(**)`, `(***foo)`), it is `NK_ERR_UNDEFINED_SWITCH`, as after `(*`.
 * A name written in the other form is `NK_ERR_WRONG_SWITCH_FORM`.
 *
 * The value of a limit is decimal digits, in the unit of its field, but the
 * one of `(*timeout=...)`, which is seconds with up to 9 digits after `.`.
 */
typedef enum {
  /** `(*max_interval_bound=...)`. */
  NK_EXECUTION_SETTING_MAX_INTERVAL_BOUND = 1 << 0,
  /** `(*max_parse_depth=...)`. */
  NK_EXECUTION_SETTING_MAX_PARSE_DEPTH = 1 << 1,
  /** `(*timeout=...)`, in seconds (e.g., `(*timeout=0.5)`), as `match_timeout_ns`. */
  NK_EXECUTION_SETTING_MATCH_TIMEOUT_NS = 1 << 2,
  /** `(**max_parse_arena_size=...)`, a setting of the implementation. */
  NK_EXECUTION_SETTING_MAX_PARSE_ARENA_SIZE = 1 << 3,
  /** `(**max_parse_stack_size=...)`, a setting of the implementation. */
  NK_EXECUTION_SETTING_MAX_PARSE_STACK_SIZE = 1 << 4,
  /** `(**max_match_stack_size=...)`, a setting of the implementation. */
  NK_EXECUTION_SETTING_MAX_MATCH_STACK_SIZE = 1 << 5,
  /** `(**max_memo_table_size=...)`, a setting of the implementation. */
  NK_EXECUTION_SETTING_MAX_MEMO_TABLE_SIZE = 1 << 6,
  /** `(**max_dfa_cache_size=...)`, a setting of the implementation. */
  NK_EXECUTION_SETTING_MAX_DFA_CACHE_SIZE = 1 << 7,
  /**
   * `(**no_backtrack)`, a setting of the implementation without a value,
   * which the compiler reads.
   */
  NK_EXECUTION_SETTING_NO_BACKTRACK = 1 << 8,
  /**
   * `(**must_be_memoizable)`, a setting of the implementation without a
   * value: the compiler must memoize the pattern so that
   * `Regexp.linear_time?` is true, or compiling the pattern is an error.
   * Written with `(**no_backtrack)`, it is an error of parsing,
   * `NK_ERR_CONFLICTING_EXECUTION_SETTINGS`.
   */
  NK_EXECUTION_SETTING_MUST_BE_MEMOIZABLE = 1 << 9,
  /**
   * `(**memo_table=...)`, a setting of the implementation: `auto`,
   * `keep_all`, `evict` or `none` (`nk_memo_table_strategy_t`).
   */
  NK_EXECUTION_SETTING_MEMO_TABLE = 1 << 10,
  /** `(**max_nfa_size=...)`, a setting of the implementation, which the compiler reads. */
  NK_EXECUTION_SETTING_MAX_NFA_SIZE = 1 << 11,
} nk_execution_setting_t;

/**
 * Structure representing the execution settings written at the head of a
 * pattern, by the switches before anything else (e.g.,
 * `(*max_parse_depth=10)(*timeout=0.5)(**no_backtrack)`), in any order with
 * the other switches there (see `nk_execution_setting_t`). A setting is
 * written only if its bit is in `written`; the fields of the others are 0. A
 * setting without a value is only its bit.
 *
 * A limit written there can only lower the limit of the host. The parser
 * parses the rest of the pattern with the smaller of each limit of parsing
 * and the one of its options, and keeps the smaller of the limit of compiling
 * (`max_nfa_size`) and the one of its options for the compiler, in the
 * limits of the parser. The limits of the matchings are only recorded:
 * the compiler takes the smaller of each and the host's (`match_timeout_ns` 0
 * of the host is no timeout), and a limit that the host gives to a matching
 * takes precedence over both.
 */
typedef struct {
  /** The settings written, as the bits of `nk_execution_setting_t`. */
  uint32_t written;
  /** The limits of reading the pattern written (e.g., `(*max_parse_depth=100)`). */
  nk_pattern_limits_t pattern_limits;
  /** The limits of the matchings written (e.g., `(**max_memo_table_size=1048576)`, `(*timeout=0.5)`). */
  nk_match_limits_t match_limits;
  /** The options of the matchings written (e.g., `(**memo_table=evict)`). */
  nk_match_options_t match_options;
} nk_execution_settings_t;

/**
 * An entry of the table of the captures: the numbers of the groups of a name
 * (in the order of the groups), or the number of a group without the names.
 */
typedef struct {
  nk_pbuf_t name_buf;  // the name (empty without the names)
  // The span of the name as written in the first group of the name (e.g.,
  // `a\u0062` of `(?<a\u0062>x)`; empty without the names).
  size_t name_offset;
  size_t name_length;
  uint32_t* capture_nums;
  size_t capture_nums_len;
  size_t capture_nums_cap;
} nk_capture_entry_t;

#define NK_CAPTURE_NAME_MAP_ENTRY_INDEX_UNRESOLVED SIZE_MAX

struct nk_parser {
  const nk_encoding_t* enc;  // `NULL` in the light parser (`nk_prism_parse_regexp`), without the charset
  nk_scheme_t scheme;        // the scheme by which the lexer reads the characters
  bool ascii_compatible;     // the bytes 0x00..0x7F of the scheme are the ASCII characters
  const uint8_t* pattern_bytes_begin;
  const uint8_t* pattern_bytes_end;

  // States:
  const uint8_t* pattern_bytes;

  // Options:
  bool extended_mode;
  bool ignore_case;
  bool dot_allows_newline;
  bool char_type_is_ascii_only;
  bool posix_char_class_is_ascii_only;

  // Switches:
  bool class_sets;
  bool string_escapes;
  bool unicode_consistent;
  bool strict_escapes;
  bool grapheme_cluster_boundaries;
  bool strict_assertion_quantifiers;
  bool character_names;
  bool possessive_intervals;
  nk_case_fold_t case_fold;

  // The limits of reading the pattern (of parsing, and of compiling for the
  // compiler): those of the options, lowered by the head of the pattern.
  nk_pattern_limits_t limits;
  uintptr_t stack_base;  // 0 until parsing begins, without the one of the options
  // The execution settings written at the head of the pattern.
  nk_execution_settings_t execution_settings;

  // The arena from which the nodes and the buffers of the tree are allocated.
  // The tree lives until the parser is freed.
  nk_arena_t arena;

  // Internal states:
  // The opening `\u{` or `\x{` of a `\u{...}` or `\x{...}` with more codes to
  // read, or NULL, and the most digits of its codes.
  const uint8_t* code_escape_brace_bytes;
  const uint8_t* code_escape_brace_bytes_end;
  int code_escape_max_digits;
  // Whether those codes are code points of Unicode (the braces of the Unicode
  // escape), which an encoding without the codes of Unicode takes only up to
  // 0x7F.
  bool code_escape_is_unicode;
  // Where the line continuations (`\` followed by a newline) that the lexer
  // passed over last begin, or NULL: a token whose look-ahead passed over
  // them after it ends before them.
  const uint8_t* line_continuations_bytes;
  uint32_t num_capture_groups;
  uint32_t parse_depth;
  uint32_t lookaround_depth;  // the number of the look-arounds enclosing the current position

  // Statistics:
  bool has_named_captures;
  nk_capture_entry_t* capture_entries;
  size_t capture_entries_len;
  size_t capture_entries_cap;
  nk_capture_names_map_t* capture_names_map;

  // The warnings, in the order they are found (allocated from the arena).
  nk_parser_warning_t* warnings;
  size_t warnings_len;
  size_t warnings_cap;
  // An error in recording a warning (e.g., no memory), returned at the end
  // of parsing.
  nk_error_t warnings_error;

  // Error reporting:
  const uint8_t* error_bytes;
  const uint8_t* error_bytes_end;
  // Whether parsing goes on after an error that keeps the structure of the
  // pattern (the light parser, for `nk_prism_parse_regexp`), recording the
  // errors here in the order they are found (allocated from the arena).
  bool recovers_errors;
  // Whether the escape of a code just read was given up after an error (only
  // when recovering from errors): its code is not a code of the pattern.
  bool has_given_up_code;
  nk_parser_error_t* errors;
  size_t errors_len;
  size_t errors_cap;
};

/**
 * Structure representing the options for a regex parser.
 */
typedef struct {
  bool extended_mode;                   // corresponds to `x`
  bool ignore_case;                     // corresponds to `i`
  bool dot_allows_newline;              // corresponds to `m`
  bool char_type_is_ascii_only;         // corresponds to `a`, `d`, `u`
  bool posix_char_class_is_ascii_only;  // corresponds to `a`, `d`, `u`

  // The switches, as if the pattern began with them (e.g., from a magic
  // comment of the host). A switch in the pattern overrides them.
  bool class_sets;                    // corresponds to `(*class_sets)`
  bool string_escapes;                // corresponds to `(*string_escapes)`
  bool unicode_consistent;            // corresponds to `(*unicode_consistent)`
  bool strict_escapes;                // corresponds to `(*strict_escapes)`
  bool grapheme_cluster_boundaries;   // corresponds to `(*grapheme_cluster_boundaries)`
  bool strict_assertion_quantifiers;  // corresponds to `(*strict_assertion_quantifiers)`
  bool character_names;               // corresponds to `(*character_names)`
  bool possessive_intervals;          // corresponds to `(*possessive_intervals)`
  // corresponds to `(*case_fold=...)` (the mode) and `(*case_fold_locale=...)`
  // (the locale)
  nk_case_fold_t case_fold;

  // The parser uses the limits of parsing, and keeps the one of compiling
  // (`max_nfa_size`) for the compiler. The switches at the head of the
  // pattern may lower them (`nk_execution_settings_t`), but not raise them.
  nk_pattern_limits_t limits;

  // The address in the stack from which `limits.max_parse_stack_size` counts
  // (e.g., where the host began, so that the host and Naraku share one
  // budget), in either direction of the growth of the stack; 0 (the default)
  // for where parsing begins.
  uintptr_t stack_base;
} nk_parser_options_t;

static inline nk_parser_options_t nk_parser_options_default(void) {
  return (nk_parser_options_t){
    .extended_mode = false,
    .ignore_case = false,
    .dot_allows_newline = false,
    .char_type_is_ascii_only = true,
    .posix_char_class_is_ascii_only = false,
    .class_sets = false,
    .string_escapes = false,
    .unicode_consistent = false,
    .strict_escapes = false,
    .grapheme_cluster_boundaries = false,
    .strict_assertion_quantifiers = false,
    .character_names = false,
    .possessive_intervals = false,
    .case_fold = {NK_CASE_FOLD_MODE_FULL, NK_CASE_FOLD_LOCALE_NONE},
    .limits = nk_pattern_limits_default(),
    .stack_base = 0,
  };
}

/**
 * Initializes a regex parser with the given pattern, its encoding and options.
 *
 * The pattern must live as long as the parser: the tree refers to it.
 */
NARAKU_EXPORTED_FUNCTION
nk_error_t nk_parser_init(
  const uint8_t* pattern_bytes,
  const uint8_t* pattern_bytes_end,
  const nk_encoding_t* enc,
  nk_parser_options_t options,
  nk_parser_t* out_parser
);

/**
 * Parses the regex pattern and builds the AST.
 *
 * The nodes are allocated from the arena of the parser, and live until
 * `nk_parser_free` is called. They cannot be freed one by one.
 */
NARAKU_EXPORTED_FUNCTION
nk_error_t nk_parser_parse(nk_parser_t* parser, nk_node_t** out_node_ptr);

/**
 * Resolves the references in the parsed AST: numbers the captures, makes the
 * table of the captures, and resolves the references to the groups. The names
 * of `\p{...}` and `\N{...}` are left as they are written.
 */
NARAKU_EXPORTED_FUNCTION
nk_error_t nk_parser_postprocess(nk_parser_t* parser, nk_node_t* root_node);

/**
 * Copies resolved capture numbers for a resolved reference node
 * (`back_ref`, `conditional`) into `out_capture_nums`.
 */
NARAKU_EXPORTED_FUNCTION
nk_error_t
nk_node_get_resolved_capture_nums(const nk_parser_t* parser, const nk_node_t* node, uint32_t* out_capture_nums);

/**
 * Returns the warnings found by `nk_parser_parse` and
 * `nk_parser_postprocess`, in the order they are found, and stores their
 * number in `*out_len`. They live until the parser is freed.
 */
NARAKU_EXPORTED_FUNCTION
const nk_parser_warning_t* nk_parser_warnings(const nk_parser_t* parser, size_t* out_len);

/**
 * Returns the execution settings written at the head of the pattern, read by
 * `nk_parser_parse` (none before it). They live until the parser is freed.
 */
NARAKU_EXPORTED_FUNCTION
const nk_execution_settings_t* nk_parser_execution_settings(const nk_parser_t* parser);

/**
 * Releases the memory allocated for the regex parser, including the tree.
 */
NARAKU_EXPORTED_FUNCTION
void nk_parser_free(nk_parser_t* parser);

#ifdef __cplusplus
}
#endif

#endif  // NARAKU_SYNTAX_H
