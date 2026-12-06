/**
 * The program of the sources of the parser (the Makefile of this directory,
 * `rake test:builds`; `NARAKU_SYNTAX_SOURCES` of sources.mk): it is linked
 * with the objects of the common sources, of the sources of the parser and of
 * the sources of UTF-8 alone, so the link fails when a source of the parser
 * refers to a symbol out of them. It parses a pattern and asks the message of
 * an error.
 */

#include <naraku.h>

#include <stdio.h>
#include <string.h>

int main(void) {
  static const char pattern[] = "(?<word>\\p{Greek}+|[a-z]+)\\k<word>";
  const uint8_t* p = (const uint8_t*)pattern;
  nk_parser_t parser;
  nk_error_t err = nk_parser_init(&nk_encoding_utf_8, p, p + strlen(pattern), nk_parser_options_default(), &parser);
  if (err == NK_SUCCESS) {
    nk_node_t* node;
    err = nk_parser_parse(&parser, &node);
    if (err == NK_SUCCESS) {
      err = nk_parser_postprocess(&parser, node);
    }
    nk_parser_free(&parser);
  }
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
