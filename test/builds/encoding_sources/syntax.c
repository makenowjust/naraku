#include <naraku.h>

#include <stdio.h>
#include <string.h>

int main(void) {
  static const char pattern[] = "(?<word>\\p{Greek}+|[a-z]+)\\k<word>";
  const uint8_t* p = (const uint8_t*)pattern;
  nk_parse_result_t* result;
  nk_error_t err = nk_parse(p, p + strlen(pattern), &nk_encoding_utf_8, nk_parser_options_default(), NULL, &result);
  nk_parse_result_free(result);
  if (err != NK_SUCCESS) {
    fprintf(stderr, "failed: the pattern does not parse: %s\n", (const char*)nk_error_message(err));
    return 1;
  }
  if (nk_error_message(NK_ERR_INVALID_BYTE_SEQUENCE) == NULL) {
    fprintf(stderr, "failed: an error has no message\n");
    return 1;
  }
  return 0;
}
