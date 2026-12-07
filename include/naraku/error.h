/**
 * @file naraku/error.h
 */

#ifndef NARAKU_ERROR_H
#define NARAKU_ERROR_H

#include <naraku/common.h>

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/**
 * Type representing an error code.
 *
 * `NK_SUCCESS` is zero, and the errors are positive. The range of a code tells
 * its category (`nk_error_category_t`).
 *
 * The parser returns the errors of the pattern in place of the errors of the
 * encoding functions it calls, with the place in the pattern.
 */
typedef enum nk_error {
  /** No error. */
  NK_SUCCESS = 0,

  // ============================================================================
  //
  // Resources (1..99):
  //
  // ============================================================================

  /** Memory cannot be allocated: the allocator fails, or the size overflows `size_t`. */
  NK_ERR_MEMORY_ALLOCATION_FAILED = 1,
  /** The interrupt check of the host (`nk_interrupt_check_t`) stopped a matching. */
  NK_ERR_MATCH_INTERRUPTED = 2,

  // ============================================================================
  //
  // Internal errors (100..199):
  //
  // ============================================================================

  /** A state that Naraku does not expect (a bug of Naraku). */
  NK_ERR_INTERNAL_ERROR = 100,
  /** A state that the parser does not expect (a bug of the parser). */
  NK_ERR_PARSER_BUG = 101,

  // ============================================================================
  //
  // Misuses of the API (200..299):
  //
  // ============================================================================

  /** The locale of a case mapping is not a value of `nk_case_map_locale_t`. */
  NK_ERR_INVALID_CASE_MAP_LOCALE = 200,
  /** The mode or the locale of an `nk_case_fold_t` is not a value of its enumeration. */
  NK_ERR_INVALID_CASE_FOLD = 201,
  /** The form of a normalization is not a value of `nk_normalization_form_t`. */
  NK_ERR_INVALID_NORMALIZATION_FORM = 202,
  /** A program of the matching that its verifier rejects. */
  NK_ERR_INVALID_PROGRAM = 203,

  // ============================================================================
  //
  // Errors of the pattern (300..699):
  //
  // ============================================================================

  // Errors on reading bytes from the pattern:
  /** An invalid byte sequence in the pattern, also one cut by its end. */
  NK_ERR_INVALID_BYTE_SEQUENCE_IN_PATTERN = 300,

  // Errors related to general escape:
  /** A backslash at the end of the pattern. */
  NK_ERR_INCOMPLETE_ESCAPE = 310,
  /**
   * An escape of an ASCII letter or digit that has no meaning, under
   * `(*strict_escapes)`. Otherwise it is `NK_WARN_UNKNOWN_ESCAPE`.
   */
  NK_ERR_UNKNOWN_ESCAPE = 312,

  // Errors related to byte escape sequences:
  /** The bytes of the escapes are not a character of the encoding (e.g., `\xFF` in UTF-8). */
  NK_ERR_INVALID_ESCAPED_BYTE_SEQUENCE = 320,
  /** The bytes of the escapes end in the middle of a character (e.g., `\xED` in UTF-8). */
  NK_ERR_INCOMPLETE_ESCAPED_BYTE_SEQUENCE = 321,
  /** `\x` without a hexadecimal digit. */
  NK_ERR_INCOMPLETE_HEX_ESCAPE = 322,
  /** `\M` without `-` and a character after it. */
  NK_ERR_INCOMPLETE_META_ESCAPE = 323,
  /** `\c` without a character after it, or `\C` without `-` and a character. */
  NK_ERR_INCOMPLETE_CONTROL_ESCAPE = 324,
  /** The character after `\M-` is out of ASCII or a control other than the spaces. */
  NK_ERR_INVALID_META_ESCAPE_CODE = 325,
  /** The character after `\c` or `\C-` is out of ASCII or a control other than the spaces. */
  NK_ERR_INVALID_CONTROL_ESCAPE_CODE = 326,
  /** `\M-` twice in one escape (e.g., `\M-\M-a`). */
  NK_ERR_DUPLICATE_META_ESCAPE = 327,
  /** `\c` or `\C-` twice in one escape (e.g., `\c\cA`). */
  NK_ERR_DUPLICATE_CONTROL_ESCAPE = 328,
  /** An octal escape larger than a byte (e.g., `\400`). */
  NK_ERR_TOO_LARGE_OCTAL_ESCAPE = 329,

  // Errors related to the escapes of codes and the codes:
  /** `\u` without four hexadecimal digits or `{` after it. */
  NK_ERR_INCOMPLETE_UNICODE_ESCAPE = 330,
  /** No code in the braces (e.g., `\u{}`). */
  NK_ERR_EMPTY_CODE_ESCAPE_BRACE = 331,
  /** Not a hexadecimal digit in the braces (e.g., `\u{G}`). */
  NK_ERR_INVALID_CODE_ESCAPE = 332,
  /** `\u{...}` or `\x{...}` is not closed. */
  NK_ERR_UNTERMINATED_CODE_ESCAPE = 333,
  /**
   * A Unicode escape of a code above 0x7F in an encoding without the codes of Unicode.
   * A pattern whose encoding is not fixed, and that writes no other character out of ASCII, is to be parsed again in
   * UTF-8, as Ruby makes a literal with such an escape one of UTF-8.
   */
  NK_ERR_UNICODE_ESCAPE_IN_NON_UNICODE_ENCODING = 334,
  /** A code that the encoding does not have as a character (e.g., a surrogate in a Unicode encoding). */
  NK_ERR_INVALID_CODE_POINT = 335,
  /** A code beyond the codes of the encoding, or of more than 8 digits. */
  NK_ERR_CODE_POINT_OUT_OF_RANGE = 336,

  // Errors related to character properties:
  /** `\p{...}` is not closed. */
  NK_ERR_UNTERMINATED_CHAR_PROP = 340,
  /** No name in the braces (e.g., `\p{}`, `\p{^}`). */
  NK_ERR_EMPTY_CHAR_PROP_NAME = 341,
  /** No property has the name. */
  NK_ERR_INVALID_CHAR_PROP_NAME_IN_PATTERN = 342,
  /** The property cannot be used here. */
  NK_ERR_UNSUPPORTED_CHAR_PROPERTY_IN_PATTERN = 343,

  // Errors related to quantifiers:
  /** The lower number of an interval is larger than the upper one (e.g., `a{2,1}`). */
  NK_ERR_NUMBERS_OUT_OF_ORDER_IN_QUANTIFIER = 350,
  /** A quantifier without an atom before it (e.g., `a|*b`). */
  NK_ERR_NOTHING_TO_REPEAT = 351,
  /** A quantifier on an anchor or a lookaround under `(*strict_assertion_quantifiers)`. */
  NK_ERR_QUANTIFIED_ASSERTION = 352,

  // Errors related to groups:
  /** `)` without a group to close. */
  NK_ERR_UNMATCHED_CLOSE_PARENTHESIS = 360,
  /** A letter that is not an option, after `(?`. */
  NK_ERR_UNDEFINED_GROUP_OPTION = 362,
  /** A group is not closed: the pattern ends in its body or its head. */
  NK_ERR_UNTERMINATED_GROUP = 363,
  /** An option that is not boolean is negated (e.g., `(?-d)`). */
  NK_ERR_NON_BOOLEAN_GROUP_OPTION = 366,
  /** The condition of a conditional group is not a number or a name. */
  NK_ERR_INVALID_CONDITION = 367,
  /** A conditional group has more than two branches. */
  NK_ERR_TOO_MANY_CONDITIONAL_BRANCHES = 368,

  // Errors related to group names and capture numbers, of the groups and of
  // the references to them, which are not told apart:
  /**
   * A name that begins as a number but is not one (e.g., `\k<1x>`), or a
   * number in place of the name of a group (e.g., `(?<1>a)`).
   */
  NK_ERR_INVALID_GROUP_NAME = 370,
  /** No name or number in `<...>` or `'...'`. */
  NK_ERR_EMPTY_GROUP_NAME = 371,
  /** A name or a number in `<...>` or `'...'` is not closed. */
  NK_ERR_UNTERMINATED_GROUP_NAME = 373,
  /** A number that cannot refer to a group (e.g., `\k<0>`). */
  NK_ERR_INVALID_GROUP_NUMBER = 374,
  /** No group has the name or the number. */
  NK_ERR_UNDEFINED_GROUP = 380,
  /** A reference by a number in a pattern with named groups. */
  NK_ERR_NUMBERED_REF_WITH_NAMED_GROUPS = 381,
  /** A call of a name of more than one group. */
  NK_ERR_AMBIGUOUS_SUBEXP_CALL = 382,
  /**
   * Calls that may enter a group again at the same position and in the same
   * direction (e.g., `(a|\g<1>)`).
   */
  NK_ERR_RECURSION_AT_SAME_POSITION = 383,

  // Errors related to look-arounds:
  /** `\K` in a look-around, written in it or reached through a call. */
  NK_ERR_KEEP_IN_LOOKAROUND = 410,

  // Errors related to character classes:
  /** A character class is not closed (e.g., `[]a`). */
  NK_ERR_UNTERMINATED_CHAR_CLASS = 420,
  /** An end of a range is not a character (e.g., `[a-\w]`). */
  NK_ERR_INVALID_CHAR_CLASS_RANGE = 421,
  /** The beginning of a range is larger than its end. */
  NK_ERR_CHAR_CLASS_RANGE_OUT_OF_ORDER = 422,
  /** A character class without an item: `[]` or `[^]` at the end of the pattern. */
  NK_ERR_EMPTY_CHAR_CLASS = 423,
  /** An operand of a character class operator is empty (e.g., `[a&&]`). */
  NK_ERR_EMPTY_CHAR_CLASS_OPERAND = 424,
  /** Different operators of a character class without brackets (e.g., `[a--b&&c]` under `(*class_sets)`). */
  NK_ERR_MIXED_CHAR_CLASS_OPERATORS = 425,
  /**
   * A negated set that has strings. Under `(*class_sets)`, the set closed by
   * the case folding has them (e.g., `[^ß]` under `i`); without it, the set
   * of the characters and the strings written has them, what the case folding
   * adds not counted. It is decided by the meaning of the matching, not by
   * the parser.
   */
  NK_ERR_COMPLEMENT_OF_STRINGS = 426,
  /** A property of strings under `(*string_escapes)` without `(*class_sets)`. */
  NK_ERR_CLASS_SETS_REQUIRED = 427,
  /**
   * Strings without `(*string_escapes)`: a named character sequence, or a
   * property of strings.
   */
  NK_ERR_STRING_ESCAPES_REQUIRED = 428,

  // Errors related to POSIX character classes:
  /** No name between the colons (e.g., `[[::]]`). */
  NK_ERR_EMPTY_POSIX_CHAR_CLASS_NAME = 430,
  /** No POSIX character class has the name. */
  NK_ERR_INVALID_POSIX_CHAR_CLASS_NAME = 431,
  /** A collating element or an equivalence class (e.g., `[[.a.]]`, `[[=a=]]`). */
  NK_ERR_UNSUPPORTED_POSIX_BRACKET = 432,

  // Errors related to switches:
  /** A switch is not closed. */
  NK_ERR_UNTERMINATED_SWITCH = 440,
  /**
   * No switch has the name, or the name of a setting of the implementation is
   * not ASCII letters, digits and `_`.
   */
  NK_ERR_UNDEFINED_SWITCH = 441,
  /** The value of a switch is not one of its values (e.g., `(*class_sets=on)`). */
  NK_ERR_INVALID_SWITCH_VALUE = 442,
  /**
   * A switch is not at the head of the pattern or a group, or a switch of an
   * execution setting is not at the head of the pattern.
   */
  NK_ERR_MISPLACED_SWITCH = 443,
  /** An execution setting is written twice at the head of the pattern. */
  NK_ERR_DUPLICATE_EXECUTION_SETTING = 444,
  /**
   * A switch of the specification is written as a setting of the
   * implementation (e.g., `(**class_sets)`), or the reverse (e.g.,
   * `(*no_backtrack)`).
   */
  NK_ERR_WRONG_SWITCH_FORM = 445,
  /**
   * `(**no_backtrack)` and `(**must_be_memoizable)` are written together, as
   * no backtracking leaves nothing to memoize. The span is the second one.
   */
  NK_ERR_CONFLICTING_EXECUTION_SETTINGS = 446,
  /**
   * `(**no_backtrack)` on a pattern with a construction that needs
   * backtracking (e.g., `(**no_backtrack)(a)\1`). An error of compiling; the
   * span is the whole pattern.
   */
  NK_ERR_BACKTRACKING_REQUIRED = 447,
  /**
   * `(**must_be_memoizable)` on a pattern that the compiler cannot memoize so
   * that `Regexp.linear_time?` is true. An error of compiling; the span is the
   * whole pattern.
   */
  NK_ERR_NOT_MEMOIZABLE = 448,

  // Errors related to the names of characters:
  /** `\N{...}` is not closed. */
  NK_ERR_UNTERMINATED_CHAR_NAME = 450,
  /** No name in the braces (`\N{}`). */
  NK_ERR_EMPTY_CHAR_NAME = 451,
  /** No character has the name. */
  NK_ERR_INVALID_CHAR_NAME_IN_PATTERN = 452,
  /** A character of the name has no code in the charset. */
  NK_ERR_CHAR_NAME_NOT_IN_ENCODING_IN_PATTERN = 453,
  /** The charset has no names of characters. */
  NK_ERR_UNSUPPORTED_CHAR_NAME_IN_PATTERN = 454,

  // Errors related to string disjunctions:
  /** `\q{` is not closed (e.g., `[\q{ab]`, whose `]` is a character of it). */
  NK_ERR_UNTERMINATED_STRING_DISJUNCTION = 460,
  /** An escape of a set in `\q{...}`: a character type, a property, or another `\q{`. */
  NK_ERR_SET_IN_STRING_DISJUNCTION = 461,

  // ============================================================================
  //
  // Limits of the resources exceeded (700..799):
  //
  // ============================================================================

  /** A number of an interval is larger than `max_interval_bound`. */
  NK_ERR_TOO_LARGE_NUMBER_IN_QUANTIFIER = 700,
  /** More than 65535 capture groups. */
  NK_ERR_TOO_MANY_CAPTURE_GROUPS = 701,
  /** A number of a reference is larger than 65535, the most capture groups. */
  NK_ERR_TOO_LARGE_CAPTURE_NUMBER = 702,
  /** The level of a back reference does not fit `int32_t`. */
  NK_ERR_TOO_LARGE_CAPTURE_DEPTH = 703,
  /** Groups and character classes are nested deeper than `max_parse_depth`. */
  NK_ERR_PARSE_DEPTH_LIMIT_EXCEEDED = 704,
  /** An arena would exceed its size limit. */
  NK_ERR_ARENA_SIZE_LIMIT_EXCEEDED = 705,
  /** Parsing would use more stack than `max_parse_stack_size`. */
  NK_ERR_STACK_LIMIT_EXCEEDED = 706,
  /** A matching would make its stacks larger than `max_match_stack_size`. */
  NK_ERR_MATCH_STACK_LIMIT_EXCEEDED = 707,
  /**
   * A matching that keeps all the records of its memo table would make it
   * larger than `max_memo_table_size`.
   */
  NK_ERR_MATCH_MEMO_LIMIT_EXCEEDED = 708,
  /** A matching ran longer than `match_timeout_ns`. */
  NK_ERR_MATCH_TIMEOUT = 709,
  /**
   * The NFA of a pattern with `(**no_backtrack)` would be larger than
   * `max_nfa_size`. An error of compiling; the span is the whole pattern.
   */
  NK_ERR_NFA_SIZE_LIMIT_EXCEEDED = 710,
  /**
   * The program of a pattern would have more than 2^24 of one of the parts
   * that its instructions refer to by their indices. An error of compiling;
   * the span is the whole pattern.
   */
  NK_ERR_PROGRAM_TOO_LARGE = 711,

  // ============================================================================
  //
  // Errors of the input (800..899):
  //
  // ============================================================================

  /** An invalid byte sequence in a string given to an encoding function. */
  NK_ERR_INVALID_BYTE_SEQUENCE = 800,
  /** The encoding does not have the operation in the mode. */
  NK_ERR_UNSUPPORTED_ENCODING = 801,

  // Errors related to character properties:
  /** No property of the kind looked up has the name. */
  NK_ERR_INVALID_CHAR_PROP_NAME = 810,
  /**
   * The function does not answer for the property in the charset of the
   * encoding in the mode, or the number is not a property.
   */
  NK_ERR_UNSUPPORTED_CHAR_PROPERTY = 811,

  // Errors related to the names of characters:
  /** No character or named character sequence has the name. */
  NK_ERR_INVALID_CHAR_NAME = 820,
  /** A character of the name has no code in the charset of the encoding. */
  NK_ERR_CHAR_NAME_NOT_IN_ENCODING = 821,
} nk_error_t;

