/**
 * @file naraku_syntax.h
 */

#ifndef NARAKU_SYNTAX_H
#define NARAKU_SYNTAX_H

#include <naraku_arena.h>
#include <naraku_common.h>
#include <naraku_encoding.h>
#include <naraku_error.h>
#include <naraku_limits.h>
#include <naraku_prism.h>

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
typedef struct nk_string_prop_node nk_string_prop_node_t;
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
  NK_NODE_TYPE_STRING_PROP,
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
  bool is_ignore_case;             // `i`
  nk_fold_flag_t fold_flags;       // `S`, `F`, `A`, `T`, `L`, `D`
  nk_charset_mode_t charset_mode;  // `NK_CHARSET_CONSISTENT` under `(*unicode_consistent)`
} nk_char_settings_t;

/**
 * Structure representing a literal node in the regex AST.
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
 * Structure representing a name of `\x{...}` (e.g., `\x{LATIN SMALL LETTER A}`),
 * looked up by the resolution of the names (`nk_parser_postprocess`).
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
  NK_CLASS_EXPR_CHAR_PROP,    // `\p{Lu}`, `\P{Lu}`
  NK_CLASS_EXPR_STRING_PROP,  // `\p{RGI_Emoji}` under `(*class_sets)`
  NK_CLASS_EXPR_CHAR_NAME,    // `\x{...}` before the resolution, which makes it a `CODE` or a `STRING`
  NK_CLASS_EXPR_STRING,       // a named character sequence (`\x{...}`) under `(*class_sets)`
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
    // e.g., `[a-z]`; an end of `\x{...}` has its name (`NULL` otherwise),
    // and its code is valid after the resolution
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
    // e.g., `\p{Lu}`, `\P{Lu}`; the name is resolved to a property of
    // characters or strings (then `STRING_PROP`) by `nk_parser_postprocess`
    struct {
      bool is_positive;
      nk_char_prop_t char_prop;  // valid after the resolution
      nk_pbuf_t name_buf;        // the name in the braces (without `^`)
      size_t name_offset;        // the span of the name in the pattern
      size_t name_length;
    } char_prop;
    // e.g., `\p{RGI_Emoji}`
    struct {
      nk_string_prop_t string_prop;
    } string_prop;
    // e.g., `\x{LATIN SMALL LETTER A}`
    nk_char_name_ref_t char_name;
    // the codes of a named character sequence (two or more)
    struct {
      size_t codes_len;
      uint32_t* codes;
    } string;
    // UNION, INTERSECTION, DIFFERENCE and SYMMETRIC_DIFFERENCE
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
 * Structure representing a character property node in the regex AST
 * (e.g., `\p{Lu}`, `\P{Lu}`).
 */
struct nk_char_prop_node {
  nk_node_base_t base;
  nk_char_settings_t char_settings;
  bool class_sets;  // under `(*class_sets)`, where the name may be of a property of strings
  bool is_positive;
  nk_char_prop_t char_prop;  // valid after the resolution (`nk_parser_postprocess`)
  nk_pbuf_t name_buf;        // the name in the braces (without `^`)
  size_t name_offset;        // the span of the name in the pattern
  size_t name_length;
};

/**
 * Structure representing a name of a character in the regex AST (e.g.,
 * `\x{LATIN SMALL LETTER A}`). The resolution (`nk_parser_postprocess`) makes
 * it a `nk_literal_node_t` of the character, or of the characters of a named
 * character sequence (under `(*class_sets)`), joined to the literals next to
 * it.
 */
struct nk_char_name_node {
  nk_node_base_t base;
  nk_char_settings_t char_settings;
  bool class_sets;  // under `(*class_sets)`, where the name may be of a named character sequence
  nk_char_name_ref_t name;
};

/**
 * Structure representing a property of strings in the regex AST (e.g.,
 * `\p{RGI_Emoji}` under `(*class_sets)`). The resolution makes it from a
 * `nk_char_prop_node_t` whose name names a property of strings.
 */
struct nk_string_prop_node {
  nk_node_base_t base;
  nk_char_settings_t char_settings;
  nk_string_prop_t string_prop;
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
 * A special value indicating that the back reference depth is not specified.
 */
#define NK_BACK_REF_DEPTH_NOT_SPECIFIED INT32_MAX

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
  NK_ASSERTION_TYPE_GRAPHEME_BOUNDARY,      // `\y`
  NK_ASSERTION_TYPE_NON_GRAPHEME_BOUNDARY,  // `\Y`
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
  nk_pbuf_t name_buf;    // valid when `has_name == true`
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
  nk_string_prop_node_t string_prop;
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
 * An entry of the table of the captures: the numbers of the groups of a name
 * (in the order of the groups), or the number of a group without the names.
 */
typedef struct {
  nk_pbuf_t name_buf;  // the name (empty without the names)
  uint32_t* capture_nums;
  size_t capture_nums_len;
  size_t capture_nums_cap;
} nk_capture_entry_t;

#define NK_CAPTURE_NAME_MAP_ENTRY_INDEX_UNRESOLVED SIZE_MAX

struct nk_parser {
  const nk_encoding_t* enc;  // `NULL` in the light parser (`nk_parse_light`), without the charset
  nk_scheme_t scheme;        // the scheme by which the lexer reads the characters
  bool ascii_compatible;     // the bytes 0x00..0x7F of the scheme are the ASCII characters
  const uint8_t* pattern_bytes_begin;
  const uint8_t* pattern_bytes_end;

  // States:
  const uint8_t* pattern_bytes;

