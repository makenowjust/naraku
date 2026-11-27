#include <naraku_scheme.h>

#include <string.h>  // for memcpy, memset

// ============================================================================
//
// Byte tables
//
// ============================================================================

// clang-format off
const int8_t nk_scheme_utf_8_width[256] = {
  1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
  1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
  1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
  1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
  0, 0, 0, 0, 0, 0, 0, 0, 0, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2,
  2, 2, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 4, 4, 4, 4, 4, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
};

#define UTF_8_TRANS_ACCEPT NK_UTF_8_TRANS_ACCEPT
#define UTF_8_TRANS_FAILURE NK_UTF_8_TRANS_FAILURE

#define A UTF_8_TRANS_ACCEPT
#define F UTF_8_TRANS_FAILURE

const int8_t nk_scheme_utf_8_trans[][256] = {
  {/* S0   0  1  2  3  4  5  6  7  8  9  a  b  c  d  e  f */
   /* 0 */ A, A, A, A, A, A, A, A, A, A, A, A, A, A, A, A,
   /* 1 */ A, A, A, A, A, A, A, A, A, A, A, A, A, A, A, A,
   /* 2 */ A, A, A, A, A, A, A, A, A, A, A, A, A, A, A, A,
   /* 3 */ A, A, A, A, A, A, A, A, A, A, A, A, A, A, A, A,
   /* 4 */ A, A, A, A, A, A, A, A, A, A, A, A, A, A, A, A,
   /* 5 */ A, A, A, A, A, A, A, A, A, A, A, A, A, A, A, A,
   /* 6 */ A, A, A, A, A, A, A, A, A, A, A, A, A, A, A, A,
   /* 7 */ A, A, A, A, A, A, A, A, A, A, A, A, A, A, A, A,
   /* 8 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 9 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* a */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* b */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* c */ F, F, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
   /* d */ 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
   /* e */ 2, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 4, 3, 3,
   /* f */ 5, 6, 6, 6, 7, F, F, F, F, F, F, F, F, F, F, F
  },
  {/* S1   0  1  2  3  4  5  6  7  8  9  a  b  c  d  e  f */
   /* 0 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 1 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 2 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 3 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 4 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 5 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 6 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 7 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 8 */ A, A, A, A, A, A, A, A, A, A, A, A, A, A, A, A,
   /* 9 */ A, A, A, A, A, A, A, A, A, A, A, A, A, A, A, A,
   /* a */ A, A, A, A, A, A, A, A, A, A, A, A, A, A, A, A,
   /* b */ A, A, A, A, A, A, A, A, A, A, A, A, A, A, A, A,
   /* c */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* d */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* e */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* f */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F
  },
  {/* S2   0  1  2  3  4  5  6  7  8  9  a  b  c  d  e  f */
   /* 0 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 1 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 2 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 3 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 4 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 5 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 6 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 7 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 8 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 9 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* a */ 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
   /* b */ 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
   /* c */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* d */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* e */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* f */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F
  },
  {/* S3   0  1  2  3  4  5  6  7  8  9  a  b  c  d  e  f */
   /* 0 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 1 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 2 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 3 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 4 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 5 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 6 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 7 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 8 */ 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
   /* 9 */ 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
   /* a */ 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
   /* b */ 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
   /* c */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* d */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* e */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* f */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F
  },
  {/* S4   0  1  2  3  4  5  6  7  8  9  a  b  c  d  e  f */
   /* 0 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 1 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 2 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 3 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 4 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 5 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 6 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 7 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 8 */ 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
   /* 9 */ 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
   /* a */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* b */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* c */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* d */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* e */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* f */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F
  },
  {/* S5   0  1  2  3  4  5  6  7  8  9  a  b  c  d  e  f */
   /* 0 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 1 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 2 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 3 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 4 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 5 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 6 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 7 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 8 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 9 */ 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3,
   /* a */ 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3,
   /* b */ 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3,
   /* c */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* d */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* e */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* f */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F
  },
  {/* S6   0  1  2  3  4  5  6  7  8  9  a  b  c  d  e  f */
   /* 0 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 1 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 2 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 3 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 4 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 5 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 6 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 7 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 8 */ 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3,
   /* 9 */ 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3,
   /* a */ 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3,
   /* b */ 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3,
   /* c */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* d */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* e */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* f */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F
  },
  {/* S7   0  1  2  3  4  5  6  7  8  9  a  b  c  d  e  f */
   /* 0 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 1 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 2 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 3 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 4 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 5 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 6 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 7 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* 8 */ 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3,
   /* 9 */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* a */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* b */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* c */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* d */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* e */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
   /* f */ F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F
  },
};
#undef A
#undef F

static const int8_t SHIFT_JIS_FIRST_BYTE_TABLE[] = {
  1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
  1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
  1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
  1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2,
  2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 0, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
  1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
  1, 1, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 0, 0, 0,
};

static const int8_t SHIFT_JIS_SECOND_BYTE_TABLE[] = {
  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2,
  2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2,
  2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 0, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2,
  2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2,
  2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2,
  2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 0, 0, 0
};
// clang-format on

// ============================================================================
//
// Scheme information
//
// ============================================================================

#define ASCII NK_SCHEME_FLAG_ASCII_COMPATIBLE
#define UNICODE NK_SCHEME_FLAG_UNICODE_CODES
#define FIXED NK_SCHEME_FLAG_FIXED_WIDTH
#define SYNC NK_SCHEME_FLAG_SELF_SYNC
#define START NK_SCHEME_FLAG_BACK_NEEDS_START
#define LINEAR NK_SCHEME_FLAG_BACK_LINEAR
#define JIS_NAMES NK_SCHEME_FLAG_COMPAT_JIS_SCRIPT_NAMES
#define UNIMPL NK_SCHEME_FLAG_UNIMPLEMENTED

// The sets of the single-byte characters (`single_byte_chars`).
#define ALL_BYTES {UINT64_MAX, UINT64_MAX, UINT64_MAX, UINT64_MAX}
#define NO_BYTES {0, 0, 0, 0}
#define ASCII_BYTES {UINT64_MAX, UINT64_MAX, 0, 0}
// 0x00..0x80 (GBK and CP949, as Onigmo's: 0x80 is a single-byte character).
#define ASCII_AND_0X80_BYTES {UINT64_MAX, UINT64_MAX, 1, 0}
// 0x00..0x7F, and 0xA1..0xDF (bits 33..63 of the third word and bits 0..31 of the fourth).
#define SHIFT_JIS_SINGLE_BYTES {UINT64_MAX, UINT64_MAX, UINT64_C(0xFFFFFFFE00000000), UINT64_C(0x00000000FFFFFFFF)}

static const nk_scheme_info_t SCHEME_INFOS[NK_SCHEME_COUNT] = {
  [NK_SCHEME_SINGLE_BYTE] = {1, 1, 0x100, ASCII | FIXED | SYNC, ALL_BYTES},
  [NK_SCHEME_US_ASCII] = {1, 1, 0x80, ASCII | FIXED | SYNC, ASCII_BYTES},
  [NK_SCHEME_UTF_8] = {1, 4, 0x80, ASCII | UNICODE | SYNC, ASCII_BYTES},
  [NK_SCHEME_WTF_8] = {1, 4, 0x80, ASCII | UNICODE | SYNC, ASCII_BYTES},
  [NK_SCHEME_CESU_8] = {1, 6, 0x80, ASCII | UNICODE | SYNC, ASCII_BYTES},
  [NK_SCHEME_UTF_16LE] = {2, 4, 0, UNICODE | START, NO_BYTES},
  [NK_SCHEME_UTF_16BE] = {2, 4, 0, UNICODE | START, NO_BYTES},
  [NK_SCHEME_WTF_16LE] = {2, 4, 0, UNICODE | START, NO_BYTES},
  [NK_SCHEME_WTF_16BE] = {2, 4, 0, UNICODE | START, NO_BYTES},
  [NK_SCHEME_UTF_32LE] = {4, 4, 0, UNICODE | FIXED | START, NO_BYTES},
  [NK_SCHEME_UTF_32BE] = {4, 4, 0, UNICODE | FIXED | START, NO_BYTES},
  [NK_SCHEME_SHIFT_JIS] = {1, 2, 0x80, ASCII | LINEAR | JIS_NAMES, SHIFT_JIS_SINGLE_BYTES},
  [NK_SCHEME_EUC_JP] = {1, 3, 0x80, ASCII | LINEAR | JIS_NAMES, ASCII_BYTES},
  [NK_SCHEME_EUC_KR] = {1, 2, 0x80, ASCII | LINEAR, ASCII_BYTES},
  [NK_SCHEME_EUC_TW] = {1, 4, 0x80, ASCII | LINEAR, ASCII_BYTES},
  [NK_SCHEME_BIG5] = {1, 2, 0x80, ASCII | LINEAR, ASCII_BYTES},
  [NK_SCHEME_BIG5_HKSCS] = {1, 2, 0x80, ASCII | LINEAR, ASCII_BYTES},
  [NK_SCHEME_BIG5_UAO] = {1, 2, 0x80, ASCII | LINEAR, ASCII_BYTES},
  [NK_SCHEME_GBK] = {1, 2, 0x80, ASCII | LINEAR, ASCII_AND_0X80_BYTES},
  [NK_SCHEME_CP949] = {1, 2, 0x80, ASCII | LINEAR, ASCII_AND_0X80_BYTES},
  [NK_SCHEME_GB18030] = {1, 4, 0x80, ASCII | LINEAR, ASCII_BYTES},
  [NK_SCHEME_EMACS_MULE] = {1, 4, 0x80, ASCII | SYNC, ASCII_BYTES},
};

