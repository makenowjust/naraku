/**
 * The virtual machine of the matching (`naraku/internal/engine.h`) on any
 * program: a program of random instructions is made by `ink_program_new`,
 * and, if its verifier accepts it, searched in a string under a timeout (by a
 * fake clock, whose time goes past the deadline at the second check point of
 * a matching) and a limit of the stacks. The virtual machine stays in its
 * memory and in the string (as AddressSanitizer checks), and the match is
 * within the string: the whole match, tried from a position from the start of
 * the search, and each group set (both of its ends). In any program, a match
 * may end before it begins (after reading backward, or with KEEP), and so may
 * a group: the programs of the compiler read backward only in lookbehinds,
 * where KEEP is not. The search is the first match from the boundaries of the
 * characters, as `ink_match_at` finds it from each, if the memo table is not
 * used (with it, the matching from a memo location must depend only on its
 * key, as the compiler makes it, not in any program). A search again on the
 * same string (`ink_search_again`, from the same position and from the next)
 * is the same as the search, if the memo table is not used. A program may
 * have a prefilter: the search then tries only the boundaries that it lets
 * through, by its definition (`ink_prefilter_t`).
 *
 * The input:
 *
 * - byte 0: the encoding (`test_encodings`, modulo their number);
 * - byte 1: the number of the groups (0..7);
 * - byte 2: the number of the repetitions (0..3);
 * - byte 3: bits 0..1, the number of the atomic groups (0..3); bits 2..3, the
 *   number of the lookarounds (0..3); bits 4..5, the number of the shortest
 *   matches (0..3); bits 6..7, the prefilter: none, the first string (and
 *   its bytes at its last byte and at its first byte modulo its length), the
 *   table of SPLIT_PEEK (its nonzero entries) alone, or `\A` (`\G` if bit 0
 *   of the seed of the table is 1); the other fields of the prefilter are
 *   from the bits of the seed (`fuzz_prefilter`);
 * - byte 4: the number of the instructions (1..64);
 * - then each instruction: the opcode (modulo the number of the opcodes,
 *   one more for an invalid one), and three operands, a byte each, of which
 *   it takes as many as it has (an operand `memo` is the memo location of
 *   bits 0..1, 3 for `INK_NO_MEMO`), in its units (`ink_insn_encode`; the
 *   invalid one is a unit of its opcode, with the first operand in the slot
 *   `a` and the second in the slot `b`); a label is the index of a unit;
 * - then two strings (a length 0..7 and its bytes), a third string of 257
 *   bytes, a table of SPLIT_PEEK (its entries 0..3 from a seed of four
 *   bytes, by a linear congruential generator), two strings of codes
 *   after the case folding (a length 0..3, and each code in two bytes, big
 *   endian), two case foldings (a byte each: bit 0 the charset mode, bit 1
 *   the mode, bits 2..4 the locale, those above 3 invalid), two sets (a
 *   number of ranges 0..3, and each range: a first code and a length, a byte
 *   each, the codes of the next range after the previous one), two lists of
 *   groups (a length 0..3, and the numbers 0..8, a byte each), and the
 *   repetitions (a lower and an upper bound, a byte each, 255 for no upper
 *   bound, and a byte whose bit 0 tells whether the iterations are checked
 *   for emptiness);
 * - byte: bits 0..1, the number of the memo locations (0..3); bits 2..3,
 *   when the memo table is used (`ink_memo_mode_t`, 3 as `INK_MEMO_NEVER`);
 *   bit 4, whether it makes the matchings linear (so that they keep it, by
 *   the default strategy of the memo table); bits 5..6, its limit (the default,
 *   0, 64 or 4096 bytes); bit 7, whether a location is in a lookbehind;
 * - then each memo location: its number of dependencies
 *   (0..3), its end of a lookaround (255 for none) and whether the groups
 *   set are recorded (0..2), a byte each, then each dependency: its kind
 *   (one more for an invalid one), its index (0..3) and its radix (0..255),
 *   a byte each;
 * - byte: the position to search from;
 * - the rest: the string, at most 64 bytes.
 */

