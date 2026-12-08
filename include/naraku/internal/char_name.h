/**
 * @file naraku/internal/char_name.h
 */

#ifndef NARAKU_INTERNAL_CHAR_NAME_H
#define NARAKU_INTERNAL_CHAR_NAME_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/** The zeros that `ink_char_name_key` writes after a key. */
#define INK_CHAR_NAME_KEY_PADDING 8

static inline bool ink_char_name_is_alnum(uint8_t c) {
  return (c >= '0' && c <= '9') || (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z');
}

static inline uint8_t ink_char_name_to_lower(uint8_t c) {
  return (uint8_t)(c >= 'A' && c <= 'Z' ? c + ('a' - 'A') : c);
}

/**
 * The key of a name by the loose matching of UAX44-LM2 into `key` of `cap`
 * bytes; false for a name of other characters or a key too long.
 */
bool ink_char_name_key(const uint8_t* name, size_t n, uint8_t* key, size_t cap, size_t* out_len);

/** The character of ASCII whose name or alias has the key `key`. */
bool ink_char_name_ascii_code(const uint8_t* key, size_t len, uint32_t* out_code);

/** Whether the name `name` names a character of ASCII. */
bool ink_char_name_in_ascii(const uint8_t* name, size_t n);

#endif  // NARAKU_INTERNAL_CHAR_NAME_H