#undef ASCII
#undef UNICODE
#undef FIXED
#undef SYNC
#undef START
#undef LINEAR
#undef JIS_NAMES
#undef UNIMPL

// A trail byte of the EUC schemes (and a first byte of their double-byte characters).
static inline bool is_euc_trail(uint8_t b) {
  return b >= 0xA1 && b <= 0xFE;
}

// The double-byte schemes of the Chinese and Korean encodings (as Onigmo's):
// a single byte (ASCII, and 0x80 in GBK and CP949), or a first byte and a
// second byte.
//
// | Scheme | First bytes | Second bytes |
// |---|---|---|
// | EUC-KR (also GB2312 and so on) | A1..FE | A1..FE |
// | Big5 | A1..FE | 40..7E, A1..FE |
// | Big5-HKSCS | 87..FE (as HKSCS; Onigmo: A1..FE) | 40..7E, A1..FE |
// | Big5-UAO | 81..FE (as Big5-UAO; Onigmo: A1..FE) | 40..7E, A1..FE |
// | GBK | 81..FE | 40..7E, 80..FE |
// | CP949 | 81..FE | 41..5A, 61..7A, 81..FE |
// | GB18030 | 81..FE | 40..7E, 80..FE (and the four-byte characters) |
static inline bool dbcs_single(nk_scheme_t s, uint8_t b) {
  return b < 0x80 || (b == 0x80 && (s == NK_SCHEME_GBK || s == NK_SCHEME_CP949));
}

static inline bool dbcs_first(nk_scheme_t s, uint8_t b) {
  switch (s) {
    case NK_SCHEME_EUC_KR:
    case NK_SCHEME_BIG5:
      return b >= 0xA1 && b <= 0xFE;
    case NK_SCHEME_BIG5_HKSCS:
      return b >= 0x87 && b <= 0xFE;
    default:
      return b >= 0x81 && b <= 0xFE;
  }
}

static inline bool dbcs_second(nk_scheme_t s, uint8_t b) {
  switch (s) {
    case NK_SCHEME_EUC_KR:
      return b >= 0xA1 && b <= 0xFE;
    case NK_SCHEME_BIG5:
    case NK_SCHEME_BIG5_HKSCS:
    case NK_SCHEME_BIG5_UAO:
      return (b >= 0x40 && b <= 0x7E) || (b >= 0xA1 && b <= 0xFE);
    case NK_SCHEME_CP949:
      return (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A) || (b >= 0x81 && b <= 0xFE);
    default:  // GBK, GB18030
      return (b >= 0x40 && b <= 0x7E) || (b >= 0x80 && b <= 0xFE);
  }
}

// Emacs-Mule: a leading code and the bytes of a character set (A0..FF), as
// Emacs reads it (emacs_mule_char in src/coding.c of Emacs 30.2). The leading
// code decides the length and the second byte:
//
// | Leading code | Length | Second byte |
// |---|---|---|
// | 81..8F (official, one dimension) | 2 | A0..FF |
// | 90..99 (official, two dimensions) | 3 | A0..FF |
// | 9A..9B (private, one dimension) | 3 | A0..EF (the character set) |
// | 9C..9D (private, two dimensions) | 4 | F0..FE (the character set) |
//
// The ids of the private character sets are A0..EF (one dimension) and F0..FE
// (two dimensions): Emacs writes them after 9A (A0..DF), 9B (E0..EF), 9C
// (F0..F4) and 9D (F5..FE) (EMACS_MULE_LEADING_CODES), and reads either
// leading code of the dimension before any of them. Onigmo took only E0..EF
// after 9A and 9B, and only F0..F4 after 9C and F5..FE after 9D; Naraku reads
// them as Emacs's decoder does (emacs_mule_char in src/coding.c of Emacs).
static inline bool is_emacs_mule_trail(uint8_t b) {
  return b >= 0xA0;
}

// The length that the leading code `b` declares (1 for a byte that is not a
// leading code), and the range of its second byte.
static inline size_t emacs_mule_declared(uint8_t b, uint8_t* lo, uint8_t* hi) {
  *lo = 0xA0;
  *hi = 0xFF;
  if (b >= 0x81 && b <= 0x8F) {
    return 2;
  }
  if (b >= 0x90 && b <= 0x99) {
    return 3;
  }
  if (b == 0x9A || b == 0x9B) {
    *hi = 0xEF;
    return 3;
  }
  if (b == 0x9C || b == 0x9D) {
    *lo = 0xF0;
    *hi = 0xFE;
    return 4;
  }
  return 1;
}

static inline bool is_gb18030_digit(uint8_t b) {
  return b >= 0x30 && b <= 0x39;
}

const nk_scheme_info_t* nk_scheme_info(nk_scheme_t s) {
  return &SCHEME_INFOS[s];
}

bool nk_scheme_can_be_non_first_byte(nk_scheme_t s, uint8_t b) {
  switch (s) {
    case NK_SCHEME_UTF_8:
      return (b & 0xC0) == 0x80;
    case NK_SCHEME_SHIFT_JIS:
      return SHIFT_JIS_SECOND_BYTE_TABLE[b] == 2;
    case NK_SCHEME_WTF_8:
      return (b & 0xC0) == 0x80;
    case NK_SCHEME_CESU_8:
      // Also 0xED, the first byte of the low surrogate in the second half of a
      // supplementary character (6 bytes).
      return (b & 0xC0) == 0x80 || b == 0xED;
    case NK_SCHEME_EUC_JP:
    case NK_SCHEME_EUC_TW:
      return is_euc_trail(b);
    case NK_SCHEME_EUC_KR:
    case NK_SCHEME_BIG5:
    case NK_SCHEME_BIG5_HKSCS:
    case NK_SCHEME_BIG5_UAO:
    case NK_SCHEME_GBK:
    case NK_SCHEME_CP949:
      return dbcs_second(s, b);
    case NK_SCHEME_GB18030:
      return dbcs_second(s, b) || is_gb18030_digit(b);
    case NK_SCHEME_EMACS_MULE:
      return is_emacs_mule_trail(b);
    case NK_SCHEME_UTF_16LE:
    case NK_SCHEME_UTF_16BE:
    case NK_SCHEME_UTF_32LE:
    case NK_SCHEME_UTF_32BE:
    case NK_SCHEME_WTF_16LE:
    case NK_SCHEME_WTF_16BE:
      return true;  // any byte can be in the middle of a code unit
    default:
      return false;
  }
}

// ============================================================================
//
// Reading one character
//
// ============================================================================

static inline nk_char_t char_valid(uint32_t code, size_t len) {
  return (nk_char_t){.code = code, .len = (uint8_t)len, .status = NK_CHAR_VALID, .missing = 0};
}

