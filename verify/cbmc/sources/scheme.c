// src/scheme.c for CBMC.
//
// CBMC 6.11 stops with an invariant violation ("number of literals in the
// literal map shall equal the bitvector width") on an index into an array
// whose type was incomplete where the index was written, and naraku_scheme.h
// declares the UTF-8 automaton as `[][256]` before its inline functions index
// it. Declaring the array with its size before the header works around it.
#include <stdint.h>

extern const int8_t nk_scheme_utf_8_trans[8][256];

#include "../../../src/scheme.c"
