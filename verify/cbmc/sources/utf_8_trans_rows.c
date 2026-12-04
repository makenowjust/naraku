// Prints the number of the rows of the UTF-8 automaton of src/encoding/scheme/next.c, for
// the declaration of its size in sources/scheme.c (built and run by
// run_proof.sh).
#include <stdio.h>

#include "../../../src/encoding/scheme/next.c"

int main(void) {
  printf("%zu\n", sizeof(nk_scheme_utf_8_trans) / sizeof(nk_scheme_utf_8_trans[0]));
  return 0;
}
