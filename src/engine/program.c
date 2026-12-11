#include <naraku/internal/allocator.h>
#include <naraku/internal/assertions.h>
#include <naraku/internal/engine.h>
#include <naraku/internal/engine_prefilter.h>
#include <naraku/internal/scheme.h>
#include <naraku/scheme.h>

#include "generated/insns.h"

#include <string.h>

#if defined(_MSC_VER) && !defined(__clang__)
#include <intrin.h>
#endif

// ============================================================================
//
// The instructions
//
// ============================================================================

typedef struct {
  const char* name;
  uint8_t num_operands;
  uint8_t units;
  uint8_t kinds[3];
  uint8_t slots[3];
} insn_info_t;

#define INSN_INFO(NAME, name, n, units, k0, k1, k2, s0, s1, s2) {#name, n, units, {k0, k1, k2}, {s0, s1, s2}},
static const insn_info_t insn_infos[INK_OP_ALL_COUNT] = {INK_INSNS(INSN_INFO)};
#undef INSN_INFO

#define OPERAND_KIND_NAME(NAME, name) #name,
static const char* const operand_kind_names[] = {NULL, INK_OPERAND_KINDS(OPERAND_KIND_NAME)};
#undef OPERAND_KIND_NAME

size_t ink_insn_count(void) {
  return INK_OP_COUNT;
}

const char* ink_insn_name(size_t op) {
  return op < INK_OP_COUNT ? insn_infos[op].name : NULL;
}

size_t ink_insn_num_operands(size_t op) {
  return op < INK_OP_COUNT ? insn_infos[op].num_operands : 0;
}

const char* ink_insn_operand_kind(size_t op, size_t i) {
  if (op >= INK_OP_COUNT || i >= insn_infos[op].num_operands) {
    return NULL;
  }
  return operand_kind_names[insn_infos[op].kinds[i]];
}

size_t ink_insn_units(size_t op) {
  return op < INK_OP_COUNT ? insn_infos[op].units : 0;
}

bool ink_insn_encode(size_t op, const uint32_t* operands, ink_insn_t* out) {
  if (op >= INK_OP_COUNT) {
    return false;
  }
  const insn_info_t* info = &insn_infos[op];
  memset(out, 0, info->units * sizeof(ink_insn_t));
  out[0].words[0] = (uint32_t)op;
  for (size_t i = 0; i < info->num_operands; i++) {
    switch ((ink_insn_slot_t)info->slots[i]) {
      case INK_SLOT_A:
        if (operands[i] > INK_SLOT_A_MAX) {
          return false;
        }
        out[0].words[0] |= operands[i] << 8;
        break;
      case INK_SLOT_B:
        out[0].words[1] = operands[i];
        break;
      case INK_SLOT_C:
        out[1].words[0] = operands[i];
        break;
    }
  }
  return true;
}

uint32_t ink_insn_operand(const ink_insn_t* insn, size_t i) {
  uint32_t op = ink_insn_op(insn);
  if (op >= INK_OP_COUNT || i >= insn_infos[op].num_operands) {
    return 0;
  }
  return ink_insn_slot(insn, (ink_insn_slot_t)insn_infos[op].slots[i]);
}

static const char* const nfa_op_names[INK_NFA_OP_COUNT] = {
  "code",
  "set",
  "split",
  "begin_line",
  "end_line",
  "begin_string",
  "end_string",
  "end_string_loose",
  "begin_matching",
  "word_boundary",
  "not_word_boundary",
  "peek",
  "save",
  "match",
  "fail",
};

const char* ink_nfa_op_name(size_t op) {
  return op < INK_NFA_OP_COUNT ? nfa_op_names[op] : NULL;
}

// ============================================================================
//
// The verifier
//
// ============================================================================

#define NUM_BOTTOM_INSNS 3

static bool bit_get(const uint64_t* bits, size_t i) {
  return ((bits[i >> 6] >> (i & 63)) & 1) != 0;
}

static void bit_set(uint64_t* bits, size_t i) {
  bits[i >> 6] |= UINT64_C(1) << (i & 63);
}

static bool label_valid(const ink_program_body_t* prog, const uint64_t* starts, uint32_t value) {
  return value < prog->num_insns && bit_get(starts, value);
}

static bool falls_through(uint32_t op) {
  return op != INK_OP_MATCH && op != INK_OP_FAIL && op != INK_OP_JUMP && op != INK_OP_REPEAT_END &&
         op != INK_OP_NEG_LOOK_END && op != INK_OP_RETURN && op != INK_OP_SHORTEST_MATCH_END;
}

static bool peek_valid(const ink_program_body_t* prog, size_t i) {
  if (prog->strs[i].len != INK_PEEK_SIZE) {
    return false;
  }
  const uint8_t* entries = ink_str_bytes(prog, i);
  for (size_t b = 0; b < INK_PEEK_SIZE; b++) {
    if (entries[b] > 3) {
      return false;
    }
  }
  return true;
}

static bool operand_valid(const ink_program_body_t* prog, const uint64_t* starts, uint8_t kind, uint32_t value) {
  switch ((ink_operand_kind_t)kind) {
    case INK_OPERAND_NONE:
      return value == 0;
    case INK_OPERAND_LABEL:
      return label_valid(prog, starts, value);
    case INK_OPERAND_STR:
      return value < prog->num_strs;
    case INK_OPERAND_FOLD_STR:
      return value < prog->num_fold_strs;
    case INK_OPERAND_FOLD:
      return value < prog->num_folds;
    case INK_OPERAND_SET:
      return value < prog->num_sets;
    case INK_OPERAND_GROUPS:
      return value < prog->num_group_lists;
    case INK_OPERAND_CAPTURE:
      return value >= 1 && value <= prog->num_captures;
    case INK_OPERAND_REPEAT:
      return value < prog->num_repeats;
    case INK_OPERAND_ATOMIC:
      return value < prog->num_atomics;
    case INK_OPERAND_LOOK:
      return value < prog->num_looks;
    case INK_OPERAND_SHORTEST_MATCH:
      return value < prog->num_shortest_matches;
    case INK_OPERAND_MODE:
      return value <= NK_CHARSET_CONSISTENT;
    case INK_OPERAND_LEVEL:
      return true;
    case INK_OPERAND_PEEK:
      return value < prog->num_strs && peek_valid(prog, value);
    case INK_OPERAND_MEMO:
      return value == INK_NO_MEMO || value < prog->num_memo_locations;
  }
  return false;
}

static bool set_valid(const ink_code_set_t* set) {
  for (size_t i = 0; i < set->num_ranges; i++) {
    uint32_t first = set->ranges[2 * i];
    uint32_t last = set->ranges[2 * i + 1];
    if (first > last) {
      return false;
    }
    if (i > 0 && (set->ranges[2 * i - 1] == UINT32_MAX || first <= set->ranges[2 * i - 1] + 1)) {
      return false;
    }
  }
  return true;
}

static bool nfa_valid(const ink_program_body_t* prog, const ink_nfa_t* nfa) {
  size_t n = nfa->num_states;
  if (n == 0) {
    return true;
  }
  if (n > UINT32_MAX || nfa->start >= n || nfa->search_start >= n) {
    return false;
  }
  for (size_t i = 0; i < n; i++) {
    const ink_nfa_state_t* st = &nfa->states[i];
    bool arg_valid;
    bool has_next = true;
    switch (st->op) {
      case INK_NFA_CODE:
        arg_valid = true;
        break;
      case INK_NFA_SET:
      case INK_NFA_WORD_BOUNDARY:
      case INK_NFA_NOT_WORD_BOUNDARY:
        arg_valid = st->arg < prog->num_sets;
        break;
      case INK_NFA_PEEK:
        arg_valid = st->arg < prog->num_strs && peek_valid(prog, st->arg);
        break;
      case INK_NFA_SAVE:
        arg_valid = st->arg < 2 * (prog->num_captures + 1);
        break;
      case INK_NFA_SPLIT:
        arg_valid = st->arg < n;
        break;
      case INK_NFA_MATCH:
      case INK_NFA_FAIL:
        has_next = false;
        arg_valid = st->arg == 0;
        break;
      case INK_NFA_BEGIN_LINE:
      case INK_NFA_END_LINE:
      case INK_NFA_BEGIN_STRING:
      case INK_NFA_END_STRING:
      case INK_NFA_END_STRING_LOOSE:
      case INK_NFA_BEGIN_MATCHING:
        arg_valid = st->arg == 0;
        break;
      default:
        return false;
    }
    if (!arg_valid || (has_next ? st->next >= n : st->next != 0)) {
      return false;
    }
  }
  return true;
}

