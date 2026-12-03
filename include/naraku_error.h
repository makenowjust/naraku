/**
 * @file naraku_error.h
 */

#ifndef NARAKU_ERROR_H
#define NARAKU_ERROR_H

#include <naraku_common.h>

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/**
 * Type representing an error code.
 *
 * `NK_SUCCESS` is zero, and the errors are positive. The range of a code tells
 * its category (`nk_error_category`):
 *
 * | Range   | Category                 | Whose error                                     |
 * |---------|--------------------------|-------------------------------------------------|
 * | 1..99   | `NK_ERROR_CATEGORY_RESOURCE` | no memory, or data not available            |
 * | 100..199| `NK_ERROR_CATEGORY_INTERNAL` | a bug of Naraku                             |
 * | 200..299| `NK_ERROR_CATEGORY_API_MISUSE` | the caller (a bad argument)               |
 * | 300..699| `NK_ERROR_CATEGORY_PATTERN` | the pattern                                  |
 * | 700..799| `NK_ERROR_CATEGORY_LIMIT` | a limit of the resources is exceeded            |
 * | 800..899| `NK_ERROR_CATEGORY_INPUT` | the input (a string given to an encoding function, or a subject) |
 *
 * An error is not mixed with other values (e.g., a position): a function
 * returns other values through its arguments or a result structure.
 *
 * The parser returns the errors of the pattern in place of the errors of the
 * encoding functions it calls (e.g., `NK_ERR_INVALID_CHAR_PROP_NAME_IN_PATTERN`
 * for `NK_ERR_INVALID_CHAR_PROP_NAME` of `nk_prop_lookup`), with the place in
 * the pattern.
 */
