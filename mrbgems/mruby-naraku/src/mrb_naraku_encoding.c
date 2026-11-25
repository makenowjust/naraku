#include <string.h>

#include <mruby.h>
#include <mruby/array.h>
#include <mruby/class.h>
#include <mruby/data.h>
#include <mruby/presym.h>
#include <mruby/range.h>
#include <mruby/string.h>
#include <mruby/value.h>
#include <mruby/variable.h>

#include "mrb_naraku.h"

// ============================================================================
//
// `Naraku::Encoding` and `Naraku::Encoding::HeadCache` classes:
//
// The binding is thin: the Ruby side (`mrblib/naraku/encoding.rb`) converts
// symbols to the C values.
//
// ============================================================================

static void mrb_naraku_encoding_free(mrb_state* mrb, void* ptr) {
}
struct mrb_data_type mrb_naraku_encoding_type = {"Encoding", mrb_naraku_encoding_free};

typedef struct {
  nk_head_cache_t cache;
  uint8_t* bytes;
  size_t len;
} mrb_naraku_head_cache_t;

static void mrb_naraku_encoding_head_cache_free(mrb_state* mrb, void* ptr) {
  mrb_naraku_head_cache_t* data = (mrb_naraku_head_cache_t*)ptr;
  mrb_free(mrb, data->cache.bits);
  mrb_free(mrb, data->bytes);
  mrb_free(mrb, data);
}
struct mrb_data_type mrb_naraku_encoding_head_cache_type = {"HeadCache", mrb_naraku_encoding_head_cache_free};

static const nk_encoding_t* get_enc(mrb_state* mrb, mrb_value self) {
  return (const nk_encoding_t*)mrb_data_get_ptr(mrb, self, &mrb_naraku_encoding_type);
}

static void raise_naraku_error(mrb_state* mrb, nk_error_t err) {
  struct RClass* naraku_module = mrb_module_get(mrb, "Naraku");
  struct RClass* error_class = mrb_class_get_under(mrb, naraku_module, "Error");
  mrb_raise(mrb, error_class, (const char*)nk_error_message(err));
}

static mrb_value ranges_to_array(mrb_state* mrb, const nk_ranges_t* ranges) {
  mrb_value ary = mrb_ary_new_capa(mrb, (mrb_int)ranges->len);
  for (size_t i = 0; i < ranges->len; i++) {
    mrb_value range =
      mrb_range_new(mrb, mrb_fixnum_value(ranges->intervals[i * 2]), mrb_fixnum_value(ranges->intervals[i * 2 + 1]), 0);
    mrb_ary_push(mrb, ary, range);
  }
  return ary;
}

// ----------------------------------------------------------------------------
// Class methods
// ----------------------------------------------------------------------------

static mrb_value mrb_naraku_encoding_prop_lookup(mrb_state* mrb, mrb_value self) {
  char* name;
  mrb_int len;
  mrb_get_args(mrb, "s", &name, &len);

  nk_cprop_t cprop;
  nk_error_t err = nk_prop_lookup((const uint8_t*)name, (size_t)len, &cprop);
  if (err != NK_SUCCESS) {
    raise_naraku_error(mrb, err);
  }
  return mrb_fixnum_value((mrb_int)cprop);
}

static mrb_value mrb_naraku_encoding_scheme_info(mrb_state* mrb, mrb_value self) {
  mrb_int scheme;
  mrb_get_args(mrb, "i", &scheme);
  if (scheme < 0 || scheme >= NK_SCHEME_COUNT) {
    mrb_raise(mrb, E_ARGUMENT_ERROR, "invalid scheme");
  }

  const nk_scheme_info_t* info = nk_scheme_info((nk_scheme_t)scheme);
  mrb_value values[4] = {
    mrb_fixnum_value(info->min_len),
    mrb_fixnum_value(info->max_len),
    mrb_fixnum_value(info->single_byte_below),
    mrb_fixnum_value((mrb_int)info->flags),
  };
  return mrb_ary_new_from_values(mrb, 4, values);
}

// ----------------------------------------------------------------------------
// Scheme operations
// ----------------------------------------------------------------------------

static mrb_value mrb_naraku_encoding_scheme(mrb_state* mrb, mrb_value self) {
  return mrb_fixnum_value((mrb_int)get_enc(mrb, self)->scheme);
}

