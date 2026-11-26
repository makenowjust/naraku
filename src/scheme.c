#include <naraku_scheme.h>

#include <string.h>  // for memcpy, memset

// ============================================================================
//
// Byte tables
//
// ============================================================================

// clang-format off
static const int8_t UTF_8_EXPECTED_WIDTH[] = {
  1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
  1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
  1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
  1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
  0, 0, 0, 0, 0, 0, 0, 0, 0, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2,
  2, 2, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 4, 4, 4, 4, 4, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
};

#define UTF_8_TRANS_ACCEPT (-1)
#define UTF_8_TRANS_FAILURE (-2)

#define A UTF_8_TRANS_ACCEPT
#define F UTF_8_TRANS_FAILURE

static const int8_t UTF_8_TRANS_TABLE[][0x100] = {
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
#define UNIMPL NK_SCHEME_FLAG_UNIMPLEMENTED

// The sets of the single-byte characters (`single_byte_chars`).
#define ALL_BYTES {UINT64_MAX, UINT64_MAX, UINT64_MAX, UINT64_MAX}
#define NO_BYTES {0, 0, 0, 0}
#define ASCII_BYTES {UINT64_MAX, UINT64_MAX, 0, 0}
// 0x00..0x7F, and 0xA1..0xDF (bits 33..63 of the third word and bits 0..31 of the fourth).
#define SHIFT_JIS_SINGLE_BYTES {UINT64_MAX, UINT64_MAX, UINT64_C(0xFFFFFFFE00000000), UINT64_C(0x00000000FFFFFFFF)}

static const nk_scheme_info_t SCHEME_INFOS[NK_SCHEME_COUNT] = {
  [NK_SCHEME_SINGLE_BYTE] = {1, 1, 0x100, ASCII | FIXED | SYNC, ALL_BYTES},
  [NK_SCHEME_US_ASCII] = {1, 1, 0x80, ASCII | FIXED | SYNC, ASCII_BYTES},
  [NK_SCHEME_UTF_8] = {1, 4, 0x80, ASCII | UNICODE | SYNC, ASCII_BYTES},
  [NK_SCHEME_WTF_8] = {1, 4, 0x80, ASCII | UNICODE | SYNC | UNIMPL, NO_BYTES},
  [NK_SCHEME_CESU_8] = {1, 6, 0x80, ASCII | UNICODE | SYNC | UNIMPL, NO_BYTES},
  [NK_SCHEME_UTF_16LE] = {2, 4, 0, UNICODE | START | UNIMPL, NO_BYTES},
  [NK_SCHEME_UTF_16BE] = {2, 4, 0, UNICODE | START | UNIMPL, NO_BYTES},
  [NK_SCHEME_WTF_16LE] = {2, 4, 0, UNICODE | START | UNIMPL, NO_BYTES},
  [NK_SCHEME_WTF_16BE] = {2, 4, 0, UNICODE | START | UNIMPL, NO_BYTES},
  [NK_SCHEME_UTF_32LE] = {4, 4, 0, UNICODE | FIXED | START | UNIMPL, NO_BYTES},
  [NK_SCHEME_UTF_32BE] = {4, 4, 0, UNICODE | FIXED | START | UNIMPL, NO_BYTES},
  [NK_SCHEME_SHIFT_JIS] = {1, 2, 0x80, ASCII | LINEAR, SHIFT_JIS_SINGLE_BYTES},
  [NK_SCHEME_EUC_JP] = {1, 3, 0x80, ASCII | LINEAR | UNIMPL, NO_BYTES},
  [NK_SCHEME_EUC_KR] = {1, 2, 0x80, ASCII | LINEAR | UNIMPL, NO_BYTES},
  [NK_SCHEME_EUC_TW] = {1, 4, 0x80, ASCII | LINEAR | UNIMPL, NO_BYTES},
  [NK_SCHEME_BIG5] = {1, 2, 0x80, ASCII | LINEAR | UNIMPL, NO_BYTES},
  [NK_SCHEME_BIG5_HKSCS] = {1, 2, 0x80, ASCII | LINEAR | UNIMPL, NO_BYTES},
  [NK_SCHEME_BIG5_UAO] = {1, 2, 0x80, ASCII | LINEAR | UNIMPL, NO_BYTES},
  [NK_SCHEME_GBK] = {1, 2, 0x80, ASCII | LINEAR | UNIMPL, NO_BYTES},
  [NK_SCHEME_CP949] = {1, 2, 0x80, ASCII | LINEAR | UNIMPL, NO_BYTES},
  [NK_SCHEME_GB18030] = {1, 4, 0x80, ASCII | LINEAR | UNIMPL, NO_BYTES},
  [NK_SCHEME_EMACS_MULE] = {1, 4, 0x80, ASCII | SYNC | UNIMPL, NO_BYTES},
};

#undef ASCII
#undef UNICODE
#undef FIXED
#undef SYNC
#undef START
#undef LINEAR
#undef UNIMPL

const nk_scheme_info_t* nk_scheme_info(nk_scheme_t s) {
  return &SCHEME_INFOS[s];
}

bool nk_scheme_can_be_non_first_byte(nk_scheme_t s, uint8_t b) {
  switch (s) {
    case NK_SCHEME_UTF_8:
      return (b & 0xC0) == 0x80;
    case NK_SCHEME_SHIFT_JIS:
      return SHIFT_JIS_SECOND_BYTE_TABLE[b] == 2;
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
  uint8_t b0 = p[0];
  if (b0 < 0x80) {
    return char_valid(b0, 1);
  }

  int8_t state = UTF_8_TRANS_TABLE[0][b0];
  if (state == UTF_8_TRANS_FAILURE) {
    return char_invalid();
  }

  size_t width = (size_t)UTF_8_EXPECTED_WIDTH[b0];
  size_t i = 1;
  while (state != UTF_8_TRANS_ACCEPT) {
    if (i == n) {
      return char_incomplete(width - i);
    }
    state = UTF_8_TRANS_TABLE[state][p[i++]];
    if (state == UTF_8_TRANS_FAILURE) {
      return char_invalid();
    }
  }

  uint32_t code;
  switch (width) {
    case 2:
      code = ((uint32_t)(b0 & 0x1F) << 6) | (uint32_t)(p[1] & 0x3F);
      break;
    case 3:
      code = ((uint32_t)(b0 & 0x0F) << 12) | ((uint32_t)(p[1] & 0x3F) << 6) | (uint32_t)(p[2] & 0x3F);
      break;
    default:
      code = ((uint32_t)(b0 & 0x07) << 18) | ((uint32_t)(p[1] & 0x3F) << 12) | ((uint32_t)(p[2] & 0x3F) << 6) |
             (uint32_t)(p[3] & 0x3F);
      break;
  }
  return char_valid(code, width);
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

  // Skip whole words while they surely contain at most `index` lead bytes.
  size_t i = 0;
  while (n - i >= 8 && index >= 8) {
    size_t lead = utf_8_lead_bytes(p + i, 8);
    if (lead > index) {
      break;
    }
    i += 8;
    index -= lead;
  }
  // Move to the next head (we may be in the middle of a character).
  while (i < n && (p[i] & 0xC0) == 0x80) {
    i++;
  }
  while (i < n && index > 0) {
    i += (size_t)UTF_8_EXPECTED_WIDTH[p[i]] > 0 ? (size_t)UTF_8_EXPECTED_WIDTH[p[i]] : 1;
    index--;
  }
  return i < n ? i : n;
}

size_t nk_scheme_invalid_span(nk_scheme_t s, const uint8_t* p, size_t n) {
  if (nk_scheme_next(s, p, n).status == NK_CHAR_VALID) {
    return 0;
  }

  if (s != NK_SCHEME_UTF_8) {
    // For the other implemented schemes, a valid prefix of a character is at
    // most one byte, so the maximal invalid part is always one byte.
    return 1;
  }

  int8_t state = UTF_8_TRANS_TABLE[0][p[0]];
  if (state == UTF_8_TRANS_FAILURE) {
    return 1;
  }

  size_t i = 1;
  while (i < n) {
    state = UTF_8_TRANS_TABLE[state][p[i]];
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
  int8_t width = UTF_8_EXPECTED_WIDTH[b];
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

// The length of the sequence at `p[i]` (for the cache of the schemes with
// NK_SCHEME_FLAG_BACK_LINEAR).
static inline size_t declared_len(nk_scheme_t s, const uint8_t* p, size_t n, size_t i) {
  return s == NK_SCHEME_SHIFT_JIS ? shift_jis_declared_len(p, n, i) : 1;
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
    default:
      return encode_fail(NK_ENCODE_INVALID_CODE);
  }
}
