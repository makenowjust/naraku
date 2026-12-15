#include "naraku_ext.h"

#include <naraku/internal/encoding_cache.h>
#include <naraku/internal/charset.h>
#include <naraku/internal/compiler_runtime.h>

static size_t bits_words(VALUE bits, uint64_t* words, size_t capacity) {
  rb_integer_pack(
    bits,
    words,
    capacity,
    sizeof(uint64_t),
    0,
    INTEGER_PACK_LSWORD_FIRST | INTEGER_PACK_NATIVE_BYTE_ORDER
  );
  return capacity;
}

#include "internal_bindings.h"

void Init_naraku_internal(void) {
  register_internal_bindings();
}