static inline nk_char_t char_invalid(void) {
  return (nk_char_t){.code = 0, .len = 1, .status = NK_CHAR_INVALID, .missing = 0};
}

static inline nk_char_t char_incomplete(size_t missing) {
  return (nk_char_t){.code = 0, .len = 1, .status = NK_CHAR_INCOMPLETE, .missing = (uint8_t)missing};
}

static nk_char_t utf_8_next(const uint8_t* p, size_t n) {
  return nk_scheme_utf_8_next_inline(p, n);
}

static nk_char_t shift_jis_next(const uint8_t* p, size_t n) {
  uint8_t b0 = p[0];
  switch (SHIFT_JIS_FIRST_BYTE_TABLE[b0]) {
    case 1:
      return char_valid(b0, 1);
    case 2:
      if (n == 1) {
        return char_incomplete(1);
      }
      if (SHIFT_JIS_SECOND_BYTE_TABLE[p[1]] == 2) {
        return char_valid(((uint32_t)b0 << 8) | p[1], 2);
      }
      return char_invalid();
    default:
      return char_invalid();
  }
}

// EUC-JP: ASCII; A1..FE A1..FE (JIS X 0208); 8E A1..FE (SS2, JIS X 0201
// katakana); 8F A1..FE A1..FE (SS3, JIS X 0212), as Onigmo's EUC-JP. The code
// is the bytes packed.
static nk_char_t euc_jp_next(const uint8_t* p, size_t n) {
  uint8_t b0 = p[0];
  if (b0 < 0x80) {
    return char_valid(b0, 1);
  }
  size_t len;
  if (b0 == 0x8E || is_euc_trail(b0)) {
    len = 2;
  } else if (b0 == 0x8F) {
    len = 3;
  } else {
    return char_invalid();
  }
  uint32_t code = b0;
  for (size_t i = 1; i < len; i++) {
    if (i == n) {
      return char_incomplete(len - i);
    }
    if (!is_euc_trail(p[i])) {
      return char_invalid();
    }
    code = (code << 8) | p[i];
  }
  return char_valid(code, len);
}

// The double-byte schemes (is_dbcs_scheme). The code is the bytes packed.
static nk_char_t dbcs_next(nk_scheme_t s, const uint8_t* p, size_t n) {
  uint8_t b0 = p[0];
  if (dbcs_single(s, b0)) {
    return char_valid(b0, 1);
  }
  if (!dbcs_first(s, b0)) {
    return char_invalid();
  }
  if (n == 1) {
    return char_incomplete(1);
  }
  if (!dbcs_second(s, p[1])) {
    return char_invalid();
  }
  return char_valid(((uint32_t)b0 << 8) | p[1], 2);
}