  // Options:
  bool is_extended_mode;
  bool is_ignore_case;
  bool dot_allows_newline;
  bool char_type_is_ascii_only;
  bool posix_char_class_is_ascii_only;
  nk_fold_flag_t fold_flags;

  // Switches:
  bool class_sets;
  bool unicode_consistent;
  bool strict_escapes;

  nk_resource_limits_t limits;

  // The arena from which the nodes and the buffers of the tree are allocated.
  // The tree lives until the parser is freed.
  nk_arena_t arena;

  // Internal states:
  bool in_unicode_escape_brace;
  uint32_t num_capture_groups;
  uint32_t parse_depth;
  uint32_t lookbehind_depth;  // the number of the lookbehinds enclosing the current position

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
};

/**
 * Structure representing the options for a regex parser.
 */
typedef struct {
  bool is_extended_mode;                // corresponds to `x`
  bool is_ignore_case;                  // corresponds to `i`
  bool dot_allows_newline;              // corresponds to `m`
  bool char_type_is_ascii_only;         // corresponds to `a`, `d`, `u`
  bool posix_char_class_is_ascii_only;  // corresponds to `a`, `d`, `u`
  nk_fold_flag_t fold_flags;            // corresponds to `S`, `F`, `A`, `T`, `L`, `D`

  // The switches, as if the pattern began with them (e.g., from a magic
  // comment of the host). A switch in the pattern overrides them.
  bool class_sets;          // corresponds to `(*class_sets)`
  bool unicode_consistent;  // corresponds to `(*unicode_consistent)`
  bool strict_escapes;      // corresponds to `(*strict_escapes)`

  nk_resource_limits_t limits;  // only the limits of parsing are used
} nk_parser_options_t;

static inline nk_parser_options_t nk_parser_options_default(void) {
  return (nk_parser_options_t){
    .is_extended_mode = false,
    .is_ignore_case = false,
    .dot_allows_newline = false,
    .char_type_is_ascii_only = true,
    .posix_char_class_is_ascii_only = false,
    .fold_flags = NK_FOLD_DEFAULT,
    .class_sets = false,
    .unicode_consistent = false,
    .strict_escapes = false,
    .limits = nk_resource_limits_default(),
  };
}

/**
 * Initializes a regex parser with the given pattern and options.
 *
 * The pattern must live as long as the parser: the tree refers to it.
 */
NARAKU_EXPORTED_FUNCTION
nk_error_t nk_parser_init(
  const nk_encoding_t* enc,
  const uint8_t* pattern_bytes,
  const uint8_t* pattern_bytes_end,
  nk_parser_options_t options,
  nk_parser_t* out_parser
);

/**
 * The callbacks of `nk_parse_light`, each of which may be NULL, and the data
 * given to them. The bytes given to a callback live only during the call.
 */
typedef struct {
  void* data;
  /** A warning and its place in the pattern (in bytes), in their order; also before an error. */
  void (*warning)(void* data, nk_warning_t warning, size_t offset, size_t length);
  /**
   * A name of the captures and the numbers of its groups (in their order), in
   * the order of the first groups of the names; on success only.
   */
  void (*named_capture)(
    void* data,
    const uint8_t* name_bytes,
    const uint8_t* name_bytes_end,
    const uint32_t* capture_nums,
    size_t capture_nums_len
  );
} nk_parse_light_callbacks_t;

/** The result of `nk_parse_light`. */
typedef struct {
  /** `NK_SUCCESS`, or the error. */
  nk_error_t error;
  /** The place of the error in the pattern (in bytes). */
  size_t error_offset;
  size_t error_length;
  /** The number of the capture groups (on success). */
  uint32_t num_capture_groups;
  /** Whether the groups have names (on success). */
  bool has_named_captures;
} nk_parse_light_result_t;

/**
 * Parses the pattern in the encoding for prism `enc` without building the tree
 * and without the data of the names (the light parser), reading the characters
 * by the scheme of the encoding. It decides as `nk_parser_parse` and
 * `nk_parser_postprocess` with the encoding of the same name do, except for
 * the errors that need the data of the names: those of the names of `\p{...}`
 * and `\x{...}` (e.g., an unknown name, a property the charset does not
 * have), and those decided by what the names are
 * (`NK_ERR_CLASS_SETS_REQUIRED`, `NK_ERR_COMPLEMENT_OF_STRINGS`, the order of
 * a range with an end of `\x{...}`). It also has no limit of the size of the
 * tree (`NK_ERR_ARENA_SIZE_LIMIT_EXCEEDED` only for its own records).
 *
 * The same as the parser: the error and its place, the warnings, the number of
 * the capture groups, whether they have names, and the names with the numbers
 * of their groups. Nothing is left to free.
 */
NARAKU_EXPORTED_FUNCTION
nk_parse_light_result_t nk_parse_light(
  const nk_prism_encoding_t* enc,
  const uint8_t* pattern_bytes,
  const uint8_t* pattern_bytes_end,
  nk_parser_options_t options,
  const nk_parse_light_callbacks_t* callbacks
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
 * Resolves the names and the references in the parsed AST: numbers the
 * captures, resolves the references to the groups, and looks up the names of
 * `\p{...}` and `\x{...}`.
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
 * Releases the memory allocated for the regex parser, including the tree.
 */
NARAKU_EXPORTED_FUNCTION
void nk_parser_free(nk_parser_t* parser);

#ifdef __cplusplus
}
#endif

#endif  // NARAKU_SYNTAX_H
