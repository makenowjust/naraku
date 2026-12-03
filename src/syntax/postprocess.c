#include <naraku_syntax.h>
#include <internal/naraku_arena_internal.h>
#include <internal/naraku_syntax_internal.h>

#include <stdint.h>
#include <string.h>

#define CAPTURE_NAMES_MAP_MIN_BUCKETS 16

static inline bool checked_add_size(size_t left, size_t right, size_t* out) {
  if (left > SIZE_MAX - right) {
    return false;
  }
  *out = left + right;
  return true;
}

static inline bool checked_mul_size(size_t left, size_t right, size_t* out) {
  if (left != 0 && right > SIZE_MAX / left) {
    return false;
  }
  *out = left * right;
  return true;
}

static inline bool can_mul_size(size_t left, size_t right) {
  return left == 0 || right <= SIZE_MAX / left;
}

static inline bool should_rehash_after_put(const nk_capture_names_map_t* map, bool* out_should_rehash) {
  size_t used_after_put = 0;
  if (!checked_add_size(map->buckets_used, 1, &used_after_put)) {
    return false;
  }

  // Rehash threshold is 70%: ceil(map->buckets_len * 7 / 10), computed without overflow.
  size_t q = map->buckets_len / 10;
  size_t r = map->buckets_len % 10;

  size_t base = 0;
  if (!checked_mul_size(q, 7, &base)) {
    return false;
  }
  size_t threshold = 0;
  if (!checked_add_size(base, (r * 7 + 9) / 10, &threshold)) {
    return false;
  }

  *out_should_rehash = used_after_put >= threshold;
  return true;
}

static bool pbuf_equal(const nk_pbuf_t* left, const nk_pbuf_t* right) {
  size_t left_len = (size_t)(left->bytes_end - left->bytes);
  size_t right_len = (size_t)(right->bytes_end - right->bytes);
  return left_len == right_len && memcmp(left->bytes, right->bytes, left_len) == 0;
}

static uint64_t pbuf_hash(const nk_pbuf_t* pbuf) {
  uint64_t h = 1469598103934665603ULL;
  for (const uint8_t* p = pbuf->bytes; p < pbuf->bytes_end; p++) {
    h ^= *p;
    h *= 1099511628211ULL;
  }
  return h;
}

static nk_error_t capture_names_map_init(nk_arena_t* arena, nk_capture_names_map_t** out_map) {
  nk_capture_names_map_t* map = NULL;
  nk_error_t err = ink_arena_alloc(arena, sizeof(nk_capture_names_map_t), (void**)&map);
  if (err != NK_SUCCESS) {
    return err;
  }
  if (!can_mul_size(CAPTURE_NAMES_MAP_MIN_BUCKETS, sizeof(ink_capture_names_map_bucket_t))) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  err = ink_arena_calloc(
    arena,
    CAPTURE_NAMES_MAP_MIN_BUCKETS * sizeof(ink_capture_names_map_bucket_t),
    (void**)&map->buckets
  );
  if (err != NK_SUCCESS) {
    return err;
  }
  map->buckets_len = CAPTURE_NAMES_MAP_MIN_BUCKETS;
  map->buckets_used = 0;
  *out_map = map;
  return NK_SUCCESS;
}

static nk_error_t capture_names_map_rehash(nk_arena_t* arena, nk_capture_names_map_t* map, size_t new_len) {
  if (new_len == 0) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }

  ink_capture_names_map_bucket_t* old_buckets = map->buckets;
  size_t old_len = map->buckets_len;
  if (!can_mul_size(new_len, sizeof(ink_capture_names_map_bucket_t))) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  ink_capture_names_map_bucket_t* new_buckets = NULL;
  nk_error_t err = ink_arena_calloc(arena, new_len * sizeof(ink_capture_names_map_bucket_t), (void**)&new_buckets);
  if (err != NK_SUCCESS) {
    return err;
  }

  map->buckets = new_buckets;
  map->buckets_len = new_len;
  map->buckets_used = 0;

  for (size_t i = 0; i < old_len; i++) {
    ink_capture_names_map_bucket_t* old = &old_buckets[i];
    if (!old->in_use) {
      continue;
    }

    uint64_t h = pbuf_hash(&old->name_buf);
    size_t index = (size_t)(h % map->buckets_len);
    while (map->buckets[index].in_use) {
      index = (index + 1) % map->buckets_len;
    }
    map->buckets[index] = *old;
    map->buckets[index].in_use = true;
    map->buckets_used++;
  }

  return NK_SUCCESS;
}

static nk_error_t
capture_names_map_get(const nk_capture_names_map_t* map, const nk_pbuf_t* name_buf, size_t* out_index) {
  if (map == NULL || map->buckets_len == 0) {
    return NK_ERR_UNDEFINED_BACK_REF;
  }

  uint64_t h = pbuf_hash(name_buf);
  size_t index = (size_t)(h % map->buckets_len);
  for (size_t i = 0; i < map->buckets_len; i++) {
    const ink_capture_names_map_bucket_t* bucket = &map->buckets[index];
    if (!bucket->in_use) {
      return NK_ERR_UNDEFINED_BACK_REF;
    }

    if (pbuf_equal(&bucket->name_buf, name_buf)) {
      *out_index = bucket->capture_entry_index;
      return NK_SUCCESS;
    }
    index = (index + 1) % map->buckets_len;
  }

  return NK_ERR_UNDEFINED_BACK_REF;
}

static nk_error_t capture_names_map_put(
  nk_arena_t* arena,
  nk_capture_names_map_t* map,
  const nk_pbuf_t* name_buf,
  size_t capture_entry_index
) {
  bool rehash = false;
  if (!should_rehash_after_put(map, &rehash)) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  if (rehash) {
    size_t new_buckets_len = 0;
    if (!checked_mul_size(map->buckets_len, 2, &new_buckets_len)) {
      return NK_ERR_MEMORY_ALLOCATION_FAILED;
    }
    nk_error_t err = capture_names_map_rehash(arena, map, new_buckets_len);
    if (err != NK_SUCCESS) {
      return err;
    }
  }

  uint64_t h = pbuf_hash(name_buf);
  size_t index = (size_t)(h % map->buckets_len);
  for (size_t i = 0; i < map->buckets_len; i++) {
    ink_capture_names_map_bucket_t* bucket = &map->buckets[index];
    if (!bucket->in_use) {
      bucket->name_buf = *name_buf;
      bucket->capture_entry_index = capture_entry_index;
      bucket->in_use = true;
      map->buckets_used++;
      return NK_SUCCESS;
    }

    if (pbuf_equal(&bucket->name_buf, name_buf)) {
      bucket->capture_entry_index = capture_entry_index;
      return NK_SUCCESS;
    }

    index = (index + 1) % map->buckets_len;
  }
  return NK_ERR_INTERNAL_ERROR;
}

