#include <naraku.h>

#include <stdio.h>
#include <string.h>

static void count_name(
  void* data,
  const uint8_t* name_bytes,
  const uint8_t* name_bytes_end,
  size_t name_offset,
  size_t name_length,
  const uint32_t* capture_nums,
  size_t capture_nums_len
) {
  (void)name_bytes;
  (void)name_bytes_end;
  (void)name_offset;
  (void)name_length;
  (void)capture_nums;
  (void)capture_nums_len;
  (*(int*)data)++;
}

int main(void) {
  static const char named[] = "(?<word>\\p{Greek}+|[a-z]+)\\k<word>";
  const uint8_t* p = (const uint8_t*)named;
  int names = 0;
  nk_parse_light_callbacks_t callbacks = {.data = &names, .named_capture = count_name};
  nk_parse_light_result_t r =
    nk_parse_light(p, p + strlen(named), &nk_encoding_utf_8, nk_parser_options_default(), false, false, &callbacks);
  if (r.error != NK_SUCCESS || r.num_capture_groups != 1 || !r.has_named_captures || names != 1) {
    fprintf(stderr, "failed: the named capture of a pattern\n");
    return 1;
  }
  if (r.encoding != NK_PARSE_LIGHT_ENCODING_GIVEN) {
    fprintf(stderr, "failed: the encoding fixed by \\p{Greek}\n");
    return 1;
  }

  static const char unclosed[] = "a(b";
  p = (const uint8_t*)unclosed;
  r = nk_parse_light(p, p + strlen(unclosed), &nk_encoding_utf_8, nk_parser_options_default(), false, false, NULL);
  if (r.error != NK_ERR_UNTERMINATED_GROUP || r.error_offset != 1 || r.error_length != 1) {
    fprintf(stderr, "failed: the error of a pattern: the opening `(`\n");
    return 1;
  }
  static const char cut[] = "\\x";
  static const char digits[] = "41";
  const nk_fragment_t fragments[] = {
    {.bytes = (const uint8_t*)cut, .bytes_end = (const uint8_t*)cut + 2, .after_interpolation = false},
    {.bytes = (const uint8_t*)digits, .bytes_end = (const uint8_t*)digits + 2, .after_interpolation = true},
  };
  nk_parse_fragments_result_t f =
    nk_parse_fragments(fragments, 2, &nk_encoding_utf_8, nk_parser_options_default(), false, false, NULL);
  if (f.error != NK_ERR_INCOMPLETE_HEX_ESCAPE || f.error_fragment_index != 0 || f.error_offset != 0) {
    fprintf(stderr, "failed: the escape cut by an interpolation\n");
    return 1;
  }
  if (nk_error_message(r.error) == NULL) {
    fprintf(stderr, "failed: the error has no message\n");
    return 1;
  }
  return 0;
}