// The classes of an invalid character, of the end, and of the final newline
// (unless it is the class of the newline) are not those of the ranges.
static bool alphabet_valid(const ink_program_body_t* prog) {
  const ink_alphabet_t* a = &prog->alphabet;
  uint32_t n = a->num_classes;
  if (n == 0) {
    return a->num_ranges == 0;
  }
  if (
    prog->nfa.num_states == 0 || n > INK_MAX_CLASSES || a->invalid >= n || a->end >= n || a->final_newline >= n ||
    a->invalid == a->end || a->num_ranges == 0 || a->ranges[0] != 0
  ) {
    return false;
  }
  uint32_t newline = n;
  for (size_t i = 0; i < a->num_ranges; i++) {
    uint32_t first = a->ranges[2 * i];
    uint32_t c = a->ranges[2 * i + 1];
    if ((i > 0 && first <= a->ranges[2 * (i - 1)]) || c >= n || c == a->invalid || c == a->end) {
      return false;
    }
    if (first <= 0x0A) {
      newline = c;
    }
  }
  if (a->final_newline != newline) {
    for (size_t i = 0; i < a->num_ranges; i++) {
      if (a->ranges[2 * i + 1] == a->final_newline) {
        return false;
      }
    }
    return a->final_newline != a->invalid && a->final_newline != a->end;
  }
  return true;
}

static void set_classes(ink_program_body_t* prog) {
  const ink_alphabet_t* a = &prog->alphabet;
  for (uint32_t c = 0; c < a->num_classes; c++) {
    prog->class_codes[c] = 0;
  }
  for (size_t i = a->num_ranges; i > 0; i--) {
    const uint32_t* r = &a->ranges[2 * (i - 1)];
    uint32_t end = i < a->num_ranges ? r[2] : UINT32_MAX;
    prog->class_codes[r[1]] = r[0];
    for (uint32_t code = r[0]; code < end && code < 0x80; code++) {
      prog->ascii_classes[code] = (uint16_t)r[1];
    }
  }
  if (a->num_classes > 0) {
    prog->class_codes[a->final_newline] = 0x0A;
    prog->class_codes[a->invalid] = 0;
    prog->class_codes[a->end] = 0;
  }
}

static uint64_t hash_bytes(uint64_t h, const void* bytes, size_t n) {
  const uint8_t* p = bytes;
  for (; n >= 8; p += 8, n -= 8) {
    uint64_t w;
    memcpy(&w, p, 8);
    h = (h ^ w) * UINT64_C(0x9E3779B97F4A7C15);
    h ^= h >> 32;
  }
  for (; n > 0; p++, n--) {
    h = (h ^ *p) * UINT64_C(0x100000001B3);
  }
  return h;
}

// The hash of the parts of the program that the automata read.
static uint64_t fingerprint(const ink_program_body_t* prog) {
  uint64_t h = UINT64_C(0xCBF29CE484222325);
  h = hash_bytes(h, &prog->nfa.num_states, sizeof(prog->nfa.num_states));
  h = hash_bytes(h, prog->nfa.states, prog->nfa.num_states * sizeof(ink_nfa_state_t));
  h = hash_bytes(h, &prog->nfa.start, sizeof(prog->nfa.start));
  h = hash_bytes(h, &prog->nfa.search_start, sizeof(prog->nfa.search_start));
  h = hash_bytes(h, &prog->reverse_nfa.num_states, sizeof(prog->reverse_nfa.num_states));
  h = hash_bytes(h, prog->reverse_nfa.states, prog->reverse_nfa.num_states * sizeof(ink_nfa_state_t));
  h = hash_bytes(h, &prog->reverse_nfa.start, sizeof(prog->reverse_nfa.start));
  h = hash_bytes(h, &prog->reverse_nfa.search_start, sizeof(prog->reverse_nfa.search_start));
  h = hash_bytes(h, &prog->alphabet.num_ranges, sizeof(prog->alphabet.num_ranges));
  h = hash_bytes(h, prog->alphabet.ranges, prog->alphabet.num_ranges * 2 * sizeof(uint32_t));
  const ink_alphabet_t* a = &prog->alphabet;
  uint32_t specials[] = {a->num_classes, a->invalid, a->end, a->final_newline};
  h = hash_bytes(h, specials, sizeof(specials));
  h = hash_bytes(h, &prog->num_sets, sizeof(prog->num_sets));
  for (size_t i = 0; i < prog->num_sets; i++) {
    h = hash_bytes(h, &prog->sets[i].num_ranges, sizeof(prog->sets[i].num_ranges));
    h = hash_bytes(h, prog->sets[i].ranges, prog->sets[i].num_ranges * 2 * sizeof(uint32_t));
  }
  h = hash_bytes(h, &prog->num_strs, sizeof(prog->num_strs));
  for (size_t i = 0; i < prog->num_strs; i++) {
    h = hash_bytes(h, &prog->strs[i].len, sizeof(prog->strs[i].len));
    h = hash_bytes(h, ink_str_bytes(prog, i), prog->strs[i].len);
  }
  h = hash_bytes(h, &prog->enc, sizeof(prog->enc));
  h = hash_bytes(h, &prog->search_next, sizeof(prog->search_next));
  h = hash_bytes(h, &prog->prefilter.kind, sizeof(prog->prefilter.kind));
  h = hash_bytes(h, &prog->prefilter.flags, sizeof(prog->prefilter.flags));
  size_t counts[] = {
    prog->num_captures,
    prog->num_repeats,
    prog->num_atomics,
    prog->num_looks,
    prog->num_shortest_matches,
  };
  h = hash_bytes(h, counts, sizeof(counts));
  return h;
}

static bool prefilter_valid(const ink_program_body_t* prog) {
  const ink_prefilter_t* pf = &prog->prefilter;
  const ink_prefilter_flag_t flags = INK_PREFILTER_HEAD | INK_PREFILTER_LINE_HEAD | INK_PREFILTER_NEXT_LINE |
                                     INK_PREFILTER_ONCE | INK_PREFILTER_LOOP_BEFORE_NEEDLE |
                                     INK_PREFILTER_HEAD_BY_UNITS;
  if ((pf->flags & ~flags) != 0) {
    return false;
  }
  bool by_units = (pf->flags & INK_PREFILTER_HEAD_BY_UNITS) != 0;
  if (by_units && ((pf->flags & INK_PREFILTER_HEAD) != 0 || !ink_heads_by_units(prog->enc->scheme))) {
    return false;
  }
  bool loop = (pf->flags & INK_PREFILTER_LOOP_BEFORE_NEEDLE) != 0;
  if (loop && (pf->flags & INK_PREFILTER_HEAD) == 0) {
    return false;
  }
  if (
    (pf->flags & INK_PREFILTER_HEAD) != 0 || by_units
      ? pf->head >= prog->num_strs || prog->strs[pf->head].len != INK_PEEK_SIZE
      : pf->head != 0
  ) {
    return false;
  }
  switch (pf->kind) {
    case INK_PREFILTER_NONE:
    case INK_PREFILTER_BEGIN_STRING:
    case INK_PREFILTER_BEGIN_MATCHING:
      return !loop && pf->str == 0 && pf->offset == 0 && pf->offset2 == 0 && pf->min_distance == 0 &&
             pf->max_distance == 0;
    case INK_PREFILTER_LITERAL:
    case INK_PREFILTER_SETS:
    case INK_PREFILTER_LITERALS:
      break;
    default:
      return false;
  }
  if (pf->str >= prog->num_strs || pf->min_distance > pf->max_distance) {
    return false;
  }
  size_t len = prog->strs[pf->str].len;
  if (pf->kind == INK_PREFILTER_LITERAL) {
    return pf->offset < len && pf->offset2 < len;
  }
  if (pf->offset != 0 || pf->offset2 != 0) {
    return false;
  }
  if (pf->kind == INK_PREFILTER_LITERALS) {
    return ink_teddy_valid(ink_str_bytes(prog, pf->str), len);
  }
  return len > 0 && len % 32 == 0 && len / 32 <= INK_PREFILTER_MAX_SETS;
}