#include "../fuzz_support.h"

#include <naraku/internal/engine.h>

#include <stdlib.h>
#include <string.h>

#define MAX_INSNS 64
#define MAX_STRING 64
#define STACK_LIMIT ((size_t)1 << 20)

// The fake clock: its time goes on by more than the timeout at each call, so
// that a matching stops at its second check point, whatever the speed.
#define CLOCK_STEP 1000
#define TIMEOUT 1

static uint64_t fuzz_clock(void* user_data) {
  (void)user_data;
  static uint64_t now = 0;
  now += CLOCK_STEP;
  return now;
}

// The fields of a prefilter from the bits of `seed`: bits 1..2, the least
// distance of the needle (0..3); bits 3..4, the most distance over it (0..3),
// or none if bit 5; bits 6..9, the flags (`INK_PREFILTER_HEAD` with the table
// of SPLIT_PEEK, the string 2); bits 10..11, the least length (0..3); bits
// 13..16, the most bytes to the end (0..15), if bit 12.
static void fuzz_prefilter(ink_prefilter_t* pf, uint32_t seed) {
  if (pf->kind == INK_PREFILTER_LITERAL || pf->kind == INK_PREFILTER_SETS) {
    pf->min_distance = (seed >> 1) & 3;
    pf->max_distance = (seed & (1U << 5)) != 0 ? INK_PREFILTER_NO_BOUND : pf->min_distance + ((seed >> 3) & 3);
  }
  pf->flags |= (seed >> 6) & 15;
  if ((pf->flags & INK_PREFILTER_HEAD) != 0) {
    pf->head = 2;
  }
  pf->min_len = (seed >> 10) & 3;
  pf->max_to_end = (seed & (1U << 12)) != 0 ? (seed >> 13) & 15 : INK_PREFILTER_NO_BOUND;
}

// Whether the needle of the prefilter `pf` is at `at`.
static bool needle_at(const ink_prefilter_t* pf, const ink_bytes_t* strs, const uint8_t* str, size_t len, size_t at) {
  const ink_bytes_t* s = &strs[pf->str];
  if (pf->kind == INK_PREFILTER_LITERAL) {
    return len - at >= s->len && memcmp(str + at, s->bytes, s->len) == 0;
  }
  if (pf->kind == INK_PREFILTER_LITERALS) {
    // Each literal is a byte of its length and its bytes.
    for (size_t i = 0; i < s->len; i += 1 + (size_t)s->bytes[i]) {
      size_t n = s->bytes[i];
      if (len - at >= n && memcmp(str + at, s->bytes + i + 1, n) == 0) {
        return true;
      }
    }
    return false;
  }
  if (len - at < s->len / 32) {
    return false;
  }
  for (size_t i = 0; i < s->len / 32; i++) {
    uint8_t b = str[at + i];
    if (((s->bytes[32 * i + b / 8] >> (b % 8)) & 1) == 0) {
      return false;
    }
  }
  return true;
}

// Whether a line begins at `pos` (a boundary), as `^`.
static bool line_head(nk_scheme_t s, const uint8_t* str, size_t len, size_t pos) {
  if (pos == 0) {
    return true;
  }
  if (pos == len) {
    return false;
  }
  size_t head = nk_scheme_char_head(s, str, len, pos - 1);
  return nk_scheme_next(s, str + head, len - head).code == 0x0A;
}

