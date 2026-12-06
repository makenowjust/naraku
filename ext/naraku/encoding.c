#include "naraku_ext.h"

#include <naraku/encoding.h>

#include <string.h>

// ============================================================================
//
// `Naraku::Encoding` and `Naraku::Encoding::HeadCache`.
//
// The binding is thin: `lib/naraku/encoding.rb` converts symbols to the C
// values.
//
// ============================================================================

static VALUE naraku_cEncoding;
static VALUE naraku_cHeadCache;

static const rb_data_type_t encoding_type = {
  .wrap_struct_name = "Naraku::Encoding",
  .function = {.dmark = NULL, .dfree = NULL, .dsize = NULL},
  .flags = RUBY_TYPED_FREE_IMMEDIATELY,
};

const nk_encoding_t* naraku_encoding_get(VALUE obj) {
  return (const nk_encoding_t*)rb_check_typeddata(obj, &encoding_type);
}

// The scheme of a `head_cache_t` that is not used yet.
#define HEAD_CACHE_NO_SCHEME (-1)

typedef struct {
  nk_head_cache_t cache;
  uint8_t* bytes;
  size_t len;
  // The scheme (`nk_scheme_t`) that the cache was first used with, or
  // `HEAD_CACHE_NO_SCHEME`: a cache is valid only for one scheme.
  int scheme;
} head_cache_t;

static void head_cache_free(void* ptr) {
  head_cache_t* data = (head_cache_t*)ptr;
  xfree(data->cache.bits);
  xfree(data->bytes);
  xfree(data);
}

static const rb_data_type_t head_cache_type = {
  .wrap_struct_name = "Naraku::Encoding::HeadCache",
  .function = {.dmark = NULL, .dfree = head_cache_free, .dsize = NULL},
  .flags = RUBY_TYPED_FREE_IMMEDIATELY,
};

#define BYTES_PTR(str) ((const uint8_t*)RSTRING_PTR(str))
#define BYTES_LEN(str) ((size_t)RSTRING_LEN(str))

static void check_nonempty(VALUE bytes) {
  if (RSTRING_LEN(bytes) == 0) {
    rb_raise(rb_eArgError, "empty bytes");
  }
}

static VALUE ranges_to_array(const nk_ranges_t* ranges) {
  VALUE ary = rb_ary_new_capa((long)ranges->len);
  for (size_t i = 0; i < ranges->len; i++) {
    rb_ary_push(ary, rb_range_new(UINT2NUM(ranges->intervals[i * 2]), UINT2NUM(ranges->intervals[i * 2 + 1]), 0));
  }
  return ary;
}

static VALUE codes_to_array(const uint32_t* codes, size_t len) {
  VALUE ary = rb_ary_new_capa((long)len);
  for (size_t i = 0; i < len; i++) {
    rb_ary_push(ary, UINT2NUM(codes[i]));
  }
  return ary;
}

static nk_charset_mode_t get_mode(VALUE mode) {
  int m = NUM2INT(mode);
  if (m != NK_CHARSET_COMPAT && m != NK_CHARSET_CONSISTENT) {
    rb_raise(rb_eArgError, "invalid charset mode");
  }
  return (nk_charset_mode_t)m;
}

// A position in `bytes`, at most its length.
static size_t get_position(VALUE bytes, VALUE pos) {
  size_t p = NUM2SIZET(pos);
  if (p > BYTES_LEN(bytes)) {
    rb_raise(rb_eArgError, "position out of range");
  }
  return p;
}

// A byte, an Integer of 0 to 255 (`NUM2UINT` would wrap a negative one).
static uint8_t get_byte(VALUE byte) {
  VALUE b = rb_to_int(byte);
  if (!FIXNUM_P(b) || FIX2LONG(b) < 0 || FIX2LONG(b) > 0xFF) {
    rb_raise(rb_eArgError, "byte out of range");
  }
  return (uint8_t)FIX2LONG(b);
}

// A capacity of an output String (`rb_str_buf_new` takes a `long`).
static size_t check_capacity(size_t capacity) {
  if (capacity >= (size_t)LONG_MAX) {
    rb_raise(rb_eArgError, "invalid capacity");
  }
  return capacity;
}

// ----------------------------------------------------------------------------
// Class methods
// ----------------------------------------------------------------------------

/*
 * The number of the property of characters (`nk_char_prop_t`) that the name
 * `name` (as in `\p{...}`) names (`nk_prop_lookup`): an Integer. The name is
 * matched ignoring ASCII case, `_`, `-` and white space. Raises
 * `Naraku::Error` for an unknown name, also for the name of a property of
 * strings (`Encoding.prop_name_lookup` finds both).
 */
static VALUE encoding_s_prop_lookup(VALUE self, VALUE name) {
  StringValue(name);
  nk_char_prop_t char_prop;
  nk_error_t err = nk_prop_lookup(BYTES_PTR(name), BYTES_LEN(name), &char_prop);
  if (err != NK_SUCCESS) {
    naraku_raise_error(err);
  }
  return UINT2NUM(char_prop);
}

/*
 * Returns `[:char, char_prop]` for a property of characters, or
 * `[:string, string_prop]` for a property of strings (`nk_prop_name_lookup`).
 */
static VALUE encoding_s_prop_name_lookup(VALUE self, VALUE name) {
  StringValue(name);
  nk_prop_name_t prop;
  nk_error_t err = nk_prop_name_lookup(BYTES_PTR(name), BYTES_LEN(name), &prop);
  if (err != NK_SUCCESS) {
    naraku_raise_error(err);
  }
  if (prop.kind == NK_PROP_NAME_CHAR) {
    return rb_ary_new_from_args(2, ID2SYM(rb_intern("char")), UINT2NUM(prop.char_prop));
  }
  return rb_ary_new_from_args(2, ID2SYM(rb_intern("string")), UINT2NUM(prop.string_prop));
}

// Whether the code point `code` is uppercase or titlecase in the version
// `unicode_version` of Unicode (`nk_unicode_is_upper_or_titlecase`).
static VALUE encoding_s_unicode_upper_or_titlecase_p(VALUE self, VALUE code, VALUE unicode_version) {
  return NK_RBOOL(nk_unicode_is_upper_or_titlecase(NUM2UINT(code), NUM2UINT(unicode_version)));
}

static VALUE encoding_s_scheme_info(VALUE self, VALUE scheme) {
  int s = NUM2INT(scheme);
  if (s < 0 || s >= NK_SCHEME_COUNT) {
    rb_raise(rb_eArgError, "invalid scheme");
  }
  const nk_scheme_info_t* info = nk_scheme_info((nk_scheme_t)s);
  return rb_ary_new_from_args(
    4,
    INT2FIX(info->min_len),
    INT2FIX(info->max_len),
    INT2FIX(info->single_byte_below),
    UINT2NUM(info->flags)
  );
}

// ----------------------------------------------------------------------------
// Scheme operations
// ----------------------------------------------------------------------------