static inline void set_error_span_from_node(nk_parser_t* parser, nk_node_t* node) {
  parser->error_bytes = parser->pattern_bytes_begin + node->base.span_offset;
  parser->error_bytes_end = parser->error_bytes + node->base.span_length;
}

// ==========================================================================
//
// The names of the properties (`\p{...}`):
//
// ==========================================================================

static inline void set_error_span_from_offsets(nk_parser_t* parser, size_t offset, size_t length) {
  parser->error_bytes = parser->pattern_bytes_begin + offset;
  parser->error_bytes_end = parser->error_bytes + length;
}

// Converts a name (in the encoding of the pattern) into ASCII bytes for a
// lookup. False if it has a character out of ASCII or is too long.
static bool
name_to_ascii(const nk_parser_t* parser, const nk_pbuf_t* name_buf, uint8_t* out, size_t cap, size_t* out_len) {
  size_t len = 0;
  const uint8_t* bytes = name_buf->bytes;
  while (bytes < name_buf->bytes_end) {
    nk_char_t r = nk_scheme_next(parser->enc->scheme, bytes, (size_t)(name_buf->bytes_end - bytes));
    if (r.status != NK_CHAR_VALID || r.code >= 0x80 || len >= cap) {
      return false;
    }
    out[len++] = (uint8_t)r.code;
    bytes += r.len;
  }
  *out_len = len;
  return true;
}

// ==========================================================================
//
// The names of characters (`\x{...}`):
//
// ==========================================================================

/**
 * Looks up the name of `\x{...}` at a place whose charset is of `mode`. A
 * named character sequence (two or more characters) is only under
 * `class_sets`.
 */
static nk_error_t resolve_char_name(
  nk_parser_t* parser,
  const nk_char_name_ref_t* ref,
  nk_charset_mode_t mode,
  bool class_sets,
  nk_char_name_t* out_char_name
) {
  uint8_t ascii_bytes[256];
  size_t ascii_bytes_len = 0;
  nk_error_t err = NK_ERR_INVALID_CHAR_NAME;
  if (name_to_ascii(parser, &ref->name_buf, ascii_bytes, sizeof(ascii_bytes), &ascii_bytes_len)) {
    err = nk_encoding_char_name_lookup(parser->enc, mode, ascii_bytes, ascii_bytes_len, out_char_name);
  }

  switch (err) {
    case NK_SUCCESS:
      break;
    case NK_ERR_INVALID_CHAR_NAME:
      set_error_span_from_offsets(parser, ref->name_offset, ref->name_length);
      return NK_ERR_INVALID_CHAR_NAME_IN_PATTERN;
    case NK_ERR_CHAR_NAME_NOT_IN_ENCODING:
      set_error_span_from_offsets(parser, ref->name_offset, ref->name_length);
      return NK_ERR_CHAR_NAME_NOT_IN_ENCODING_IN_PATTERN;
    case NK_ERR_UNSUPPORTED_ENCODING:
      // The compat charset of a non-Unicode encoding has no mapping to Unicode.
      set_error_span_from_offsets(parser, ref->name_offset, ref->name_length);
      return NK_ERR_UNSUPPORTED_CHAR_NAME_IN_PATTERN;
    default:
      return err;
  }

  if (out_char_name->kind == NK_CHAR_NAME_SEQUENCE && !class_sets) {
    set_error_span_from_offsets(parser, ref->name_offset, ref->name_length);
    return NK_ERR_CLASS_SETS_REQUIRED;
  }
  return NK_SUCCESS;
}

// Makes a `\x{...}` node a literal of its characters.
static nk_error_t resolve_char_name_node(nk_parser_t* parser, nk_node_t* node) {
  nk_char_settings_t char_settings = node->char_name.char_settings;
  nk_char_name_ref_t name = node->char_name.name;
  nk_char_name_t char_name;
  nk_error_t err = resolve_char_name(parser, &name, char_settings.charset_mode, node->char_name.class_sets, &char_name);
  if (err != NK_SUCCESS) {
    return err;
  }

  nk_pbuf_t buf = {.type = NK_PBUF_VIEW, .cap = 0, .bytes = NULL, .bytes_end = NULL};
  for (uint32_t i = 1; i <= char_name.string[0]; i++) {
    err = ink_pbuf_append_code(&parser->arena, &buf, parser->scheme, char_name.string[i]);
    if (err != NK_SUCCESS) {
      return err;
    }
  }

  node->base.type = NK_NODE_TYPE_LITERAL;
  node->literal.buf = buf;
  node->literal.char_settings = char_settings;
  return NK_SUCCESS;
}

static inline bool same_char_settings(const nk_char_settings_t* a, const nk_char_settings_t* b) {
  return a->is_ignore_case == b->is_ignore_case && a->fold_flags == b->fold_flags && a->charset_mode == b->charset_mode;
}

// Joins the literals next to each other in `concat` (of the same settings) (e.g., of `a\x{...}b`),
// as the escapes do not cut a run of literals.
static nk_error_t join_adjacent_literals(nk_parser_t* parser, nk_node_t* concat) {
  size_t len = 0;
  for (size_t i = 0; i < concat->concat.children_len; i++) {
    nk_node_t* child = concat->concat.children[i];
    if (
      len > 0 && child->base.type == NK_NODE_TYPE_LITERAL &&
      concat->concat.children[len - 1]->base.type == NK_NODE_TYPE_LITERAL &&
      same_char_settings(&concat->concat.children[len - 1]->literal.char_settings, &child->literal.char_settings)
    ) {
      nk_node_t* last = concat->concat.children[len - 1];
      nk_error_t err = ink_pbuf_append(&parser->arena, &last->literal.buf, &child->literal.buf);
      if (err != NK_SUCCESS) {
        return err;
      }
      last->base.span_length = child->base.span_offset + child->base.span_length - last->base.span_offset;
      continue;
    }
    concat->concat.children[len++] = child;
  }
  concat->concat.children_len = len;
  if (len == 1) {
    // One literal is left: the concatenation becomes it (a node has the size
    // of any node).
    *concat = *concat->concat.children[0];
  }
  return NK_SUCCESS;
}

