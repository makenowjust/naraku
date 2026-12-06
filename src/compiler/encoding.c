// The functions of the encoding that the translated parts of the compiler call
// (`Naraku::Encoding` and `Naraku::CaseFold` of kikyo/lib/kikyo/prelude.rbs):
// the values of the C API as the enums, the scheme, the characters of bytes and
// the bytes of a code, the case folding of naraku/encoding.h, and the lookups
// of the names of a pattern of naraku/internal/syntax.h, with the results in
// arrays in the arena of the compiler, as the methods of the Ruby give them.

#include <naraku/internal/compiler.h>
#include <naraku/internal/syntax.h>
#include <naraku/unfold_limit.h>

#include <stdint.h>  // for SIZE_MAX
#include <string.h>  // for memcpy

// Makes an array of the `len` codes at `codes`.
static nk_error_t
codes_array(ink_compiler_t* compiler, const uint32_t* codes, size_t len, ink_u32_array_t** out_array) {
  nk_error_t err = ink_u32_array_new(compiler, out_array);
  if (err != NK_SUCCESS || len == 0) {
    return err;
  }
  void* items = NULL;
  err = ink_compiler_grow(compiler, &items, &(*out_array)->cap, len, sizeof(uint32_t));
  if (err != NK_SUCCESS) {
    return err;
  }
  memcpy(items, codes, len * sizeof(uint32_t));
  (*out_array)->items = items;
  (*out_array)->len = len;
  return NK_SUCCESS;
}

nk_case_fold_t ink_case_fold_from_ext_values(uint32_t kind, uint32_t locale) {
  return (nk_case_fold_t){.kind = (nk_case_fold_kind_t)kind, .locale = (nk_case_fold_locale_t)locale};
}

ink_case_fold_ext_t ink_case_fold_to_ext_values(nk_case_fold_t self) {
  return (ink_case_fold_ext_t){.kind = (uint32_t)self.kind, .locale = (uint32_t)self.locale};
}

nk_charset_mode_t ink_encoding_charset_mode(uint32_t value) {
  return (nk_charset_mode_t)value;
}

uint32_t ink_encoding_charset_mode_value(nk_charset_mode_t mode) {
  return (uint32_t)mode;
}

nk_scheme_t ink_encoding_scheme(const nk_encoding_t* self) {
  return self->scheme;
}

bool ink_encoding_ascii_compatible(const nk_encoding_t* self) {
  return (nk_scheme_info(self->scheme)->flags & NK_SCHEME_FLAG_ASCII_COMPATIBLE) != 0;
}

bool ink_encoding_unicode(const nk_encoding_t* self) {
  return (nk_scheme_info(self->scheme)->flags & NK_SCHEME_FLAG_UNICODE_CODES) != 0;
}

size_t ink_encoding_min_len(const nk_encoding_t* self) {
  return nk_scheme_info(self->scheme)->min_len;
}

size_t ink_encoding_max_len(const nk_encoding_t* self) {
  return nk_scheme_info(self->scheme)->max_len;
}

nk_char_t ink_encoding_next_char(const nk_encoding_t* self, ink_u8_array_t* bytes, size_t offset) {
  // The bytes from `offset` are not empty, as `nk_scheme_next` reads them.
  INK_ASSERT(offset < bytes->len);
  return nk_scheme_next(self->scheme, bytes->items + offset, bytes->len - offset);
}

// The status of the encoding of a code and its bytes
// (`Naraku::Encoding::EncodeResult`), in the arena.
struct ink_encoding_encode_result {
  nk_encode_status_t status;
  ink_u8_array_t* bytes;
};

nk_encode_status_t ink_encoding_encode_result_status(const ink_encoding_encode_result_t* self) {
  return self->status;
}

ink_u8_array_t* ink_encoding_encode_result_bytes(const ink_encoding_encode_result_t* self) {
  return self->bytes;
}

nk_error_t ink_encoding_encode_with_status(
  ink_compiler_t* compiler,
  const nk_encoding_t* self,
  uint32_t code,
  const ink_encoding_encode_result_t** out_result
) {
  // No bytes where the code is not encoded, as `nk_scheme_encode` writes.
  uint8_t buf[NK_SCHEME_MAX_CHAR_LEN];
  nk_encode_t encoded = nk_scheme_encode(self->scheme, code, buf, sizeof(buf));
  void* room;
  nk_error_t err = ink_compiler_alloc(compiler, sizeof(ink_encoding_encode_result_t), &room);
  if (err != NK_SUCCESS) {
    return err;
  }
  ink_encoding_encode_result_t* result = room;
  result->status = (nk_encode_status_t)encoded.status;
  err = ink_u8_array_new(compiler, &result->bytes);
  if (err != NK_SUCCESS) {
    return err;
  }
  for (size_t i = 0; i < encoded.written; i++) {
    err = ink_u8_array_push(compiler, result->bytes, buf[i]);
    if (err != NK_SUCCESS) {
      return err;
    }
  }
  *out_result = result;
  return NK_SUCCESS;
}