static VALUE encoding_scheme(VALUE self) {
  return INT2FIX(naraku_encoding_get(self)->scheme);
}

/*
 * Whether the byte `byte` (0 to 255) is a single-byte character by itself in
 * the scheme (`nk_scheme_info_is_single_byte_char`): `true` or `false`. They
 * are not always the bytes below `single_byte_below`: in Shift_JIS,
 * 0xA1..0xDF (the single-byte katakana) are also single-byte characters.
 * Raises `ArgumentError` for another value of `byte`.
 */
static VALUE encoding_single_byte_char_p(VALUE self, VALUE byte) {
  const nk_scheme_info_t* info = nk_scheme_info(naraku_encoding_get(self)->scheme);
  return NK_RBOOL(nk_scheme_info_is_single_byte_char(info, get_byte(byte)));
}

/*
 * Whether the byte `byte` (0 to 255) can be a byte other than the first byte
 * of a character (a continuation byte or a trail byte) in the scheme
 * (`nk_scheme_can_be_non_first_byte`): `true` or `false`. For example,
 * 0x80..0xBF in UTF-8, and 0x40..0x7E and 0x80..0xFC in Shift_JIS; always
 * `false` in the single-byte schemes. Raises `ArgumentError` for another
 * value of `byte`.
 */
static VALUE encoding_can_be_non_first_byte_p(VALUE self, VALUE byte) {
  return NK_RBOOL(nk_scheme_can_be_non_first_byte(naraku_encoding_get(self)->scheme, get_byte(byte)));
}

// Returns `[status, len, code, missing]`.
static VALUE encoding_next_char(VALUE self, VALUE bytes) {
  StringValue(bytes);
  check_nonempty(bytes);
  nk_char_t r = nk_scheme_next(naraku_encoding_get(self)->scheme, BYTES_PTR(bytes), BYTES_LEN(bytes));
  return rb_ary_new_from_args(4, INT2FIX(r.status), INT2FIX(r.len), UINT2NUM(r.code), INT2FIX(r.missing));
}

/* Returns `[code, len]`. */
static VALUE encoding_next_valid(VALUE self, VALUE bytes) {
  StringValue(bytes);
  check_nonempty(bytes);
  size_t len;
  uint32_t code = nk_scheme_next_valid(naraku_encoding_get(self)->scheme, BYTES_PTR(bytes), BYTES_LEN(bytes), &len);
  return rb_ary_new_from_args(2, UINT2NUM(code), SIZET2NUM(len));
}

// Returns `[kind, first_invalid]`.
static VALUE encoding_scan(VALUE self, VALUE bytes) {
  StringValue(bytes);
  nk_scan_t r = nk_scheme_scan(naraku_encoding_get(self)->scheme, BYTES_PTR(bytes), BYTES_LEN(bytes));
  return rb_ary_new_from_args(2, INT2FIX(r.kind), SIZET2NUM(r.first_invalid));
}

/*
 * The number of the characters of the text `bytes`, an invalid unit (as
 * `next_char` reads it) counted as one character (`nk_scheme_count`): an
 * Integer.
 */
static VALUE encoding_count(VALUE self, VALUE bytes) {
  StringValue(bytes);
  return SIZET2NUM(nk_scheme_count(naraku_encoding_get(self)->scheme, BYTES_PTR(bytes), BYTES_LEN(bytes)));
}

/*
 * The offset of the character at the index `index` (from 0) of the text
 * `bytes`, the characters counted as `count` counts them
 * (`nk_scheme_offset_of`), or `bytes.bytesize` when the text has `index`
 * characters or less.
 */
static VALUE encoding_offset_of(VALUE self, VALUE bytes, VALUE index) {
  StringValue(bytes);
  return SIZET2NUM(
    nk_scheme_offset_of(naraku_encoding_get(self)->scheme, BYTES_PTR(bytes), BYTES_LEN(bytes), NUM2SIZET(index))
  );
}

/*
 * `count` for a text whose characters are all valid (`nk_scheme_count_valid`).
 * The result for a text with an invalid or incomplete character is not
 * specified.
 */
static VALUE encoding_count_valid(VALUE self, VALUE bytes) {
  StringValue(bytes);
  return SIZET2NUM(nk_scheme_count_valid(naraku_encoding_get(self)->scheme, BYTES_PTR(bytes), BYTES_LEN(bytes)));
}

/*
 * `offset_of` for a text whose characters are all valid
 * (`nk_scheme_offset_of_valid`). The result for a text with an invalid or
 * incomplete character is not specified, but is at most `bytes.bytesize`.
 */
static VALUE encoding_offset_of_valid(VALUE self, VALUE bytes, VALUE index) {
  StringValue(bytes);
  return SIZET2NUM(
    nk_scheme_offset_of_valid(naraku_encoding_get(self)->scheme, BYTES_PTR(bytes), BYTES_LEN(bytes), NUM2SIZET(index))
  );
}

/*
 * The length of the maximal invalid subpart at the head of the text `bytes`
 * (as `String#scrub` replaces it), or 0 when the character there is valid
 * (`nk_scheme_invalid_span`): the longest prefix that can still be the start
 * of a valid character, or 1 when there is no such prefix. Raises
 * `ArgumentError` for an empty `bytes`.
 */
static VALUE encoding_invalid_span(VALUE self, VALUE bytes) {
  StringValue(bytes);
  check_nonempty(bytes);
  return SIZET2NUM(nk_scheme_invalid_span(naraku_encoding_get(self)->scheme, BYTES_PTR(bytes), BYTES_LEN(bytes)));
}

/*
 * The offset of the head of the character that covers the byte at the
 * position `pos` of the text `bytes` (`nk_scheme_char_head`): the start of
 * the sequence that its first byte declares (which may be invalid or cut off
 * by the end), and `bytes.bytesize` when `pos` is it. For a broken text, it
 * may not agree with the characters that `next_char` reads. Raises
 * `ArgumentError` for a position beyond the text.
 */
static VALUE encoding_char_head(VALUE self, VALUE bytes, VALUE pos) {
  StringValue(bytes);
  size_t p = NUM2SIZET(pos);
  if (p > BYTES_LEN(bytes)) {
    rb_raise(rb_eArgError, "position out of range");
  }
  return SIZET2NUM(nk_scheme_char_head(naraku_encoding_get(self)->scheme, BYTES_PTR(bytes), BYTES_LEN(bytes), p));
}

/*
 * call-seq:
 *   char_head_cached(cache, pos)
 *
 * `char_head` of the text of the cache `cache` (a
 * `Naraku::Encoding::HeadCache`) at the position `pos`, with the cache for a
 * scheme with `FLAG_BACK_LINEAR` (`nk_scheme_char_head_cached`); a position
 * beyond the storage of the cache is answered without it. A cache is for one
 * scheme, the one of the encoding that first uses it: the encodings of the
 * same scheme (`scheme`) may share it. Raises `ArgumentError` for a position
 * beyond the text, and when the cache is of another scheme.
 */