// Whether the prefilter `pf` lets a search try `pos`, by its definition:
// `\G` matches at `begin`.
static bool prefilter_allows(
  const ink_prefilter_t* pf,
  const ink_bytes_t* strs,
  nk_scheme_t s,
  const uint8_t* str,
  size_t len,
  size_t pos,
  size_t begin
) {
  if (len < pf->min_len || pos > len - pf->min_len) {
    return false;
  }
  if (pf->max_to_end != INK_PREFILTER_NO_BOUND && len - pos > pf->max_to_end) {
    return false;
  }
  if ((pf->flags & INK_PREFILTER_HEAD) != 0 && strs[pf->head].bytes[pos < len ? str[pos] : INK_PEEK_SIZE - 1] == 0) {
    return false;
  }
  if ((pf->flags & INK_PREFILTER_LINE_HEAD) != 0 && !line_head(s, str, len, pos)) {
    return false;
  }
  switch (pf->kind) {
    case INK_PREFILTER_NONE:
      return true;
    case INK_PREFILTER_BEGIN_STRING:
      return pos == 0;
    case INK_PREFILTER_BEGIN_MATCHING:
      return pos == begin;
    case INK_PREFILTER_LITERAL:
    case INK_PREFILTER_SETS:
    case INK_PREFILTER_LITERALS:
      for (size_t d = pf->min_distance; d <= pf->max_distance && d <= len - pos; d++) {
        if (needle_at(pf, strs, str, len, pos + d)) {
          return true;
        }
      }
      return false;
  }
  return false;
}

static void check_match(const ink_match_t* match, size_t num_captures, size_t len, size_t start) {
  size_t* caps = match->captures;
  CHECK(match->tried_at >= start && match->tried_at <= len, "tried at %zu (from %zu)", match->tried_at, start);
  // The beginning is where the match was tried from, or where KEEP moved it.
  CHECK(caps[0] <= len && caps[1] <= len, "the match: %zu, %zu", caps[0], caps[1]);
  for (size_t i = 1; i <= num_captures; i++) {
    size_t b = caps[2 * i];
    size_t e = caps[2 * i + 1];
    if (b == INK_UNSET || e == INK_UNSET) {
      CHECK(b == e, "the group %zu is half set: %zu, %zu", i, b, e);
      continue;
    }
    CHECK(b <= len && e <= len, "the group %zu: %zu, %zu", i, b, e);
  }
}