// Returns `[status, len, code, missing]`.
static mrb_value mrb_naraku_encoding_next_char(mrb_state* mrb, mrb_value self) {
  const nk_encoding_t* enc = get_enc(mrb, self);
  char* bytes;
  mrb_int len;
  mrb_get_args(mrb, "s", &bytes, &len);
  if (len == 0) {
    mrb_raise(mrb, E_ARGUMENT_ERROR, "empty bytes");
  }

  nk_char_t r = nk_scheme_next(enc->scheme, (const uint8_t*)bytes, (size_t)len);
  mrb_value values[4] = {
    mrb_fixnum_value(r.status),
    mrb_fixnum_value(r.len),
    mrb_fixnum_value((mrb_int)r.code),
    mrb_fixnum_value(r.missing),
  };
  return mrb_ary_new_from_values(mrb, 4, values);
}

// Returns `[code, len]`.
static mrb_value mrb_naraku_encoding_next_valid(mrb_state* mrb, mrb_value self) {
  const nk_encoding_t* enc = get_enc(mrb, self);
  char* bytes;
  mrb_int len;
  mrb_get_args(mrb, "s", &bytes, &len);
  if (len == 0) {
    mrb_raise(mrb, E_ARGUMENT_ERROR, "empty bytes");
  }

  size_t char_len;
  uint32_t code = nk_scheme_next_valid(enc->scheme, (const uint8_t*)bytes, (size_t)len, &char_len);
  mrb_value values[2] = {mrb_fixnum_value((mrb_int)code), mrb_fixnum_value((mrb_int)char_len)};
  return mrb_ary_new_from_values(mrb, 2, values);
}

// Returns `[kind, first_invalid]`.
static mrb_value mrb_naraku_encoding_scan(mrb_state* mrb, mrb_value self) {
  const nk_encoding_t* enc = get_enc(mrb, self);
  char* bytes;
  mrb_int len;
  mrb_get_args(mrb, "s", &bytes, &len);

  nk_scan_t r = nk_scheme_scan(enc->scheme, (const uint8_t*)bytes, (size_t)len);
  mrb_value values[2] = {mrb_fixnum_value(r.kind), mrb_fixnum_value((mrb_int)r.first_invalid)};
  return mrb_ary_new_from_values(mrb, 2, values);
}

static mrb_value mrb_naraku_encoding_count(mrb_state* mrb, mrb_value self) {
  const nk_encoding_t* enc = get_enc(mrb, self);
  char* bytes;
  mrb_int len;
  mrb_get_args(mrb, "s", &bytes, &len);
  return mrb_fixnum_value((mrb_int)nk_scheme_count(enc->scheme, (const uint8_t*)bytes, (size_t)len));
}

static mrb_value mrb_naraku_encoding_offset_of(mrb_state* mrb, mrb_value self) {
  const nk_encoding_t* enc = get_enc(mrb, self);
  char* bytes;
  mrb_int len;
  mrb_int index;
  mrb_get_args(mrb, "si", &bytes, &len, &index);
  if (index < 0) {
    mrb_raise(mrb, E_ARGUMENT_ERROR, "negative index");
  }
  return mrb_fixnum_value((mrb_int)nk_scheme_offset_of(enc->scheme, (const uint8_t*)bytes, (size_t)len, (size_t)index));
}

static mrb_value mrb_naraku_encoding_invalid_span(mrb_state* mrb, mrb_value self) {
  const nk_encoding_t* enc = get_enc(mrb, self);
  char* bytes;
  mrb_int len;
  mrb_get_args(mrb, "s", &bytes, &len);
  if (len == 0) {
    mrb_raise(mrb, E_ARGUMENT_ERROR, "empty bytes");
  }
  return mrb_fixnum_value((mrb_int)nk_scheme_invalid_span(enc->scheme, (const uint8_t*)bytes, (size_t)len));
}

static mrb_value mrb_naraku_encoding_char_head(mrb_state* mrb, mrb_value self) {
  const nk_encoding_t* enc = get_enc(mrb, self);
  char* bytes;
  mrb_int len;
  mrb_int pos;
  mrb_get_args(mrb, "si", &bytes, &len, &pos);
  if (pos < 0 || pos > len) {
    mrb_raise(mrb, E_ARGUMENT_ERROR, "position out of range");
  }
  return mrb_fixnum_value((mrb_int)nk_scheme_char_head(enc->scheme, (const uint8_t*)bytes, (size_t)len, (size_t)pos));
}

