// The sources of the schemes for CBMC, as one file.
//
// CBMC 6.11 stops with an invariant violation on an index into an array whose
// type was incomplete where the index was written, so the UTF-8 automaton is
// declared with its size before naraku/scheme.h.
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