int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size) {
  fuzz_input_t in = fuzz_input(data, size);
  const test_encoding_t* te = fuzz_encoding(&in);
  size_t num_captures = fuzz_below(&in, 8);
  size_t num_repeats = fuzz_below(&in, 4);
  uint8_t registers = fuzz_byte(&in);
  size_t num_atomics = registers & 3;
  size_t num_looks = (registers >> 2) & 3;
  size_t num_shortest_matches = (registers >> 4) & 3;
  uint32_t prefilter_kind = (uint32_t)(registers >> 6);
  size_t num_insns = 1 + fuzz_below(&in, MAX_INSNS);

  // An instruction of three operands takes two units.
  ink_insn_t insns[2 * MAX_INSNS];
  size_t num_units = 0;
  uint32_t ops = (uint32_t)ink_insn_count();
  for (size_t i = 0; i < num_insns; i++) {
    uint32_t op = fuzz_below(&in, ops + 1);
    uint32_t operands[3];
    for (size_t j = 0; j < 3; j++) {
      uint8_t b = fuzz_byte(&in);
      const char* kind = ink_insn_operand_kind(op, j);
      if (kind != NULL && strcmp(kind, "memo") == 0) {
        operands[j] = (b & 3) == 3 ? INK_NO_MEMO : (uint32_t)(b & 3);
      } else {
        operands[j] = b;
      }
    }
    if (op == ops) {
      // A unit of no instruction: the opcode out of them.
      insns[num_units].words[0] = op | operands[0] << 8;
      insns[num_units].words[1] = operands[1];
      num_units++;
      continue;
    }
    if (!ink_insn_encode(op, operands, &insns[num_units])) {
      abort();
    }
    num_units += ink_insn_units(op);
  }

  uint8_t str_bytes[2][8];
  ink_bytes_t strs[3];
  for (size_t i = 0; i < 2; i++) {
    size_t n = fuzz_below(&in, 8);
    for (size_t j = 0; j < n; j++) {
      str_bytes[i][j] = fuzz_byte(&in);
    }
    strs[i].bytes = str_bytes[i];
    strs[i].len = n;
  }
  uint8_t peek[INK_PEEK_SIZE];
  uint32_t seed = 0;
  for (size_t j = 0; j < 4; j++) {
    seed = seed << 8 | fuzz_byte(&in);
  }
  uint32_t seed0 = seed;
  for (size_t j = 0; j < INK_PEEK_SIZE; j++) {
    seed = seed * 1103515245u + 12345u;
    peek[j] = (uint8_t)((seed >> 16) & 3);
  }
  strs[2].bytes = peek;
  strs[2].len = INK_PEEK_SIZE;
  ink_prefilter_t prefilter = {.kind = INK_PREFILTER_NONE, .max_to_end = INK_PREFILTER_NO_BOUND};
  if (prefilter_kind == 1) {
    prefilter.kind = INK_PREFILTER_LITERAL;
    // Below the length of the string, at most 7.
    prefilter.offset = strs[0].len == 0 ? 0 : (uint32_t)(str_bytes[0][strs[0].len - 1] % strs[0].len);
    prefilter.offset2 = strs[0].len == 0 ? 0 : (uint32_t)(str_bytes[0][0] % strs[0].len);
  } else if (prefilter_kind == 2) {
    prefilter.flags = INK_PREFILTER_HEAD;
    prefilter.head = 2;
  } else if (prefilter_kind == 3) {
    prefilter.kind = (seed0 & 1) != 0 ? INK_PREFILTER_BEGIN_MATCHING : INK_PREFILTER_BEGIN_STRING;
  }
  if (prefilter_kind != 3) {
    fuzz_prefilter(&prefilter, seed0);
  }

  uint32_t fold_codes[2][3];
  ink_codes_t fold_strs[2];
  for (size_t i = 0; i < 2; i++) {
    size_t n = fuzz_below(&in, 4);
    for (size_t j = 0; j < n; j++) {
      uint32_t hi = fuzz_byte(&in);
      fold_codes[i][j] = hi << 8 | fuzz_byte(&in);
    }
    fold_strs[i].codes = fold_codes[i];
    fold_strs[i].len = n;
  }

  ink_fold_t folds[2];
  for (size_t i = 0; i < 2; i++) {
    uint8_t b = fuzz_byte(&in);
    folds[i].mode = (nk_charset_mode_t)(b & 1);
    folds[i].case_fold.kind = (nk_case_fold_kind_t)((b >> 1) & 1);
    folds[i].case_fold.locale = (nk_case_fold_locale_t)((b >> 2) & 7);
  }

  uint32_t ranges[2][6];
  ink_code_set_t sets[2];
  for (size_t i = 0; i < 2; i++) {
    size_t n = fuzz_below(&in, 4);
    uint32_t next = 0;
    for (size_t j = 0; j < n; j++) {
      uint32_t first = next + fuzz_byte(&in);
      uint32_t last = first + fuzz_byte(&in);
      ranges[i][2 * j] = first;
      ranges[i][2 * j + 1] = last;
      next = last + 2;
    }
    sets[i].ranges = ranges[i];
    sets[i].num_ranges = n;
  }

  uint32_t group_nums[2][3];
  ink_groups_t group_lists[2];
  for (size_t i = 0; i < 2; i++) {
    size_t n = fuzz_below(&in, 4);
    for (size_t j = 0; j < n; j++) {
      group_nums[i][j] = fuzz_below(&in, 9);
    }
    group_lists[i].nums = group_nums[i];
    group_lists[i].len = n;
  }

  ink_repeat_t repeats[3];
  for (size_t i = 0; i < num_repeats; i++) {
    uint8_t min = fuzz_byte(&in);
    uint8_t max = fuzz_byte(&in);
    repeats[i].min = min;
    repeats[i].max = max == 255 ? INK_REPEAT_INFINITE : max;
    repeats[i].checks_empty = (fuzz_byte(&in) & 1) != 0;
  }
  uint8_t memo_byte = fuzz_byte(&in);
  size_t num_memo_locations = memo_byte & 3;
  uint32_t memo_mode = (memo_byte >> 2) & 3;
  static const size_t memo_limits[] = {NK_DEFAULT_MAX_MEMO_TABLE_SIZE, 0, 64, 4096};
  ink_memo_location_t memo_locations[3];
  ink_memo_dep_t memo_deps[9];
  size_t num_memo_deps = 0;
  for (size_t i = 0; i < num_memo_locations; i++) {
    memo_locations[i].dep_begin = (uint32_t)num_memo_deps;
    memo_locations[i].num_deps = fuzz_below(&in, 4);
    uint8_t look_end = fuzz_byte(&in);
    memo_locations[i].look_end = look_end == 255 ? INK_NO_MEMO : look_end;
    memo_locations[i].look_captures = fuzz_below(&in, 3);
    for (size_t j = 0; j < memo_locations[i].num_deps; j++) {
      ink_memo_dep_t* dep = &memo_deps[num_memo_deps++];
      dep->kind = fuzz_below(&in, INK_MEMO_DEP_REMAINING + 2);
      dep->index = fuzz_below(&in, 4);
      dep->radix = fuzz_byte(&in);
    }
  }
  uint8_t start_byte = fuzz_byte(&in);
  size_t len;
  const uint8_t* rest = fuzz_rest(&in, MAX_STRING, &len);
  uint8_t* str = fuzz_copy(rest, len, 0);
  size_t start = len == 0 ? 0 : start_byte % (len + 1);

  ink_program_desc_t desc = {
    .insns = insns,
    .num_insns = num_units,
    .strs = strs,
    .num_strs = 3,
    .fold_strs = fold_strs,
    .num_fold_strs = 2,
    .folds = folds,
    .num_folds = 2,
    .sets = sets,
    .num_sets = 2,
    .group_lists = group_lists,
    .num_group_lists = 2,
    .repeats = repeats,
    .num_repeats = num_repeats,
    .num_atomics = num_atomics,
    .num_looks = num_looks,
    .num_shortest_matches = num_shortest_matches,
    .num_captures = num_captures,
    .memo_locations = memo_locations,
    .num_memo_locations = num_memo_locations,
    .memo_deps = memo_deps,
    .num_memo_deps = num_memo_deps,
    .memo_linear = (memo_byte & 0x10) != 0,
    .memo_backward = (memo_byte & 0x80) != 0,
    .prefilter = prefilter,
  };

  fuzz_begin();
  ink_program_t* prog;
  nk_error_t err = ink_program_new(te->encoding, &desc, &prog);
  CHECK(err == NK_SUCCESS || err == NK_ERR_INVALID_PROGRAM, "ink_program_new: %d", (int)err);
  if (err != NK_SUCCESS) {
    fuzz_free_copy(str, 0);
    fuzz_end(te->name);
    return 0;
  }

  ink_matching_state_t* state;
  if (ink_matching_state_new(&state) != NK_SUCCESS) {
    abort();
  }
  nk_match_limits_t limits = nk_match_limits_default();
  limits.match_timeout_ns = TIMEOUT;
  limits.max_match_stack_size = STACK_LIMIT;
  limits.max_memo_table_size = memo_limits[(memo_byte >> 5) & 3];
  ink_matching_state_set_match_limits(state, &limits);
  ink_matching_state_set_clock(state, fuzz_clock, NULL);
  ink_matching_state_set_memo_mode(state, memo_mode > INK_MEMO_NEVER ? INK_MEMO_NEVER : (ink_memo_mode_t)memo_mode);
  bool memo_used = memo_mode == INK_MEMO_AUTO || memo_mode == INK_MEMO_ALWAYS;
  size_t captures[2 * 8];
  size_t at_captures[2 * 8];
  ink_match_t match = {.captures = captures, .tried_at = 0};
  ink_match_t at_match = {.captures = at_captures, .tried_at = 0};
  bool matched;
  err = ink_search(prog, state, str, len, start, start, &match, &matched);
  CHECK(
    err == NK_SUCCESS || err == NK_ERR_MATCH_TIMEOUT || err == NK_ERR_MATCH_STACK_LIMIT_EXCEEDED ||
      err == NK_ERR_MATCH_MEMO_LIMIT_EXCEEDED || err == NK_ERR_MEMORY_ALLOCATION_FAILED,
    "ink_search: %d",
    (int)err
  );
  if (err == NK_SUCCESS && matched) {
    check_match(&match, num_captures, len, start);
  }

  // The search is the first match from the positions it tries.
  if (err == NK_SUCCESS) {
    nk_scheme_t s = te->encoding->scheme;
    size_t pos = start;
    bool found = false;
    for (;;) {
      if (!prefilter_allows(&prefilter, strs, s, str, len, pos, start)) {
        if (pos >= len) {
          break;
        }
        pos += nk_scheme_next(s, str + pos, len - pos).len;
        continue;
      }
      bool at_matched;
      nk_error_t at_err = ink_match_at(prog, state, str, len, pos, start, &at_match, &at_matched);
      if (at_err != NK_SUCCESS) {
        // A match from one position may stop where the search did not.
        found = true;
        break;
      }
      if (at_matched) {
        check_match(&at_match, num_captures, len, start);
        if (memo_used) {
          found = true;
          break;
        }
        CHECK(matched, "no match by the search, a match at %zu", pos);
        if (matched) {
          CHECK(
            memcmp(captures, at_captures, 2 * (num_captures + 1) * sizeof(size_t)) == 0 && match.tried_at == pos,
            "the search tried at %zu, the first match at %zu",
            match.tried_at,
            pos
          );
        }
        found = true;
        break;
      }
      // After a try that fails, a search tries once more, or from after the
      // next newline.
      if (pos >= len || (prefilter.flags & INK_PREFILTER_ONCE) != 0) {
        break;
      }
      if ((prefilter.flags & INK_PREFILTER_NEXT_LINE) != 0) {
        nk_char_t c;
        do {
          c = nk_scheme_next(s, str + pos, len - pos);
          pos += c.len;
        } while (c.code != 0x0A && pos < len);
        if (c.code != 0x0A) {
          break;
        }
        continue;
      }
      pos += nk_scheme_next(s, str + pos, len - pos).len;
    }
    if (!found && !memo_used) {
      CHECK(!matched, "a match by the search at %zu, none at the positions", match.tried_at);
    }
  }

  // A search again keeps the records of the memo table of the last one (here
  // from `ink_match_at`), from the same position and from the next.
  nk_error_t first_err = err;
  bool first_matched = matched;
  size_t first_captures[2 * 8];
  memcpy(first_captures, captures, sizeof(captures));
  size_t first_tried_at = match.tried_at;
  for (size_t again = 0; again < 2; again++) {
    size_t from =
      again == 0 || start >= len ? start : start + nk_scheme_next(te->encoding->scheme, str + start, len - start).len;
    bool again_matched;
    nk_error_t again_err = ink_search_again(prog, state, str, len, from, start, &at_match, &again_matched);
    CHECK(
      again_err == NK_SUCCESS || again_err == NK_ERR_MATCH_TIMEOUT || again_err == NK_ERR_MATCH_STACK_LIMIT_EXCEEDED ||
        again_err == NK_ERR_MATCH_MEMO_LIMIT_EXCEEDED || again_err == NK_ERR_MEMORY_ALLOCATION_FAILED,
      "ink_search_again: %d",
      (int)again_err
    );
    if (again_err == NK_SUCCESS && again_matched) {
      check_match(&at_match, num_captures, len, from);
    }
    if (again == 0 && !memo_used && first_err == NK_SUCCESS && again_err == NK_SUCCESS) {
      CHECK(
        again_matched == first_matched,
        "the search again matched: %d, the search: %d",
        again_matched,
        first_matched
      );
      if (again_matched && first_matched) {
        CHECK(
          memcmp(first_captures, at_captures, 2 * (num_captures + 1) * sizeof(size_t)) == 0 &&
            at_match.tried_at == first_tried_at,
          "the search again tried at %zu, the search at %zu",
          at_match.tried_at,
          first_tried_at
        );
      }
    }
  }

  ink_matching_state_free(state);
  ink_program_free(prog);
  fuzz_free_copy(str, 0);
  fuzz_end(te->name);
  return 0;
}