// `entries` is NULL if the table is the static array of the scheme, and may be
// the bytes of the head.
static void set_prefilter_tables(ink_program_body_t* prog, uint8_t* entries) {
  nk_scheme_t s = prog->enc->scheme;
  const ink_prefilter_t* pf = &prog->prefilter;
  if (entries != NULL) {
    const uint8_t* head = (pf->flags & INK_PREFILTER_HEAD) != 0 ? ink_str_bytes(prog, pf->head) : NULL;
    for (size_t b = 0; b < 256; b++) {
      entries[b] = head != NULL && head[b] == 0 ? 0 : prog->heads[b] ? 1 : 2;
    }
    entries[INK_PEEK_SIZE - 1] = head != NULL && head[INK_PEEK_SIZE - 1] == 0 ? 0 : 1;
  }
  prog->prefilter_num_bytes = 0;
  memset(prog->prefilter_bytes, 0, sizeof(prog->prefilter_bytes));
  for (size_t b = 0; b < 256; b++) {
    if (prog->prefilter_table[b] != 0) {
      if (prog->prefilter_num_bytes < 3) {
        prog->prefilter_bytes[prog->prefilter_num_bytes] = (uint8_t)b;
      }
      prog->prefilter_num_bytes++;
    }
  }
  prog->newline_byte = (nk_scheme_info(s)->flags & NK_SCHEME_FLAG_ASCII_COMPATIBLE) != 0 && prog->heads['\n'];
  bool only_head =
    (pf->flags & ~(uint32_t)(INK_PREFILTER_HEAD | INK_PREFILTER_LOOP_BEFORE_NEEDLE | INK_PREFILTER_HEAD_BY_UNITS)) == 0;
  bool needle =
    pf->kind == INK_PREFILTER_LITERAL || pf->kind == INK_PREFILTER_SETS || pf->kind == INK_PREFILTER_LITERALS;
  if ((pf->flags & (INK_PREFILTER_NEXT_LINE | INK_PREFILTER_ONCE)) != 0) {
    prog->search_next = INK_SEARCH_NEXT_SKIP;
  } else if (pf->kind == INK_PREFILTER_NONE && only_head) {
    prog->search_next = INK_SEARCH_NEXT_TABLE;
  } else if (only_head && needle && pf->max_distance == INK_PREFILTER_NO_BOUND) {
    prog->search_next = INK_SEARCH_NEXT_NEEDLE;
  } else {
    prog->search_next = INK_SEARCH_NEXT_PREFILTER;
  }
  if (pf->kind == INK_PREFILTER_SETS) {
    const uint8_t* sets = ink_str_bytes(prog, pf->str);
    size_t n = prog->strs[pf->str].len / 32;
    uint16_t* shift = prog->prefilter_needle.shift;
    uint16_t* back_shift = shift + 256;
    for (size_t b = 0; b < 256; b++) {
      shift[b] = (uint16_t)(n + 1);
      back_shift[b] = (uint16_t)(n + 1);
      for (size_t i = 0; i < n; i++) {
        if ((sets[32 * i + (b >> 3)] >> (b & 7)) & 1) {
          shift[b] = (uint16_t)(n - i);
        }
        size_t j = n - 1 - i;
        if ((sets[32 * j + (b >> 3)] >> (b & 7)) & 1) {
          back_shift[b] = (uint16_t)(j + 1);
        }
      }
    }
  }
  if (pf->kind == INK_PREFILTER_LITERALS) {
    ink_teddy_init(prog->prefilter_needle.teddy, ink_str_bytes(prog, pf->str), prog->strs[pf->str].len);
  }
}

// A memo location is in at most one instruction.
static bool program_valid(const ink_program_body_t* prog, uint64_t* starts, uint64_t* memos) {
  // A label and a memo location are in 24 bits.
  if (prog->num_insns == 0 || prog->num_insns > (size_t)INK_SLOT_A_MAX + 1 || prog->num_memo_locations > INK_NO_MEMO) {
    return false;
  }
  for (size_t pc = 0; pc < prog->num_insns; pc += insn_infos[ink_insn_op(&prog->insns[pc])].units) {
    uint32_t op = ink_insn_op(&prog->insns[pc]);
    if (op >= INK_OP_COUNT || insn_infos[op].units > prog->num_insns - pc) {
      return false;
    }
    bit_set(starts, pc);
  }
  for (size_t pc = 0; pc < prog->num_insns; pc += insn_infos[ink_insn_op(&prog->insns[pc])].units) {
    const ink_insn_t* insn = &prog->insns[pc];
    uint32_t op = ink_insn_op(insn);
    const insn_info_t* info = &insn_infos[op];
    uint32_t operands[3];
    for (size_t i = 0; i < info->num_operands; i++) {
      operands[i] = ink_insn_operand(insn, i);
      if (!operand_valid(prog, starts, info->kinds[i], operands[i])) {
        return false;
      }
      if (info->kinds[i] == INK_OPERAND_MEMO && operands[i] != INK_NO_MEMO) {
        if (bit_get(memos, operands[i])) {
          return false;
        }
        bit_set(memos, operands[i]);
      }
    }
    // The bits of the units that are not of the operands are 0.
    ink_insn_t units[2];
    ink_insn_encode(op, operands, units);
    if (memcmp(units, insn, info->units * sizeof(ink_insn_t)) != 0) {
      return false;
    }
    if (op == INK_OP_STR && prog->strs[operands[0]].len == 0) {
      return false;
    }
    if (op == INK_OP_STR_BACK && prog->strs[operands[0]].len == 0) {
      return false;
    }
    if (op == INK_OP_STR_FOLD && prog->fold_strs[operands[0]].len == 0) {
      return false;
    }
    if (op == INK_OP_STR_FOLD_BACK && prog->fold_strs[operands[0]].len == 0) {
      return false;
    }
    if (falls_through(op) && pc + info->units >= prog->num_insns) {
      return false;
    }
    // A repetition moves to its body, the second unit after it.
    if ((op == INK_OP_REPEAT_GREEDY || op == INK_OP_REPEAT_LAZY) && !label_valid(prog, starts, (uint32_t)pc + 2)) {
      return false;
    }
  }
  for (size_t i = 0; i < prog->num_sets; i++) {
    if (!set_valid(&prog->sets[i])) {
      return false;
    }
  }
  for (size_t i = 0; i < prog->num_group_lists; i++) {
    const ink_groups_t* groups = &prog->group_lists[i];
    if (groups->len == 0) {
      return false;
    }
    for (size_t j = 0; j < groups->len; j++) {
      if (groups->nums[j] == 0 || groups->nums[j] > prog->num_captures) {
        return false;
      }
    }
  }
  for (size_t i = 0; i < prog->num_repeats; i++) {
    const ink_repeat_t* rep = &prog->repeats[i];
    if (
      rep->min > rep->max || (rep->max != INK_REPEAT_INFINITE && rep->max > UINT32_MAX) ||
      !label_valid(prog, starts, rep->exit)
    ) {
      return false;
    }
  }
  return true;
}

