#include "naraku_ext.h"

#include <naraku/internal/encoding_cache.h>
#include <naraku/internal/charset.h>
#include <naraku/internal/compiler_runtime.h>

#define PEEK_TABLE_WORDS ((INK_PEEK_TABLE_LEN + 63) / 64)

static void bits_words(VALUE bits, uint64_t* words) {
  rb_integer_pack(
    bits,
    words,
    PEEK_TABLE_WORDS,
    sizeof(uint64_t),
    0,
    INTEGER_PACK_LSWORD_FIRST | INTEGER_PACK_NATIVE_BYTE_ORDER
  );
}

static VALUE c_internal_peek_table(VALUE self, VALUE first, VALUE rest) {
  uint64_t first_words[PEEK_TABLE_WORDS];
  uint64_t rest_words[PEEK_TABLE_WORDS];
  bits_words(first, first_words);
  bits_words(rest, rest_words);
  uint8_t table[INK_PEEK_TABLE_LEN];
  size_t len = ink_peek_table(first_words, PEEK_TABLE_WORDS, rest_words, PEEK_TABLE_WORDS, table);
  return rb_str_new((const char*)table, (long)len);
}

#include "internal_bindings.h"

void Init_naraku_internal(void) {
  register_internal_bindings();
}