/** Enumeration of the categories of the errors. */
typedef enum {
  /** `NK_SUCCESS` (0). */
  NK_ERROR_CATEGORY_SUCCESS = 0,
  /** 1..99: no memory, data not available, or the host stopped the operation. */
  NK_ERROR_CATEGORY_RESOURCE,
  /** 100..199: a bug of Naraku. */
  NK_ERROR_CATEGORY_INTERNAL,
  /** 200..299: a misuse of the API by the caller. */
  NK_ERROR_CATEGORY_API_MISUSE,
  /** 300..699: an error of the pattern. */
  NK_ERROR_CATEGORY_PATTERN,
  /** 700..799: a limit of the resources is exceeded. */
  NK_ERROR_CATEGORY_LIMIT,
  /** 800..899: an error of the input: a string given to an encoding function, or a subject. */
  NK_ERROR_CATEGORY_INPUT,
} nk_error_category_t;

/** Returns the category of the error `err`. */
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

/** Type representing a warning code. */
typedef enum nk_warning {
  /** An escape of an ASCII letter or digit that has no meaning, read as the letter itself. */
  NK_WARN_UNKNOWN_ESCAPE,
  /** `]` outside a character class, read as itself. */
  NK_WARN_LITERAL_RIGHT_BRACKET_OUTSIDE_CHAR_CLASS,
  /** `-` between the items of a character class, not of a range, read as itself (e.g., `[a-b-c]`). */
  NK_WARN_LITERAL_HYPHEN_IN_CHAR_CLASS,
  /** `]` just after `[` or `[^`, read as itself. */
  NK_WARN_LITERAL_RIGHT_BRACKET_IN_CHAR_CLASS,
  /** `-` at the beginning of a character class as the beginning of a range (e.g., `[--/]`). */
  NK_WARN_LITERAL_HYPHEN_AT_BEGINNING_OF_CHAR_CLASS,
  /** `-` at the end of a character class as the end of a range (e.g., `[!--]`). */
  NK_WARN_LITERAL_HYPHEN_AT_END_OF_CHAR_CLASS,
  /** `-` again after `-` in the options of a group (e.g., `(?i--m)`). */
  NK_WARN_REDUNDANT_GROUP_OPTION_MINUS,
  /** A redundant quantifier on a quantifier, maybe in non-capturing groups (e.g., `(?:a+)?` as `a*`). */
  NK_WARN_REDUNDANT_NESTED_QUANTIFIER,
  /** A setting of the implementation at the head of the pattern that Naraku does not know, ignored. */
  NK_WARN_UNKNOWN_IMPLEMENTATION_SETTING,
} nk_warning_t;

// ==========================================================================
//
// src/error.c
//
// ==========================================================================

/** Returns the message of the error `err`. */
NARAKU_EXPORTED_FUNCTION
const uint8_t* nk_error_message(nk_error_t err);

/** Returns the message of the warning `warning`. */
NARAKU_EXPORTED_FUNCTION
const uint8_t* nk_warning_message(nk_warning_t warning);

#ifdef __cplusplus
}
#endif

#endif  // NARAKU_ERROR_H