// Also sets the keys and the strides; the keys of the locations with groups
// come after those in the bits. The labels are not checked if `starts` is NULL.
static bool memo_locations_valid(ink_program_body_t* prog, const uint64_t* starts) {
  // The keys of the countdown saturate at `SIZE_MAX`.
  size_t keys = 0;
  size_t bits_keys = 0;
  size_t countdown_keys = 0;
  for (size_t m = 0; m < prog->num_memo_locations; m++) {
    const ink_memo_location_t* loc = &prog->memo_locations[m];
    if (loc->look_end != INK_NO_MEMO) {
      if (starts != NULL && !label_valid(prog, starts, loc->look_end)) {
        return false;
      }
      uint32_t end_op = ink_insn_op(&prog->insns[loc->look_end]);
      if (end_op != INK_OP_LOOK_END && end_op != INK_OP_NEG_LOOK_END) {
        return false;
      }
    }
    if (
      loc->look_captures > 1 || (loc->look_captures && (loc->look_end == INK_NO_MEMO ||
                                                        ink_insn_op(&prog->insns[loc->look_end]) != INK_OP_LOOK_END))
    ) {
      return false;
    }
    if (loc->dep_begin > prog->num_memo_deps || loc->num_deps > prog->num_memo_deps - loc->dep_begin) {
      return false;
    }
    // The order of the strides: the dependencies on the number of the
    // iterations and the bits, then the one on emptiness, then the value.
    size_t stride = 1;
    size_t empty = 0;
    // The largest value: below the atomic groups, at the location, at the end
    // of the lookaround; or the most iterations left.
    size_t largest = 1 + (loc->look_end != INK_NO_MEMO);
    uint32_t groups = 0;
    uint32_t atomics = 0;
    const ink_memo_dep_t* remaining = NULL;
    for (size_t i = loc->dep_begin; i < loc->dep_begin + loc->num_deps; i++) {
      const ink_memo_dep_t* dep = &prog->memo_deps[i];
      prog->memo_strides[i] = 0;
      if (dep->kind == INK_MEMO_DEP_ATOMIC) {
        if (dep->index >= prog->num_atomics) {
          return false;
        }
        largest++;
        atomics++;
        continue;
      }
      if (dep->kind == INK_MEMO_DEP_GROUP || dep->kind == INK_MEMO_DEP_GROUP_ENTERED) {
        if (dep->index > prog->num_captures || groups == INK_MEMO_MAX_GROUPS) {
          return false;
        }
        groups++;
        continue;
      }
      if (dep->kind == INK_MEMO_DEP_NEAREST_END) {
        if (dep->index >= prog->num_shortest_matches || groups == INK_MEMO_MAX_GROUPS) {
          return false;
        }
        groups++;
        continue;
      }
      if (dep->kind == INK_MEMO_DEP_GROUP_EMPTY || dep->kind == INK_MEMO_DEP_GROUP_SET) {
        if (dep->index > prog->num_captures || dep->radix != 2 || stride > INK_MEMO_MAX_KEYS / 2) {
          return false;
        }
        prog->memo_strides[i] = stride;
        stride *= 2;
        continue;
      }
      if (dep->index >= prog->num_repeats) {
        return false;
      }
      const ink_repeat_t* rep = &prog->repeats[dep->index];
      switch (dep->kind) {
        case INK_MEMO_DEP_COUNT:
          if (dep->radix == 0 || stride > INK_MEMO_MAX_KEYS / dep->radix) {
            return false;
          }
          prog->memo_strides[i] = stride;
          stride *= dep->radix;
          break;
        case INK_MEMO_DEP_EMPTY:
        case INK_MEMO_DEP_EMPTY_SKIP:
          if (!rep->checks_empty) {
            return false;
          }
          empty += dep->kind == INK_MEMO_DEP_EMPTY;
          break;
        case INK_MEMO_DEP_REMAINING:
          if (
            remaining != NULL || rep->max == INK_REPEAT_INFINITE || rep->max <= rep->min ||
            (dep->radix != 1 && dep->radix != (size_t)rep->min + 1)
          ) {
            return false;
          }
          remaining = dep;
          break;
        default:
          return false;
      }
    }
    if (remaining != NULL) {
      if (loc->look_end != INK_NO_MEMO || atomics > 0 || groups > 0) {
        return false;
      }
      const ink_repeat_t* rep = &prog->repeats[remaining->index];
      largest = (size_t)(rep->max - rep->min);
    }
    uint32_t bits = 0;
    while ((largest >> bits) != 0) {
      bits++;
    }
    prog->memo_value_bits[m] = bits;
    prog->memo_location_groups[m] = groups;
    if (remaining != NULL && remaining->radix - 1 > INK_MEMO_MAX_KEYS - bits) {
      return false;
    }
    size_t words = remaining != NULL ? (size_t)(remaining->radix - 1) + bits : bits;
    for (size_t i = loc->dep_begin; i < loc->dep_begin + loc->num_deps; i++) {
      if (prog->memo_deps[i].kind == INK_MEMO_DEP_EMPTY) {
        prog->memo_strides[i] = stride;
      }
    }
    // `empty` is at most the dependencies of the program, below `SIZE_MAX`.
    if (stride > INK_MEMO_MAX_KEYS / (empty + 1) || stride * (empty + 1) > INK_MEMO_MAX_KEYS / words) {
      return false;
    }
    // For the countdown, the iterations left count as many as the upper bound.
    size_t counted = remaining != NULL ? (size_t)prog->repeats[remaining->index].max : words;
    size_t location_keys = stride * (empty + 1);
    location_keys = location_keys > SIZE_MAX / counted ? SIZE_MAX : location_keys * counted;
    countdown_keys = location_keys > SIZE_MAX - countdown_keys ? SIZE_MAX : countdown_keys + location_keys;
    stride *= (empty + 1) * words;
    if (stride > INK_MEMO_MAX_KEYS - keys) {
      return false;
    }
    // Shifted by the keys in the bits after the loop.
    prog->memo_bases[m] = groups == 0 ? bits_keys : keys - bits_keys;
    keys += stride;
    if (groups == 0) {
      bits_keys += stride;
    }
  }
  for (size_t m = 0; m < prog->num_memo_locations; m++) {
    if (prog->memo_location_groups[m] != 0) {
      prog->memo_bases[m] += bits_keys;
    }
    bool plain = prog->memo_locations[m].num_deps == 0 && prog->memo_value_bits[m] == 1;
    prog->memo_plain_keys[m] = plain ? prog->memo_bases[m] : SIZE_MAX;
  }
  prog->memo_keys = bits_keys;
  prog->memo_all_keys = keys;
  prog->memo_countdown_keys = countdown_keys;
  return true;
}

static bool no_backtrack_valid(const ink_program_body_t* prog) {
  return !prog->no_backtrack || prog->nfa.num_states > 0;
}

static bool options_valid(const nk_match_options_t* options) {
  switch (options->memo_table) {
    case NK_MEMO_TABLE_STRATEGY_AUTO:
    case NK_MEMO_TABLE_STRATEGY_KEEP_ALL:
    case NK_MEMO_TABLE_STRATEGY_EVICT:
    case NK_MEMO_TABLE_STRATEGY_NONE:
      return true;
  }
  return false;
}

// ============================================================================
//
// Making a program
//
// ============================================================================

#ifdef NARAKU_ASSERTIONS
#define VERIFY_COMPILED true
#else
#define VERIFY_COMPILED false
#endif

static bool reserve(size_t* offset, size_t count, size_t size, size_t align, size_t* at) {
  size_t begin = (*offset + align - 1) / align * align;
  if (begin < *offset || (size != 0 && count > (SIZE_MAX - begin) / size)) {
    return false;
  }
  *at = begin;
  *offset = begin + count * size;
  return true;
}

// The arrays of a program are in its block from the widest alignment to the
// narrowest, so that none is padded.
#define ALIGN 8
#define ALIGN_32 4

// A program of another scheme has these in its block.
typedef struct {
  bool heads[256];
  uint8_t entries[INK_PEEK_SIZE];
} scheme_bytes_t;

#define R4(f, b) f(b), f((b) + 1), f((b) + 2), f((b) + 3)
#define R16(f, b) R4(f, b), R4(f, (b) + 4), R4(f, (b) + 8), R4(f, (b) + 12)
#define R64(f, b) R16(f, b), R16(f, (b) + 16), R16(f, (b) + 32), R16(f, (b) + 48)
#define R256(f) R64(f, 0), R64(f, 64), R64(f, 128), R64(f, 192)
#define ALL_HEAD(b) true
#define UTF_8_HEAD(b) (((b) & 0xC0) != 0x80)
#define NO_HEAD(b) false
#define ALL_ENTRY(b) 1
#define UTF_8_ENTRY(b) (UTF_8_HEAD(b) ? 1 : 2)
#define NO_ENTRY(b) 2

static const scheme_bytes_t scheme_bytes[] = {
  {{R256(ALL_HEAD)}, {R256(ALL_ENTRY), 1}},
  {{R256(UTF_8_HEAD)}, {R256(UTF_8_ENTRY), 1}},
  {{R256(NO_HEAD)}, {R256(NO_ENTRY), 1}},
};

#undef R256
#undef ALL_HEAD
#undef UTF_8_HEAD
#undef NO_HEAD
#undef ALL_ENTRY
#undef UTF_8_ENTRY
#undef NO_ENTRY

// Those of the schemes whose heads are of `scheme_bytes`, which `scheme_bytes_of` would find.
static const scheme_bytes_t* shared_scheme_bytes(nk_scheme_t s) {
  switch (s) {
    case NK_SCHEME_SINGLE_BYTE:
    case NK_SCHEME_US_ASCII:
      return &scheme_bytes[0];
    case NK_SCHEME_UTF_8:
    case NK_SCHEME_WTF_8:
      return &scheme_bytes[1];
    case NK_SCHEME_UTF_16LE:
    case NK_SCHEME_UTF_16BE:
    case NK_SCHEME_WTF_16LE:
    case NK_SCHEME_WTF_16BE:
    case NK_SCHEME_UTF_32LE:
    case NK_SCHEME_UTF_32BE:
      return &scheme_bytes[2];
    default:
      return NULL;
  }
}

static const scheme_bytes_t* scheme_bytes_of(const bool* heads) {
  for (size_t i = 0; i < sizeof(scheme_bytes) / sizeof(scheme_bytes[0]); i++) {
    if (memcmp(scheme_bytes[i].heads, heads, 256) == 0) {
      return &scheme_bytes[i];
    }
  }
  return NULL;
}

#define LOWER(c) ((c) >= 'A' && (c) <= 'Z' ? (c) + 0x20 : (c))
#define TURKIC(c) ((c) == 'I' ? 0x131 : LOWER(c))