static mrb_value mrb_naraku_encoding_char_head_cached(mrb_state* mrb, mrb_value self) {
  const nk_encoding_t* enc = get_enc(mrb, self);
  void* ptr;
  mrb_int pos;
  mrb_get_args(mrb, "di", &ptr, &mrb_naraku_encoding_head_cache_type, &pos);

  mrb_naraku_head_cache_t* data = (mrb_naraku_head_cache_t*)ptr;
  if (pos < 0 || (size_t)pos > data->len) {
    mrb_raise(mrb, E_ARGUMENT_ERROR, "position out of range");
  }
  return mrb_fixnum_value(
    (mrb_int)nk_scheme_char_head_cached(enc->scheme, data->bytes, data->len, (size_t)pos, &data->cache)
  );
}

// Returns `[status, bytes]`. `cap` is the capacity of the buffer (`nil` for measuring only).
static mrb_value mrb_naraku_encoding_encode(mrb_state* mrb, mrb_value self) {
  const nk_encoding_t* enc = get_enc(mrb, self);
  mrb_int code;
  mrb_value cap_value;
  mrb_get_args(mrb, "io", &code, &cap_value);
  if (code < 0 || code > UINT32_MAX) {
    mrb_raise(mrb, E_ARGUMENT_ERROR, "code out of range");
  }

  if (mrb_nil_p(cap_value)) {
    nk_encode_t r = nk_scheme_encode(enc->scheme, (uint32_t)code, NULL, 0);
    mrb_value values[2] = {mrb_fixnum_value(r.status), mrb_fixnum_value(r.len)};
    return mrb_ary_new_from_values(mrb, 2, values);
  }

  mrb_int cap = mrb_as_int(mrb, cap_value);
  if (cap < 0 || cap > NK_SCHEME_MAX_CHAR_LEN) {
    mrb_raise(mrb, E_ARGUMENT_ERROR, "invalid capacity");
  }

  uint8_t buf[NK_SCHEME_MAX_CHAR_LEN];
  nk_encode_t r = nk_scheme_encode(enc->scheme, (uint32_t)code, buf, (size_t)cap);
  mrb_value values[2] = {mrb_fixnum_value(r.status), mrb_str_new(mrb, (const char*)buf, r.len)};
  return mrb_ary_new_from_values(mrb, 2, values);
}

// ----------------------------------------------------------------------------
// Charset operations (`mode` is `NK_CHARSET_COMPAT` or `NK_CHARSET_CONSISTENT`)
// ----------------------------------------------------------------------------

static nk_charset_mode_t get_mode(mrb_state* mrb, mrb_int mode) {
  if (mode != NK_CHARSET_COMPAT && mode != NK_CHARSET_CONSISTENT) {
    mrb_raise(mrb, E_ARGUMENT_ERROR, "invalid charset mode");
  }
  return (nk_charset_mode_t)mode;
}

static mrb_value mrb_naraku_encoding_has_charset(mrb_state* mrb, mrb_value self) {
  mrb_int mode;
  mrb_get_args(mrb, "i", &mode);
  return mrb_bool_value(nk_encoding_has_charset(get_enc(mrb, self), get_mode(mrb, mode)));
}

static mrb_value mrb_naraku_encoding_prop_kind(mrb_state* mrb, mrb_value self) {
  mrb_int cprop;
  mrb_int mode;
  mrb_get_args(mrb, "ii", &cprop, &mode);
  return mrb_fixnum_value(nk_encoding_prop_kind(get_enc(mrb, self), get_mode(mrb, mode), (nk_cprop_t)cprop));
}

static mrb_value mrb_naraku_encoding_prop_named(mrb_state* mrb, mrb_value self) {
  mrb_int cprop;
  mrb_int mode;
  mrb_get_args(mrb, "ii", &cprop, &mode);
  return mrb_bool_value(nk_encoding_prop_named(get_enc(mrb, self), get_mode(mrb, mode), (nk_cprop_t)cprop));
}

static mrb_value mrb_naraku_encoding_has(mrb_state* mrb, mrb_value self) {
  mrb_int code;
  mrb_int cprop;
  mrb_int mode;
  mrb_get_args(mrb, "iii", &code, &cprop, &mode);
  return mrb_bool_value(nk_encoding_has(get_enc(mrb, self), get_mode(mrb, mode), (uint32_t)code, (nk_cprop_t)cprop));
}