// Resolves an end of a range given by `\x{...}`: one character.
static nk_error_t resolve_range_end_name(
  nk_parser_t* parser,
  const nk_char_name_ref_t* ref,
  nk_charset_mode_t mode,
  bool class_sets,
  uint32_t* out_code
) {
  nk_char_name_t char_name;
  nk_error_t err = resolve_char_name(parser, ref, mode, class_sets, &char_name);
  if (err != NK_SUCCESS) {
    return err;
  }
  if (char_name.kind != NK_CHAR_NAME_CHAR) {
    set_error_span_from_offsets(parser, ref->name_offset, ref->name_length);
    return NK_ERR_INVALID_CHAR_CLASS_RANGE;
  }
  *out_code = char_name.string[1];
  return NK_SUCCESS;
}

/**
 * Whether the name of the property `char_prop` may be used in `\p{...}` with the
 * charset of `mode` and the scheme `scheme` (as Ruby does):
 *
 * - The consistent mode, and the compat mode with a scheme of Unicode: all
 *   the names of Unicode (but Newline, which is internal).
 * - The compat mode with the schemes of the Japanese encodings
 *   (`NK_SCHEME_FLAG_COMPAT_JIS_SCRIPT_NAMES`): the POSIX names (but
 *   XPosixPunct, which is the internal property of `[[:punct:]]`), and Latin,
 *   Greek, Cyrillic, Hiragana, Katakana and Han.
 * - The compat mode with the other schemes: the POSIX names.
 */
static bool char_prop_name_allowed(nk_charset_mode_t mode, nk_scheme_t scheme, nk_char_prop_t char_prop) {
  if (char_prop > NK_MAX_CHAR_PROP) {
    return false;
  }
  nk_scheme_flag_t flags = nk_scheme_info(scheme)->flags;
  if (mode == NK_CHARSET_CONSISTENT || (flags & NK_SCHEME_FLAG_UNICODE_CODES) != 0) {
    return char_prop != NK_CHAR_PROP_NEWLINE;
  }
  if (char_prop >= NK_CHAR_PROP_ALPHA && char_prop <= NK_CHAR_PROP_PUNCT) {
    return char_prop != NK_CHAR_PROP_XPOSIXPUNCT;
  }
  if ((flags & NK_SCHEME_FLAG_COMPAT_JIS_SCRIPT_NAMES) != 0) {
    return char_prop == NK_CHAR_PROP_SCRIPT_LATIN || char_prop == NK_CHAR_PROP_SCRIPT_GREEK ||
           char_prop == NK_CHAR_PROP_SCRIPT_CYRILLIC || char_prop == NK_CHAR_PROP_SCRIPT_HIRAGANA ||
           char_prop == NK_CHAR_PROP_SCRIPT_KATAKANA || char_prop == NK_CHAR_PROP_SCRIPT_HAN;
  }
  return false;
}

/**
 * Resolves the name of `\p{...}` (`name_buf`, at `name_offset` of
 * `name_length` bytes in the pattern, in the escape at `escape_offset` of
 * `escape_length` bytes) at a place whose charset is of `mode`: a property of
 * characters that the charset may name, or, under `class_sets`, a property of
 * strings that the charset has, not negated.
 */
static nk_error_t resolve_prop_name(
  nk_parser_t* parser,
  const nk_pbuf_t* name_buf,
  size_t name_offset,
  size_t name_length,
  size_t escape_offset,
  size_t escape_length,
  nk_charset_mode_t mode,
  bool class_sets,
  bool is_positive,
  nk_prop_name_t* out_prop
) {
  uint8_t ascii_bytes[256];
  size_t ascii_bytes_len = 0;
  if (!name_to_ascii(parser, name_buf, ascii_bytes, sizeof(ascii_bytes), &ascii_bytes_len)) {
    set_error_span_from_offsets(parser, name_offset, name_length);
    return NK_ERR_INVALID_CHAR_PROP_NAME_IN_PATTERN;
  }

  nk_error_t err = nk_prop_name_lookup(ascii_bytes, ascii_bytes_len, out_prop);
  if (err == NK_ERR_INVALID_CHAR_PROP_NAME) {
    set_error_span_from_offsets(parser, name_offset, name_length);
    return NK_ERR_INVALID_CHAR_PROP_NAME_IN_PATTERN;
  }
  if (err != NK_SUCCESS) {
    return err;
  }

  if (out_prop->kind == NK_PROP_NAME_CHAR) {
    if (!char_prop_name_allowed(mode, parser->enc->scheme, out_prop->char_prop)) {
      set_error_span_from_offsets(parser, name_offset, name_length);
      return NK_ERR_UNSUPPORTED_CHAR_PROPERTY_IN_PATTERN;
    }
    return NK_SUCCESS;
  }

  // A property of strings, only under `(*class_sets)`.
  if (!class_sets) {
    set_error_span_from_offsets(parser, name_offset, name_length);
    return NK_ERR_CLASS_SETS_REQUIRED;
  }
  nk_strings_t strings;
  err = nk_encoding_string_prop_strings(parser->enc, mode, out_prop->string_prop, &strings);
  if (err == NK_ERR_UNSUPPORTED_CHAR_PROPERTY) {
    set_error_span_from_offsets(parser, name_offset, name_length);
    return NK_ERR_UNSUPPORTED_CHAR_PROPERTY_IN_PATTERN;
  }
  if (err != NK_SUCCESS) {
    return err;
  }
  if (!is_positive) {
    set_error_span_from_offsets(parser, escape_offset, escape_length);
    return NK_ERR_COMPLEMENT_OF_STRINGS;
  }
  return NK_SUCCESS;
}

