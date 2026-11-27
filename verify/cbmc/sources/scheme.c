// The sources of the schemes (src/encoding/scheme/*.c) for CBMC, as one file.
//
// CBMC 6.11 stops with an invariant violation ("number of literals in the
// literal map shall equal the bitvector width") on an index into an array
// whose type was incomplete where the index was written, and naraku_scheme.h
// declares the UTF-8 automaton as `[][256]` before its inline functions index
// it. Declaring the array with its size before the header works around it:
// run_proof.sh counts the rows of the table (sources/utf_8_trans_rows.c) and
// defines PROOF_UTF_8_TRANS_ROWS.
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
