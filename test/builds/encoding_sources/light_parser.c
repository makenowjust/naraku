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
  if (r.encoding != &nk_encoding_utf_8 || !r.fixed_encoding) {
    fprintf(stderr, "failed: the encoding fixed by \\p{Greek}\n");
    return 1;
  }

  static const char escaped[] = "\\x80";
  p = (const uint8_t*)escaped;
  r = nk_parse_light(p, p + strlen(escaped), &nk_encoding_us_ascii, nk_parser_options_default(), false, false, NULL);
  if (r.error != NK_SUCCESS || r.encoding != &nk_encoding_ascii_8bit || !r.fixed_encoding) {
    fprintf(stderr, "failed: the encoding switched to ASCII-8BIT\n");
    return 1;
  }

  static const char unclosed[] = "a(b";
  p = (const uint8_t*)unclosed;
  r = nk_parse_light(p, p + strlen(unclosed), &nk_encoding_utf_8, nk_parser_options_default(), false, false, NULL);
  if (r.error != NK_ERR_UNTERMINATED_GROUP || r.error_offset != 1 || r.error_length != 1) {
    fprintf(stderr, "failed: the error of a pattern: the opening `(`\n");
    return 1;
  }
  if (nk_error_message(r.error) == NULL) {
    fprintf(stderr, "failed: the error has no message\n");
    return 1;
  }
  return 0;
}