static nk_error_t resolve_char_prop_node(nk_parser_t* parser, nk_node_t* node) {
  nk_char_prop_node_t* char_prop = &node->char_prop;
  nk_prop_name_t prop;
  nk_error_t err = resolve_prop_name(
    parser,
    &char_prop->name_buf,
    char_prop->name_offset,
    char_prop->name_length,
    node->base.span_offset,
    node->base.span_length,
    char_prop->char_settings.charset_mode,
    char_prop->class_sets,
    char_prop->is_positive,
    &prop
  );
  if (err != NK_SUCCESS) {
    return err;
  }

  if (prop.kind == NK_PROP_NAME_CHAR) {
    char_prop->char_prop = prop.char_prop;
    return NK_SUCCESS;
  }

  nk_char_settings_t char_settings = char_prop->char_settings;
  node->base.type = NK_NODE_TYPE_STRING_PROP;
  node->string_prop.char_settings = char_settings;
  node->string_prop.string_prop = prop.string_prop;
  return NK_SUCCESS;
}

/**
 * Resolves the names in the expression `expr` of a character class whose
 * charset is of `mode`. `*out_may_contain_strings` is whether the set may have
 * a string of two or more characters, as JavaScript decides it: a union or a
 * symmetric difference if some operand may, an intersection if all may, and a
 * difference if the first may. Negating such a set is an error.
 */
static nk_error_t resolve_class_expr(
  nk_parser_t* parser,
  nk_class_expr_t* expr,
  nk_charset_mode_t mode,
  bool class_sets,
  bool* out_may_contain_strings
) {
  *out_may_contain_strings = false;

  switch (expr->type) {
    case NK_CLASS_EXPR_CODE:
    case NK_CLASS_EXPR_CHAR_TYPE:
    case NK_CLASS_EXPR_POSIX_CLASS:
      return NK_SUCCESS;
    case NK_CLASS_EXPR_RANGE:
    {
      if (expr->data.range.begin_name == NULL && expr->data.range.end_name == NULL) {
        return NK_SUCCESS;
      }
      nk_error_t err = NK_SUCCESS;
      if (expr->data.range.begin_name != NULL) {
        err =
          resolve_range_end_name(parser, expr->data.range.begin_name, mode, class_sets, &expr->data.range.begin_code);
      }
      if (err == NK_SUCCESS && expr->data.range.end_name != NULL) {
        err = resolve_range_end_name(parser, expr->data.range.end_name, mode, class_sets, &expr->data.range.end_code);
      }
      if (err != NK_SUCCESS) {
        return err;
      }
      if (expr->data.range.begin_code > expr->data.range.end_code) {
        set_error_span_from_offsets(parser, expr->span_offset, expr->span_length);
        return NK_ERR_CHAR_CLASS_RANGE_OUT_OF_ORDER;
      }
      return NK_SUCCESS;
    }
    case NK_CLASS_EXPR_CHAR_NAME:
    {
      nk_char_name_ref_t name = expr->data.char_name;
      nk_char_name_t char_name;
      nk_error_t err = resolve_char_name(parser, &name, mode, class_sets, &char_name);
      if (err != NK_SUCCESS) {
        return err;
      }
      if (char_name.kind == NK_CHAR_NAME_CHAR) {
        expr->type = NK_CLASS_EXPR_CODE;
        expr->data.code.code = char_name.string[1];
        return NK_SUCCESS;
      }
      size_t codes_len = char_name.string[0];
      void* codes = NULL;
      err = ink_arena_dup(&parser->arena, &char_name.string[1], codes_len * sizeof(uint32_t), &codes);
      if (err != NK_SUCCESS) {
        return err;
      }
      expr->type = NK_CLASS_EXPR_STRING;
      expr->data.string.codes_len = codes_len;
      expr->data.string.codes = (uint32_t*)codes;
      *out_may_contain_strings = true;
      return NK_SUCCESS;
    }
    case NK_CLASS_EXPR_STRING:
      *out_may_contain_strings = true;
      return NK_SUCCESS;
    case NK_CLASS_EXPR_CHAR_PROP:
    {
      nk_prop_name_t prop;
      nk_error_t err = resolve_prop_name(
        parser,
        &expr->data.char_prop.name_buf,
        expr->data.char_prop.name_offset,
        expr->data.char_prop.name_length,
        expr->span_offset,
        expr->span_length,
        mode,
        class_sets,
        expr->data.char_prop.is_positive,
        &prop
      );
      if (err != NK_SUCCESS) {
        return err;
      }
      if (prop.kind == NK_PROP_NAME_CHAR) {
        expr->data.char_prop.char_prop = prop.char_prop;
        return NK_SUCCESS;
      }
      expr->type = NK_CLASS_EXPR_STRING_PROP;
      expr->data.string_prop.string_prop = prop.string_prop;
      *out_may_contain_strings = true;
      return NK_SUCCESS;
    }
    case NK_CLASS_EXPR_STRING_PROP:
      *out_may_contain_strings = true;
      return NK_SUCCESS;
    case NK_CLASS_EXPR_UNION:
    case NK_CLASS_EXPR_INTERSECTION:
    case NK_CLASS_EXPR_DIFFERENCE:
    case NK_CLASS_EXPR_SYMMETRIC_DIFFERENCE:
    {
      bool any = false;
      bool all = true;
      bool first = false;
      for (size_t i = 0; i < expr->data.nary.children_len; i++) {
        bool may_contain_strings;
        nk_error_t err =
          resolve_class_expr(parser, expr->data.nary.children[i], mode, class_sets, &may_contain_strings);
        if (err != NK_SUCCESS) {
          return err;
        }
        any = any || may_contain_strings;
        all = all && may_contain_strings;
        if (i == 0) {
          first = may_contain_strings;
        }
      }
      *out_may_contain_strings = expr->type == NK_CLASS_EXPR_INTERSECTION ? all
                                 : expr->type == NK_CLASS_EXPR_DIFFERENCE ? first
                                                                          : any;
      return NK_SUCCESS;
    }
    case NK_CLASS_EXPR_COMPLEMENT:
    {
      bool may_contain_strings;
      nk_error_t err = resolve_class_expr(parser, expr->data.complement.child, mode, class_sets, &may_contain_strings);
      if (err != NK_SUCCESS) {
        return err;
      }
      if (may_contain_strings) {
        set_error_span_from_offsets(parser, expr->span_offset, expr->span_length);
        return NK_ERR_COMPLEMENT_OF_STRINGS;
      }
      return NK_SUCCESS;
    }
  }
  return NK_ERR_PARSER_BUG;
}