nk_error_t ink_encoding_fold(
  ink_compiler_t* compiler,
  const nk_encoding_t* self,
  uint32_t code,
  nk_case_fold_t case_fold,
  nk_charset_mode_t mode,
  ink_u32_array_t** out_result
) {
  // No codes for an invalid case folding, as `nk_encoding_fold` gives.
  uint32_t folded[NK_MAX_FOLD_LEN];
  size_t len = nk_encoding_fold(self, mode, case_fold, code, folded);
  return codes_array(compiler, folded, len, out_result);
}

nk_error_t ink_encoding_unfold(
  ink_compiler_t* compiler,
  const nk_encoding_t* self,
  ink_u32_array_t* codes,
  nk_case_fold_t case_fold,
  nk_charset_mode_t mode,
  bool exact,
  ink_encoding_unfold_item_array_t** out_result
) {
  if (codes->len < 1 || codes->len > NK_MAX_FOLD_LEN) {
    return NK_ERR_INTERNAL_ERROR;
  }

  // The items fit in NK_MAX_UNFOLD_ITEMS; with more (another charset), the
  // total that unfold returns gives the room to ask again, in the arena.
  size_t (*unfold)(
    const nk_encoding_t*,
    nk_charset_mode_t,
    nk_case_fold_t,
    const uint32_t*,
    size_t,
    nk_unfold_item_t*,
    size_t
  ) = exact ? nk_encoding_unfold_exact : nk_encoding_unfold;
  nk_unfold_item_t buf[NK_MAX_UNFOLD_ITEMS];
  nk_unfold_item_t* items = buf;
  size_t count = unfold(self, mode, case_fold, codes->items, codes->len, items, NK_MAX_UNFOLD_ITEMS);
  if (count > NK_MAX_UNFOLD_ITEMS) {
    if (count > SIZE_MAX / sizeof(nk_unfold_item_t)) {
      return NK_ERR_MEMORY_ALLOCATION_FAILED;
    }
    void* room;
    nk_error_t err = ink_compiler_alloc(compiler, count * sizeof(nk_unfold_item_t), &room);
    if (err != NK_SUCCESS) {
      return err;
    }
    items = room;
    count = unfold(self, mode, case_fold, codes->items, codes->len, items, count);
  }

  nk_error_t err = ink_encoding_unfold_item_array_new(compiler, out_result);
  if (err != NK_SUCCESS) {
    return err;
  }
  for (size_t i = 0; i < count; i++) {
    err = ink_encoding_unfold_item_array_push(compiler, *out_result, items[i]);
    if (err != NK_SUCCESS) {
      return err;
    }
  }
  return NK_SUCCESS;
}

// A class of case folding (`Naraku::Encoding::FoldClass`), in the arena.
struct ink_encoding_fold_class {
  ink_u32_array_t* folded;
  ink_u32_array_t* codes;
};

ink_u32_array_t* ink_encoding_fold_class_folded(const ink_encoding_fold_class_t* self) {
  return self->folded;
}

ink_u32_array_t* ink_encoding_fold_class_codes(const ink_encoding_fold_class_t* self) {
  return self->codes;
}

nk_error_t ink_encoding_fold_classes(
  ink_compiler_t* compiler,
  const nk_encoding_t* self,
  nk_case_fold_t case_fold,
  nk_charset_mode_t mode,
  ink_encoding_fold_class_array_t** out_result
) {
  if (!nk_case_fold_valid(case_fold)) {
    return NK_ERR_INVALID_CASE_FOLD;
  }

  // The classes are written to a room in the arena (as large as the arrays
  // made of them), and read from it.
  size_t size = nk_encoding_fold_classes(self, mode, case_fold, NULL, 0);
  if (size > SIZE_MAX / sizeof(uint32_t)) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  void* room = NULL;
  nk_error_t err = NK_SUCCESS;
  if (size > 0) {
    err = ink_compiler_alloc(compiler, size * sizeof(uint32_t), &room);
    if (err != NK_SUCCESS) {
      return err;
    }
    nk_encoding_fold_classes(self, mode, case_fold, room, size);
  }

  err = ink_encoding_fold_class_array_new(compiler, out_result);
  if (err != NK_SUCCESS) {
    return err;
  }
  const uint32_t* data = room;
  for (size_t i = 0; i < size;) {
    void* fold_class_room;
    err = ink_compiler_alloc(compiler, sizeof(ink_encoding_fold_class_t), &fold_class_room);
    if (err != NK_SUCCESS) {
      return err;
    }
    ink_encoding_fold_class_t* fold_class = fold_class_room;
    err = codes_array(compiler, &data[i + 1], data[i], &fold_class->folded);
    if (err != NK_SUCCESS) {
      return err;
    }
    i += 1 + (size_t)data[i];
    err = codes_array(compiler, &data[i + 1], data[i], &fold_class->codes);
    if (err != NK_SUCCESS) {
      return err;
    }
    i += 1 + (size_t)data[i];
    err = ink_encoding_fold_class_array_push(compiler, *out_result, fold_class);
    if (err != NK_SUCCESS) {
      return err;
    }
  }
  return NK_SUCCESS;
}

