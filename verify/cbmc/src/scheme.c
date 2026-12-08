// CBMC 6.11 stops with an invariant violation on an index into an array whose
// type was incomplete there, so the UTF-8 automaton is declared with its size.
#include <stdint.h>

#ifndef PROOF_UTF_8_TRANS_ROWS
#error "define PROOF_UTF_8_TRANS_ROWS to the number of the rows of nk_scheme_utf_8_trans"
#endif

extern const int8_t nk_scheme_utf_8_trans[PROOF_UTF_8_TRANS_ROWS][256];

#include "../../../src/encoding/scheme/info.c"
#include "../../../src/encoding/scheme/next.c"
#include "../../../src/encoding/scheme/sequence.c"
#include "../../../src/encoding/scheme/head.c"
#include "../../../src/encoding/scheme/encode.c"