static mrb_value mrb_naraku_encoding_prop_ranges(mrb_state* mrb, mrb_value self) {
  mrb_int cprop;
  mrb_int mode;
  mrb_get_args(mrb, "ii", &cprop, &mode);

  nk_ranges_t ranges;
  nk_error_t err = nk_encoding_prop_ranges(get_enc(mrb, self), get_mode(mrb, mode), (nk_cprop_t)cprop, &ranges);
  if (err != NK_SUCCESS) {
    raise_naraku_error(mrb, err);
  }
  return ranges_to_array(mrb, &ranges);
}

static mrb_value codes_to_array(mrb_state* mrb, const uint32_t* codes, size_t len) {
  mrb_value ary = mrb_ary_new_capa(mrb, (mrb_int)len);
  for (size_t i = 0; i < len; i++) {
    mrb_ary_push(mrb, ary, mrb_fixnum_value((mrb_int)codes[i]));
  }
  return ary;
}

static mrb_value mrb_naraku_encoding_fold(mrb_state* mrb, mrb_value self) {
  mrb_int code;
  mrb_int flags;
  mrb_int mode;
  mrb_get_args(mrb, "iii", &code, &flags, &mode);

  uint32_t folded[NK_MAX_FOLD_LEN];
  size_t len = nk_encoding_fold(get_enc(mrb, self), get_mode(mrb, mode), (nk_fold_flag_t)flags, (uint32_t)code, folded);
  return codes_to_array(mrb, folded, len);
}

// Returns `[[folded_len, code], ...]`.
static mrb_value mrb_naraku_encoding_unfold(mrb_state* mrb, mrb_value self) {
  mrb_value codes_ary;
  mrb_int flags;
  mrb_int mode;
  mrb_get_args(mrb, "Aii", &codes_ary, &flags, &mode);

  mrb_int len = RARRAY_LEN(codes_ary);
  if (len < 1 || len > NK_MAX_FOLD_LEN) {
    mrb_raise(mrb, E_ARGUMENT_ERROR, "invalid length of codes");
  }
  uint32_t codes[NK_MAX_FOLD_LEN];
  for (mrb_int i = 0; i < len; i++) {
    codes[i] = (uint32_t)mrb_as_int(mrb, mrb_ary_ref(mrb, codes_ary, i));
  }

  nk_unfold_item_t items[NK_MAX_UNFOLD_ITEMS];
  size_t count = nk_encoding_unfold(
    get_enc(mrb, self),
    get_mode(mrb, mode),
    (nk_fold_flag_t)flags,
    codes,
    (size_t)len,
    items,
    NK_MAX_UNFOLD_ITEMS
  );
  if (count > NK_MAX_UNFOLD_ITEMS) {
    mrb_raise(mrb, E_RUNTIME_ERROR, "too many unfold items");
  }

  mrb_value ary = mrb_ary_new_capa(mrb, (mrb_int)count);
  for (size_t i = 0; i < count; i++) {
    mrb_value values[2] = {mrb_fixnum_value((mrb_int)items[i].folded_len), mrb_fixnum_value((mrb_int)items[i].code)};
    mrb_ary_push(mrb, ary, mrb_ary_new_from_values(mrb, 2, values));
  }
  return ary;
}

struct each_fold_data {
  mrb_state* mrb;
  mrb_value block;
};

static nk_error_t each_fold_callback(uint32_t code, const uint32_t* folded, size_t folded_len, void* user_data) {
  struct each_fold_data* data = (struct each_fold_data*)user_data;
  mrb_state* mrb = data->mrb;
  mrb_funcall(mrb, data->block, "call", 2, mrb_fixnum_value((mrb_int)code), codes_to_array(mrb, folded, folded_len));
  return mrb->exc ? NK_ERR_INTERNAL_ERROR : NK_SUCCESS;
}

static mrb_value mrb_naraku_encoding_each_fold(mrb_state* mrb, mrb_value self) {
  mrb_int flags;
  mrb_int mode;
  mrb_value block;
  mrb_get_args(mrb, "ii&", &flags, &mode, &block);

  struct each_fold_data data = {mrb, block};
  nk_error_t err =
    nk_encoding_each_fold(get_enc(mrb, self), get_mode(mrb, mode), (nk_fold_flag_t)flags, each_fold_callback, &data);
  if (err != NK_SUCCESS && err != NK_ERR_INTERNAL_ERROR) {
    raise_naraku_error(mrb, err);
  }
  return mrb_nil_value();
}

