/**
 * The messages of the errors: `nk_prism_error_message` gives the same message
 * as `nk_error_message` for every error that the parsers return (the errors of
 * the resources, the internal errors, the errors of the pattern and the
 * exceeded limits), and the message of a bug for the others (the errors of the
 * caller and of the input). Every error has a message of its own, not that of
 * an unknown error.
 */

#include "test_support.h"

#include <naraku/error.h>
#include <naraku_prism.h>

#include <stdbool.h>
#include <string.h>

// Codes up to this one are tried; the errors are below 900.
#define MAX_TRIED_CODE 1000

static bool same_message(const uint8_t* a, const uint8_t* b) {
  if (a == NULL || b == NULL) {
    return a == b;
  }
  return strcmp((const char*)a, (const char*)b) == 0;
}

static bool returned_by_parsers(nk_error_t err) {
  switch (nk_error_category(err)) {
    case NK_ERROR_CATEGORY_RESOURCE:
    case NK_ERROR_CATEGORY_INTERNAL:
    case NK_ERROR_CATEGORY_PATTERN:
    case NK_ERROR_CATEGORY_LIMIT:
      return true;
    default:
      return false;
  }
}

static void test_prism_messages(const void* arg) {
  (void)arg;
  const uint8_t* unknown = nk_error_message((nk_error_t)MAX_TRIED_CODE);
  CHECK(nk_error_message(NK_SUCCESS) == NULL, "no message for NK_SUCCESS");
  CHECK(nk_prism_error_message(NK_SUCCESS) == NULL, "no message for NK_SUCCESS");
  size_t errors = 0;
  for (int code = 1; code < MAX_TRIED_CODE; code++) {
    nk_error_t err = (nk_error_t)code;
    const uint8_t* message = nk_error_message(err);
    if (same_message(message, unknown)) {
      continue;  // not an error
    }
    errors++;
    const uint8_t* prism_message = nk_prism_error_message(err);
    if (returned_by_parsers(err)) {
      CHECK(same_message(prism_message, message), "error %d: \"%s\" for prism, \"%s\"", code, prism_message, message);
    } else {
      CHECK(same_message(prism_message, unknown), "error %d: \"%s\" for prism", code, prism_message);
    }
  }
  CHECK(errors > 0, "no errors found");
}

void error_messages_register(test_add_fn_t add) {
  add("error_messages/prism", test_prism_messages, NULL);
}