static const uint32_t shared_ascii_folds[][0x80] = {
  {R64(LOWER, 0), R64(LOWER, 64)},
  {R64(TURKIC, 0), R64(TURKIC, 64)},
};

#undef R4
#undef R16
#undef R64
#undef LOWER
#undef TURKIC

static void ascii_folds_of(const nk_encoding_t* enc, const ink_fold_t* fold, uint32_t* out) {
  for (uint32_t c = 0; c < 0x80; c++) {
    uint32_t folded[NK_MAX_FOLD_LEN];
    size_t n = nk_encoding_fold(enc, fold->mode, fold->case_fold, c, folded);
    out[c] = n == 1 ? folded[0] : INK_FOLD_MULTI;
  }
}

static const uint32_t* shared_ascii_folds_of(const uint32_t* folds) {
  for (size_t i = 0; i < sizeof(shared_ascii_folds) / sizeof(shared_ascii_folds[0]); i++) {
    if (memcmp(shared_ascii_folds[i], folds, sizeof(shared_ascii_folds[i])) == 0) {
      return shared_ascii_folds[i];
    }
  }
  return NULL;
}

static const uint32_t all_codes[] = {0, UINT32_MAX};

static bool all_codes_set(const ink_code_set_t* set) {
  return set->num_ranges == 1 && set->ranges[0] == 0 && set->ranges[1] == UINT32_MAX;
}

static bool str_read_apart_from_head(const ink_program_desc_t* desc, uint32_t str) {
  for (size_t pc = 0; pc < desc->num_insns;) {
    const ink_insn_t* insn = &desc->insns[pc];
    uint32_t op = ink_insn_op(insn);
    if (op >= INK_OP_COUNT || insn_infos[op].units > desc->num_insns - pc) {
      return true;
    }
    const insn_info_t* info = &insn_infos[op];
    for (size_t i = 0; i < info->num_operands; i++) {
      if (
        (info->kinds[i] == INK_OPERAND_STR || info->kinds[i] == INK_OPERAND_PEEK) && ink_insn_operand(insn, i) == str
      ) {
        return true;
      }
    }
    pc += info->units;
  }
  const ink_nfa_t* nfas[] = {&desc->nfa, &desc->reverse_nfa};
  for (size_t k = 0; k < 2; k++) {
    for (size_t i = 0; i < nfas[k]->num_states; i++) {
      if (nfas[k]->states[i].op == INK_NFA_PEEK && nfas[k]->states[i].arg == str) {
        return true;
      }
    }
  }
  ink_prefilter_kind_t kind = desc->prefilter.kind;
  return (kind == INK_PREFILTER_LITERAL || kind == INK_PREFILTER_SETS || kind == INK_PREFILTER_LITERALS) &&
         desc->prefilter.str == str;
}

static void set_ascii_bitmap(ink_code_set_t* set) {
  memset(set->ascii, 0, sizeof(set->ascii));
  for (size_t i = 0; i < set->num_ranges; i++) {
    uint32_t first = set->ranges[2 * i];
    uint32_t last = set->ranges[2 * i + 1];
    for (uint32_t c = first; c <= last && c < 0x80; c++) {
      set->ascii[c >> 5] |= UINT32_C(1) << (c & 31);
    }
  }
}

// The program of the automata of the absence operators shares the sets and the
// strings of `prog`, and its instructions FAIL.
static nk_error_t body_new(const nk_encoding_t* enc, const ink_program_desc_t* desc, ink_program_body_t** out);

static void body_free(ink_program_body_t* body) {
  if (body != NULL) {
    body_free(body->absences_data);
    NARAKU_XFREE_SIZED(body, body->size);
  }
}

static size_t body_size(const ink_program_body_t* body) {
  return body->size + (body->absences_data != NULL ? body_size(body->absences_data) : 0);
}

static nk_error_t
new_absences_data(const nk_encoding_t* enc, const ink_program_desc_t* desc, ink_program_body_t* prog) {
  bool any = false;
  for (size_t i = 0; i < prog->num_shortest_matches; i++) {
    any = any || (prog->absences[i].flags & INK_ABSENCE_DFA) != 0;
    if ((prog->absences[i].flags & ~(uint32_t)(INK_ABSENCE_BACKWARD | INK_ABSENCE_DFA | INK_ABSENCE_REUSABLE)) != 0) {
      return NK_ERR_INVALID_PROGRAM;
    }
  }
  if (!any) {
    return desc->absences_alphabet.num_classes == 0 ? NK_SUCCESS : NK_ERR_INVALID_PROGRAM;
  }
  const ink_insn_t fail = {.words = {INK_OP_FAIL, 0}};
  ink_program_desc_t automata = {
    .insns = &fail,
    .num_insns = 1,
    .strs = desc->strs,
    .num_strs = desc->num_strs,
    .sets = desc->sets,
    .num_sets = desc->num_sets,
    .num_captures = desc->num_captures,
    .nfa = desc->absences_nfa,
    .reverse_nfa = desc->absences_reverse_nfa,
    .alphabet = desc->absences_alphabet,
    .compiled = desc->compiled,
  };
  automata.nfa.start = 0;
  automata.nfa.search_start = 0;
  automata.reverse_nfa.start = 0;
  automata.reverse_nfa.search_start = 0;
  ink_program_body_t* sub;
  nk_error_t err = body_new(enc, &automata, &sub);
  if (err != NK_SUCCESS) {
    return err;
  }
  for (size_t i = 0; i < prog->num_shortest_matches; i++) {
    const ink_absence_t* a = &prog->absences[i];
    bool backward = (a->flags & INK_ABSENCE_BACKWARD) != 0;
    if (
      (a->flags & INK_ABSENCE_DFA) != 0 &&
      (sub->alphabet.num_classes == 0 || a->search >= (backward ? sub->reverse_nfa : sub->nfa).num_states ||
       a->start >= (backward ? sub->nfa : sub->reverse_nfa).num_states)
    ) {
      body_free(sub);
      return NK_ERR_INVALID_PROGRAM;
    }
  }
  prog->absences_data = sub;
  return NK_SUCCESS;
}