static nk_error_t resolve_char_class_node(nk_parser_t* parser, nk_node_t* node) {
  bool may_contain_strings;
  return resolve_class_expr(
    parser,
    node->char_class.expr,
    node->char_class.char_settings.charset_mode,
    node->char_class.class_sets,
    &may_contain_strings
  );
}

static void clear_capture_data(nk_parser_t* parser) {
  // The old data stays in the arena until the parser is freed.
  parser->capture_entries = NULL;
  parser->capture_entries_len = 0;
  parser->capture_entries_cap = 0;
  parser->capture_names_map = NULL;
}

static nk_error_t append_capture_num(nk_arena_t* arena, nk_capture_entry_t* entry, uint32_t capture_num) {
  if (entry->capture_nums_len >= entry->capture_nums_cap) {
    size_t new_cap = 0;
    if (entry->capture_nums_cap == 0) {
      new_cap = 4;
    } else {
      if (!checked_mul_size(entry->capture_nums_cap, 2, &new_cap)) {
        return NK_ERR_MEMORY_ALLOCATION_FAILED;
      }
    }
    size_t alloc_size = 0;
    if (!checked_mul_size(new_cap, sizeof(uint32_t), &alloc_size)) {
      return NK_ERR_MEMORY_ALLOCATION_FAILED;
    }
    nk_error_t err =
      ink_arena_grow(arena, (void**)&entry->capture_nums, entry->capture_nums_cap * sizeof(uint32_t), alloc_size);
    if (err != NK_SUCCESS) {
      return err;
    }
    entry->capture_nums_cap = new_cap;
  }
  if (entry->capture_nums_len == SIZE_MAX) {
    return NK_ERR_TOO_MANY_CAPTURE_GROUPS;
  }
  entry->capture_nums[entry->capture_nums_len++] = capture_num;
  return NK_SUCCESS;
}

static nk_error_t append_capture_entry(nk_parser_t* parser, size_t* out_index) {
  if (parser->capture_entries_len >= parser->capture_entries_cap) {
    size_t new_cap = 0;
    if (parser->capture_entries_cap == 0) {
      new_cap = 8;
    } else {
      if (!checked_mul_size(parser->capture_entries_cap, 2, &new_cap)) {
        return NK_ERR_MEMORY_ALLOCATION_FAILED;
      }
    }
    size_t alloc_size = 0;
    if (!checked_mul_size(new_cap, sizeof(nk_capture_entry_t), &alloc_size)) {
      return NK_ERR_MEMORY_ALLOCATION_FAILED;
    }
    nk_error_t err = ink_arena_grow(
      &parser->arena,
      (void**)&parser->capture_entries,
      parser->capture_entries_cap * sizeof(nk_capture_entry_t),
      alloc_size
    );
    if (err != NK_SUCCESS) {
      return err;
    }
    parser->capture_entries_cap = new_cap;
  }
  if (parser->capture_entries_len == SIZE_MAX) {
    return NK_ERR_TOO_MANY_CAPTURE_GROUPS;
  }
  *out_index = parser->capture_entries_len;
  parser->capture_entries[parser->capture_entries_len] = (nk_capture_entry_t){0};
  parser->capture_entries_len++;
  return NK_SUCCESS;
}

static nk_error_t get_or_add_capture_entry_for_name(nk_parser_t* parser, const nk_pbuf_t* name_buf, size_t* out_index) {
  if (parser->capture_names_map == NULL) {
    nk_error_t err = capture_names_map_init(&parser->arena, &parser->capture_names_map);
    if (err != NK_SUCCESS) {
      return err;
    }
  }

  if (capture_names_map_get(parser->capture_names_map, name_buf, out_index) == NK_SUCCESS) {
    return NK_SUCCESS;
  }

  nk_error_t err = append_capture_entry(parser, out_index);
  if (err != NK_SUCCESS) {
    return err;
  }
  return capture_names_map_put(&parser->arena, parser->capture_names_map, name_buf, *out_index);
}

static nk_error_t set_capture_num_impl(nk_node_t* node, uint32_t* next_capture_num) {
  if (node == NULL) {
    return NK_SUCCESS;
  }
  switch (node->base.type) {
    case NK_NODE_TYPE_UNKNOWN:
    case NK_NODE_TYPE_LITERAL:
    case NK_NODE_TYPE_CHAR_CLASS:
    case NK_NODE_TYPE_CHAR_TYPE:
    case NK_NODE_TYPE_CHAR_PROP:
    case NK_NODE_TYPE_STRING_PROP:
    case NK_NODE_TYPE_CHAR_NAME:
    case NK_NODE_TYPE_DOT:
    case NK_NODE_TYPE_NEWLINE:
    case NK_NODE_TYPE_GRAPHEME_CLUSTER:
    case NK_NODE_TYPE_KEEP:
    case NK_NODE_TYPE_BACK_REF:
    case NK_NODE_TYPE_CALL:
      return NK_SUCCESS;
    case NK_NODE_TYPE_ASSERTION:
      return set_capture_num_impl(node->assertion.child, next_capture_num);
    case NK_NODE_TYPE_QUANTIFIER:
      return set_capture_num_impl(node->quantifier.child, next_capture_num);
    case NK_NODE_TYPE_CAPTURE:
    {
      if (node->capture.has_name) {
        node->capture.capture_num = *next_capture_num;
        if (*next_capture_num == UINT32_MAX) {
          return NK_ERR_TOO_MANY_CAPTURE_GROUPS;
        }
        *next_capture_num += 1;
        return set_capture_num_impl(node->capture.child, next_capture_num);
      }

      nk_node_t* child = node->capture.child;
      node->base.type = NK_NODE_TYPE_GROUP;
      node->group.child = child;
      return set_capture_num_impl(node->group.child, next_capture_num);
    }
    case NK_NODE_TYPE_GROUP:
      return set_capture_num_impl(node->group.child, next_capture_num);
    case NK_NODE_TYPE_ATOMIC:
      return set_capture_num_impl(node->atomic.child, next_capture_num);
    case NK_NODE_TYPE_ABSENCE:
      return set_capture_num_impl(node->absence.child, next_capture_num);
    case NK_NODE_TYPE_CONDITIONAL:
    {
      nk_error_t err = set_capture_num_impl(node->conditional.yes_child, next_capture_num);
      if (err != NK_SUCCESS) {
        return err;
      }
      return set_capture_num_impl(node->conditional.no_child, next_capture_num);
    }
    case NK_NODE_TYPE_CONCAT:
      for (size_t i = 0; i < node->concat.children_len; i++) {
        nk_error_t err = set_capture_num_impl(node->concat.children[i], next_capture_num);
        if (err != NK_SUCCESS) {
          return err;
        }
      }
      return NK_SUCCESS;
    case NK_NODE_TYPE_ALT:
      for (size_t i = 0; i < node->alt.children_len; i++) {
        nk_error_t err = set_capture_num_impl(node->alt.children[i], next_capture_num);
        if (err != NK_SUCCESS) {
          return err;
        }
      }
      return NK_SUCCESS;
  }
  return NK_ERR_PARSER_BUG;
}

