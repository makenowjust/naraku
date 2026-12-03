// The buffers of the bytes of the names and the literals (`nk_pbuf_t`), and
// the encoding of a code by the scheme, shared by the lexer, the parser and
// the light parser.

#include <naraku_syntax.h>
#include <internal/naraku_arena_internal.h>
#include <internal/naraku_syntax_internal.h>

#include <string.h>  // for memcpy

nk_error_t ink_pbuf_append(nk_arena_t* arena, nk_pbuf_t* buf1, const nk_pbuf_t* buf2) {
  // Special case: if both buffers are views and they are contiguous, we can
  // create a new view that spans both buffers without copying.
  if (buf1->type == NK_PBUF_VIEW && buf2->type == NK_PBUF_VIEW && buf1->bytes_end == buf2->bytes) {
    buf1->bytes_end = buf2->bytes_end;
    return NK_SUCCESS;
  }

  size_t len1 = (size_t)(buf1->bytes_end - buf1->bytes);
  size_t len2 = (size_t)(buf2->bytes_end - buf2->bytes);
  size_t new_len = len1 + len2;

  if (buf1->type == NK_PBUF_OWNED && buf1->cap >= new_len) {
    // If `buf1` is already an owned buffer with enough capacity, we can append
    // `buf2` to it without reallocating.
    memcpy((uint8_t*)buf1->bytes + len1, buf2->bytes, len2);
    buf1->bytes_end = buf1->bytes + new_len;
    return NK_SUCCESS;
  }

  // Otherwise, we need a larger owned buffer in the arena.
  size_t new_cap = 8;
  while (new_cap < new_len) {
    new_cap *= 2;
  }

  void* new_bytes;
  nk_error_t err;
  if (buf1->type == NK_PBUF_OWNED) {
    new_bytes = (void*)buf1->bytes;
    err = ink_arena_grow(arena, &new_bytes, buf1->cap, new_cap);
  } else {
    err = ink_arena_alloc(arena, new_cap, &new_bytes);
    if (err == NK_SUCCESS && len1 > 0) {
      memcpy(new_bytes, buf1->bytes, len1);
    }
  }
  if (err != NK_SUCCESS) {
    return err;
  }

  memcpy((uint8_t*)new_bytes + len1, buf2->bytes, len2);

  buf1->type = NK_PBUF_OWNED;
  buf1->cap = new_cap;
  buf1->bytes = (const uint8_t*)new_bytes;
  buf1->bytes_end = buf1->bytes + new_len;

  return NK_SUCCESS;
}

static nk_error_t encode_status_to_error(uint8_t status) {
  switch (status) {
    case NK_ENCODE_OK:
      return NK_SUCCESS;
    case NK_ENCODE_OUT_OF_RANGE:
      return NK_ERR_CODE_POINT_OUT_OF_RANGE;
    case NK_ENCODE_INVALID_CODE:
      return NK_ERR_INVALID_CODE_POINT;
    default:
      return NK_ERR_INTERNAL_ERROR;
  }
}

nk_error_t ink_encode_code_check(nk_scheme_t scheme, uint32_t code) {
  return encode_status_to_error(nk_scheme_encode(scheme, code, NULL, 0).status);
}

nk_error_t ink_encode_code(nk_scheme_t scheme, uint32_t code, uint8_t* buf, size_t cap, size_t* out_len) {
  nk_encode_t r = nk_scheme_encode(scheme, code, buf, cap);
  *out_len = r.len;
  return encode_status_to_error(r.status);
}

nk_error_t ink_pbuf_append_code(nk_arena_t* arena, nk_pbuf_t* buf, nk_scheme_t scheme, uint32_t code) {
  uint8_t mbc_bytes[NK_SCHEME_MAX_CHAR_LEN];
  size_t mbc_width;
  nk_error_t err = ink_encode_code(scheme, code, mbc_bytes, sizeof(mbc_bytes), &mbc_width);
  if (err != NK_SUCCESS) {
    return err;
  }

  nk_pbuf_t mbc_pbuf = {.type = NK_PBUF_VIEW, .bytes = mbc_bytes, .bytes_end = mbc_bytes + mbc_width};
  return ink_pbuf_append(arena, buf, &mbc_pbuf);
}