typedef enum nk_error {
  NK_SUCCESS = 0,

  // ============================================================================
  //
  // Resources (1..99):
  //
  // ============================================================================

  NK_ERR_MEMORY_ALLOCATION_FAILED = 1,

  // ============================================================================
  //
  // Internal errors (100..199):
  //
  // ============================================================================

  NK_ERR_INTERNAL_ERROR = 100,
  NK_ERR_PARSER_BUG = 101,

  // ============================================================================
  //
  // Misuses of the API (200..299):
  //
  // ============================================================================

  NK_ERR_INVALID_CASEMAP_TAILORING = 200,
  NK_ERR_INVALID_FOLD_FLAGS = 201,
  NK_ERR_INVALID_NORMALIZATION_FORM = 202,
  /** A parser without a charset (`nk_parser_init_scheme`) cannot resolve the names. */
  NK_ERR_PARSER_WITHOUT_CHARSET = 203,

  // ============================================================================
  //
  // Errors of the pattern (300..699):
  //
  // ============================================================================

  // Errors on reading bytes from the pattern:
  /** An invalid byte sequence in the pattern (cf. `NK_ERR_INVALID_BYTE_SEQUENCE` of an input). */
  NK_ERR_INVALID_BYTE_SEQUENCE_IN_PATTERN = 300,
  NK_ERR_INCOMPLETE_BYTE_SEQUENCE = 301,
  NK_ERR_UNEXPECTED_END_OF_PATTERN = 302,

  // Errors related to general escape:
  NK_ERR_INCOMPLETE_ESCAPE = 310,
  NK_ERR_INVALID_ESCAPE = 311,
  /**
   * An escape of an ASCII letter or digit that has no meaning (e.g., `\i`,
   * `\pL`), under `(*strict_escapes)`. Otherwise it is the letter itself with
   * `NK_WARN_UNKNOWN_ESCAPE`.
   */
  NK_ERR_UNKNOWN_ESCAPE = 312,

  // Errors related to byte escape sequence (e.g., `\xHH`, `\OOO`, `\cX`, `\M-X`):
  NK_ERR_INVALID_ESCAPED_BYTE_SEQUENCE = 320,
  NK_ERR_INCOMPLETE_ESCAPED_BYTE_SEQUENCE = 321,
  NK_ERR_INCOMPLETE_HEX_ESCAPE = 322,
  NK_ERR_INCOMPLETE_META_ESCAPE = 323,
  NK_ERR_INCOMPLETE_CONTROL_ESCAPE = 324,
  NK_ERR_INVALID_META_ESCAPE_CODE = 325,
  NK_ERR_INVALID_CONTROL_ESCAPE_CODE = 326,
  NK_ERR_DUPLICATE_META_ESCAPE = 327,
  NK_ERR_DUPLICATE_CONTROL_ESCAPE = 328,

  // Errors related to Unicode code point escape sequence (`\uHHHH` and `\u{...}`) and code points:
  NK_ERR_INCOMPLETE_UNICODE_ESCAPE = 330,
  NK_ERR_EMPTY_UNICODE_ESCAPE_BRACE = 331,
  NK_ERR_INVALID_UNICODE_ESCAPE = 332,
  NK_ERR_UNCLOSED_UNICODE_ESCAPE_BRACE = 333,
  NK_ERR_UNICODE_ESCAPE_IN_NON_UNICODE_ENCODING = 334,
  NK_ERR_INVALID_CODE_POINT = 335,
  NK_ERR_CODE_POINT_OUT_OF_RANGE = 336,

  // Errors related to character properties (e.g., `\p{Lu}`, `\P{Lu}`):
  NK_ERR_UNCLOSED_CHAR_PROP_ESCAPE_BRACE = 340,
  NK_ERR_EMPTY_CHAR_PROP_NAME = 341,
  /** No property has the name (cf. `NK_ERR_INVALID_CHAR_PROP_NAME` of an input). */
  NK_ERR_INVALID_CHAR_PROP_NAME_IN_PATTERN = 342,
  /** The property cannot be used here (cf. `NK_ERR_UNSUPPORTED_CHAR_PROPERTY` of an input). */
  NK_ERR_UNSUPPORTED_CHAR_PROPERTY_IN_PATTERN = 343,

  // Errors related to quantifiers (e.g., `*`, `{m,n}`):
  NK_ERR_NUMBERS_OUT_OF_ORDER_IN_QUANTIFIER = 350,
  NK_ERR_NOTHING_TO_REPEAT = 351,
  /** A quantifier is applied to an anchor or a lookaround (e.g., `^*`, `(?=a)*`). */
  NK_ERR_QUANTIFIED_ASSERTION = 352,

  // Errors related to groups:
  NK_ERR_UNMATCHED_CLOSE_PARENTHESIS = 360,
  NK_ERR_INCOMPLETE_GROUP_SPECIFIER = 361,
  NK_ERR_UNDEFINED_GROUP_OPTION = 362,
  NK_ERR_UNTERMINATED_GROUP = 363,
  NK_ERR_INVALID_CONDITIONAL_GROUP = 364,
  NK_ERR_INVALID_CONDITIONAL_CAPTURE_NUMBER = 365,
  NK_ERR_NON_BOOLEAN_GROUP_OPTION = 366,

  // Errors related to group names and capture numbers
  // (for named groups, named back-references, and sub-expression calls):
  NK_ERR_INVALID_GROUP_NAME = 370,
  NK_ERR_EMPTY_GROUP_NAME = 371,
  NK_ERR_CAPTURE_NUMBER_OUT_OF_RANGE = 372,

  // Errors related to sub-expression calls:
  NK_ERR_INCOMPLETE_SUBEXP_CALL = 380,
  NK_ERR_INVALID_SUBEXP_CALL = 381,
  NK_ERR_UNDEFINED_SUBEXP_CALL = 382,

  // Errors related to back-references:
  NK_ERR_INCOMPLETE_BACK_REF = 390,
  NK_ERR_INVALID_BACK_REF = 391,
  NK_ERR_UNDEFINED_BACK_REF = 392,

  // Errors related to conditionals:
  NK_ERR_UNDEFINED_CONDITIONAL_REF = 400,

  // Errors related to lookbehinds:
  /** `\K` in a lookbehind (e.g., `(?<=a\Kb)`). */
  NK_ERR_KEEP_IN_LOOKBEHIND = 410,

  // Errors related to character classes:
  NK_ERR_UNTERMINATED_CHAR_CLASS = 420,
  NK_ERR_INVALID_CHAR_CLASS_RANGE = 421,
  NK_ERR_CHAR_CLASS_RANGE_OUT_OF_ORDER = 422,
  NK_ERR_EMPTY_CHAR_CLASS = 423,
  /** An operand of a character class operator is empty (e.g., `[a&&]`). */
  NK_ERR_EMPTY_CHAR_CLASS_OPERAND = 424,
  /** Different operators of a character class without brackets (e.g., `[a--b&&c]` under `(*class_sets)`). */
  NK_ERR_MIXED_CHAR_CLASS_OPERATORS = 425,
  /**
   * A negated set that may have strings (e.g., `[^\p{RGI_Emoji}]`,
   * `\P{RGI_Emoji}` under `(*class_sets)`).
   */
  NK_ERR_COMPLEMENT_OF_STRINGS = 426,
  /**
   * Strings without `(*class_sets)`: a property of strings (e.g.,
   * `\p{RGI_Emoji}`), or a named character sequence (e.g.,
   * `\x{KEYCAP DIGIT ONE}`).
   */
  NK_ERR_CLASS_SETS_REQUIRED = 427,

  // Errors related to POSIX character classes (e.g., `[[:digit:]]`):
  NK_ERR_EMPTY_POSIX_CHAR_CLASS_NAME = 430,
  NK_ERR_INVALID_POSIX_CHAR_CLASS_NAME = 431,
  /** A collating element or an equivalence class (e.g., `[[.a.]]`, `[[=a=]]`). */
  NK_ERR_UNSUPPORTED_POSIX_BRACKET = 432,

  // Errors related to switches (e.g., `(*class_sets)`):
  /** A switch is not closed (e.g., `(*class_sets`). */
  NK_ERR_INCOMPLETE_SWITCH = 440,
  /** No switch has the name (e.g., `(*foo)`). */
  NK_ERR_UNDEFINED_SWITCH = 441,
  /** The value of a switch is not `off` (e.g., `(*class_sets=on)`). */
  NK_ERR_INVALID_SWITCH_VALUE = 442,
  /**
   * A switch is not at the head of the pattern or a group (e.g., `a(*class_sets)`,
   * `a|(*class_sets)b`, `(?i)(*class_sets)a`).
   */
  NK_ERR_MISPLACED_SWITCH = 443,

  // Errors related to the names of characters (`\x{...}`):
  NK_ERR_INCOMPLETE_CHAR_NAME = 450,
  NK_ERR_EMPTY_CHAR_NAME = 451,
  /** No character has the name (cf. `NK_ERR_INVALID_CHAR_NAME` of an input). */
  NK_ERR_INVALID_CHAR_NAME_IN_PATTERN = 452,
  /** A character of the name has no code in the charset (cf. `NK_ERR_CHAR_NAME_NOT_IN_ENCODING` of an input). */
  NK_ERR_CHAR_NAME_NOT_IN_ENCODING_IN_PATTERN = 453,
  /** The charset has no names of characters (the compat charset of a non-Unicode encoding). */
  NK_ERR_UNSUPPORTED_CHAR_NAME_IN_PATTERN = 454,

  // ============================================================================
  //
  // Limits of the resources exceeded (700..799):
  //
  // ============================================================================

  NK_ERR_TOO_LARGE_NUMBER_IN_QUANTIFIER = 700,
  NK_ERR_TOO_MANY_CAPTURE_GROUPS = 701,
  NK_ERR_TOO_LARGE_CAPTURE_NUMBER = 702,
  NK_ERR_TOO_LARGE_CAPTURE_DEPTH = 703,
  NK_ERR_PARSE_DEPTH_LIMIT_EXCEEDED = 704,
  /** An arena would exceed its size limit (e.g., the parser's arena for a huge pattern). */
  NK_ERR_ARENA_SIZE_LIMIT_EXCEEDED = 705,

  // ============================================================================
  //
  // Errors of the input (800..899):
  //
  // ============================================================================

  /** An invalid byte sequence in a string given to an encoding function. */
  NK_ERR_INVALID_BYTE_SEQUENCE = 800,
  /** The encoding does not have the operation in the mode (e.g. the Unicode normalization). */
  NK_ERR_UNSUPPORTED_ENCODING = 801,

  // Errors related to character properties:
  NK_ERR_INVALID_CHAR_PROP_NAME = 810,
  NK_ERR_UNSUPPORTED_CHAR_PROPERTY = 811,

  // Errors related to the names of characters:
  /** No character or named character sequence has the name. */
  NK_ERR_INVALID_CHAR_NAME = 820,
  /** A character of the name has no code in the charset of the encoding. */
  NK_ERR_CHAR_NAME_NOT_IN_ENCODING = 821,
} nk_error_t;