static VALUE encoding_char_head_cached(VALUE self, VALUE cache_obj, VALUE pos) {
  head_cache_t* data = (head_cache_t*)rb_check_typeddata(cache_obj, &head_cache_type);
  nk_scheme_t scheme = naraku_encoding_get(self)->scheme;
  if (data->scheme != HEAD_CACHE_NO_SCHEME && data->scheme != (int)scheme) {
    rb_raise(rb_eArgError, "the cache is of another scheme");
  }
  size_t p = NUM2SIZET(pos);
  if (p > data->len) {
    rb_raise(rb_eArgError, "position out of range");
  }
  data->scheme = (int)scheme;
  return SIZET2NUM(nk_scheme_char_head_cached(scheme, data->bytes, data->len, p, &data->cache));
}

// Returns `[status, bytes]`, or `[status, len]` if `cap` is `nil`.
static VALUE encoding_encode(VALUE self, VALUE code, VALUE cap) {
  nk_scheme_t scheme = naraku_encoding_get(self)->scheme;
  uint32_t c = NUM2UINT(code);
  if (NIL_P(cap)) {
    nk_encode_t r = nk_scheme_encode(scheme, c, NULL, 0);
    return rb_ary_new_from_args(2, INT2FIX(r.status), INT2FIX(r.len));
  }

  long capacity = NUM2LONG(cap);
  if (capacity < 0 || capacity > NK_SCHEME_MAX_CHAR_LEN) {
    rb_raise(rb_eArgError, "invalid capacity");
  }
  uint8_t buf[NK_SCHEME_MAX_CHAR_LEN];
  nk_encode_t r = nk_scheme_encode(scheme, c, buf, (size_t)capacity);
  return rb_ary_new_from_args(2, INT2FIX(r.status), rb_str_new((const char*)buf, r.len));
}

// ----------------------------------------------------------------------------
// Charset operations
// ----------------------------------------------------------------------------

static VALUE encoding_prop_kind(VALUE self, VALUE char_prop, VALUE mode) {
  return INT2FIX(nk_encoding_prop_kind(naraku_encoding_get(self), get_mode(mode), NUM2UINT(char_prop)));
}

static VALUE encoding_has(VALUE self, VALUE code, VALUE char_prop, VALUE mode) {
  return NK_RBOOL(nk_encoding_has(naraku_encoding_get(self), get_mode(mode), NUM2UINT(code), NUM2UINT(char_prop)));
}

// Whether `code` begins a constant name of Ruby (`nk_encoding_starts_constant`).
static VALUE encoding_starts_constant_p(VALUE self, VALUE code, VALUE mode, VALUE unicode_version) {
  nk_charset_mode_t m = get_mode(mode);
  return NK_RBOOL(nk_encoding_starts_constant(naraku_encoding_get(self), m, NUM2UINT(code), NUM2UINT(unicode_version)));
}

// The ranges of static and derived properties (with a cache for the call).
static VALUE encoding_prop_ranges(VALUE self, VALUE char_prop, VALUE mode) {
  nk_ranges_t ranges;
  nk_prop_cache_t* cache = nk_prop_cache_new();
  if (cache == NULL) {
    naraku_raise_error(NK_ERR_MEMORY_ALLOCATION_FAILED);
  }
  nk_error_t err =
    nk_encoding_prop_ranges_cached(naraku_encoding_get(self), get_mode(mode), NUM2UINT(char_prop), cache, &ranges);
  if (err != NK_SUCCESS) {
    nk_prop_cache_free(cache);
    naraku_raise_error(err);
  }
  VALUE ary = ranges_to_array(&ranges);
  nk_prop_cache_free(cache);
  return ary;
}

static VALUE encoding_fold(VALUE self, VALUE code, VALUE case_fold, VALUE mode) {
  uint32_t folded[NK_MAX_FOLD_LEN];
  size_t len = nk_encoding_fold(
    naraku_encoding_get(self),
    get_mode(mode),
    naraku_case_fold_get(case_fold),
    NUM2UINT(code),
    folded
  );
  return codes_to_array(folded, len);
}

// Returns `[read, written_bytes, error, modified, state]` (`state` is the bits of `nk_case_map_state_t`)
// of one call of `nk_encoding_case_map`. `cap` is the capacity of the output, or `nil` for the bound of
// `nk_encoding_case_map_bound`, which is enough for the whole input.
static VALUE encoding_case_map(VALUE self, VALUE op, VALUE locale, VALUE bytes, VALUE cap, VALUE mode, VALUE state) {
  StringValue(bytes);
  size_t capacity = check_capacity(
    NIL_P(cap) ? nk_encoding_case_map_bound(naraku_encoding_get(self), (nk_case_map_op_t)NUM2INT(op), BYTES_LEN(bytes))
               : NUM2SIZET(cap)
  );
  VALUE out = rb_str_buf_new((long)(capacity > 0 ? capacity : 1));
  nk_case_map_state_t st = {.bits = NUM2UINT(state)};
  nk_case_map_t r = nk_encoding_case_map(
    naraku_encoding_get(self),
    get_mode(mode),
    (nk_case_map_op_t)NUM2INT(op),
    (nk_case_map_locale_t)NUM2INT(locale),
    &st,
    BYTES_PTR(bytes),
    BYTES_LEN(bytes),
    (uint8_t*)RSTRING_PTR(out),
    capacity
  );
  rb_str_set_len(out, (long)r.written);
  return rb_ary_new_from_args(
    5,
    SIZET2NUM(r.read),
    out,
    INT2NUM(r.error),
    r.modified ? Qtrue : Qfalse,
    UINT2NUM(st.bits)
  );
}

static VALUE encoding_case_map_code(VALUE self, VALUE op, VALUE locale, VALUE code, VALUE mode) {
  uint32_t codes[NK_MAX_CASE_MAP_LEN];
  size_t len = nk_encoding_case_map_code(
    naraku_encoding_get(self),
    get_mode(mode),
    (nk_case_map_op_t)NUM2INT(op),
    (nk_case_map_locale_t)NUM2INT(locale),
    NUM2UINT(code),
    codes
  );
  return codes_to_array(codes, len);
}

