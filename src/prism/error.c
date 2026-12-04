#include <naraku_prism.h>

#include <internal/naraku_error_messages_internal.h>

#include <stddef.h>

// The case of a message in a `switch`.
#define MESSAGE_CASE(code, message) \
  case code:                        \
    return (const uint8_t*)(message);

const uint8_t* nk_prism_error_message(nk_error_t err) {
  switch (err) {
    case NK_SUCCESS:
      return NULL;
    INK_PARSER_ERROR_MESSAGES(MESSAGE_CASE)
    default:
      break;
  }

  return (const uint8_t*)"BUG: unknown error";
}