/**
 * Enumeration of the categories of the errors (see `nk_error_t`).
 */
typedef enum {
  NK_ERROR_CATEGORY_SUCCESS = 0,
  NK_ERROR_CATEGORY_RESOURCE,
  NK_ERROR_CATEGORY_INTERNAL,
  NK_ERROR_CATEGORY_API_MISUSE,
  NK_ERROR_CATEGORY_PATTERN,
  NK_ERROR_CATEGORY_LIMIT,
  NK_ERROR_CATEGORY_INPUT,
} nk_error_category_t;

/**
 * Returns the category of the error `err`, by the range of its code.
 */
static inline nk_error_category_t nk_error_category(nk_error_t err) {
  int code = (int)err;
  if (code == 0) {
    return NK_ERROR_CATEGORY_SUCCESS;
  }
  if (code < 100) {
    return NK_ERROR_CATEGORY_RESOURCE;
  }
  if (code < 200) {
    return NK_ERROR_CATEGORY_INTERNAL;
  }
  if (code < 300) {
    return NK_ERROR_CATEGORY_API_MISUSE;
  }
  if (code < 700) {
    return NK_ERROR_CATEGORY_PATTERN;
  }
  if (code < 800) {
    return NK_ERROR_CATEGORY_LIMIT;
  }
  return NK_ERROR_CATEGORY_INPUT;
}