static nk_error_t set_capture_num(nk_parser_t* parser, nk_node_t* root_node) {
  if (!parser->has_named_captures) {
    return NK_SUCCESS;
  }

  uint32_t next_capture_num = 1;
  nk_error_t err = set_capture_num_impl(root_node, &next_capture_num);
  if (err != NK_SUCCESS) {
    return err;
  }

  parser->num_capture_groups = next_capture_num - 1;
  return NK_SUCCESS;
}

static nk_error_t collect_named_capture_entries_impl(nk_parser_t* parser, nk_node_t* node) {
  if (node == NULL) {
    return NK_SUCCESS;
  }

  switch (node->base.type) {
    case NK_NODE_TYPE_UNKNOWN:
    case NK_NODE_TYPE_LITERAL:
    case NK_NODE_TYPE_CHAR_CLASS:
    case NK_NODE_TYPE_CHAR_TYPE:
    case NK_NODE_TYPE_CHAR_PROP:
    case NK_NODE_TYPE_STRING_PROP:
    case NK_NODE_TYPE_CHAR_NAME:
    case NK_NODE_TYPE_DOT:
    case NK_NODE_TYPE_NEWLINE:
    case NK_NODE_TYPE_GRAPHEME_CLUSTER:
    case NK_NODE_TYPE_KEEP:
    case NK_NODE_TYPE_BACK_REF:
    case NK_NODE_TYPE_CALL:
      return NK_SUCCESS;
    case NK_NODE_TYPE_ASSERTION:
      return collect_named_capture_entries_impl(parser, node->assertion.child);
    case NK_NODE_TYPE_QUANTIFIER:
      return collect_named_capture_entries_impl(parser, node->quantifier.child);
    case NK_NODE_TYPE_CAPTURE:
    {
      size_t entry_index = SIZE_MAX;
      nk_error_t err = get_or_add_capture_entry_for_name(parser, &node->capture.name_buf, &entry_index);
      if (err != NK_SUCCESS) {
        return err;
      }
      err = append_capture_num(&parser->arena, &parser->capture_entries[entry_index], node->capture.capture_num);
      if (err != NK_SUCCESS) {
        return err;
      }
      return collect_named_capture_entries_impl(parser, node->capture.child);
    }
    case NK_NODE_TYPE_GROUP:
      return collect_named_capture_entries_impl(parser, node->group.child);
    case NK_NODE_TYPE_ATOMIC:
      return collect_named_capture_entries_impl(parser, node->atomic.child);
    case NK_NODE_TYPE_ABSENCE:
      return collect_named_capture_entries_impl(parser, node->absence.child);
    case NK_NODE_TYPE_CONDITIONAL:
    {
      nk_error_t err = collect_named_capture_entries_impl(parser, node->conditional.yes_child);
      if (err != NK_SUCCESS) {
        return err;
      }
      return collect_named_capture_entries_impl(parser, node->conditional.no_child);
    }
    case NK_NODE_TYPE_CONCAT:
      for (size_t i = 0; i < node->concat.children_len; i++) {
        nk_error_t err = collect_named_capture_entries_impl(parser, node->concat.children[i]);
        if (err != NK_SUCCESS) {
          return err;
        }
      }
      return NK_SUCCESS;
    case NK_NODE_TYPE_ALT:
      for (size_t i = 0; i < node->alt.children_len; i++) {
        nk_error_t err = collect_named_capture_entries_impl(parser, node->alt.children[i]);
        if (err != NK_SUCCESS) {
          return err;
        }
      }
      return NK_SUCCESS;
  }
  return NK_ERR_PARSER_BUG;
}

static nk_error_t build_capture_entries(nk_parser_t* parser, nk_node_t* root_node) {
  if (root_node == NULL) {
    return NK_SUCCESS;
  }
  if (parser->has_named_captures) {
    return collect_named_capture_entries_impl(parser, root_node);
  }

  for (uint32_t capture_num = 1; capture_num <= parser->num_capture_groups; capture_num++) {
    size_t entry_index = SIZE_MAX;
    nk_error_t err = append_capture_entry(parser, &entry_index);
    if (err != NK_SUCCESS) {
      return err;
    }
    err = append_capture_num(&parser->arena, &parser->capture_entries[entry_index], capture_num);
    if (err != NK_SUCCESS) {
      return err;
    }
  }
  return NK_SUCCESS;
}

static nk_error_t find_capture_entry_index(nk_parser_t* parser, const nk_pbuf_t* name_buf, size_t* out_index) {
  if (parser->capture_names_map == NULL) {
    return NK_ERR_UNDEFINED_BACK_REF;
  }
  return capture_names_map_get(parser->capture_names_map, name_buf, out_index);
}

static inline bool is_valid_numeric_capture_ref(const nk_parser_t* parser, uint32_t capture_num) {
  return capture_num > 0 && capture_num <= parser->num_capture_groups;
}

