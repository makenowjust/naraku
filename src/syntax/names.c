// The lookup of the names of `\p{...}` and `\N{...}` after parsing.

#include <naraku/syntax.h>
#include <naraku/internal/syntax.h>

nk_error_t ink_lookup_prop_name(
  const nk_encoding_t* enc,
  nk_charset_mode_t mode,
  bool class_sets,
  bool string_escapes,
  const nk_pbuf_t* name_buf,
  nk_prop_name_t* out_prop
) {
  const uint8_t* name = name_buf->bytes;
  size_t n = (size_t)(name_buf->bytes_end - name_buf->bytes);
  nk_error_t err = nk_encoding_prop_name_lookup(enc, mode, name, n, out_prop);
  if (err == NK_ERR_UNSUPPORTED_CHAR_PROPERTY && !(class_sets && string_escapes)) {
    nk_prop_name_t prop;
    if (
      nk_encoding_prop_name_lookup(enc, NK_CHARSET_CONSISTENT, name, n, &prop) == NK_SUCCESS &&
      prop.kind == NK_PROP_NAME_STRING
    ) {
      return string_escapes ? NK_ERR_CLASS_SETS_REQUIRED : NK_ERR_STRING_ESCAPES_REQUIRED;
    }
  }
  switch (err) {
    case NK_SUCCESS:
      break;
    case NK_ERR_INVALID_CHAR_PROP_NAME:
      return NK_ERR_INVALID_CHAR_PROP_NAME_IN_PATTERN;
    case NK_ERR_UNSUPPORTED_CHAR_PROPERTY:
      return NK_ERR_UNSUPPORTED_CHAR_PROPERTY_IN_PATTERN;
    default:
      return err;
  }
  if (out_prop->kind == NK_PROP_NAME_STRING) {
    if (!string_escapes) {
      return NK_ERR_STRING_ESCAPES_REQUIRED;
    }
    if (!class_sets) {
      return NK_ERR_CLASS_SETS_REQUIRED;
    }
  }
  return NK_SUCCESS;
}

nk_error_t ink_lookup_char_name(
  const nk_encoding_t* enc,
  nk_charset_mode_t mode,
  bool string_escapes,
  const nk_pbuf_t* name_buf,
  nk_char_name_t* out_char_name
) {
  nk_error_t err = nk_encoding_char_name_lookup(
    enc,
    mode,
    name_buf->bytes,
    (size_t)(name_buf->bytes_end - name_buf->bytes),
    out_char_name
  );
  switch (err) {
    case NK_SUCCESS:
      break;
    case NK_ERR_INVALID_CHAR_NAME:
      return NK_ERR_INVALID_CHAR_NAME_IN_PATTERN;
    case NK_ERR_CHAR_NAME_NOT_IN_ENCODING:
      return NK_ERR_CHAR_NAME_NOT_IN_ENCODING_IN_PATTERN;
    case NK_ERR_UNSUPPORTED_ENCODING:
      return NK_ERR_UNSUPPORTED_CHAR_NAME_IN_PATTERN;
    default:
      return err;
  }
  if (out_char_name->kind == NK_CHAR_NAME_SEQUENCE && !string_escapes) {
    return NK_ERR_STRING_ESCAPES_REQUIRED;
  }
  return NK_SUCCESS;
}