static nk_error_t body_new(const nk_encoding_t* enc, const ink_program_desc_t* desc, ink_program_body_t** out) {
  *out = NULL;
  size_t size =
    offsetof(ink_program_body_t, ascii_classes) + (desc->alphabet.num_classes > 0 ? 0x80 * sizeof(uint16_t) : 0);
  size_t insns_at, strs_at, fold_strs_at, folds_at, sets_at, group_lists_at, repeats_at, bytes_at, codes_at, nums_at,
    ranges_at, memo_locations_at, memo_deps_at, memo_bases_at, memo_value_bits_at, memo_location_groups_at,
    memo_plain_keys_at, memo_strides_at, nfa_at, reverse_nfa_at, alphabet_at, class_codes_at, absences_at,
    prefilter_shift_at, prefilter_teddy_at, heads_at, prefilter_table_at, ascii_folds_at;
  size_t total_bytes = 0;
  size_t total_codes = 0;
  size_t total_nums = 0;
  size_t total_ranges = 0;
  size_t head_offset = 0;
  for (size_t i = 0; i < desc->num_strs; i++) {
    if (desc->strs[i].len > SIZE_MAX - total_bytes) {
      return NK_ERR_INVALID_PROGRAM;
    }
    if (i == desc->prefilter.head) {
      head_offset = total_bytes;
    }
    total_bytes += desc->strs[i].len;
  }
  // The strings are by their 32-bit offsets.
  if (total_bytes > UINT32_MAX) {
    return NK_ERR_INVALID_PROGRAM;
  }
  for (size_t i = 0; i < desc->num_fold_strs; i++) {
    if (desc->fold_strs[i].len > SIZE_MAX - total_codes) {
      return NK_ERR_INVALID_PROGRAM;
    }
    total_codes += desc->fold_strs[i].len;
  }
  for (size_t i = 0; i < desc->num_group_lists; i++) {
    if (desc->group_lists[i].len > SIZE_MAX - total_nums) {
      return NK_ERR_INVALID_PROGRAM;
    }
    total_nums += desc->group_lists[i].len;
  }
  for (size_t i = 0; i < desc->num_sets; i++) {
    if (desc->sets[i].num_ranges > SIZE_MAX / 2 - total_ranges) {
      return NK_ERR_INVALID_PROGRAM;
    }
    total_ranges += all_codes_set(&desc->sets[i]) ? 0 : desc->sets[i].num_ranges;
  }
  bool heads[256];
  const scheme_bytes_t* scheme = shared_scheme_bytes(enc->scheme);
  if (scheme == NULL) {
    ink_scheme_heads(enc->scheme, heads);
    scheme = scheme_bytes_of(heads);
  }
  size_t own_folds = 0;
  for (size_t i = 0; i < desc->num_folds; i++) {
    const ink_fold_t* fold = &desc->folds[i];
    if ((uint32_t)fold->mode > NK_CHARSET_CONSISTENT || !nk_case_fold_valid(fold->case_fold)) {
      return NK_ERR_INVALID_PROGRAM;
    }
    uint32_t folds[0x80];
    ascii_folds_of(enc, fold, folds);
    own_folds += shared_ascii_folds_of(folds) == NULL;
  }
  bool has_head = (desc->prefilter.flags & INK_PREFILTER_HEAD) != 0;
  bool own_entries = scheme == NULL || has_head;
  // The table of the prefilter takes the place of a head that nothing else reads.
  bool entries_in_head = has_head && desc->prefilter.head < desc->num_strs &&
                         desc->strs[desc->prefilter.head].len == INK_PEEK_SIZE &&
                         !str_read_apart_from_head(desc, desc->prefilter.head);
  if (
    !reserve(&size, desc->num_fold_strs, sizeof(ink_codes_t), ALIGN, &fold_strs_at) ||
    !reserve(&size, desc->num_folds, sizeof(ink_fold_t), ALIGN, &folds_at) ||
    !reserve(&size, desc->num_sets, sizeof(ink_code_set_t), ALIGN, &sets_at) ||
    !reserve(&size, desc->num_group_lists, sizeof(ink_groups_t), ALIGN, &group_lists_at) ||
    !reserve(&size, desc->num_repeats, sizeof(ink_repeat_t), ALIGN, &repeats_at) ||
    !reserve(&size, desc->num_memo_locations, sizeof(size_t), ALIGN, &memo_bases_at) ||
    !reserve(&size, desc->num_memo_locations, sizeof(size_t), ALIGN, &memo_plain_keys_at) ||
    !reserve(&size, desc->num_memo_deps, sizeof(size_t), ALIGN, &memo_strides_at) ||
    desc->num_insns > SIZE_MAX - NUM_BOTTOM_INSNS ||
    !reserve(&size, desc->num_insns + NUM_BOTTOM_INSNS, sizeof(ink_insn_t), ALIGN_32, &insns_at) ||
    !reserve(&size, desc->num_strs, sizeof(ink_str_t), ALIGN_32, &strs_at) ||
    !reserve(&size, 0x80 * own_folds, sizeof(uint32_t), ALIGN_32, &ascii_folds_at) ||
    !reserve(&size, desc->num_memo_locations, sizeof(ink_memo_location_t), ALIGN_32, &memo_locations_at) ||
    !reserve(&size, desc->num_memo_deps, sizeof(ink_memo_dep_t), ALIGN_32, &memo_deps_at) ||
    !reserve(&size, desc->num_memo_locations, sizeof(uint32_t), ALIGN_32, &memo_value_bits_at) ||
    !reserve(&size, desc->num_memo_locations, sizeof(uint32_t), ALIGN_32, &memo_location_groups_at) ||
    !reserve(&size, desc->num_shortest_matches, sizeof(ink_absence_t), ALIGN_32, &absences_at) ||
    !reserve(
      &size,
      desc->prefilter.kind == INK_PREFILTER_SETS ? 2 * 256 : 0,
      sizeof(uint16_t),
      ALIGN_32,
      &prefilter_shift_at
    ) ||
    !reserve(
      &size,
      desc->prefilter.kind == INK_PREFILTER_LITERALS,
      sizeof(ink_teddy_t),
      ALIGN_32,
      &prefilter_teddy_at
    ) ||
    !reserve(&size, desc->nfa.num_states, sizeof(ink_nfa_state_t), ALIGN_32, &nfa_at) ||
    !reserve(&size, desc->reverse_nfa.num_states, sizeof(ink_nfa_state_t), ALIGN_32, &reverse_nfa_at) ||
    desc->alphabet.num_ranges > SIZE_MAX / 2 ||
    !reserve(&size, 2 * desc->alphabet.num_ranges, sizeof(uint32_t), ALIGN_32, &alphabet_at) ||
    !reserve(&size, desc->alphabet.num_classes, sizeof(uint32_t), ALIGN_32, &class_codes_at) ||
    !reserve(&size, total_codes, sizeof(uint32_t), ALIGN_32, &codes_at) ||
    !reserve(&size, total_nums, sizeof(uint32_t), ALIGN_32, &nums_at) ||
    !reserve(&size, 2 * total_ranges, sizeof(uint32_t), ALIGN_32, &ranges_at) ||
    !reserve(&size, total_bytes, 1, 1, &bytes_at) || !reserve(&size, scheme == NULL ? 256 : 0, 1, 1, &heads_at) ||
    !reserve(&size, own_entries && !entries_in_head ? INK_PEEK_SIZE : 0, 1, 1, &prefilter_table_at)
  ) {
    return NK_ERR_INVALID_PROGRAM;
  }
  if (entries_in_head) {
    prefilter_table_at = bytes_at + head_offset;
  }

  uint8_t* block = NARAKU_XMALLOC(size);
  if (block == NULL) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  ink_program_body_t* prog = (ink_program_body_t*)(void*)block;
  prog->enc = enc;
  prog->insns = (ink_insn_t*)(void*)(block + insns_at);
  prog->num_insns = desc->num_insns;
  prog->strs = (ink_str_t*)(void*)(block + strs_at);
  prog->str_bytes = block + bytes_at;
  prog->num_strs = desc->num_strs;
  prog->fold_strs = (ink_codes_t*)(void*)(block + fold_strs_at);
  prog->num_fold_strs = desc->num_fold_strs;
  prog->folds = (ink_fold_t*)(void*)(block + folds_at);
  prog->num_folds = desc->num_folds;
  prog->sets = (ink_code_set_t*)(void*)(block + sets_at);
  prog->num_sets = desc->num_sets;
  prog->group_lists = (ink_groups_t*)(void*)(block + group_lists_at);
  prog->num_group_lists = desc->num_group_lists;
  prog->repeats = (ink_repeat_t*)(void*)(block + repeats_at);
  prog->num_repeats = desc->num_repeats;
  prog->num_atomics = desc->num_atomics;
  prog->num_looks = desc->num_looks;
  prog->num_shortest_matches = desc->num_shortest_matches;
  prog->num_captures = desc->num_captures;
  prog->memo_locations = (ink_memo_location_t*)(void*)(block + memo_locations_at);
  prog->num_memo_locations = desc->num_memo_locations;
  prog->memo_deps = (ink_memo_dep_t*)(void*)(block + memo_deps_at);
  prog->num_memo_deps = desc->num_memo_deps;
  prog->memo_linear = desc->memo_linear;
  prog->no_backtrack = desc->no_backtrack;
  prog->memo_backward = desc->memo_backward;
  prog->prefilter = desc->prefilter;
  prog->prefilter_needle.shift = NULL;
  if (desc->prefilter.kind == INK_PREFILTER_SETS) {
    prog->prefilter_needle.shift = (uint16_t*)(void*)(block + prefilter_shift_at);
  } else if (desc->prefilter.kind == INK_PREFILTER_LITERALS) {
    prog->prefilter_needle.teddy = (ink_teddy_t*)(void*)(block + prefilter_teddy_at);
  }
  if (scheme == NULL) {
    memcpy(block + heads_at, heads, sizeof(heads));
    prog->heads = (const bool*)(void*)(block + heads_at);
  } else {
    prog->heads = scheme->heads;
  }
  prog->prefilter_table = own_entries ? block + prefilter_table_at : scheme->entries;
  prog->memo_bases = (size_t*)(void*)(block + memo_bases_at);
  prog->memo_value_bits = (uint32_t*)(void*)(block + memo_value_bits_at);
  prog->memo_location_groups = (uint32_t*)(void*)(block + memo_location_groups_at);
  prog->memo_plain_keys = (size_t*)(void*)(block + memo_plain_keys_at);
  prog->memo_strides = (size_t*)(void*)(block + memo_strides_at);
  prog->absences = (ink_absence_t*)(void*)(block + absences_at);
  prog->absences_data = NULL;
  prog->fast_compile = desc->fast_compile;
  prog->memo_keys = 0;
  prog->memo_all_keys = 0;
  prog->memo_countdown_keys = 0;
  prog->size = size;

  if (desc->num_insns > 0) {
    memcpy(prog->insns, desc->insns, desc->num_insns * sizeof(ink_insn_t));
  }
  ink_insn_t* bottom = prog->insns + desc->num_insns;
  memset(bottom, 0, NUM_BOTTOM_INSNS * sizeof(ink_insn_t));
  bottom[0].words[0] = INK_OP_SEARCH_NEXT;
  bottom[1].words[0] = INK_OP_NO_MATCH;
  bottom[2].words[0] = INK_OP_RUN_BACK;
  uint8_t* bytes = block + bytes_at;
  size_t offset = 0;
  for (size_t i = 0; i < desc->num_strs; i++) {
    size_t len = desc->strs[i].len;
    if (len > 0) {
      memcpy(bytes + offset, desc->strs[i].bytes, len);
    }
    prog->strs[i].offset = (uint32_t)offset;
    prog->strs[i].len = (uint32_t)len;
    offset += len;
  }
  uint32_t* codes = (uint32_t*)(void*)(block + codes_at);
  for (size_t i = 0; i < desc->num_fold_strs; i++) {
    size_t len = desc->fold_strs[i].len;
    if (len > 0) {
      memcpy(codes, desc->fold_strs[i].codes, len * sizeof(uint32_t));
    }
    prog->fold_strs[i].codes = codes;
    prog->fold_strs[i].len = len;
    codes += len;
  }
  uint32_t* nums = (uint32_t*)(void*)(block + nums_at);
  for (size_t i = 0; i < desc->num_group_lists; i++) {
    size_t len = desc->group_lists[i].len;
    if (len > 0) {
      memcpy(nums, desc->group_lists[i].nums, len * sizeof(uint32_t));
    }
    prog->group_lists[i].nums = nums;
    prog->group_lists[i].len = len;
    nums += len;
  }
  uint32_t* own_ascii_folds = (uint32_t*)(void*)(block + ascii_folds_at);
  for (size_t i = 0; i < desc->num_folds; i++) {
    ink_fold_t* fold = &prog->folds[i];
    fold->mode = desc->folds[i].mode;
    fold->case_fold = desc->folds[i].case_fold;
    uint32_t folds[0x80];
    ascii_folds_of(enc, fold, folds);
    fold->ascii = shared_ascii_folds_of(folds);
    if (fold->ascii == NULL) {
      memcpy(own_ascii_folds, folds, sizeof(folds));
      fold->ascii = own_ascii_folds;
      own_ascii_folds += 0x80;
    }
  }
  uint32_t* ranges = (uint32_t*)(void*)(block + ranges_at);
  for (size_t i = 0; i < desc->num_sets; i++) {
    size_t n = desc->sets[i].num_ranges;
    prog->sets[i].num_ranges = n;
    if (all_codes_set(&desc->sets[i])) {
      prog->sets[i].ranges = all_codes;
      continue;
    }
    if (n > 0) {
      memcpy(ranges, desc->sets[i].ranges, 2 * n * sizeof(uint32_t));
    }
    prog->sets[i].ranges = ranges;
    ranges += 2 * n;
  }
  if (desc->num_repeats > 0) {
    memcpy(prog->repeats, desc->repeats, desc->num_repeats * sizeof(ink_repeat_t));
  }
  if (desc->num_memo_locations > 0) {
    memcpy(prog->memo_locations, desc->memo_locations, desc->num_memo_locations * sizeof(ink_memo_location_t));
  }
  if (desc->num_memo_deps > 0) {
    memcpy(prog->memo_deps, desc->memo_deps, desc->num_memo_deps * sizeof(ink_memo_dep_t));
  }
  for (size_t i = 0; i < desc->num_shortest_matches; i++) {
    prog->absences[i] = desc->absences != NULL ? desc->absences[i] : (ink_absence_t){.flags = 0};
  }
  ink_nfa_state_t* nfa_states = (ink_nfa_state_t*)(void*)(block + nfa_at);
  ink_nfa_state_t* reverse_nfa_states = (ink_nfa_state_t*)(void*)(block + reverse_nfa_at);
  if (desc->nfa.num_states > 0) {
    memcpy(nfa_states, desc->nfa.states, desc->nfa.num_states * sizeof(ink_nfa_state_t));
  }
  if (desc->reverse_nfa.num_states > 0) {
    memcpy(reverse_nfa_states, desc->reverse_nfa.states, desc->reverse_nfa.num_states * sizeof(ink_nfa_state_t));
  }
  prog->nfa = desc->nfa;
  prog->nfa.states = nfa_states;
  prog->reverse_nfa = desc->reverse_nfa;
  prog->reverse_nfa.states = reverse_nfa_states;
  uint32_t* alphabet_ranges = (uint32_t*)(void*)(block + alphabet_at);
  if (desc->alphabet.num_ranges > 0) {
    memcpy(alphabet_ranges, desc->alphabet.ranges, 2 * desc->alphabet.num_ranges * sizeof(uint32_t));
  }
  prog->alphabet = desc->alphabet;
  prog->alphabet.ranges = alphabet_ranges;
  prog->class_codes = (uint32_t*)(void*)(block + class_codes_at);

  bool valid;
  if (!desc->compiled || VERIFY_COMPILED) {
    size_t starts_words = desc->num_insns / 64 + 1;
    size_t bits_size = (starts_words + desc->num_memo_locations / 64 + 1) * sizeof(uint64_t);
    uint64_t* bits = NARAKU_XMALLOC(bits_size);
    if (bits == NULL) {
      NARAKU_XFREE_SIZED(prog, size);
      return NK_ERR_MEMORY_ALLOCATION_FAILED;
    }
    memset(bits, 0, bits_size);
    valid = program_valid(prog, bits, bits + starts_words) && memo_locations_valid(prog, bits) &&
            prefilter_valid(prog) && nfa_valid(prog, &prog->nfa) && nfa_valid(prog, &prog->reverse_nfa) &&
            alphabet_valid(prog) && no_backtrack_valid(prog);
    NARAKU_XFREE_SIZED(bits, bits_size);
    INK_ASSERT(valid || !desc->compiled);
  } else {
    valid = memo_locations_valid(prog, NULL);
  }
  if (!valid) {
    NARAKU_XFREE_SIZED(prog, size);
    return NK_ERR_INVALID_PROGRAM;
  }
  nk_error_t err = new_absences_data(enc, desc, prog);
  if (err != NK_SUCCESS) {
    NARAKU_XFREE_SIZED(prog, size);
    return err;
  }
  if (prog->fast_compile) {
    prog->memo_countdown_keys = desc->num_places;
  }
  set_prefilter_tables(prog, own_entries ? block + prefilter_table_at : NULL);
  set_classes(prog);
  for (size_t i = 0; i < prog->num_sets; i++) {
    set_ascii_bitmap(&prog->sets[i]);
  }
  prog->fingerprint = fingerprint(prog);
  prog->nfa_saves = false;
  for (size_t i = 0; i < prog->nfa.num_states; i++) {
    prog->nfa_saves = prog->nfa_saves || prog->nfa.states[i].op == INK_NFA_SAVE;
  }
  // Not by the DFA: a search tried once or once a line, a search in a scheme
  // not read backward, and a matching that records groups, which the virtual
  // machine would find again.
  bool dfa = prog->alphabet.num_classes > 0;
  bool backward =
    prog->reverse_nfa.num_states > 0 && (nk_scheme_info(enc->scheme)->flags & NK_SCHEME_FLAG_SELF_SYNC) != 0;
  prog->auto_dfa_search = dfa && backward && prog->search_next != INK_SEARCH_NEXT_SKIP;
  prog->auto_dfa_match = dfa && !prog->nfa_saves;
  prog->has_levels = false;
  prog->reads_begin = false;
  for (size_t pc = 0; pc < prog->num_insns; pc += insn_infos[ink_insn_op(&prog->insns[pc])].units) {
    switch (ink_insn_op(&prog->insns[pc])) {
      case INK_OP_BACK_REF_LEVEL:
      case INK_OP_BACK_REF_LEVEL_BACK:
      case INK_OP_BACK_REF_LEVEL_FOLD:
      case INK_OP_BACK_REF_LEVEL_FOLD_BACK:
      case INK_OP_JUMP_IF_SET_LEVEL:
        prog->has_levels = true;
        break;
      case INK_OP_BEGIN_MATCHING:
        prog->reads_begin = true;
        break;
      default:
        break;
    }
  }
  const ink_prefilter_t* pf = &prog->prefilter;
  prog->literal_search = prog->num_insns == 2 && ink_insn_op(&prog->insns[0]) == INK_OP_STR &&
                         ink_insn_op(&prog->insns[1]) == INK_OP_MATCH && prog->num_captures == 0 &&
                         prog->absences_data == NULL && pf->kind == INK_PREFILTER_LITERAL &&
                         pf->str == ink_insn_slot(&prog->insns[0], INK_ARG_STR_STR) && pf->min_distance == 0 &&
                         pf->max_distance == 0 && pf->flags == 0 && prog->search_next == INK_SEARCH_NEXT_PREFILTER;
  prog->grapheme_search = prog->num_insns == 2 && ink_insn_op(&prog->insns[0]) == INK_OP_GRAPHEME_CLUSTER &&
                          ink_insn_op(&prog->insns[1]) == INK_OP_MATCH && prog->num_captures == 0 &&
                          prog->absences_data == NULL && pf->kind == INK_PREFILTER_NONE && pf->flags == 0 &&
                          pf->max_to_end == INK_PREFILTER_NO_BOUND && prog->search_next == INK_SEARCH_NEXT_TABLE;
  *out = prog;
  return NK_SUCCESS;
}