static void clear_resolved_refs_impl(nk_node_t* node) {
  if (node == NULL) {
    return;
  }
  switch (node->base.type) {
    case NK_NODE_TYPE_UNKNOWN:
    case NK_NODE_TYPE_LITERAL:
    case NK_NODE_TYPE_CHAR_CLASS:
    case NK_NODE_TYPE_CHAR_TYPE:
    case NK_NODE_TYPE_CHAR_PROP:
    case NK_NODE_TYPE_STRING_PROP:
    case NK_NODE_TYPE_CHAR_NAME:
    case NK_NODE_TYPE_DOT:
    case NK_NODE_TYPE_NEWLINE:
    case NK_NODE_TYPE_GRAPHEME_CLUSTER:
    case NK_NODE_TYPE_KEEP:
      return;
    case NK_NODE_TYPE_BACK_REF:
      node->back_ref.resolved_capture_name_map_entry_index = NK_CAPTURE_NAME_MAP_ENTRY_INDEX_UNRESOLVED;
      node->back_ref.resolved_capture_num_count = 0;
      return;
    case NK_NODE_TYPE_CALL:
      node->call.resolved_capture_num = 0;
      return;
    case NK_NODE_TYPE_ASSERTION:
      clear_resolved_refs_impl(node->assertion.child);
      return;
    case NK_NODE_TYPE_QUANTIFIER:
      clear_resolved_refs_impl(node->quantifier.child);
      return;
    case NK_NODE_TYPE_CAPTURE:
      clear_resolved_refs_impl(node->capture.child);
      return;
    case NK_NODE_TYPE_GROUP:
      clear_resolved_refs_impl(node->group.child);
      return;
    case NK_NODE_TYPE_ATOMIC:
      clear_resolved_refs_impl(node->atomic.child);
      return;
    case NK_NODE_TYPE_ABSENCE:
      clear_resolved_refs_impl(node->absence.child);
      return;
    case NK_NODE_TYPE_CONDITIONAL:
      node->conditional.resolved_capture_name_map_entry_index = NK_CAPTURE_NAME_MAP_ENTRY_INDEX_UNRESOLVED;
      node->conditional.resolved_capture_num_count = 0;
      clear_resolved_refs_impl(node->conditional.yes_child);
      clear_resolved_refs_impl(node->conditional.no_child);
      return;
    case NK_NODE_TYPE_CONCAT:
      for (size_t i = 0; i < node->concat.children_len; i++) clear_resolved_refs_impl(node->concat.children[i]);
      return;
    case NK_NODE_TYPE_ALT:
      for (size_t i = 0; i < node->alt.children_len; i++) clear_resolved_refs_impl(node->alt.children[i]);
      return;
  }
}

static nk_error_t resolve_back_ref(nk_parser_t* parser, nk_node_t* node) {
  if (parser->has_named_captures) {
    if (node->back_ref.target_kind != NK_REF_TARGET_KIND_NAME) {
      set_error_span_from_node(parser, node);
      return NK_ERR_INVALID_BACK_REF;
    }
    size_t entry_index = SIZE_MAX;
    if (find_capture_entry_index(parser, &node->back_ref.name_buf, &entry_index) != NK_SUCCESS) {
      set_error_span_from_node(parser, node);
      return NK_ERR_UNDEFINED_BACK_REF;
    }
    // All the groups of the name are the candidates, also the ones defined
    // after the reference, as `MatchData` resolves the name.
    node->back_ref.resolved_capture_name_map_entry_index = entry_index;
    node->back_ref.resolved_capture_num_count = parser->capture_entries[entry_index].capture_nums_len;
    return NK_SUCCESS;
  }

  if (node->back_ref.target_kind != NK_REF_TARGET_KIND_CAPTURE_NUM) {
    set_error_span_from_node(parser, node);
    return NK_ERR_INVALID_BACK_REF;
  }
  if (!is_valid_numeric_capture_ref(parser, node->back_ref.capture_num)) {
    set_error_span_from_node(parser, node);
    return NK_ERR_UNDEFINED_BACK_REF;
  }
  node->back_ref.resolved_capture_name_map_entry_index = (size_t)node->back_ref.capture_num - 1;
  node->back_ref.resolved_capture_num_count = 1;
  return NK_SUCCESS;
}

static nk_error_t resolve_conditional(nk_parser_t* parser, nk_node_t* node) {
  if (parser->has_named_captures) {
    if (node->conditional.target_kind != NK_REF_TARGET_KIND_NAME) {
      set_error_span_from_node(parser, node);
      return NK_ERR_INVALID_CONDITIONAL_GROUP;
    }
    size_t entry_index = SIZE_MAX;
    if (find_capture_entry_index(parser, &node->conditional.name_buf, &entry_index) != NK_SUCCESS) {
      set_error_span_from_node(parser, node);
      return NK_ERR_UNDEFINED_CONDITIONAL_REF;
    }
    // All the groups of the name are the candidates, also the ones defined
    // after the reference, as `MatchData` resolves the name.
    node->conditional.resolved_capture_name_map_entry_index = entry_index;
    node->conditional.resolved_capture_num_count = parser->capture_entries[entry_index].capture_nums_len;
    return NK_SUCCESS;
  }

  if (node->conditional.target_kind != NK_REF_TARGET_KIND_CAPTURE_NUM) {
    set_error_span_from_node(parser, node);
    return NK_ERR_INVALID_CONDITIONAL_GROUP;
  }
  if (!is_valid_numeric_capture_ref(parser, node->conditional.capture_num)) {
    set_error_span_from_node(parser, node);
    return NK_ERR_UNDEFINED_CONDITIONAL_REF;
  }
  node->conditional.resolved_capture_name_map_entry_index = (size_t)node->conditional.capture_num - 1;
  node->conditional.resolved_capture_num_count = 1;
  return NK_SUCCESS;
}