// Returns `[[folded_len, code], ...]`.
static VALUE encoding_unfold(VALUE self, VALUE codes_ary, VALUE case_fold_pair, VALUE mode, VALUE exact) {
  Check_Type(codes_ary, T_ARRAY);
  long len = RARRAY_LEN(codes_ary);
  if (len < 1 || len > NK_MAX_FOLD_LEN) {
    rb_raise(rb_eArgError, "invalid length of codes");
  }
  uint32_t codes[NK_MAX_FOLD_LEN];
  for (long i = 0; i < len; i++) {
    codes[i] = NUM2UINT(rb_ary_entry(codes_ary, i));
  }

  // The items fit in NK_MAX_UNFOLD_ITEMS; with more (another charset), the
  // total that unfold returns gives the room to ask again.
  size_t (*unfold)(
    const nk_encoding_t*,
    nk_charset_mode_t,
    nk_case_fold_t,
    const uint32_t*,
    size_t,
    nk_unfold_item_t*,
    size_t
  ) = RTEST(exact) ? nk_encoding_unfold_exact : nk_encoding_unfold;
  const nk_encoding_t* enc = naraku_encoding_get(self);
  nk_charset_mode_t m = get_mode(mode);
  nk_case_fold_t case_fold = naraku_case_fold_get(case_fold_pair);
  nk_unfold_item_t buf[NK_MAX_UNFOLD_ITEMS];
  nk_unfold_item_t* items = buf;
  VALUE heap = 0;
  size_t count = unfold(enc, m, case_fold, codes, (size_t)len, items, NK_MAX_UNFOLD_ITEMS);
  if (count > NK_MAX_UNFOLD_ITEMS) {
    items = ALLOCV_N(nk_unfold_item_t, heap, count);
    count = unfold(enc, m, case_fold, codes, (size_t)len, items, count);
  }

  VALUE ary = rb_ary_new_capa((long)count);
  for (size_t i = 0; i < count; i++) {
    rb_ary_push(ary, rb_ary_new_from_args(2, SIZET2NUM(items[i].folded_len), UINT2NUM(items[i].code)));
  }
  if (heap) {
    ALLOCV_END(heap);
  }
  return ary;
}

// Returns `[[folded, codes], ...]` (`nk_encoding_fold_classes`).
static VALUE encoding_fold_classes(VALUE self, VALUE case_fold_pair, VALUE mode) {
  const nk_encoding_t* enc = naraku_encoding_get(self);
  nk_charset_mode_t m = get_mode(mode);
  nk_case_fold_t case_fold = naraku_case_fold_get(case_fold_pair);
  if (!nk_case_fold_valid(case_fold)) {
    naraku_raise_error(NK_ERR_INVALID_CASE_FOLD);
  }
  size_t size = nk_encoding_fold_classes(enc, m, case_fold, NULL, 0);
  VALUE heap = 0;
  uint32_t* data = ALLOCV_N(uint32_t, heap, size + 1);
  nk_encoding_fold_classes(enc, m, case_fold, data, size);

  VALUE ary = rb_ary_new();
  for (size_t i = 0; i < size;) {
    VALUE folded = codes_to_array(&data[i + 1], data[i]);
    i += 1 + data[i];
    VALUE codes = codes_to_array(&data[i + 1], data[i]);
    i += 1 + data[i];
    rb_ary_push(ary, rb_ary_new_from_args(2, folded, codes));
  }
  ALLOCV_END(heap);
  return ary;
}

// Returns `[:char, codes]` for the name of a character, or `[:sequence, codes]`
// for the name of a named character sequence (`nk_encoding_char_name_lookup`).
static VALUE encoding_char_name_lookup(VALUE self, VALUE name, VALUE mode) {
  StringValue(name);
  nk_char_name_t char_name;
  nk_error_t err = nk_encoding_char_name_lookup(
    naraku_encoding_get(self),
    get_mode(mode),
    BYTES_PTR(name),
    BYTES_LEN(name),
    &char_name
  );
  if (err != NK_SUCCESS) {
    naraku_raise_error(err);
  }
  // The codes are the one string of `nk_char_name_strings`.
  nk_strings_t strings = nk_char_name_strings(&char_name);
  VALUE codes = codes_to_array(&strings.data[1], strings.data[0]);
  VALUE kind = ID2SYM(rb_intern(char_name.kind == NK_CHAR_NAME_CHAR ? "char" : "sequence"));
  return rb_ary_new_from_args(2, kind, codes);
}

// How the charset has a property of strings, as the value of `nk_prop_kind_t`
// (`nk_encoding_string_prop_kind`).
static VALUE encoding_string_prop_kind(VALUE self, VALUE string_prop, VALUE mode) {
  nk_charset_mode_t m = get_mode(mode);
  return INT2FIX(nk_encoding_string_prop_kind(naraku_encoding_get(self), m, NUM2UINT(string_prop)));
}

// Returns the strings of a property of strings (static or built, with a cache
// for the call), as arrays of codes.
static VALUE encoding_string_prop_strings(VALUE self, VALUE string_prop, VALUE mode) {
  const nk_encoding_t* enc = naraku_encoding_get(self);
  nk_charset_mode_t m = get_mode(mode);
  nk_string_prop_t p = NUM2UINT(string_prop);
  nk_prop_cache_t* cache = nk_prop_cache_new();
  if (cache == NULL) {
    naraku_raise_error(NK_ERR_MEMORY_ALLOCATION_FAILED);
  }
  nk_strings_t strings;
  nk_error_t err = nk_encoding_string_prop_strings_cached(enc, m, p, cache, &strings);
  if (err != NK_SUCCESS) {
    nk_prop_cache_free(cache);
    naraku_raise_error(err);
  }
  VALUE ary = rb_ary_new_capa((long)strings.count);
  for (size_t i = 0; i < strings.size; i += 1 + strings.data[i]) {
    VALUE codes = rb_ary_new_capa((long)strings.data[i]);
    for (size_t j = 0; j < strings.data[i]; j++) {
      rb_ary_push(codes, UINT2NUM(strings.data[i + 1 + j]));
    }
    rb_ary_push(ary, codes);
  }
  nk_prop_cache_free(cache);
  return ary;
}

// Returns the boundaries of the grapheme clusters of the whole text `bytes`,
// from 0 to its length (`nk_encoding_grapheme_next` from the start).
static VALUE encoding_grapheme_boundaries(VALUE self, VALUE bytes, VALUE mode) {
  StringValue(bytes);
  const nk_encoding_t* enc = naraku_encoding_get(self);
  nk_charset_mode_t m = get_mode(mode);
  const uint8_t* p = BYTES_PTR(bytes);
  size_t n = BYTES_LEN(bytes);
  VALUE ary = rb_ary_new_from_args(1, INT2FIX(0));
  nk_grapheme_state_t state = NK_GRAPHEME_STATE_INIT;
  for (size_t i = 0; i < n;) {
    i += nk_encoding_grapheme_next(enc, m, &state, p + i, n - i);
    rb_ary_push(ary, SIZET2NUM(i));
  }
  return ary;
}

// The number of the grapheme clusters of the whole text `bytes`
// (`nk_encoding_grapheme_count`).
static VALUE encoding_grapheme_count(VALUE self, VALUE bytes, VALUE mode) {
  StringValue(bytes);
  nk_charset_mode_t m = get_mode(mode);
  return SIZET2NUM(nk_encoding_grapheme_count(naraku_encoding_get(self), m, BYTES_PTR(bytes), BYTES_LEN(bytes)));
}