/**
 * Type representing a warning code.
 */
typedef enum nk_warning {
  /**
   * An escape of an ASCII letter or digit that has no meaning (e.g., `\i`,
   * `\o`, `\pL`, `\ka`, `\80`, `[\R]`), read as the letter itself.
   */
  NK_WARN_UNKNOWN_ESCAPE,
  NK_WARN_LITERAL_RIGHT_BRACKET_OUTSIDE_CHAR_CLASS,
  NK_WARN_LITERAL_HYPHEN_IN_CHAR_CLASS,
  NK_WARN_LITERAL_RIGHT_BRACKET_IN_CHAR_CLASS,
  NK_WARN_LITERAL_HYPHEN_AT_BEGINNING_OF_CHAR_CLASS,
  NK_WARN_LITERAL_HYPHEN_AT_END_OF_CHAR_CLASS,
  NK_WARN_REDUNDANT_GROUP_OPTION_MINUS,
} nk_warning_t;

// ==========================================================================
//
// src/error.c
//
// ==========================================================================

/**
 * Returns a human-readable error message corresponding to the given error code `err`.
 */
NARAKU_EXPORTED_FUNCTION
const uint8_t* nk_error_message(nk_error_t err);

/**
 * Returns a human-readable warning message corresponding to the given warning code `warning`.
 */
NARAKU_EXPORTED_FUNCTION
const uint8_t* nk_warning_message(nk_warning_t warning);

#ifdef __cplusplus
}
#endif

#endif  // NARAKU_ERROR_H