static nk_error_t resolve_call(nk_parser_t* parser, nk_node_t* node) {
  if (node->call.target_kind == NK_CALL_TARGET_KIND_ROOT) {
    node->call.resolved_capture_num = 0;
    return NK_SUCCESS;
  }

  if (parser->has_named_captures) {
    if (node->call.target_kind != NK_CALL_TARGET_KIND_NAME) {
      set_error_span_from_node(parser, node);
      return NK_ERR_INVALID_SUBEXP_CALL;
    }
    size_t entry_index = SIZE_MAX;
    if (find_capture_entry_index(parser, &node->call.name_buf, &entry_index) != NK_SUCCESS) {
      set_error_span_from_node(parser, node);
      return NK_ERR_UNDEFINED_SUBEXP_CALL;
    }
    nk_capture_entry_t* entry = &parser->capture_entries[entry_index];
    if (entry->capture_nums_len != 1) {
      set_error_span_from_node(parser, node);
      return NK_ERR_INVALID_SUBEXP_CALL;
    }
    node->call.resolved_capture_num = entry->capture_nums[0];
    return NK_SUCCESS;
  }

  if (node->call.target_kind != NK_CALL_TARGET_KIND_CAPTURE_NUM) {
    set_error_span_from_node(parser, node);
    return NK_ERR_INVALID_SUBEXP_CALL;
  }
  if (!is_valid_numeric_capture_ref(parser, node->call.capture_num)) {
    set_error_span_from_node(parser, node);
    return NK_ERR_UNDEFINED_SUBEXP_CALL;
  }
  node->call.resolved_capture_num = node->call.capture_num;
  return NK_SUCCESS;
}

static nk_error_t resolve_refs_impl(nk_parser_t* parser, nk_node_t* node) {
  if (node == NULL) {
    return NK_SUCCESS;
  }
  switch (node->base.type) {
    case NK_NODE_TYPE_CHAR_CLASS:
      return resolve_char_class_node(parser, node);
    case NK_NODE_TYPE_CHAR_PROP:
      return resolve_char_prop_node(parser, node);
    case NK_NODE_TYPE_CHAR_NAME:
      return resolve_char_name_node(parser, node);
    case NK_NODE_TYPE_UNKNOWN:
    case NK_NODE_TYPE_LITERAL:
    case NK_NODE_TYPE_CHAR_TYPE:
    case NK_NODE_TYPE_STRING_PROP:
    case NK_NODE_TYPE_DOT:
    case NK_NODE_TYPE_NEWLINE:
    case NK_NODE_TYPE_GRAPHEME_CLUSTER:
    case NK_NODE_TYPE_KEEP:
      return NK_SUCCESS;
    case NK_NODE_TYPE_BACK_REF:
      return resolve_back_ref(parser, node);
    case NK_NODE_TYPE_CALL:
      return resolve_call(parser, node);
    case NK_NODE_TYPE_ASSERTION:
      return resolve_refs_impl(parser, node->assertion.child);
    case NK_NODE_TYPE_QUANTIFIER:
      return resolve_refs_impl(parser, node->quantifier.child);
    case NK_NODE_TYPE_CAPTURE:
      return resolve_refs_impl(parser, node->capture.child);
    case NK_NODE_TYPE_GROUP:
      return resolve_refs_impl(parser, node->group.child);
    case NK_NODE_TYPE_ATOMIC:
      return resolve_refs_impl(parser, node->atomic.child);
    case NK_NODE_TYPE_ABSENCE:
      return resolve_refs_impl(parser, node->absence.child);
    case NK_NODE_TYPE_CONDITIONAL:
    {
      nk_error_t err = resolve_conditional(parser, node);
      if (err != NK_SUCCESS) {
        return err;
      }
      err = resolve_refs_impl(parser, node->conditional.yes_child);
      if (err != NK_SUCCESS) {
        return err;
      }
      return resolve_refs_impl(parser, node->conditional.no_child);
    }
    case NK_NODE_TYPE_CONCAT:
      for (size_t i = 0; i < node->concat.children_len; i++) {
        nk_error_t err = resolve_refs_impl(parser, node->concat.children[i]);
        if (err != NK_SUCCESS) {
          return err;
        }
      }
      return join_adjacent_literals(parser, node);
    case NK_NODE_TYPE_ALT:
      for (size_t i = 0; i < node->alt.children_len; i++) {
        nk_error_t err = resolve_refs_impl(parser, node->alt.children[i]);
        if (err != NK_SUCCESS) {
          return err;
        }
      }
      return NK_SUCCESS;
  }
  return NK_ERR_PARSER_BUG;
}

static nk_error_t resolve_refs(nk_parser_t* parser, nk_node_t* root_node) {
  if (root_node == NULL) {
    return NK_SUCCESS;
  }
  return resolve_refs_impl(parser, root_node);
}

nk_error_t nk_parser_postprocess(nk_parser_t* parser, nk_node_t* root_node) {
  parser->error_bytes = NULL;
  parser->error_bytes_end = NULL;
  clear_capture_data(parser);
  clear_resolved_refs_impl(root_node);

  nk_error_t err = set_capture_num(parser, root_node);
  if (err != NK_SUCCESS) {
    return err;
  }

  err = build_capture_entries(parser, root_node);
  if (err != NK_SUCCESS) {
    return err;
  }

  err = resolve_refs(parser, root_node);
  if (err != NK_SUCCESS) {
    return err;
  }
  return parser->warnings_error;
}

nk_error_t
nk_node_get_resolved_capture_nums(const nk_parser_t* parser, const nk_node_t* node, uint32_t* out_capture_nums) {
  if (parser == NULL || node == NULL || out_capture_nums == NULL) {
    return NK_ERR_INTERNAL_ERROR;
  }

  size_t entry_index = NK_CAPTURE_NAME_MAP_ENTRY_INDEX_UNRESOLVED;
  size_t count = 0;
  switch (node->base.type) {
    case NK_NODE_TYPE_BACK_REF:
      entry_index = node->back_ref.resolved_capture_name_map_entry_index;
      count = node->back_ref.resolved_capture_num_count;
      break;
    case NK_NODE_TYPE_CONDITIONAL:
      entry_index = node->conditional.resolved_capture_name_map_entry_index;
      count = node->conditional.resolved_capture_num_count;
      break;
    default:
      return NK_ERR_INTERNAL_ERROR;
  }

  if (count == 0) {
    return NK_SUCCESS;
  }
  if (entry_index == NK_CAPTURE_NAME_MAP_ENTRY_INDEX_UNRESOLVED || entry_index >= parser->capture_entries_len) {
    return NK_ERR_INTERNAL_ERROR;
  }

  const nk_capture_entry_t* entry = &parser->capture_entries[entry_index];
  if (count > entry->capture_nums_len) {
    return NK_ERR_INTERNAL_ERROR;
  }
  memcpy(out_capture_nums, entry->capture_nums, sizeof(uint32_t) * count);
  return NK_SUCCESS;
}
