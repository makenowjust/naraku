/**
 * @file case_file.h
 *
 * The files of expected values (`test/cases/<topic>.txt`): one claim per line.
 *
 *     # A comment, to the end of the line (outside a quoted text).
 *     group NAME = ITEM ITEM ...          # a list, used as `@NAME`
 *     OPERATION ARGUMENT ... [KEY=VALUE ...] => RESULT ... [KEY=VALUE ...]
 *
 * The tokens are separated by spaces. A token is:
 *
 * - a word or a name (`UTF-8`, `upcase`, `Hiragana`, `true`);
 * - a hexadecimal number, read by the operation as a code (`3042`), a byte
 *   (`E3`), bytes (`e38182`; `-` is no bytes), or a sequence of codes joined
 *   with `+` (`73+73`);
 * - a quoted text (`'aß'`), the bytes of the UTF-8 text (`\'` and `\\` are the
 *   quote and the backslash), only for UTF-8 and for ASCII in an
 *   ASCII-compatible encoding; quoted texts and hexadecimal bytes may be
 *   joined (`'abc'e381'z'`);
 * - a list `a,b,c` of items, or a range `80..FF` of hexadecimal numbers (both
 *   ends included), or a group `@NAME`: the claim is made for every item (for
 *   every combination when several arguments are lists);
 * - an option `KEY=VALUE` before `=>` (e.g. `mode=consistent`), whose value may
 *   be a list too; after `=>`, a result with a name (e.g. `read=1`).
 *
 * The results before the named ones are compared as a whole; `*` skips them
 * (only the named results are compared). An operation may give several values
 * (e.g. the heads of all the positions).
 *
 * The runner checks every claim, or with `--emit` prints every claim (each
 * combination on its own line) with the results that Naraku gives, in the same
 * form: the output can be compared with another implementation.
 */

#ifndef NARAKU_TEST_CASE_FILE_H
#define NARAKU_TEST_CASE_FILE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include <naraku_encoding.h>

/** The type of a result, for comparing it with the expected token. */
typedef enum {
  CASE_RESULT_CODE,   // a hexadecimal number
  CASE_RESULT_BYTES,  // bytes, as hexadecimal (`-` for none)
  CASE_RESULT_INT,    // a decimal number
  CASE_RESULT_WORD,   // a word (compared without case)
} case_result_type_t;

#define CASE_MAX_ARGS 8
#define CASE_MAX_RESULTS 256
#define CASE_MAX_OPTIONS 8

typedef struct {
  const char* key;  // NULL for a result without a name
  case_result_type_t type;
  char* value;  // canonical form
} case_result_t;

/** A claim with single values (one combination of the lists), for an operation. */
typedef struct {
  const char* where;  // "file:line"
  const char* op;
  size_t arg_count;
  const char* args[CASE_MAX_ARGS];
  size_t option_count;
  const char* option_keys[CASE_MAX_OPTIONS];
  const char* option_values[CASE_MAX_OPTIONS];

  // Results given by the operation.
  size_t result_count;
  case_result_t results[CASE_MAX_RESULTS];
  bool failed;  // the claim cannot be evaluated (a mistake in the file)

  // The named results checked when the file does not name them.
  size_t default_count;
  const char* default_keys[CASE_MAX_OPTIONS];
  char default_values[CASE_MAX_OPTIONS][32];

  // Allocations to free after the claim.
  void* allocations[16];
  size_t allocation_count;
} case_call_t;

typedef void (*case_op_fn_t)(case_call_t* call);

typedef struct {
  const char* name;
  size_t min_args;
  size_t max_args;
  case_op_fn_t fn;
  /** The option keys accepted, separated by spaces. */
  const char* options;
} case_op_t;

/** The operations of the encodings (case_ops_encoding.c). */
extern const case_op_t case_encoding_ops[];
extern const size_t case_encoding_op_count;

// ---------------------------------------------------------------------------
// For the operations
// ---------------------------------------------------------------------------

/** Reports a mistake in the file (not a failure of Naraku) and marks the claim failed. */
void case_bad_input(case_call_t* call, const char* fmt, ...)
#if defined(__GNUC__) || defined(__clang__)
  __attribute__((format(printf, 2, 3)))
#endif
  ;

/** The value of the option `key`, or `fallback`. */
const char* case_option(const case_call_t* call, const char* key, const char* fallback);

/** The encoding named by `name` (a name of `test_encodings`, or `linear-test`). */
const nk_encoding_t* case_encoding(case_call_t* call, const char* name);

/** The scheme of the encoding named by `name`, or the scheme `scheme:NAME`. */
bool case_scheme_of(case_call_t* call, const char* name, nk_scheme_t* out);

/** The scheme named by `name` (e.g. `utf_8`). */
bool case_scheme(case_call_t* call, const char* name, nk_scheme_t* out);

/** A hexadecimal number. */
bool case_hex(case_call_t* call, const char* token, uint32_t* out);

/** A decimal number. */
bool case_int(case_call_t* call, const char* token, uint64_t* out);

/** `true` or `false`. */
bool case_bool(case_call_t* call, const char* token, bool* out);

/** A sequence of codes joined with `+` (`73+73`; `-` for none) into `out` (at most `cap`). */
bool case_codes(case_call_t* call, const char* token, uint32_t* out, size_t cap, size_t* out_len);

/**
 * Bytes (hexadecimal, a quoted text, or `-`), in an allocation of their exact
 * size that is freed after the claim.
 */
uint8_t* case_bytes(case_call_t* call, const char* token, size_t* out_len);

void case_result_code(case_call_t* call, const char* key, uint32_t code);
void case_result_bytes(case_call_t* call, const char* key, const uint8_t* p, size_t n);
void case_result_int(case_call_t* call, const char* key, uint64_t n);
void case_result_word(case_call_t* call, const char* key, const char* word);
void case_result_bool(case_call_t* call, const char* key, bool b);
/** No value (`-`) as the positional result. */
void case_result_none(case_call_t* call);

/**
 * The value expected of the named result `key` when the file does not name it
 * (e.g. the whole input is read, or a second function agrees).
 */
void case_expect_by_default(case_call_t* call, const char* key, const char* value);

// ---------------------------------------------------------------------------
// For the runner
// ---------------------------------------------------------------------------

/** The directory of the case files (`test/cases` by default). */
void case_set_directory(const char* dir);

/** Prints the claims with the results of Naraku instead of checking them. */
void case_set_emit(bool emit);

/** The numbers of the claims and of the compared values checked so far. */
void case_counts(size_t* claims, size_t* checks);

#endif  // NARAKU_TEST_CASE_FILE_H