// The questions about the boundaries of the grapheme clusters at a position
// of the text `bytes` ask without a cache (`cache` is NULL): a cache
// (`nk_grapheme_cache_t`) gives the same answers, and is for a host that asks
// about many positions of one text.

// Whether `pos` is a boundary (`nk_encoding_grapheme_is_boundary`).
static VALUE encoding_grapheme_is_boundary(VALUE self, VALUE bytes, VALUE pos, VALUE mode) {
  StringValue(bytes);
  nk_charset_mode_t m = get_mode(mode);
  size_t p = get_position(bytes, pos);
  return NK_RBOOL(
    nk_encoding_grapheme_is_boundary(naraku_encoding_get(self), m, BYTES_PTR(bytes), BYTES_LEN(bytes), p, NULL)
  );
}

// The first boundary after `pos` (`nk_encoding_grapheme_next_boundary`; the
// length of `bytes` when `pos` is it or more).
static VALUE encoding_grapheme_next_boundary(VALUE self, VALUE bytes, VALUE pos, VALUE mode) {
  StringValue(bytes);
  nk_charset_mode_t m = get_mode(mode);
  size_t p = NUM2SIZET(pos);
  return SIZET2NUM(
    nk_encoding_grapheme_next_boundary(naraku_encoding_get(self), m, BYTES_PTR(bytes), BYTES_LEN(bytes), p, NULL)
  );
}

// The last boundary before `pos` (`nk_encoding_grapheme_prev_boundary`).
static VALUE encoding_grapheme_prev_boundary(VALUE self, VALUE bytes, VALUE pos, VALUE mode) {
  StringValue(bytes);
  nk_charset_mode_t m = get_mode(mode);
  size_t p = get_position(bytes, pos);
  return SIZET2NUM(
    nk_encoding_grapheme_prev_boundary(naraku_encoding_get(self), m, BYTES_PTR(bytes), BYTES_LEN(bytes), p, NULL)
  );
}

// ----------------------------------------------------------------------------
// Unicode normalization
// ----------------------------------------------------------------------------

// Returns `[read, written_bytes, error, modified, no_room]` of one call of
// `nk_encoding_normalize`. `cap` is the capacity of the output, or `nil` for
// the bound of `nk_encoding_normalize_bound`, which is enough for the whole
// input.
static VALUE encoding_normalize(VALUE self, VALUE form, VALUE bytes, VALUE cap, VALUE mode) {
  StringValue(bytes);
  const nk_encoding_t* enc = naraku_encoding_get(self);
  nk_charset_mode_t m = get_mode(mode);
  nk_normalization_form_t f = (nk_normalization_form_t)NUM2INT(form);
  size_t capacity = check_capacity(NIL_P(cap) ? nk_encoding_normalize_bound(enc, f, BYTES_LEN(bytes)) : NUM2SIZET(cap));
  VALUE out = rb_str_buf_new((long)(capacity > 0 ? capacity : 1));
  nk_normalize_t r =
    nk_encoding_normalize(enc, m, f, BYTES_PTR(bytes), BYTES_LEN(bytes), (uint8_t*)RSTRING_PTR(out), capacity);
  rb_str_set_len(out, (long)r.written);
  return rb_ary_new_from_args(5, SIZET2NUM(r.read), out, INT2NUM(r.error), NK_RBOOL(r.modified), NK_RBOOL(r.no_room));
}

// Whether `bytes` is in the normalization form (`nk_encoding_is_normalized`).
static VALUE encoding_is_normalized(VALUE self, VALUE form, VALUE bytes, VALUE mode) {
  StringValue(bytes);
  nk_charset_mode_t m = get_mode(mode);
  nk_normalization_form_t f = (nk_normalization_form_t)NUM2INT(form);
  bool normalized;
  nk_error_t err =
    nk_encoding_is_normalized(naraku_encoding_get(self), m, f, BYTES_PTR(bytes), BYTES_LEN(bytes), &normalized);
  if (err != NK_SUCCESS) {
    naraku_raise_error(err);
  }
  return NK_RBOOL(normalized);
}

// The length of the text before the first piece that the normalization
// changes (`nk_encoding_normalized_span`).
static VALUE encoding_normalized_span(VALUE self, VALUE form, VALUE bytes, VALUE mode) {
  StringValue(bytes);
  nk_charset_mode_t m = get_mode(mode);
  nk_normalization_form_t f = (nk_normalization_form_t)NUM2INT(form);
  size_t span;
  nk_error_t err =
    nk_encoding_normalized_span(naraku_encoding_get(self), m, f, BYTES_PTR(bytes), BYTES_LEN(bytes), &span);
  if (err != NK_SUCCESS) {
    naraku_raise_error(err);
  }
  return SIZET2NUM(span);
}

// ----------------------------------------------------------------------------
// Encodings for prism
// ----------------------------------------------------------------------------

const nk_prism_encoding_t* naraku_prism_encoding_of(const nk_encoding_t* enc) {
#define PRISM_ENCODING_OF(name)       \
  if (enc == &nk_encoding_##name) {   \
    return &nk_prism_encoding_##name; \
  }
  NK_PRISM_ENCODING_NAMES(PRISM_ENCODING_OF)
#undef PRISM_ENCODING_OF
  return NULL;
}

/*
 * Whether the encoding has an encoding for prism of the same name, that is,
 * whether `nk_prism_encoding_NAME` (`naraku_prism.h`,
 * `naraku/prism_encodings.h`) exists for it: `true` or `false`. The light
 * parser (`Naraku::Parser#parse_light`) takes only these encodings.
 */
static VALUE encoding_has_prism_encoding_p(VALUE self) {
  return NK_RBOOL(naraku_prism_encoding_of(naraku_encoding_get(self)) != NULL);
}

// ----------------------------------------------------------------------------
// `Naraku::Encoding::HeadCache`
// ----------------------------------------------------------------------------

/*
 * A cache for the text `bytes` (copied), with the storage of `words` 64-bit
 * words for the heads at the offsets below `words * 64`
 * (`nk_head_cache_init`). The cache takes the scheme of the encoding that
 * first uses it (`Naraku::Encoding#char_head_cached`), which raises
 * `ArgumentError` when it is used with an encoding of another scheme. Raises
 * `ArgumentError` for a negative `words`.
 */
static VALUE head_cache_s_new(VALUE klass, VALUE bytes, VALUE words) {
  StringValue(bytes);
  long w = NUM2LONG(words);
  if (w < 0) {
    rb_raise(rb_eArgError, "negative capacity");
  }

  head_cache_t* data = ALLOC(head_cache_t);
  data->scheme = HEAD_CACHE_NO_SCHEME;
  data->len = BYTES_LEN(bytes);
  data->bytes = ALLOC_N(uint8_t, data->len > 0 ? data->len : 1);
  memcpy(data->bytes, BYTES_PTR(bytes), data->len);
  uint64_t* bits = w > 0 ? ALLOC_N(uint64_t, (size_t)w) : NULL;
  nk_head_cache_init(&data->cache, bits, (size_t)w);
  return TypedData_Wrap_Struct(klass, &head_cache_type, data);
}