// ============================================================================
//
// The upgrade of a fast compile
//
// ============================================================================

#if defined(__GNUC__) || defined(__clang__)
static ink_program_body_t* load_body(ink_program_body_t* const* body) {
  return __atomic_load_n(body, __ATOMIC_ACQUIRE);
}

static void add_ticks(size_t* ticks, size_t n) {
  __atomic_fetch_add(ticks, n, __ATOMIC_RELAXED);
}

static size_t load_ticks(const size_t* ticks) {
  return __atomic_load_n(ticks, __ATOMIC_RELAXED);
}

// The body that replaces `old` first, either `made` or that of another thread.
static ink_program_body_t* set_body(ink_program_body_t** body, ink_program_body_t* old, ink_program_body_t* made) {
  ink_program_body_t* expected = old;
  if (__atomic_compare_exchange_n(body, &expected, made, false, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE)) {
    return made;
  }
  return expected;
}
#elif defined(_MSC_VER)
static ink_program_body_t* load_body(ink_program_body_t* const* body) {
  return (ink_program_body_t*)_InterlockedCompareExchangePointer((void* volatile*)body, NULL, NULL);
}

static ink_program_body_t* set_body(ink_program_body_t** body, ink_program_body_t* old, ink_program_body_t* made) {
  ink_program_body_t* set = (ink_program_body_t*)_InterlockedCompareExchangePointer((void* volatile*)body, made, old);
  return set == old ? made : set;
}