// GB18030: ASCII; 81..FE 40..7E/80..FE; 81..FE 30..39 81..FE 30..39 (as
// Onigmo's). The code is the bytes packed.
static nk_char_t gb18030_next(const uint8_t* p, size_t n) {
  uint8_t b0 = p[0];
  if (b0 < 0x80) {
    return char_valid(b0, 1);
  }
  if (b0 < 0x81 || b0 > 0xFE) {
    return char_invalid();
  }
  if (n == 1) {
    return char_incomplete(1);
  }
  if (dbcs_second(NK_SCHEME_GB18030, p[1])) {
    return char_valid(((uint32_t)b0 << 8) | p[1], 2);
  }
  if (!is_gb18030_digit(p[1])) {
    return char_invalid();
  }
  if (n == 2) {
    return char_incomplete(2);
  }
  if (p[2] < 0x81 || p[2] > 0xFE) {
    return char_invalid();
  }
  if (n == 3) {
    return char_incomplete(1);
  }
  if (!is_gb18030_digit(p[3])) {
    return char_invalid();
  }
  return char_valid(((uint32_t)b0 << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | p[3], 4);
}

// EUC-TW: ASCII; A1..FE A1..FE (CNS 11643 plane 1); 8E A1..B0 A1..FE A1..FE
// (SS2, the planes 1..16), as Onigmo's. The code is the bytes packed.
static inline bool is_euc_tw_plane(uint8_t b) {
  return b >= 0xA1 && b <= 0xB0;
}

static nk_char_t euc_tw_next(const uint8_t* p, size_t n) {
  uint8_t b0 = p[0];
  if (b0 < 0x80) {
    return char_valid(b0, 1);
  }
  size_t len;
  if (is_euc_trail(b0)) {
    len = 2;
  } else if (b0 == 0x8E) {
    len = 4;
  } else {
    return char_invalid();
  }
  uint32_t code = b0;
  for (size_t i = 1; i < len; i++) {
    if (i == n) {
      return char_incomplete(len - i);
    }
    if (!(len == 4 && i == 1 ? is_euc_tw_plane(p[i]) : is_euc_trail(p[i]))) {
      return char_invalid();
    }
    code = (code << 8) | p[i];
  }
  return char_valid(code, len);
}

// Emacs-Mule. The code is the bytes packed.
static nk_char_t emacs_mule_next(const uint8_t* p, size_t n) {
  uint8_t b0 = p[0];
  if (b0 < 0x80) {
    return char_valid(b0, 1);
  }
  uint8_t lo;
  uint8_t hi;
  size_t len = emacs_mule_declared(b0, &lo, &hi);
  if (len == 1) {
    return char_invalid();
  }
  uint32_t code = b0;
  for (size_t i = 1; i < len; i++) {
    if (i == n) {
      return char_incomplete(len - i);
    }
    if (i == 1 ? p[i] < lo || p[i] > hi : !is_emacs_mule_trail(p[i])) {
      return char_invalid();
    }
    code = (code << 8) | p[i];
  }
  return char_valid(code, len);
}

// UTF-16 and UTF-32: the code units in little or big endian.
static inline uint32_t unit16(const uint8_t* p, bool big) {
  return big ? ((uint32_t)p[0] << 8) | p[1] : ((uint32_t)p[1] << 8) | p[0];
}

static inline uint32_t unit32(const uint8_t* p, bool big) {
  return big ? ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | p[3]
             : ((uint32_t)p[3] << 24) | ((uint32_t)p[2] << 16) | ((uint32_t)p[1] << 8) | p[0];
}

#define IS_HIGH_SURROGATE(u) ((u) >= 0xD800 && (u) <= 0xDBFF)
#define IS_LOW_SURROGATE(u) ((u) >= 0xDC00 && (u) <= 0xDFFF)

// The minimal unit of an invalid UTF-16 or UTF-32 character is a code unit.
static inline nk_char_t char_invalid_unit(size_t unit, size_t n) {
  return (nk_char_t){.code = 0, .len = (uint8_t)(unit < n ? unit : n), .status = NK_CHAR_INVALID, .missing = 0};
}

static inline nk_char_t char_incomplete_unit(size_t missing, size_t unit, size_t n) {
  return (
    nk_char_t
  ){.code = 0, .len = (uint8_t)(unit < n ? unit : n), .status = NK_CHAR_INCOMPLETE, .missing = (uint8_t)missing};
}

static nk_char_t utf_16_next(const uint8_t* p, size_t n, bool big) {
  if (n < 2) {
    return char_incomplete_unit(2 - n, 2, n);
  }
  uint32_t u = unit16(p, big);
  if (IS_LOW_SURROGATE(u)) {
    return char_invalid_unit(2, n);
  }
  if (!IS_HIGH_SURROGATE(u)) {
    return char_valid(u, 2);
  }
  if (n < 4) {
    // A high surrogate needs a low one; incomplete only while the next unit may be one.
    if (n == 3 && (big ? (p[2] & 0xFC) != 0xDC : false)) {
      return char_invalid_unit(2, n);
    }
    return char_incomplete_unit(4 - n, 2, n);
  }
  uint32_t low = unit16(p + 2, big);
  if (!IS_LOW_SURROGATE(low)) {
    return char_invalid_unit(2, n);
  }
  return char_valid(0x10000 + ((u - 0xD800) << 10) + (low - 0xDC00), 4);
}

// WTF-16: UTF-16 where a lone surrogate is a valid code point.
static nk_char_t wtf_16_next(const uint8_t* p, size_t n, bool big) {
  if (n < 2) {
    return char_incomplete_unit(2 - n, 2, n);
  }
  uint32_t u = unit16(p, big);
  if (IS_HIGH_SURROGATE(u) && n >= 4) {
    uint32_t low = unit16(p + 2, big);
    if (IS_LOW_SURROGATE(low)) {
      return char_valid(0x10000 + ((u - 0xD800) << 10) + (low - 0xDC00), 4);
    }
  }
  return char_valid(u, 2);
}

// The code of the 3-byte sequence ED xx xx of a surrogate (the bytes checked by the caller).
static inline uint32_t surrogate_of(const uint8_t* p) {
  return 0xD000 | ((uint32_t)(p[1] & 0x3F) << 6) | (uint32_t)(p[2] & 0x3F);
}

static inline bool is_cont(uint8_t b) {
  return (b & 0xC0) == 0x80;
}

// WTF-8: UTF-8 where a surrogate code point (ED A0..BF xx) is valid, except a
// high surrogate followed by a low one (they must be one 4-byte sequence).
static nk_char_t wtf_8_next(const uint8_t* p, size_t n) {
  if (p[0] != 0xED || n < 2 || p[1] < 0xA0 || p[1] > 0xBF) {
    return nk_scheme_utf_8_next_inline(p, n);
  }
  if (n < 3) {
    return char_incomplete(1);
  }
  if (!is_cont(p[2])) {
    return char_invalid();
  }
  uint32_t u = surrogate_of(p);
  if (IS_HIGH_SURROGATE(u) && n >= 6 && p[3] == 0xED && p[4] >= 0xB0 && p[4] <= 0xBF && is_cont(p[5])) {
    return char_invalid();
  }
  return char_valid(u, 3);
}

// CESU-8: UTF-8 without 4-byte sequences, where a supplementary character is
// a high and a low surrogate of 3 bytes each (6 bytes). A lone surrogate is invalid.
static nk_char_t cesu_8_next(const uint8_t* p, size_t n) {
  uint8_t b0 = p[0];
  if (b0 >= 0xF0) {
    return char_invalid();
  }
  if (b0 != 0xED || n < 2 || p[1] < 0xA0 || p[1] > 0xBF) {
    return nk_scheme_utf_8_next_inline(p, n);
  }
  if (p[1] >= 0xB0) {
    return char_invalid();  // a lone low surrogate
  }
  // A high surrogate, then a low one.
  if (n < 3) {
    return char_incomplete(4);
  }
  if (!is_cont(p[2])) {
    return char_invalid();
  }
  if (n < 4) {
    return char_incomplete(3);
  }
  if (p[3] != 0xED) {
    return char_invalid();
  }
  if (n < 5) {
    return char_incomplete(2);
  }
  if (p[4] < 0xB0 || p[4] > 0xBF) {
    return char_invalid();
  }
  if (n < 6) {
    return char_incomplete(1);
  }
  if (!is_cont(p[5])) {
    return char_invalid();
  }
  uint32_t high = surrogate_of(p);
  uint32_t low = surrogate_of(p + 3);
  return char_valid(0x10000 + ((high - 0xD800) << 10) + (low - 0xDC00), 6);
}

static nk_char_t utf_32_next(const uint8_t* p, size_t n, bool big) {
  if (n < 4) {
    return char_incomplete_unit(4 - n, 4, n);
  }
  uint32_t u = unit32(p, big);
  if (u > 0x10FFFF || (u >= 0xD800 && u <= 0xDFFF)) {
    return char_invalid_unit(4, n);
  }
  return char_valid(u, 4);
}

nk_char_t nk_scheme_next(nk_scheme_t s, const uint8_t* p, size_t n) {
  switch (s) {
    case NK_SCHEME_SINGLE_BYTE:
      return char_valid(p[0], 1);
    case NK_SCHEME_US_ASCII:
      return p[0] < 0x80 ? char_valid(p[0], 1) : char_invalid();
    case NK_SCHEME_UTF_8:
      return utf_8_next(p, n);
    case NK_SCHEME_SHIFT_JIS:
      return shift_jis_next(p, n);
    case NK_SCHEME_UTF_16LE:
      return utf_16_next(p, n, false);
    case NK_SCHEME_UTF_16BE:
      return utf_16_next(p, n, true);
    case NK_SCHEME_UTF_32LE:
      return utf_32_next(p, n, false);
    case NK_SCHEME_UTF_32BE:
      return utf_32_next(p, n, true);
    case NK_SCHEME_WTF_8:
      return wtf_8_next(p, n);
    case NK_SCHEME_CESU_8:
      return cesu_8_next(p, n);
    case NK_SCHEME_EUC_JP:
      return euc_jp_next(p, n);
    case NK_SCHEME_EUC_KR:
    case NK_SCHEME_BIG5:
    case NK_SCHEME_BIG5_HKSCS:
    case NK_SCHEME_BIG5_UAO:
    case NK_SCHEME_GBK:
    case NK_SCHEME_CP949:
      return dbcs_next(s, p, n);
    case NK_SCHEME_GB18030:
      return gb18030_next(p, n);
    case NK_SCHEME_EUC_TW:
      return euc_tw_next(p, n);
    case NK_SCHEME_EMACS_MULE:
      return emacs_mule_next(p, n);
    case NK_SCHEME_WTF_16LE:
      return wtf_16_next(p, n, false);
    case NK_SCHEME_WTF_16BE:
      return wtf_16_next(p, n, true);
    default:
      return char_invalid();
  }
}

uint32_t nk_scheme_next_valid(nk_scheme_t s, const uint8_t* p, size_t n, size_t* out_len) {
  if (p[0] < 0x80 && s != NK_SCHEME_SINGLE_BYTE && (SCHEME_INFOS[s].flags & NK_SCHEME_FLAG_ASCII_COMPATIBLE) != 0) {
    *out_len = 1;
    return p[0];
  }

  nk_char_t r = nk_scheme_next(s, p, n);
  *out_len = r.len;
  return r.code;
}

// ============================================================================
//
// Operations on a whole byte sequence
//
// ============================================================================

// Returns the length of the ASCII prefix of `p[0..n)`, reading a word at a
// time (like Ruby's `search_nonascii`).
static inline size_t ascii_prefix(const uint8_t* p, size_t n) {
  size_t i = 0;
  while (n - i >= 8) {
    uint64_t w;
    memcpy(&w, p + i, 8);
    if ((w & UINT64_C(0x8080808080808080)) != 0) {
      break;
    }
    i += 8;
  }
  while (i < n && p[i] < 0x80) {
    i++;
  }
  return i;
}

// Returns the number of UTF-8 lead bytes (bytes that are not 0b10xxxxxx) in
// `p[0..n)`, reading a word at a time.
static inline size_t utf_8_lead_bytes(const uint8_t* p, size_t n) {
  size_t count = 0;
  size_t i = 0;
  while (n - i >= 8) {
    uint64_t w;
    memcpy(&w, p + i, 8);
    // A byte is a continuation byte iff its bit 7 is 1 and its bit 6 is 0.
    uint64_t cont = (w >> 7) & ~(w >> 6) & UINT64_C(0x0101010101010101);
    count += 8 - (size_t)((cont * UINT64_C(0x0101010101010101)) >> 56);
    i += 8;
  }
  for (; i < n; i++) {
    if ((p[i] & 0xC0) != 0x80) {
      count++;
    }
  }
  return count;
}

nk_scan_t nk_scheme_scan(nk_scheme_t s, const uint8_t* p, size_t n) {
  bool ascii_compatible = (SCHEME_INFOS[s].flags & NK_SCHEME_FLAG_ASCII_COMPATIBLE) != 0;
  bool seven_bit = true;
  size_t i = 0;
  while (i < n) {
    if (ascii_compatible && p[i] < 0x80) {
      i += ascii_prefix(p + i, n - i);
      continue;
    }

    seven_bit = false;
    nk_char_t r = nk_scheme_next(s, p + i, n - i);
    if (r.status != NK_CHAR_VALID) {
      return (nk_scan_t){.kind = NK_RANGE_BROKEN, .first_invalid = i};
    }
    i += r.len;
  }

  return (nk_scan_t){.kind = seven_bit && ascii_compatible ? NK_RANGE_7BIT : NK_RANGE_VALID, .first_invalid = n};
}

size_t nk_scheme_count(nk_scheme_t s, const uint8_t* p, size_t n) {
  const nk_scheme_info_t* info = &SCHEME_INFOS[s];
  if ((info->flags & NK_SCHEME_FLAG_FIXED_WIDTH) != 0 && info->min_len == 1) {
    return n;
  }

  bool ascii_compatible = (info->flags & NK_SCHEME_FLAG_ASCII_COMPATIBLE) != 0;
  size_t count = 0;
  size_t i = 0;
  while (i < n) {
    if (ascii_compatible && p[i] < 0x80) {
      size_t k = ascii_prefix(p + i, n - i);
      i += k;
      count += k;
      continue;
    }
    i += nk_scheme_next(s, p + i, n - i).len;
    count++;
  }
  return count;
}

size_t nk_scheme_count_valid(nk_scheme_t s, const uint8_t* p, size_t n) {
  if (s == NK_SCHEME_UTF_8) {
    return utf_8_lead_bytes(p, n);
  }
  return nk_scheme_count(s, p, n);
}

size_t nk_scheme_offset_of(nk_scheme_t s, const uint8_t* p, size_t n, size_t index) {
  const nk_scheme_info_t* info = &SCHEME_INFOS[s];
  if ((info->flags & NK_SCHEME_FLAG_FIXED_WIDTH) != 0 && info->min_len == 1) {
    return index < n ? index : n;
  }

  bool ascii_compatible = (info->flags & NK_SCHEME_FLAG_ASCII_COMPATIBLE) != 0;
  size_t i = 0;
  while (i < n && index > 0) {
    if (ascii_compatible && p[i] < 0x80) {
      size_t k = ascii_prefix(p + i, (n - i < index ? n - i : index));
      i += k;
      index -= k;
      continue;
    }
    i += nk_scheme_next(s, p + i, n - i).len;
    index--;
  }
  return i;
}

size_t nk_scheme_offset_of_valid(nk_scheme_t s, const uint8_t* p, size_t n, size_t index) {
  if (s != NK_SCHEME_UTF_8) {
    return nk_scheme_offset_of(s, p, n, index);
  }

  // Skip whole words while they surely contain at most `index` lead bytes (a
  // word has at most 8 of them, so it never has more than `index` >= 8).
  size_t i = 0;
  while (n - i >= 8 && index >= 8) {
    size_t lead = utf_8_lead_bytes(p + i, 8);
    i += 8;
    index -= lead;
  }
  // Move to the next head (we may be in the middle of a character).
  while (i < n && (p[i] & 0xC0) == 0x80) {
    i++;
  }
  while (i < n && index > 0) {
    i += (size_t)nk_scheme_utf_8_width[p[i]] > 0 ? (size_t)nk_scheme_utf_8_width[p[i]] : 1;
    index--;
  }
  return i < n ? i : n;
}

size_t nk_scheme_invalid_span(nk_scheme_t s, const uint8_t* p, size_t n) {
  nk_char_t c = nk_scheme_next(s, p, n);
  if (c.status == NK_CHAR_VALID) {
    return 0;
  }

  if (s != NK_SCHEME_UTF_8) {
    // An incomplete character at the end is one maximal invalid part. For an
    // invalid one, the longest prefix that is still a valid prefix of a
    // character, at least the minimal unit.
    if (c.status == NK_CHAR_INCOMPLETE) {
      return n;
    }
    size_t span = c.len;
    size_t max = SCHEME_INFOS[s].max_len < n ? SCHEME_INFOS[s].max_len : n;
    for (size_t k = span + 1; k < max; k++) {
      if (nk_scheme_next(s, p, k).status != NK_CHAR_INCOMPLETE) {
        break;
      }
      span = k;
    }
    return span;
  }

  int8_t state = nk_scheme_utf_8_trans[0][p[0]];
  if (state == UTF_8_TRANS_FAILURE) {
    return 1;
  }

  size_t i = 1;
  while (i < n) {
    state = nk_scheme_utf_8_trans[state][p[i]];
    if (state == UTF_8_TRANS_FAILURE) {
      return i;
    }
    i++;
  }
  return i;
}

// ============================================================================
//
// Backward scanning
//
// ============================================================================

// Backward scanning finds the head of the containing sequence: the start of the
// sequence of code units that covers `pos`, where a sequence is what its first
// byte declares, valid or not. It is not the boundary of the minimal-unit
// advance: in UTF-8, from the 0x9F of "F0 9F" it returns the F0 (the first byte
// of a 4-byte sequence that covers the 0x9F), as Onigmo's left_adjust_char_head
// does.

// The length a UTF-8 first byte declares (1 for a byte that is not a first byte).
static inline size_t utf_8_declared_len(uint8_t b) {
  int8_t width = nk_scheme_utf_8_width[b];
  return width > 0 ? (size_t)width : 1;
}

static size_t utf_8_char_head(const uint8_t* p, size_t pos) {
  // Go back over at most 3 continuation bytes to a byte that is not one.
  size_t k = 0;
  while (k < 3 && k < pos && (p[pos - k] & 0xC0) == 0x80) {
    k++;
  }
  size_t q = pos - k;
  if (q == pos || (p[q] & 0xC0) == 0x80) {
    return pos;
  }
  return q + utf_8_declared_len(p[q]) > pos ? q : pos;
}

// The length of the Shift_JIS sequence at `p[i]`: 2 for a byte that can be the
// first byte of a double-byte character, unless the next byte cannot be a
// second byte (a byte that cannot be a second byte is never covered, as a
// byte that is not a continuation byte in UTF-8); 1 otherwise.
static inline size_t shift_jis_declared_len(const uint8_t* p, size_t n, size_t i) {
  if (SHIFT_JIS_FIRST_BYTE_TABLE[p[i]] != 2) {
    return 1;
  }
  return i + 1 < n && SHIFT_JIS_SECOND_BYTE_TABLE[p[i + 1]] != 2 ? 1 : 2;
}

static size_t shift_jis_char_head(const uint8_t* p, size_t n, size_t pos) {
  // A byte that cannot be a second byte is the head of its own sequence.
  if (SHIFT_JIS_SECOND_BYTE_TABLE[p[pos]] != 2) {
    return pos;
  }

  // If the byte before `k` cannot be the first byte of a double-byte
  // sequence, no sequence crosses `k`, so `k` is the head of a sequence.
  size_t k = pos;
  while (k > 0 && SHIFT_JIS_FIRST_BYTE_TABLE[p[k - 1]] == 2) {
    k--;
  }

  size_t i = k;
  while (i < pos) {
    size_t len = shift_jis_declared_len(p, n, i);
    if (i + len > pos) {
      return i;
    }
    i += len;
  }
  return pos;
}

// The length of the EUC-JP sequence at `p[i]`: what its first byte declares,
// up to the bytes that can be trail bytes (a byte that cannot be one is never
// covered).
static inline size_t euc_jp_declared_len(const uint8_t* p, size_t n, size_t i) {
  uint8_t b = p[i];
  size_t declared = b == 0x8F ? 3 : (b == 0x8E || is_euc_trail(b)) ? 2 : 1;
  size_t len = 1;
  while (len < declared && i + len < n && is_euc_trail(p[i + len])) {
    len++;
  }
  return i + len >= n ? declared : len;
}

static size_t euc_jp_char_head(const uint8_t* p, size_t n, size_t pos) {
  if (!is_euc_trail(p[pos])) {
    return pos;
  }
  // The run of trail bytes, and the SS2 or SS3 before it.
  size_t k = pos;
  while (k > 0 && is_euc_trail(p[k - 1])) {
    k--;
  }
  if (k > 0 && (p[k - 1] == 0x8E || p[k - 1] == 0x8F)) {
    k--;
  }
  size_t i = k;
  while (i < pos) {
    size_t len = euc_jp_declared_len(p, n, i);
    if (i + len > pos) {
      return i;
    }
    i += len;
  }
  return pos;
}

// The length of the sequence at `p[i]` in a double-byte scheme (as
// shift_jis_declared_len).
static inline size_t dbcs_declared_len(nk_scheme_t s, const uint8_t* p, size_t n, size_t i) {
  if (dbcs_single(s, p[i]) || !dbcs_first(s, p[i])) {
    return 1;
  }
  return i + 1 < n && !dbcs_second(s, p[i + 1]) ? 1 : 2;
}

static size_t dbcs_char_head(nk_scheme_t s, const uint8_t* p, size_t n, size_t pos) {
  if (!dbcs_second(s, p[pos])) {
    return pos;
  }
  size_t k = pos;
  while (k > 0 && !dbcs_single(s, p[k - 1]) && dbcs_first(s, p[k - 1])) {
    k--;
  }
  size_t i = k;
  while (i < pos) {
    size_t len = dbcs_declared_len(s, p, n, i);
    if (i + len > pos) {
      return i;
    }
    i += len;
  }
  return pos;
}

// The length of the GB18030 sequence at `p[i]`: up to the bytes that can
// continue it (a byte that cannot is never covered), or what it declares at
// the end of the bytes.
static inline size_t gb18030_declared_len(const uint8_t* p, size_t n, size_t i) {
  if (p[i] < 0x81 || p[i] > 0xFE) {
    return 1;
  }
  if (i + 1 >= n) {
    return 2;
  }
  if (dbcs_second(NK_SCHEME_GB18030, p[i + 1])) {
    return 2;
  }
  if (!is_gb18030_digit(p[i + 1])) {
    return 1;
  }
  if (i + 2 >= n) {
    return 4;
  }
  if (p[i + 2] < 0x81 || p[i + 2] > 0xFE) {
    return 2;
  }
  if (i + 3 >= n) {
    return 4;
  }
  return is_gb18030_digit(p[i + 3]) ? 4 : 3;
}

static size_t gb18030_char_head(const uint8_t* p, size_t n, size_t pos) {
  if (!dbcs_second(NK_SCHEME_GB18030, p[pos]) && !is_gb18030_digit(p[pos])) {
    return pos;
  }
  // A sequence crosses `k` only if the byte before `k` is its first byte or
  // third byte (81..FE), or its second byte (30..39 after 81..FE).
  size_t k = pos;
  while (k > 0 && ((p[k - 1] >= 0x81 && p[k - 1] <= 0xFE) ||
                   (is_gb18030_digit(p[k - 1]) && k >= 2 && p[k - 2] >= 0x81 && p[k - 2] <= 0xFE))) {
    k--;
  }
  size_t i = k;
  while (i < pos) {
    size_t len = gb18030_declared_len(p, n, i);
    if (i + len > pos) {
      return i;
    }
    i += len;
  }
  return pos;
}

// The length of the EUC-TW sequence at `p[i]` (as euc_jp_declared_len).
static inline size_t euc_tw_declared_len(const uint8_t* p, size_t n, size_t i) {
  uint8_t b = p[i];
  size_t declared = b == 0x8E ? 4 : is_euc_trail(b) ? 2 : 1;
  size_t len = 1;
  while (len < declared && i + len < n &&
         (declared == 4 && len == 1 ? is_euc_tw_plane(p[i + len]) : is_euc_trail(p[i + len]))) {
    len++;
  }
  return i + len >= n ? declared : len;
}

static size_t euc_tw_char_head(const uint8_t* p, size_t n, size_t pos) {
  if (!is_euc_trail(p[pos])) {
    return pos;
  }
  size_t k = pos;
  while (k > 0 && is_euc_trail(p[k - 1])) {
    k--;
  }
  if (k > 0 && p[k - 1] == 0x8E) {
    k--;
  }
  size_t i = k;
  while (i < pos) {
    size_t len = euc_tw_declared_len(p, n, i);
    if (i + len > pos) {
      return i;
    }
    i += len;
  }
  return pos;
}

// The length of the Emacs-Mule sequence at `p[i]`: up to the bytes that can
// continue it, or what its leading code declares at the end of the bytes.
static inline size_t emacs_mule_declared_len(const uint8_t* p, size_t n, size_t i) {
  uint8_t lo;
  uint8_t hi;
  size_t declared = emacs_mule_declared(p[i], &lo, &hi);
  size_t len = 1;
  while (len < declared && i + len < n &&
         (len == 1 ? p[i + len] >= lo && p[i + len] <= hi : is_emacs_mule_trail(p[i + len]))) {
    len++;
  }
  return i + len >= n ? declared : len;
}

// Emacs-Mule is self-synchronizing (the leading codes 80..9F, the other bytes
// A0..FF): go back over at most 3 bytes A0..FF to a leading code.
static size_t emacs_mule_char_head(const uint8_t* p, size_t n, size_t pos) {
  size_t k = 0;
  while (k < 3 && k < pos && is_emacs_mule_trail(p[pos - k])) {
    k++;
  }
  size_t q = pos - k;
  if (q == pos || is_emacs_mule_trail(p[q])) {
    return pos;
  }
  return q + emacs_mule_declared_len(p, n, q) > pos ? q : pos;
}

// The length of the sequence at `p[i]` (for the cache of the schemes with
// NK_SCHEME_FLAG_BACK_LINEAR).
static inline size_t declared_len(nk_scheme_t s, const uint8_t* p, size_t n, size_t i) {
  switch (s) {
    case NK_SCHEME_SHIFT_JIS:
      return shift_jis_declared_len(p, n, i);
    case NK_SCHEME_EUC_JP:
      return euc_jp_declared_len(p, n, i);
    case NK_SCHEME_EUC_KR:
    case NK_SCHEME_BIG5:
    case NK_SCHEME_BIG5_HKSCS:
    case NK_SCHEME_BIG5_UAO:
    case NK_SCHEME_GBK:
    case NK_SCHEME_CP949:
      return dbcs_declared_len(s, p, n, i);
    case NK_SCHEME_GB18030:
      return gb18030_declared_len(p, n, i);
    case NK_SCHEME_EUC_TW:
      return euc_tw_declared_len(p, n, i);
    default:
      return 1;
  }
}

size_t nk_scheme_char_head(nk_scheme_t s, const uint8_t* p, size_t n, size_t pos) {
  if (pos >= n) {
    return n;
  }

  switch (s) {
    case NK_SCHEME_UTF_8:
      return utf_8_char_head(p, pos);
    case NK_SCHEME_SHIFT_JIS:
      return shift_jis_char_head(p, n, pos);
    case NK_SCHEME_EUC_JP:
      return euc_jp_char_head(p, n, pos);
    case NK_SCHEME_EUC_KR:
    case NK_SCHEME_BIG5:
    case NK_SCHEME_BIG5_HKSCS:
    case NK_SCHEME_BIG5_UAO:
    case NK_SCHEME_GBK:
    case NK_SCHEME_CP949:
      return dbcs_char_head(s, p, n, pos);
    case NK_SCHEME_GB18030:
      return gb18030_char_head(p, n, pos);
    case NK_SCHEME_EUC_TW:
      return euc_tw_char_head(p, n, pos);
    case NK_SCHEME_EMACS_MULE:
      return emacs_mule_char_head(p, n, pos);
    case NK_SCHEME_UTF_16LE:
    case NK_SCHEME_UTF_16BE:
    {
      // The unit of `pos` (from the start), and the high surrogate before a
      // low one (a unit that is not a low surrogate is never covered).
      bool big = s == NK_SCHEME_UTF_16BE;
      size_t unit = pos & ~(size_t)1;
      if (
        unit >= 2 && unit + 2 <= n && IS_LOW_SURROGATE(unit16(p + unit, big)) &&
        IS_HIGH_SURROGATE(unit16(p + unit - 2, big))
      ) {
        return unit - 2;
      }
      return unit;
    }
    case NK_SCHEME_UTF_32LE:
    case NK_SCHEME_UTF_32BE:
      return pos & ~(size_t)3;
    case NK_SCHEME_WTF_16LE:
    case NK_SCHEME_WTF_16BE:
    {
      bool big = s == NK_SCHEME_WTF_16BE;
      size_t unit = pos & ~(size_t)1;
      if (
        unit >= 2 && unit + 2 <= n && IS_LOW_SURROGATE(unit16(p + unit, big)) &&
        IS_HIGH_SURROGATE(unit16(p + unit - 2, big))
      ) {
        return unit - 2;
      }
      return unit;
    }
    case NK_SCHEME_WTF_8:
      return utf_8_char_head(p, pos);
    case NK_SCHEME_CESU_8:
    {
      // As UTF-8 (without 4-byte sequences), and the 3 bytes of a low
      // surrogate (ED B0..BF and a continuation byte) go back to the 3 bytes of
      // a high surrogate before them (the 6 bytes of a supplementary character).
      size_t q = p[utf_8_char_head(p, pos)] >= 0xF0 ? pos : utf_8_char_head(p, pos);
      if (
        q >= 3 && q + 2 < n && p[q] == 0xED && p[q + 1] >= 0xB0 && p[q + 1] <= 0xBF && is_cont(p[q + 2]) &&
        p[q - 3] == 0xED && p[q - 2] >= 0xA0 && p[q - 2] <= 0xAF && is_cont(p[q - 1])
      ) {
        return q - 3;
      }
      return q;
    }
    default:
      // Single-byte schemes, and unimplemented ones (every byte is a sequence
      // of length 1).
      return pos;
  }
}

void nk_head_cache_init(nk_head_cache_t* cache, uint64_t* bits, size_t bits_cap) {
  cache->bits = bits;
  cache->bits_cap = bits != NULL ? bits_cap : 0;
  cache->filled_to = 0;
  if (cache->bits_cap > 0) {
    memset(bits, 0, bits_cap * sizeof(uint64_t));
  }
}

static inline bool head_cache_get(const nk_head_cache_t* cache, size_t offset) {
  return (cache->bits[offset / 64] & ((uint64_t)1 << (offset % 64))) != 0;
}

size_t nk_scheme_char_head_cached(nk_scheme_t s, const uint8_t* p, size_t n, size_t pos, nk_head_cache_t* cache) {
  if (pos >= n) {
    return n;
  }

  const nk_scheme_info_t* info = &SCHEME_INFOS[s];
  if (
    (info->flags & NK_SCHEME_FLAG_BACK_LINEAR) == 0 || (info->flags & NK_SCHEME_FLAG_UNIMPLEMENTED) != 0 ||
    cache == NULL || cache->bits_cap == 0
  ) {
    return nk_scheme_char_head(s, p, n, pos);
  }

  size_t limit = cache->bits_cap * 64;
  if (pos >= limit) {
    return nk_scheme_char_head(s, p, n, pos);
  }

  size_t i = cache->filled_to;
  while (i <= pos) {
    cache->bits[i / 64] |= (uint64_t)1 << (i % 64);
    i += declared_len(s, p, n, i);
  }
  if (i > cache->filled_to) {
    cache->filled_to = i;
  }

  for (size_t k = 0; k < info->max_len && k <= pos; k++) {
    if (head_cache_get(cache, pos - k)) {
      return pos - k;
    }
  }
  return pos;
}

// ============================================================================
//
// Encoding
//
// ============================================================================

static inline nk_encode_t encode_fail(nk_encode_status_t status) {
  return (nk_encode_t){.len = 0, .status = (uint8_t)status};
}

static nk_encode_t encode_write(uint32_t packed, size_t len, uint8_t* buf, size_t cap) {
  if (buf == NULL) {
    return (nk_encode_t){.len = (uint8_t)len, .status = NK_ENCODE_OK};
  }
  if (cap < len) {
    return encode_fail(NK_ENCODE_NO_ROOM);
  }
  for (size_t i = 0; i < len; i++) {
    buf[i] = (uint8_t)(packed >> (8 * (len - 1 - i)));
  }
  return (nk_encode_t){.len = (uint8_t)len, .status = NK_ENCODE_OK};
}

static nk_encode_t utf_8_encode(uint32_t code, uint8_t* buf, size_t cap) {
  size_t len;
  if (code <= 0x7F) {
    len = 1;
  } else if (code <= 0x7FF) {
    len = 2;
  } else if (code <= 0xFFFF) {
    if (code >= 0xD800 && code <= 0xDFFF) {
      return encode_fail(NK_ENCODE_INVALID_CODE);
    }
    len = 3;
  } else if (code <= 0x10FFFF) {
    len = 4;
  } else {
    return encode_fail(NK_ENCODE_OUT_OF_RANGE);
  }

  if (buf == NULL) {
    return (nk_encode_t){.len = (uint8_t)len, .status = NK_ENCODE_OK};
  }
  if (cap < len) {
    return encode_fail(NK_ENCODE_NO_ROOM);
  }

  switch (len) {
    case 1:
      buf[0] = (uint8_t)code;
      break;
    case 2:
      buf[0] = (uint8_t)(0xC0 | (code >> 6));
      buf[1] = (uint8_t)(0x80 | (code & 0x3F));
      break;
    case 3:
      buf[0] = (uint8_t)(0xE0 | (code >> 12));
      buf[1] = (uint8_t)(0x80 | ((code >> 6) & 0x3F));
      buf[2] = (uint8_t)(0x80 | (code & 0x3F));
      break;
    default:
      buf[0] = (uint8_t)(0xF0 | (code >> 18));
      buf[1] = (uint8_t)(0x80 | ((code >> 12) & 0x3F));
      buf[2] = (uint8_t)(0x80 | ((code >> 6) & 0x3F));
      buf[3] = (uint8_t)(0x80 | (code & 0x3F));
      break;
  }
  return (nk_encode_t){.len = (uint8_t)len, .status = NK_ENCODE_OK};
}

static nk_encode_t shift_jis_encode(uint32_t code, uint8_t* buf, size_t cap) {
  if (code > 0xFFFF) {
    return encode_fail(NK_ENCODE_OUT_OF_RANGE);
  }

  if (code > 0xFF) {
    uint8_t first = (uint8_t)(code >> 8);
    uint8_t second = (uint8_t)code;
    if (SHIFT_JIS_FIRST_BYTE_TABLE[first] != 2 || SHIFT_JIS_SECOND_BYTE_TABLE[second] != 2) {
      return encode_fail(NK_ENCODE_INVALID_CODE);
    }
    return encode_write(code, 2, buf, cap);
  }

  if (SHIFT_JIS_FIRST_BYTE_TABLE[code] != 1) {
    return encode_fail(NK_ENCODE_INVALID_CODE);
  }
  return encode_write(code, 1, buf, cap);
}

static inline void utf_8_encode_surrogate(uint32_t u, uint8_t* buf) {
  buf[0] = 0xED;
  buf[1] = (uint8_t)(0x80 | ((u >> 6) & 0x3F));
  buf[2] = (uint8_t)(0x80 | (u & 0x3F));
}

static inline void put_unit16(uint8_t* buf, uint32_t u, bool big) {
  buf[big ? 0 : 1] = (uint8_t)(u >> 8);
  buf[big ? 1 : 0] = (uint8_t)u;
}

static nk_encode_t utf_16_encode(uint32_t code, uint8_t* buf, size_t cap, bool big) {
  if (code > 0x10FFFF) {
    return encode_fail(NK_ENCODE_OUT_OF_RANGE);
  }
  if (code >= 0xD800 && code <= 0xDFFF) {
    return encode_fail(NK_ENCODE_INVALID_CODE);
  }
  size_t len = code <= 0xFFFF ? 2 : 4;
  if (buf == NULL) {
    return (nk_encode_t){.len = (uint8_t)len, .status = NK_ENCODE_OK};
  }
  if (cap < len) {
    return encode_fail(NK_ENCODE_NO_ROOM);
  }
  if (len == 2) {
    put_unit16(buf, code, big);
  } else {
    uint32_t c = code - 0x10000;
    put_unit16(buf, 0xD800 + (c >> 10), big);
    put_unit16(buf + 2, 0xDC00 + (c & 0x3FF), big);
  }
  return (nk_encode_t){.len = (uint8_t)len, .status = NK_ENCODE_OK};
}

static nk_encode_t utf_32_encode(uint32_t code, uint8_t* buf, size_t cap, bool big) {
  if (code > 0x10FFFF) {
    return encode_fail(NK_ENCODE_OUT_OF_RANGE);
  }
  if (code >= 0xD800 && code <= 0xDFFF) {
    return encode_fail(NK_ENCODE_INVALID_CODE);
  }
  if (buf == NULL) {
    return (nk_encode_t){.len = 4, .status = NK_ENCODE_OK};
  }
  if (cap < 4) {
    return encode_fail(NK_ENCODE_NO_ROOM);
  }
  for (size_t i = 0; i < 4; i++) {
    buf[big ? i : 3 - i] = (uint8_t)(code >> (8 * (3 - i)));
  }
  return (nk_encode_t){.len = 4, .status = NK_ENCODE_OK};
}

static nk_encode_t euc_jp_encode(uint32_t code, uint8_t* buf, size_t cap) {
  if (code <= 0x7F) {
    return encode_write(code, 1, buf, cap);
  }
  if (code > 0xFFFFFF) {
    return encode_fail(NK_ENCODE_OUT_OF_RANGE);
  }
  uint8_t b2 = (uint8_t)(code >> 16);
  uint8_t b1 = (uint8_t)(code >> 8);
  uint8_t b0 = (uint8_t)code;
  if (code <= 0xFFFF) {
    if ((b1 == 0x8E || is_euc_trail(b1)) && is_euc_trail(b0)) {
      return encode_write(code, 2, buf, cap);
    }
  } else if (b2 == 0x8F && is_euc_trail(b1) && is_euc_trail(b0)) {
    return encode_write(code, 3, buf, cap);
  }
  return encode_fail(NK_ENCODE_INVALID_CODE);
}

static nk_encode_t dbcs_encode(nk_scheme_t s, uint32_t code, uint8_t* buf, size_t cap) {
  if (code > 0xFFFF) {
    return encode_fail(NK_ENCODE_OUT_OF_RANGE);
  }
  if (code <= 0xFF) {
    return dbcs_single(s, (uint8_t)code) ? encode_write(code, 1, buf, cap) : encode_fail(NK_ENCODE_INVALID_CODE);
  }
  uint8_t first = (uint8_t)(code >> 8);
  if (dbcs_single(s, first) || !dbcs_first(s, first) || !dbcs_second(s, (uint8_t)code)) {
    return encode_fail(NK_ENCODE_INVALID_CODE);
  }
  return encode_write(code, 2, buf, cap);
}

static nk_encode_t gb18030_encode(uint32_t code, uint8_t* buf, size_t cap) {
  if (code <= 0xFFFF) {
    return code >= 0x80 && code <= 0xFF ? encode_fail(NK_ENCODE_INVALID_CODE)
                                        : dbcs_encode(NK_SCHEME_GBK, code, buf, cap);
  }
  uint8_t b3 = (uint8_t)(code >> 24);
  uint8_t b2 = (uint8_t)(code >> 16);
  uint8_t b1 = (uint8_t)(code >> 8);
  uint8_t b0 = (uint8_t)code;
  if (b3 >= 0x81 && b3 <= 0xFE && is_gb18030_digit(b2) && b1 >= 0x81 && b1 <= 0xFE && is_gb18030_digit(b0)) {
    return encode_write(code, 4, buf, cap);
  }
  return encode_fail(code > 0xFEFFFFFF ? NK_ENCODE_OUT_OF_RANGE : NK_ENCODE_INVALID_CODE);
}

static nk_encode_t euc_tw_encode(uint32_t code, uint8_t* buf, size_t cap) {
  if (code <= 0x7F) {
    return encode_write(code, 1, buf, cap);
  }
  uint8_t b3 = (uint8_t)(code >> 24);
  uint8_t b2 = (uint8_t)(code >> 16);
  uint8_t b1 = (uint8_t)(code >> 8);
  uint8_t b0 = (uint8_t)code;
  if (code <= 0xFFFF) {
    if (is_euc_trail(b1) && is_euc_trail(b0)) {
      return encode_write(code, 2, buf, cap);
    }
  } else if (b3 == 0x8E && is_euc_tw_plane(b2) && is_euc_trail(b1) && is_euc_trail(b0)) {
    return encode_write(code, 4, buf, cap);
  }
  return encode_fail(NK_ENCODE_INVALID_CODE);
}

static nk_encode_t emacs_mule_encode(uint32_t code, uint8_t* buf, size_t cap) {
  if (code <= 0x7F) {
    return encode_write(code, 1, buf, cap);
  }
  uint8_t bytes[4];
  size_t len = code <= 0xFFFF ? 2 : code <= 0xFFFFFF ? 3 : 4;
  for (size_t i = 0; i < len; i++) {
    bytes[i] = (uint8_t)(code >> (8 * (len - 1 - i)));
  }
  nk_char_t c = emacs_mule_next(bytes, len);
  if (c.status != NK_CHAR_VALID || c.len != len) {
    return encode_fail(NK_ENCODE_INVALID_CODE);
  }
  return encode_write(code, len, buf, cap);
}

nk_encode_t nk_scheme_encode(nk_scheme_t s, uint32_t code, uint8_t* buf, size_t cap) {
  switch (s) {
    case NK_SCHEME_SINGLE_BYTE:
      return code <= 0xFF ? encode_write(code, 1, buf, cap) : encode_fail(NK_ENCODE_OUT_OF_RANGE);
    case NK_SCHEME_US_ASCII:
      return code <= 0x7F ? encode_write(code, 1, buf, cap) : encode_fail(NK_ENCODE_OUT_OF_RANGE);
    case NK_SCHEME_UTF_8:
      return utf_8_encode(code, buf, cap);
    case NK_SCHEME_SHIFT_JIS:
      return shift_jis_encode(code, buf, cap);
    case NK_SCHEME_EUC_JP:
      return euc_jp_encode(code, buf, cap);
    case NK_SCHEME_EUC_KR:
    case NK_SCHEME_BIG5:
    case NK_SCHEME_BIG5_HKSCS:
    case NK_SCHEME_BIG5_UAO:
    case NK_SCHEME_GBK:
    case NK_SCHEME_CP949:
      return dbcs_encode(s, code, buf, cap);
    case NK_SCHEME_GB18030:
      return gb18030_encode(code, buf, cap);
    case NK_SCHEME_EUC_TW:
      return euc_tw_encode(code, buf, cap);
    case NK_SCHEME_EMACS_MULE:
      return emacs_mule_encode(code, buf, cap);
    case NK_SCHEME_UTF_16LE:
    case NK_SCHEME_UTF_16BE:
      return utf_16_encode(code, buf, cap, s == NK_SCHEME_UTF_16BE);
    case NK_SCHEME_UTF_32LE:
    case NK_SCHEME_UTF_32BE:
      return utf_32_encode(code, buf, cap, s == NK_SCHEME_UTF_32BE);
    case NK_SCHEME_WTF_8:
      if (code >= 0xD800 && code <= 0xDFFF) {
        return encode_write(0xED0000 | (0x80 | ((code >> 6) & 0x3F)) << 8 | (0x80 | (code & 0x3F)), 3, buf, cap);
      }
      return utf_8_encode(code, buf, cap);
    case NK_SCHEME_WTF_16LE:
    case NK_SCHEME_WTF_16BE:
      if (code >= 0xD800 && code <= 0xDFFF) {
        if (buf != NULL && cap < 2) {
          return encode_fail(NK_ENCODE_NO_ROOM);
        }
        if (buf != NULL) {
          put_unit16(buf, code, s == NK_SCHEME_WTF_16BE);
        }
        return (nk_encode_t){.len = 2, .status = NK_ENCODE_OK};
      }
      return utf_16_encode(code, buf, cap, s == NK_SCHEME_WTF_16BE);
    case NK_SCHEME_CESU_8:
      if (code > 0xFFFF && code <= 0x10FFFF) {
        uint32_t c = code - 0x10000;
        uint32_t high = 0xD800 + (c >> 10);
        uint32_t low = 0xDC00 + (c & 0x3FF);
        if (buf != NULL && cap < 6) {
          return encode_fail(NK_ENCODE_NO_ROOM);
        }
        if (buf != NULL) {
          utf_8_encode_surrogate(high, buf);
          utf_8_encode_surrogate(low, buf + 3);
        }
        return (nk_encode_t){.len = 6, .status = NK_ENCODE_OK};
      }
      return utf_8_encode(code, buf, cap);
    default:
      return encode_fail(NK_ENCODE_INVALID_CODE);
  }
}