// ----------------------------------------------------------------------------
// `Naraku::Encoding::HeadCache`
// ----------------------------------------------------------------------------

static mrb_value mrb_naraku_encoding_head_cache_new(mrb_state* mrb, mrb_value self) {
  char* bytes;
  mrb_int len;
  mrb_int words;
  mrb_get_args(mrb, "si", &bytes, &len, &words);
  if (words < 0) {
    mrb_raise(mrb, E_ARGUMENT_ERROR, "negative capacity");
  }

  mrb_naraku_head_cache_t* data = (mrb_naraku_head_cache_t*)mrb_malloc(mrb, sizeof(mrb_naraku_head_cache_t));
  data->len = (size_t)len;
  data->bytes = (uint8_t*)mrb_malloc(mrb, len > 0 ? (size_t)len : 1);
  memcpy(data->bytes, bytes, (size_t)len);
  uint64_t* bits = words > 0 ? (uint64_t*)mrb_malloc(mrb, (size_t)words * sizeof(uint64_t)) : NULL;
  nk_head_cache_init(&data->cache, bits, (size_t)words);

  return mrb_obj_value(mrb_data_object_alloc(mrb, mrb_class_ptr(self), data, &mrb_naraku_encoding_head_cache_type));
}

static mrb_value mrb_naraku_encoding_head_cache_filled_to(mrb_state* mrb, mrb_value self) {
  mrb_naraku_head_cache_t* data =
    (mrb_naraku_head_cache_t*)mrb_data_get_ptr(mrb, self, &mrb_naraku_encoding_head_cache_type);
  return mrb_fixnum_value((mrb_int)data->cache.filled_to);
}

// ============================================================================
//
// `gem_init`
//
// ============================================================================

static void define_encoding(
  mrb_state* mrb,
  struct RClass* encoding_class,
  const char* const_name,
  const char* name,
  const nk_encoding_t* enc
) {
  mrb_value obj = mrb_obj_value(mrb_data_object_alloc(mrb, encoding_class, (void*)enc, &mrb_naraku_encoding_type));
  mrb_iv_set(mrb, obj, mrb_intern_cstr(mrb, "@name"), mrb_str_new_cstr(mrb, name));
  mrb_define_const(mrb, encoding_class, const_name, obj);
}