/*
 * The offset of the text before which the heads of all the characters are
 * recorded in the cache (`nk_head_cache_t`), which is always a head: 0 for a
 * new cache.
 */
static VALUE head_cache_filled_to(VALUE self) {
  head_cache_t* data = (head_cache_t*)rb_check_typeddata(self, &head_cache_type);
  return SIZET2NUM(data->cache.filled_to);
}

// ============================================================================
//
// Init
//
// ============================================================================

/* Defines the encoding `enc` as the constant `const_name` of `Naraku::Encoding`, with `name` as its name. */
static void define_encoding(const char* const_name, const char* name, const nk_encoding_t* enc) {
  VALUE obj = TypedData_Wrap_Struct(naraku_cEncoding, &encoding_type, (void*)enc);
  rb_ivar_set(obj, rb_intern("@name"), rb_obj_freeze(rb_str_new_cstr(name)));
  rb_define_const(naraku_cEncoding, const_name, obj);
}

void Init_naraku_encoding(void) {
  naraku_cEncoding = rb_define_class_under(rb_mNaraku, "Encoding", rb_cObject);
  rb_undef_alloc_func(naraku_cEncoding);

  rb_define_singleton_method(naraku_cEncoding, "prop_lookup", encoding_s_prop_lookup, 1);
  rb_define_singleton_method(naraku_cEncoding, "prop_name_lookup", encoding_s_prop_name_lookup, 1);
  rb_define_singleton_method(naraku_cEncoding, "_scheme_info", encoding_s_scheme_info, 1);
  rb_define_singleton_method(
    naraku_cEncoding,
    "_unicode_upper_or_titlecase?",
    encoding_s_unicode_upper_or_titlecase_p,
    2
  );

  rb_define_method(naraku_cEncoding, "_scheme", encoding_scheme, 0);
  rb_define_method(naraku_cEncoding, "_next_char", encoding_next_char, 1);
  rb_define_method(naraku_cEncoding, "next_valid", encoding_next_valid, 1);
  rb_define_method(naraku_cEncoding, "_scan", encoding_scan, 1);
  rb_define_method(naraku_cEncoding, "count", encoding_count, 1);
  rb_define_method(naraku_cEncoding, "offset_of", encoding_offset_of, 2);
  rb_define_method(naraku_cEncoding, "count_valid", encoding_count_valid, 1);
  rb_define_method(naraku_cEncoding, "_case_map", encoding_case_map, 6);
  rb_define_method(naraku_cEncoding, "_case_map_code", encoding_case_map_code, 4);
  rb_define_method(naraku_cEncoding, "offset_of_valid", encoding_offset_of_valid, 2);
  rb_define_method(naraku_cEncoding, "invalid_span", encoding_invalid_span, 1);
  rb_define_method(naraku_cEncoding, "char_head", encoding_char_head, 2);
  rb_define_method(naraku_cEncoding, "char_head_cached", encoding_char_head_cached, 2);
  rb_define_method(naraku_cEncoding, "_encode", encoding_encode, 2);

  rb_define_method(naraku_cEncoding, "_prop_kind", encoding_prop_kind, 2);
  rb_define_method(naraku_cEncoding, "_has?", encoding_has, 3);
  rb_define_method(naraku_cEncoding, "_starts_constant?", encoding_starts_constant_p, 3);
  rb_define_method(naraku_cEncoding, "_prop_ranges", encoding_prop_ranges, 2);
  rb_define_method(naraku_cEncoding, "_fold", encoding_fold, 3);
  rb_define_method(naraku_cEncoding, "_unfold", encoding_unfold, 4);
  rb_define_method(naraku_cEncoding, "_fold_classes", encoding_fold_classes, 2);
  rb_define_method(naraku_cEncoding, "_normalize", encoding_normalize, 4);
  rb_define_method(naraku_cEncoding, "_normalized?", encoding_is_normalized, 3);
  rb_define_method(naraku_cEncoding, "_normalized_span", encoding_normalized_span, 3);
  rb_define_method(naraku_cEncoding, "_grapheme_boundaries", encoding_grapheme_boundaries, 2);
  rb_define_method(naraku_cEncoding, "_grapheme_count", encoding_grapheme_count, 2);
  rb_define_method(naraku_cEncoding, "_grapheme_boundary?", encoding_grapheme_is_boundary, 3);
  rb_define_method(naraku_cEncoding, "_grapheme_next_boundary", encoding_grapheme_next_boundary, 3);
  rb_define_method(naraku_cEncoding, "_grapheme_prev_boundary", encoding_grapheme_prev_boundary, 3);
  rb_define_method(naraku_cEncoding, "_string_prop_kind", encoding_string_prop_kind, 2);
  rb_define_method(naraku_cEncoding, "_string_prop_strings", encoding_string_prop_strings, 2);
  rb_define_method(naraku_cEncoding, "_char_name_lookup", encoding_char_name_lookup, 2);
  rb_define_method(naraku_cEncoding, "single_byte_char?", encoding_single_byte_char_p, 1);
  rb_define_method(naraku_cEncoding, "can_be_non_first_byte?", encoding_can_be_non_first_byte_p, 1);
  rb_define_method(naraku_cEncoding, "has_prism_encoding?", encoding_has_prism_encoding_p, 0);

  /* The number of the schemes (`NK_SCHEME_COUNT`), the size of `SCHEMES`. */
  rb_define_const(naraku_cEncoding, "SCHEME_COUNT", INT2FIX(NK_SCHEME_COUNT));
  /*
   * The maximum length of a character in any scheme, in bytes
   * (`NK_SCHEME_MAX_CHAR_LEN`), the default capacity of `encode_with_status`.
   */
  rb_define_const(naraku_cEncoding, "MAX_CHAR_LEN", INT2FIX(NK_SCHEME_MAX_CHAR_LEN));
  /*
   * The maximum number of the codes that a code folds to (`NK_MAX_FOLD_LEN`),
   * the largest size of the result of `fold` and of the codes of `unfold`.
   */
  rb_define_const(naraku_cEncoding, "MAX_FOLD_LEN", INT2FIX(NK_MAX_FOLD_LEN));
  /*
   * The version of Unicode of the Unicode charset (`NK_UNICODE_VERSION`), as
   * `(major << 16) | (minor << 8) | update`.
   */
  rb_define_const(naraku_cEncoding, "UNICODE_VERSION", UINT2NUM(NK_UNICODE_VERSION));
  /*
   * The oldest version of Unicode that `Encoding.unicode_upper_or_titlecase?`
   * and `starts_constant?` answer for (`NK_UNICODE_OLDEST_VERSION`), in the
   * form of `UNICODE_VERSION`.
   */
  rb_define_const(naraku_cEncoding, "UNICODE_OLDEST_VERSION", UINT2NUM(NK_UNICODE_OLDEST_VERSION));
  /*
   * The bit of `flags` set when the bytes 0x00..0x7F are the ASCII characters
   * (`NK_SCHEME_FLAG_ASCII_COMPATIBLE`, `ascii_compatible?`).
   */
  rb_define_const(naraku_cEncoding, "FLAG_ASCII_COMPATIBLE", INT2FIX(NK_SCHEME_FLAG_ASCII_COMPATIBLE));
  /*
   * The bit of `flags` set when the codes are the code points of Unicode
   * (`NK_SCHEME_FLAG_UNICODE_CODES`, `unicode?`).
   */
  rb_define_const(naraku_cEncoding, "FLAG_UNICODE_CODES", INT2FIX(NK_SCHEME_FLAG_UNICODE_CODES));
  /*
   * The bit of `flags` set when all the characters have the same length
   * (`NK_SCHEME_FLAG_FIXED_WIDTH`, `fixed_width?`).
   */
  rb_define_const(naraku_cEncoding, "FLAG_FIXED_WIDTH", INT2FIX(NK_SCHEME_FLAG_FIXED_WIDTH));
  /*
   * The bit of `flags` set when the bytes near a position decide the head of
   * the character there (`NK_SCHEME_FLAG_SELF_SYNC`, `self_sync?`).
   */
  rb_define_const(naraku_cEncoding, "FLAG_SELF_SYNC", INT2FIX(NK_SCHEME_FLAG_SELF_SYNC));
  /*
   * The bit of `flags` set when the head of a character needs the parity from
   * the start of the text, e.g. in UTF-16 (`NK_SCHEME_FLAG_BACK_NEEDS_START`).
   */
  rb_define_const(naraku_cEncoding, "FLAG_BACK_NEEDS_START", INT2FIX(NK_SCHEME_FLAG_BACK_NEEDS_START));
  /*
   * The bit of `flags` set when finding the head of a character may scan back
   * to the start of the text, e.g. in Shift_JIS (`NK_SCHEME_FLAG_BACK_LINEAR`,
   * `back_linear?`).
   */
  rb_define_const(naraku_cEncoding, "FLAG_BACK_LINEAR", INT2FIX(NK_SCHEME_FLAG_BACK_LINEAR));
  /*
   * The bit of `flags` set when the scheme is declared but not implemented
   * yet (`NK_SCHEME_FLAG_UNIMPLEMENTED`).
   */
  rb_define_const(naraku_cEncoding, "FLAG_UNIMPLEMENTED", INT2FIX(NK_SCHEME_FLAG_UNIMPLEMENTED));
  /*
   * The bit of `flags` set when, with the compat charset, `\p{...}` accepts
   * the names of the Japanese scripts (Latin, Greek, Cyrillic, Hiragana,
   * Katakana and Han) besides the POSIX ones, as in Shift_JIS and EUC-JP
   * (`NK_SCHEME_FLAG_COMPAT_JIS_SCRIPT_NAMES`).
   */
  rb_define_const(naraku_cEncoding, "FLAG_COMPAT_JIS_SCRIPT_NAMES", INT2FIX(NK_SCHEME_FLAG_COMPAT_JIS_SCRIPT_NAMES));

  define_encoding("ASCII_8BIT", "ASCII-8BIT", &nk_encoding_ascii_8bit);
  define_encoding("US_ASCII", "US-ASCII", &nk_encoding_us_ascii);
  define_encoding("UTF_8", "UTF-8", &nk_encoding_utf_8);
  define_encoding("ISO_8859_1", "ISO-8859-1", &nk_encoding_iso_8859_1);
  define_encoding("SHIFT_JIS", "Shift_JIS", &nk_encoding_shift_jis);
  define_encoding("EUC_JP", "EUC-JP", &nk_encoding_euc_jp);
  define_encoding("WINDOWS_31J", "Windows-31J", &nk_encoding_windows_31j);
  define_encoding("SJIS_DOCOMO", "SJIS-DoCoMo", &nk_encoding_sjis_docomo);
  define_encoding("SJIS_KDDI", "SJIS-KDDI", &nk_encoding_sjis_kddi);
  define_encoding("SJIS_SOFTBANK", "SJIS-SoftBank", &nk_encoding_sjis_softbank);
  define_encoding("CP51932", "CP51932", &nk_encoding_cp51932);
  define_encoding("EUCJP_MS", "eucJP-ms", &nk_encoding_eucjp_ms);
  define_encoding("EUC_JIS_2004", "EUC-JIS-2004", &nk_encoding_euc_jis_2004);
  define_encoding("SHIFT_JIS_2004", "Shift_JIS-2004", &nk_encoding_shift_jis_2004);
  define_encoding("UTF_16LE", "UTF-16LE", &nk_encoding_utf_16le);
  define_encoding("UTF_16BE", "UTF-16BE", &nk_encoding_utf_16be);
  define_encoding("UTF_32LE", "UTF-32LE", &nk_encoding_utf_32le);
  define_encoding("UTF_32BE", "UTF-32BE", &nk_encoding_utf_32be);
  define_encoding("CESU_8", "CESU-8", &nk_encoding_cesu_8);
  define_encoding("WTF_8", "WTF-8", &nk_encoding_wtf_8);
  define_encoding("WTF_16LE", "WTF-16LE", &nk_encoding_wtf_16le);
  define_encoding("WTF_16BE", "WTF-16BE", &nk_encoding_wtf_16be);
  define_encoding("UTF8_MAC", "UTF8-MAC", &nk_encoding_utf8_mac);
  define_encoding("UTF8_DOCOMO", "UTF8-DoCoMo", &nk_encoding_utf8_docomo);
  define_encoding("UTF8_KDDI", "UTF8-KDDI", &nk_encoding_utf8_kddi);
  define_encoding("UTF8_SOFTBANK", "UTF8-SoftBank", &nk_encoding_utf8_softbank);

  // ---- Korean (EUC-KR, CP949)
  define_encoding("EUC_KR", "EUC-KR", &nk_encoding_euc_kr);
  define_encoding("CP949", "CP949", &nk_encoding_cp949);

  // ---- Simplified Chinese (GB2312, GB12345, GBK, GB18030)
  define_encoding("GB2312", "GB2312", &nk_encoding_gb2312);
  define_encoding("GB12345", "GB12345", &nk_encoding_gb12345);
  define_encoding("GBK", "GBK", &nk_encoding_gbk);
  define_encoding("GB18030", "GB18030", &nk_encoding_gb18030);

  // ---- Traditional Chinese (Big5, CP950, Big5-HKSCS, CP951, Big5-UAO, EUC-TW)
  define_encoding("BIG5", "Big5", &nk_encoding_big5);
  define_encoding("CP950", "CP950", &nk_encoding_cp950);
  define_encoding("BIG5_HKSCS", "Big5-HKSCS", &nk_encoding_big5_hkscs);
  define_encoding("CP951", "CP951", &nk_encoding_cp951);
  define_encoding("BIG5_UAO", "Big5-UAO", &nk_encoding_big5_uao);
  define_encoding("EUC_TW", "EUC-TW", &nk_encoding_euc_tw);

  // ---- Special (MacJapanese, Emacs-Mule)
  define_encoding("MAC_JAPANESE", "MacJapanese", &nk_encoding_mac_japanese);
  define_encoding("EMACS_MULE", "Emacs-Mule", &nk_encoding_emacs_mule);
  define_encoding("STATELESS_ISO_2022_JP", "stateless-ISO-2022-JP", &nk_encoding_stateless_iso_2022_jp);
  define_encoding("STATELESS_ISO_2022_JP_KDDI", "stateless-ISO-2022-JP-KDDI", &nk_encoding_stateless_iso_2022_jp_kddi);

  // ---- Single-byte (the remaining single-byte encodings)
  define_encoding("ISO_8859_2", "ISO-8859-2", &nk_encoding_iso_8859_2);
  define_encoding("ISO_8859_3", "ISO-8859-3", &nk_encoding_iso_8859_3);
  define_encoding("ISO_8859_4", "ISO-8859-4", &nk_encoding_iso_8859_4);
  define_encoding("ISO_8859_5", "ISO-8859-5", &nk_encoding_iso_8859_5);
  define_encoding("ISO_8859_6", "ISO-8859-6", &nk_encoding_iso_8859_6);
  define_encoding("ISO_8859_7", "ISO-8859-7", &nk_encoding_iso_8859_7);
  define_encoding("ISO_8859_8", "ISO-8859-8", &nk_encoding_iso_8859_8);
  define_encoding("ISO_8859_9", "ISO-8859-9", &nk_encoding_iso_8859_9);
  define_encoding("ISO_8859_10", "ISO-8859-10", &nk_encoding_iso_8859_10);
  define_encoding("ISO_8859_11", "ISO-8859-11", &nk_encoding_iso_8859_11);
  define_encoding("ISO_8859_13", "ISO-8859-13", &nk_encoding_iso_8859_13);
  define_encoding("ISO_8859_14", "ISO-8859-14", &nk_encoding_iso_8859_14);
  define_encoding("ISO_8859_15", "ISO-8859-15", &nk_encoding_iso_8859_15);
  define_encoding("ISO_8859_16", "ISO-8859-16", &nk_encoding_iso_8859_16);
  define_encoding("WINDOWS_1250", "Windows-1250", &nk_encoding_windows_1250);
  define_encoding("WINDOWS_1251", "Windows-1251", &nk_encoding_windows_1251);
  define_encoding("WINDOWS_1252", "Windows-1252", &nk_encoding_windows_1252);
  define_encoding("WINDOWS_1253", "Windows-1253", &nk_encoding_windows_1253);
  define_encoding("WINDOWS_1254", "Windows-1254", &nk_encoding_windows_1254);
  define_encoding("WINDOWS_1255", "Windows-1255", &nk_encoding_windows_1255);
  define_encoding("WINDOWS_1256", "Windows-1256", &nk_encoding_windows_1256);
  define_encoding("WINDOWS_1257", "Windows-1257", &nk_encoding_windows_1257);
  define_encoding("WINDOWS_1258", "Windows-1258", &nk_encoding_windows_1258);
  define_encoding("WINDOWS_874", "Windows-874", &nk_encoding_windows_874);
  define_encoding("KOI8_R", "KOI8-R", &nk_encoding_koi8_r);
  define_encoding("KOI8_U", "KOI8-U", &nk_encoding_koi8_u);
  define_encoding("TIS_620", "TIS-620", &nk_encoding_tis_620);
  define_encoding("IBM437", "IBM437", &nk_encoding_ibm437);
  define_encoding("IBM720", "IBM720", &nk_encoding_ibm720);
  define_encoding("IBM737", "IBM737", &nk_encoding_ibm737);
  define_encoding("IBM775", "IBM775", &nk_encoding_ibm775);
  define_encoding("CP850", "CP850", &nk_encoding_cp850);
  define_encoding("IBM852", "IBM852", &nk_encoding_ibm852);
  define_encoding("CP852", "CP852", &nk_encoding_cp852);
  define_encoding("IBM855", "IBM855", &nk_encoding_ibm855);
  define_encoding("CP855", "CP855", &nk_encoding_cp855);
  define_encoding("IBM857", "IBM857", &nk_encoding_ibm857);
  define_encoding("IBM860", "IBM860", &nk_encoding_ibm860);
  define_encoding("IBM861", "IBM861", &nk_encoding_ibm861);
  define_encoding("IBM862", "IBM862", &nk_encoding_ibm862);
  define_encoding("IBM863", "IBM863", &nk_encoding_ibm863);
  define_encoding("IBM864", "IBM864", &nk_encoding_ibm864);
  define_encoding("IBM865", "IBM865", &nk_encoding_ibm865);
  define_encoding("IBM866", "IBM866", &nk_encoding_ibm866);
  define_encoding("IBM869", "IBM869", &nk_encoding_ibm869);
  define_encoding("MAC_CENT_EURO", "macCentEuro", &nk_encoding_mac_cent_euro);
  define_encoding("MAC_CROATIAN", "macCroatian", &nk_encoding_mac_croatian);
  define_encoding("MAC_CYRILLIC", "macCyrillic", &nk_encoding_mac_cyrillic);
  define_encoding("MAC_GREEK", "macGreek", &nk_encoding_mac_greek);
  define_encoding("MAC_ICELAND", "macIceland", &nk_encoding_mac_iceland);
  define_encoding("MAC_ROMAN", "macRoman", &nk_encoding_mac_roman);
  define_encoding("MAC_ROMANIA", "macRomania", &nk_encoding_mac_romania);
  define_encoding("MAC_THAI", "macThai", &nk_encoding_mac_thai);
  define_encoding("MAC_TURKISH", "macTurkish", &nk_encoding_mac_turkish);
  define_encoding("MAC_UKRAINE", "macUkraine", &nk_encoding_mac_ukraine);
  define_encoding("GB1988", "GB1988", &nk_encoding_gb1988);

  /*
   * A cache of the heads of the characters of a text for
   * `Naraku::Encoding#char_head_cached` (`nk_head_cache_t`): a copy of the
   * text and the storage of the cache. A cache is valid only for one scheme
   * (`Naraku::Encoding#scheme`), the one of the encoding that first uses it:
   * the encodings of that scheme may share it, and the others raise
   * `ArgumentError`.
   */
  naraku_cHeadCache = rb_define_class_under(naraku_cEncoding, "HeadCache", rb_cObject);
  rb_undef_alloc_func(naraku_cHeadCache);
  rb_define_singleton_method(naraku_cHeadCache, "new", head_cache_s_new, 2);
  rb_define_method(naraku_cHeadCache, "filled_to", head_cache_filled_to, 0);
}