#ifdef _WIN64
static void add_ticks(size_t* ticks, size_t n) {
  _InterlockedExchangeAdd64((volatile __int64*)ticks, (__int64)n);
}

static size_t load_ticks(const size_t* ticks) {
  return (size_t)_InterlockedCompareExchange64((volatile __int64*)ticks, 0, 0);
}
#else
static void add_ticks(size_t* ticks, size_t n) {
  _InterlockedExchangeAdd((volatile long*)ticks, (long)n);
}

static size_t load_ticks(const size_t* ticks) {
  return (size_t)_InterlockedCompareExchange((volatile long*)ticks, 0, 0);
}
#endif
#else
// No program is a fast compile (`INK_FAST_COMPILE`).
static ink_program_body_t* load_body(ink_program_body_t* const* body) {
  return *body;
}

static ink_program_body_t* set_body(ink_program_body_t** body, ink_program_body_t* old, ink_program_body_t* made) {
  if (*body == old) {
    *body = made;
  }
  return *body;
}

static void add_ticks(size_t* ticks, size_t n) {
  *ticks += n;
}

static size_t load_ticks(const size_t* ticks) {
  return *ticks;
}
#endif

nk_error_t ink_program_new(const nk_encoding_t* enc, const ink_program_desc_t* desc, nk_program_t** out) {
  *out = NULL;
  nk_match_options_t options = desc->match_options != NULL ? *desc->match_options : nk_match_options_default();
  if ((!desc->compiled || VERIFY_COMPILED) && !options_valid(&options)) {
    INK_ASSERT(!desc->compiled);
    return NK_ERR_INVALID_PROGRAM;
  }
  nk_program_t* program = NARAKU_XMALLOC(sizeof(nk_program_t));
  if (program == NULL) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  ink_program_body_t* body;
  nk_error_t err = body_new(enc, desc, &body);
  if (err != NK_SUCCESS) {
    NARAKU_XFREE_SIZED(program, sizeof(nk_program_t));
    return err;
  }
  *program = (nk_program_t){
    .enc = enc,
    .num_captures = body->num_captures,
    .match_limits = desc->match_limits != NULL ? *desc->match_limits : nk_match_limits_default(),
    .match_options = options,
    .body = body,
  };
  *out = program;
  return NK_SUCCESS;
}

ink_program_body_t* ink_program_release_body(nk_program_t* prog) {
  ink_program_body_t* body = prog->body;
  if (prog->full_compile_ops != NULL) {
    prog->full_compile_ops->free(prog->full_compile_source);
  }
  NARAKU_XFREE_SIZED(prog, sizeof(nk_program_t));
  return body;
}

void ink_program_set_full_compile_ops(nk_program_t* prog, const ink_full_compile_ops_t* compiler, void* source) {
  prog->full_compile_ops = compiler;
  prog->full_compile_source = source;
}

const ink_program_body_t* ink_program_body(const nk_program_t* prog) {
  return load_body(&prog->body);
}

nk_error_t ink_program_upgrade(
  const nk_program_t* prog,
  nk_encoding_cache_t* cache,
  const ink_program_body_t** out,
  bool* out_replaced
) {
  ink_program_body_t* body = load_body(&prog->body);
  *out = body;
  if (out_replaced != NULL) {
    *out_replaced = false;
  }
  if (!body->fast_compile || prog->full_compile_ops == NULL) {
    return NK_SUCCESS;
  }
  ink_program_body_t* made;
  nk_encoding_cache_t* own = cache == NULL ? nk_encoding_cache_new() : NULL;
  nk_error_t err =
    cache == NULL && own == NULL
      ? NK_ERR_MEMORY_ALLOCATION_FAILED
      : prog->full_compile_ops->compile(prog->full_compile_source, prog->enc, cache != NULL ? cache : own, &made);
  nk_encoding_cache_free(own);
  if (err != NK_SUCCESS) {
    return err;
  }
  // The program does not change but in its body.
  nk_program_t* program = (nk_program_t*)(uintptr_t)prog;
  ink_program_body_t* set = set_body(&program->body, body, made);
  if (set == made) {
    program->fast_compile_body = body;
    if (out_replaced != NULL) {
      *out_replaced = true;
    }
  } else {
    body_free(made);
  }
  *out = set;
  return NK_SUCCESS;
}

void ink_program_add_ticks(const nk_program_t* prog, size_t ticks) {
  // The program does not change but in its ticks.
  add_ticks(&((nk_program_t*)(uintptr_t)prog)->accumulated_ticks, ticks);
}

size_t ink_program_accumulated_ticks(const nk_program_t* prog) {
  return load_ticks(&prog->accumulated_ticks);
}

void nk_program_free(nk_program_t* program) {
  if (program != NULL) {
    body_free(program->body);
    body_free(program->fast_compile_body);
    if (program->full_compile_ops != NULL) {
      program->full_compile_ops->free(program->full_compile_source);
    }
    NARAKU_XFREE_SIZED(program, sizeof(nk_program_t));
  }
}

void nk_program_release_fast_compile(nk_program_t* program) {
  body_free(program->fast_compile_body);
  program->fast_compile_body = NULL;
}

size_t nk_program_num_captures(const nk_program_t* program) {
  return program->num_captures;
}

// False if a fast compile cannot upgrade.
bool nk_program_linear_time(const nk_program_t* program) {
  const ink_program_body_t* full;
  if (ink_program_upgrade(program, NULL, &full, NULL) != NK_SUCCESS) {
    return false;
  }
  return full->memo_linear || full->no_backtrack;
}

size_t nk_program_size(const nk_program_t* program) {
  size_t size = sizeof(nk_program_t) + body_size(load_body(&program->body));
  if (program->fast_compile_body != NULL) {
    size += body_size(program->fast_compile_body);
  }
  if (program->full_compile_ops != NULL) {
    size += program->full_compile_ops->size(program->full_compile_source);
  }
  return size;
}

const nk_match_limits_t* nk_program_match_limits(const nk_program_t* program) {
  return &program->match_limits;
}

const nk_match_options_t* nk_program_match_options(const nk_program_t* program) {
  return &program->match_options;
}

bool ink_program_has_nfa(const ink_program_body_t* prog) {
  return prog->nfa.num_states > 0;
}

bool ink_program_has_dfa(const ink_program_body_t* prog) {
  return prog->alphabet.num_classes > 0;
}