void mrb_naraku_encoding_gem_init(mrb_state* mrb, struct RClass* naraku_module) {
  struct RClass* encoding_class = mrb_define_class_under(mrb, naraku_module, "Encoding", mrb->object_class);
  MRB_SET_INSTANCE_TT(encoding_class, MRB_TT_DATA);
  MRB_UNDEF_ALLOCATOR(encoding_class);
  mrb_undef_class_method_id(mrb, encoding_class, MRB_SYM(new));
  mrb_undef_class_method_id(mrb, encoding_class, MRB_SYM(allocate));

  mrb_define_class_method(mrb, encoding_class, "prop_lookup", mrb_naraku_encoding_prop_lookup, MRB_ARGS_REQ(1));
  mrb_define_class_method(mrb, encoding_class, "_scheme_info", mrb_naraku_encoding_scheme_info, MRB_ARGS_REQ(1));

  mrb_define_method(mrb, encoding_class, "_scheme", mrb_naraku_encoding_scheme, MRB_ARGS_NONE());
  mrb_define_method(mrb, encoding_class, "_next_char", mrb_naraku_encoding_next_char, MRB_ARGS_REQ(1));
  mrb_define_method(mrb, encoding_class, "next_valid", mrb_naraku_encoding_next_valid, MRB_ARGS_REQ(1));
  mrb_define_method(mrb, encoding_class, "_scan", mrb_naraku_encoding_scan, MRB_ARGS_REQ(1));
  mrb_define_method(mrb, encoding_class, "count", mrb_naraku_encoding_count, MRB_ARGS_REQ(1));
  mrb_define_method(mrb, encoding_class, "offset_of", mrb_naraku_encoding_offset_of, MRB_ARGS_REQ(2));
  mrb_define_method(mrb, encoding_class, "invalid_span", mrb_naraku_encoding_invalid_span, MRB_ARGS_REQ(1));
  mrb_define_method(mrb, encoding_class, "char_head", mrb_naraku_encoding_char_head, MRB_ARGS_REQ(2));
  mrb_define_method(mrb, encoding_class, "char_head_cached", mrb_naraku_encoding_char_head_cached, MRB_ARGS_REQ(2));
  mrb_define_method(mrb, encoding_class, "_encode", mrb_naraku_encoding_encode, MRB_ARGS_REQ(2));

  mrb_define_method(mrb, encoding_class, "_charset?", mrb_naraku_encoding_has_charset, MRB_ARGS_REQ(1));
  mrb_define_method(mrb, encoding_class, "_prop_kind", mrb_naraku_encoding_prop_kind, MRB_ARGS_REQ(2));
  mrb_define_method(mrb, encoding_class, "_prop_named?", mrb_naraku_encoding_prop_named, MRB_ARGS_REQ(2));
  mrb_define_method(mrb, encoding_class, "_has?", mrb_naraku_encoding_has, MRB_ARGS_REQ(3));
  mrb_define_method(mrb, encoding_class, "_prop_ranges", mrb_naraku_encoding_prop_ranges, MRB_ARGS_REQ(2));
  mrb_define_method(mrb, encoding_class, "_fold", mrb_naraku_encoding_fold, MRB_ARGS_REQ(3));
  mrb_define_method(mrb, encoding_class, "_unfold", mrb_naraku_encoding_unfold, MRB_ARGS_REQ(3));
  mrb_define_method(
    mrb,
    encoding_class,
    "_each_fold",
    mrb_naraku_encoding_each_fold,
    MRB_ARGS_REQ(2) | MRB_ARGS_BLOCK()
  );

  mrb_define_const(mrb, encoding_class, "SCHEME_COUNT", mrb_fixnum_value(NK_SCHEME_COUNT));
  mrb_define_const(mrb, encoding_class, "MAX_CHAR_LEN", mrb_fixnum_value(NK_SCHEME_MAX_CHAR_LEN));
  mrb_define_const(mrb, encoding_class, "FLAG_ASCII_COMPATIBLE", mrb_fixnum_value(NK_SCHEME_FLAG_ASCII_COMPATIBLE));
  mrb_define_const(mrb, encoding_class, "FLAG_UNICODE_CODES", mrb_fixnum_value(NK_SCHEME_FLAG_UNICODE_CODES));
  mrb_define_const(mrb, encoding_class, "FLAG_FIXED_WIDTH", mrb_fixnum_value(NK_SCHEME_FLAG_FIXED_WIDTH));
  mrb_define_const(mrb, encoding_class, "FLAG_SELF_SYNC", mrb_fixnum_value(NK_SCHEME_FLAG_SELF_SYNC));
  mrb_define_const(mrb, encoding_class, "FLAG_BACK_NEEDS_START", mrb_fixnum_value(NK_SCHEME_FLAG_BACK_NEEDS_START));
  mrb_define_const(mrb, encoding_class, "FLAG_BACK_LINEAR", mrb_fixnum_value(NK_SCHEME_FLAG_BACK_LINEAR));
  mrb_define_const(mrb, encoding_class, "FLAG_UNIMPLEMENTED", mrb_fixnum_value(NK_SCHEME_FLAG_UNIMPLEMENTED));

  define_encoding(mrb, encoding_class, "ASCII_8BIT", "ASCII-8BIT", &nk_encoding_ascii_8bit);
  define_encoding(mrb, encoding_class, "US_ASCII", "US-ASCII", &nk_encoding_us_ascii);
  define_encoding(mrb, encoding_class, "UTF_8", "UTF-8", &nk_encoding_utf_8);
  define_encoding(mrb, encoding_class, "ISO_8859_1", "ISO-8859-1", &nk_encoding_iso_8859_1);
  define_encoding(mrb, encoding_class, "SHIFT_JIS", "Shift_JIS", &nk_encoding_shift_jis);

  struct RClass* head_cache_class = mrb_define_class_under(mrb, encoding_class, "HeadCache", mrb->object_class);
  MRB_SET_INSTANCE_TT(head_cache_class, MRB_TT_DATA);
  MRB_UNDEF_ALLOCATOR(head_cache_class);
  mrb_undef_class_method_id(mrb, head_cache_class, MRB_SYM(allocate));
  mrb_define_class_method(mrb, head_cache_class, "new", mrb_naraku_encoding_head_cache_new, MRB_ARGS_REQ(2));
  mrb_define_method(mrb, head_cache_class, "filled_to", mrb_naraku_encoding_head_cache_filled_to, MRB_ARGS_NONE());
}
