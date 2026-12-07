// For the declaration of the size of the UTF-8 automaton in sources/scheme.c.
#include <stdio.h>

#include "../../../src/encoding/scheme/next.c"

int main(void) {
  printf("%zu\n", sizeof(nk_scheme_utf_8_trans) / sizeof(nk_scheme_utf_8_trans[0]));
  return 0;
}