nk_error_t ink_encoding_prop_ranges(
  ink_compiler_t* compiler,
  const nk_encoding_t* self,
  uint32_t prop,
  nk_charset_mode_t mode,
  ink_code_range_array_t** out_result
) {
  // The ranges (derived for a property that the charset derives) in a cache
  // of the call, as the Ruby has them, copied to the arena.
  nk_prop_cache_t* cache = nk_prop_cache_new();
  if (cache == NULL) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  nk_ranges_t ranges = {0, NULL};
  nk_error_t err = nk_encoding_prop_ranges_cached(self, mode, prop, cache, &ranges);
  if (err == NK_SUCCESS) {
    err = ink_code_range_array_new(compiler, out_result);
  }
  for (size_t i = 0; err == NK_SUCCESS && i < ranges.len; i++) {
    ink_code_range_t range = {.first = ranges.intervals[i * 2], .last = ranges.intervals[(i * 2) + 1]};
    err = ink_code_range_array_push(compiler, *out_result, range);
  }
  nk_prop_cache_free(cache);
  return err;
}

nk_error_t ink_encoding_string_prop_strings(
  ink_compiler_t* compiler,
  const nk_encoding_t* self,
  uint32_t prop,
  nk_charset_mode_t mode,
  ink_u32_array_array_t** out_result
) {
  // The strings (built for a property that the charset builds) in a cache of
  // the call, as the Ruby has them, copied to the arena.
  nk_prop_cache_t* cache = nk_prop_cache_new();
  if (cache == NULL) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  nk_strings_t strings = {0, 0, NULL};
  nk_error_t err = nk_encoding_string_prop_strings_cached(self, mode, prop, cache, &strings);
  if (err == NK_SUCCESS) {
    err = ink_u32_array_array_new(compiler, out_result);
  }
  for (size_t i = 0; err == NK_SUCCESS && i < strings.size; i += 1 + strings.data[i]) {
    ink_u32_array_t* codes = NULL;
    err = ink_u32_array_new(compiler, &codes);
    for (size_t j = 0; err == NK_SUCCESS && j < strings.data[i]; j++) {
      err = ink_u32_array_push(compiler, codes, strings.data[i + 1 + j]);
    }
    if (err == NK_SUCCESS) {
      err = ink_u32_array_array_push(compiler, *out_result, codes);
    }
  }
  nk_prop_cache_free(cache);
  return err;
}

// The bytes of `name` as a buffer of the parser.
static nk_pbuf_t name_buf_of(const ink_u8_array_t* name) {
  // An empty array may have no items (`NULL`, which no offset is added to).
  const uint8_t* bytes = name->items;
  nk_pbuf_t name_buf = {.type = NK_PBUF_VIEW, .bytes = bytes, .bytes_end = name->len > 0 ? bytes + name->len : bytes};
  return name_buf;
}

nk_error_t ink_encoding_lookup_prop_name(
  ink_compiler_t* compiler,
  const nk_encoding_t* self,
  ink_u8_array_t* name,
  nk_charset_mode_t mode,
  bool class_sets,
  bool string_escapes,
  ink_encoding_prop_name_t* out_result
) {
  (void)compiler;
  nk_pbuf_t name_buf = name_buf_of(name);
  nk_prop_name_t prop;
  nk_error_t err = ink_lookup_prop_name(self, mode, class_sets, string_escapes, &name_buf, &prop);
  if (err != NK_SUCCESS) {
    return err;
  }
  out_result->kind = prop.kind;
  out_result->number = prop.kind == NK_PROP_NAME_CHAR ? prop.char_prop : prop.string_prop;
  return NK_SUCCESS;
}

nk_error_t ink_encoding_lookup_char_name(
  ink_compiler_t* compiler,
  const nk_encoding_t* self,
  ink_u8_array_t* name,
  nk_charset_mode_t mode,
  bool string_escapes,
  ink_encoding_char_name_t* out_result
) {
  nk_pbuf_t name_buf = name_buf_of(name);
  nk_char_name_t char_name;
  nk_error_t err = ink_lookup_char_name(self, mode, string_escapes, &name_buf, &char_name);
  if (err != NK_SUCCESS) {
    return err;
  }
  out_result->kind = char_name.kind;
  return codes_array(compiler, &char_name.string[1], char_name.string[0], &out_result->codes);
}
