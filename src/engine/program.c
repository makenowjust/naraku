#include <naraku/internal/allocator.h>
#include <naraku/internal/engine.h>
#include <naraku/scheme.h>

#include "generated/insns.h"

#include <string.h>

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

// The instructions after a program: SEARCH_NEXT and NO_MATCH, and RUN_BACK.
#define NUM_BOTTOM_INSNS 3

static bool bit_get(const uint64_t* bits, size_t i) {
  return ((bits[i >> 6] >> (i & 63)) & 1) != 0;
}

static void bit_set(uint64_t* bits, size_t i) {
  bits[i >> 6] |= UINT64_C(1) << (i & 63);
}

// Whether `value` is a label of `prog`: the first unit of an instruction (a
// bit of `starts`), not the second one of an instruction of three operands.
static bool label_valid(const ink_program_t* prog, const uint64_t* starts, uint32_t value) {
  return value < prog->num_insns && bit_get(starts, value);
}

// The instructions after which the next one runs: all but those that always
// move elsewhere or end.
static bool falls_through(uint32_t op) {
  return op != INK_OP_MATCH && op != INK_OP_FAIL && op != INK_OP_JUMP && op != INK_OP_REPEAT_END &&
         op != INK_OP_NEG_LOOK_END && op != INK_OP_RETURN && op != INK_OP_SHORTEST_MATCH_END;
}

// The entries of the bytes of SPLIT_PEEK (the string `i` of the program):
// 257 bytes, each 0 to 3.
static bool peek_valid(const ink_program_t* prog, size_t i) {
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

static bool operand_valid(const ink_program_t* prog, const uint64_t* starts, uint8_t kind, uint32_t value) {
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
    // The ranges are sorted, and neither overlap nor touch.
    if (i > 0 && (set->ranges[2 * i - 1] == UINT32_MAX || first <= set->ranges[2 * i - 1] + 1)) {
      return false;
    }
  }
  return true;
}

// The states of an NFA go to its states, and refer to the sets, the tables of
// the bytes and the slots of the groups of the program.
static bool nfa_valid(const ink_program_t* prog, const ink_nfa_t* nfa) {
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

// The ranges of an alphabet cover the codes from 0 in turn, each of a class
// of codes; the classes of an invalid character and of the end of the string
// are others, and so is that of the newline that ends the string, if it is
// not the class of the newline.
static bool alphabet_valid(const ink_program_t* prog) {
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

// The classes of the codes below 0x80 and a code of each class (that of the
// newline for the newline that ends the string, 0 for the others without
// codes).
static void set_classes(ink_program_t* prog) {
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

// A hash (FNV-1a) of the bytes, after `h`.
static uint64_t hash_bytes(uint64_t h, const void* bytes, size_t n) {
  const uint8_t* p = bytes;
  for (size_t i = 0; i < n; i++) {
    h = (h ^ p[i]) * UINT64_C(0x100000001B3);
  }
  return h;
}

// The hash of the parts of the program that the automata read: the NFAs, the
// alphabet, the sets and the strings.
static uint64_t fingerprint(const ink_program_t* prog) {
  uint64_t h = UINT64_C(0xCBF29CE484222325);
  h = hash_bytes(h, prog->nfa.states, prog->nfa.num_states * sizeof(ink_nfa_state_t));
  h = hash_bytes(h, &prog->nfa.start, sizeof(prog->nfa.start));
  h = hash_bytes(h, &prog->nfa.search_start, sizeof(prog->nfa.search_start));
  h = hash_bytes(h, prog->reverse_nfa.states, prog->reverse_nfa.num_states * sizeof(ink_nfa_state_t));
  h = hash_bytes(h, &prog->reverse_nfa.start, sizeof(prog->reverse_nfa.start));
  h = hash_bytes(h, prog->alphabet.ranges, prog->alphabet.num_ranges * 2 * sizeof(uint32_t));
  const ink_alphabet_t* a = &prog->alphabet;
  uint32_t specials[] = {a->num_classes, a->invalid, a->end, a->final_newline};
  h = hash_bytes(h, specials, sizeof(specials));
  for (size_t i = 0; i < prog->num_sets; i++) {
    h = hash_bytes(h, prog->sets[i].ranges, prog->sets[i].num_ranges * 2 * sizeof(uint32_t));
    h = hash_bytes(h, &prog->sets[i].num_ranges, sizeof(size_t));
  }
  for (size_t i = 0; i < prog->num_strs; i++) {
    h = hash_bytes(h, ink_str_bytes(prog, i), prog->strs[i].len);
    h = hash_bytes(h, &prog->strs[i].len, sizeof(prog->strs[i].len));
  }
  h = hash_bytes(h, &prog->enc, sizeof(prog->enc));
  return h;
}

// The prefilter refers to the strings of the program: a literal (not empty)
// and two bytes in it, sets of the bytes, or a set of literals, at a
// distance; and a table of the bytes for `INK_PREFILTER_HEAD` (which
// `INK_PREFILTER_LOOP_BEFORE_NEEDLE` needs, with a needle).
static bool prefilter_valid(const ink_program_t* prog) {
  const ink_prefilter_t* pf = &prog->prefilter;
  const uint32_t flags = INK_PREFILTER_HEAD | INK_PREFILTER_LINE_HEAD | INK_PREFILTER_NEXT_LINE | INK_PREFILTER_ONCE |
                         INK_PREFILTER_LOOP_BEFORE_NEEDLE;
  if ((pf->flags & ~flags) != 0) {
    return false;
  }
  bool loop = (pf->flags & INK_PREFILTER_LOOP_BEFORE_NEEDLE) != 0;
  if (loop && (pf->flags & INK_PREFILTER_HEAD) == 0) {
    return false;
  }
  if (
    (pf->flags & INK_PREFILTER_HEAD) != 0 ? pf->head >= prog->num_strs || prog->strs[pf->head].len != INK_PEEK_SIZE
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

// The parts of the prefilter: the entries of the bytes by the string `head`
// in `entries` (`prefilter_table`, NULL if it is the static array of the
// scheme), with whether a byte that it lets through begins a character
// wherever it is (the reading of an invalid sequence stops before it), and
// the bytes it lets through if they are few (`prefilter_bytes`); the shifts
// of the quick search of the sets (`prefilter_shift`); and the masks of
// Teddy for the literals (`prefilter_teddy`).
static void set_prefilter_tables(ink_program_t* prog, uint8_t* entries) {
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
  bool only_head = (pf->flags & ~(uint32_t)(INK_PREFILTER_HEAD | INK_PREFILTER_LOOP_BEFORE_NEEDLE)) == 0;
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
    for (size_t b = 0; b < 256; b++) {
      prog->prefilter_shift[b] = (uint16_t)(n + 1);
      for (size_t i = 0; i < n; i++) {
        if ((sets[32 * i + (b >> 3)] >> (b & 7)) & 1) {
          prog->prefilter_shift[b] = (uint16_t)(n - i);
        }
      }
    }
  }
  if (pf->kind == INK_PREFILTER_LITERALS) {
    ink_teddy_init(prog->prefilter_teddy, ink_str_bytes(prog, pf->str), prog->strs[pf->str].len);
  }
}

// Whether the instructions of `prog` are valid, with the bits of `starts`
// set at the first unit of each, and those of `memos` at the memo locations
// that one has as its operand (at most one for each location): `starts` has
// a bit for each unit, and `memos` for each memo location, all 0 at first.
static bool program_valid(const ink_program_t* prog, uint64_t* starts, uint64_t* memos) {
  // A label (in the slot `a` of some instructions) and a memo location (or
  // `INK_NO_MEMO`) are in 24 bits.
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

// Whether the memo locations of `prog` (whose instructions begin at the bits
// of `starts`) are valid: its dependencies are in the
// dependencies of the program, on the repetitions of the program (those that
// check their iterations for the dependencies on emptiness; at most one
// dependency on the iterations left, of a repetition whose upper bound is
// above its lower bound, with the keys of the numbers under the lower bound
// or none, at a location out of the atomic groups and the lookarounds,
// without groups), on its atomic groups and on its groups (at most
// `INK_MEMO_MAX_GROUPS` by their values with the nearest ends of the shortest
// matches, and any number by a bit each), its
// end of a lookaround is LOOK_END or NEG_LOOK_END (LOOK_END if the groups set
// are recorded), and the number of the keys of all the locations is at most
// `INK_MEMO_MAX_KEYS`. Sets the first key, the bits of the values and the
// number of the groups of each location, the strides of the dependencies, the number of
// the keys in the bits (the keys of the locations with groups come after
// them), and that of the countdown.
static bool memo_locations_valid(ink_program_t* prog, const uint64_t* starts) {
  // The keys of all the locations, and of those in the bits, and those of the
  // countdown (up to `SIZE_MAX`).
  size_t keys = 0;
  size_t bits_keys = 0;
  size_t countdown_keys = 0;
  for (size_t m = 0; m < prog->num_memo_locations; m++) {
    const ink_memo_location_t* loc = &prog->memo_locations[m];
    if (loc->look_end != INK_NO_MEMO) {
      if (!label_valid(prog, starts, loc->look_end)) {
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
    // The dependencies on the number of the iterations and the bits first,
    // then the one on the repetitions whose iteration began at the position,
    // then the keys of a value (with a dependency on the iterations left, the
    // keys of the numbers under the lower bound, then those of the record of
    // the numbers from it).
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
    // The keys for each value of the other dependencies: with a dependency
    // on the iterations left, those of the numbers under the lower bound too.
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
    // For the countdown, a dependency on the iterations left is a key for
    // each number below the upper bound, as a dependency on the number of
    // the iterations is.
    size_t counted = remaining != NULL ? (size_t)prog->repeats[remaining->index].max : words;
    size_t location_keys = stride * (empty + 1);
    location_keys = location_keys > SIZE_MAX / counted ? SIZE_MAX : location_keys * counted;
    countdown_keys = location_keys > SIZE_MAX - countdown_keys ? SIZE_MAX : countdown_keys + location_keys;
    stride *= (empty + 1) * words;
    if (stride > INK_MEMO_MAX_KEYS - keys) {
      return false;
    }
    // The keys of a location with groups from those of the locations with
    // groups, until the keys in the bits are counted.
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

// Whether the options of the matchings are valid: a program that does not
// backtrack has an NFA to run by, and the strategy of the memo table is one
// of the enumeration.
static bool options_valid(const ink_program_t* prog) {
  if (prog->no_backtrack && prog->nfa.num_states == 0) {
    return false;
  }
  switch (prog->match_options.memo_table) {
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

// The size of a block with `count` items of `size` bytes after `*offset`
// (aligned to `align`): adds it to `*offset` and returns where the items
// begin, or false on an overflow.
static bool reserve(size_t* offset, size_t count, size_t size, size_t align, size_t* at) {
  size_t begin = (*offset + align - 1) / align * align;
  if (begin < *offset || (size != 0 && count > (SIZE_MAX - begin) / size)) {
    return false;
  }
  *at = begin;
  *offset = begin + count * size;
  return true;
}

// The alignments of the arrays of a program: of those whose items have sizes,
// pointers or 64-bit integers, and of those of narrower integers (in a whole
// number of 32-bit words). The block has the arrays of the first after
// `ink_program_t`, then those of the second, then the bytes of the strings
// and the arrays of the bytes of the scheme and of the prefilter, so that
// none is padded.
#define ALIGN 8
#define ALIGN_32 4

// The bytes that begin characters wherever they are (`heads` of a program),
// and the entries of the prefilter without a string `head` by them
// (`prefilter_table`), of the schemes whose bytes are these: all (those of a
// byte), all but the continuation bytes of UTF-8, and none (UTF-16 and
// UTF-32). A program of another scheme has them in its block.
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

// The static arrays whose bytes that begin characters are `heads`, or NULL.
static const scheme_bytes_t* scheme_bytes_of(const bool* heads) {
  for (size_t i = 0; i < sizeof(scheme_bytes) / sizeof(scheme_bytes[0]); i++) {
    if (memcmp(scheme_bytes[i].heads, heads, 256) == 0) {
      return &scheme_bytes[i];
    }
  }
  return NULL;
}

// The foldings of the codes below 0x80 that the programs share (`ascii` of
// `ink_fold_t`): those of every case folding of the encodings, `A`-`Z` to
// `a`-`z`, and the same with `I` to `ı` (Turkic).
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

// The foldings of the codes below 0x80 by `fold` (its mode and its case
// folding), for the instructions that fold the characters they read.
static void ascii_folds_of(const nk_encoding_t* enc, const ink_fold_t* fold, uint32_t* out) {
  for (uint32_t c = 0; c < 0x80; c++) {
    uint32_t folded[NK_MAX_FOLD_LEN];
    size_t n = nk_encoding_fold(enc, fold->mode, fold->case_fold, c, folded);
    out[c] = n == 1 ? folded[0] : INK_FOLD_MULTI;
  }
}

// The shared foldings of the codes below 0x80 that are `folds`, or NULL.
static const uint32_t* shared_ascii_folds_of(const uint32_t* folds) {
  for (size_t i = 0; i < sizeof(shared_ascii_folds) / sizeof(shared_ascii_folds[0]); i++) {
    if (memcmp(shared_ascii_folds[i], folds, sizeof(shared_ascii_folds[i])) == 0) {
      return shared_ascii_folds[i];
    }
  }
  return NULL;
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

// Makes the program of the automata of the absence operators of `prog` (see
// `ink_absence_t`) from `desc`, if one has them: its sets and its strings are
// those of `prog`, and its instructions FAIL. The flags of the absence
// operators are known, and the states where their searches begin are in its
// automata.
static nk_error_t new_absences_program(const nk_encoding_t* enc, const ink_program_desc_t* desc, ink_program_t* prog) {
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
  };
  automata.nfa.start = 0;
  automata.nfa.search_start = 0;
  automata.reverse_nfa.start = 0;
  automata.reverse_nfa.search_start = 0;
  ink_program_t* sub;
  nk_error_t err = ink_program_new(enc, &automata, &sub);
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
      ink_program_free(sub);
      return NK_ERR_INVALID_PROGRAM;
    }
  }
  prog->absences_program = sub;
  return NK_SUCCESS;
}

nk_error_t ink_program_new(const nk_encoding_t* enc, const ink_program_desc_t* desc, ink_program_t** out) {
  *out = NULL;
  size_t size = sizeof(ink_program_t);
  size_t insns_at, strs_at, fold_strs_at, folds_at, sets_at, group_lists_at, repeats_at, bytes_at, codes_at, nums_at,
    ranges_at, memo_locations_at, memo_deps_at, memo_bases_at, memo_value_bits_at, memo_location_groups_at,
    memo_plain_keys_at, memo_strides_at, nfa_at, reverse_nfa_at, alphabet_at, class_codes_at, absences_at,
    prefilter_shift_at, prefilter_teddy_at, heads_at, prefilter_table_at, ascii_folds_at;
  size_t total_bytes = 0;
  size_t total_codes = 0;
  size_t total_nums = 0;
  size_t total_ranges = 0;
  for (size_t i = 0; i < desc->num_strs; i++) {
    if (desc->strs[i].len > SIZE_MAX - total_bytes) {
      return NK_ERR_INVALID_PROGRAM;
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
    total_ranges += desc->sets[i].num_ranges;
  }
  // The arrays of the bytes of the scheme, and of the prefilter, in the
  // block if they are not static.
  bool heads[256];
  for (size_t b = 0; b < 256; b++) {
    heads[b] = !nk_scheme_can_be_non_first_byte(enc->scheme, (uint8_t)b);
  }
  const scheme_bytes_t* scheme = scheme_bytes_of(heads);
  // The foldings of the codes below 0x80 of the case foldings that are not
  // shared, in the block.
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
  bool own_entries = scheme == NULL || (desc->prefilter.flags & INK_PREFILTER_HEAD) != 0;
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
      desc->prefilter.kind == INK_PREFILTER_SETS ? 256 : 0,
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
    !reserve(&size, own_entries ? INK_PEEK_SIZE : 0, 1, 1, &prefilter_table_at)
  ) {
    return NK_ERR_INVALID_PROGRAM;
  }

  uint8_t* block = NARAKU_XMALLOC(size);
  if (block == NULL) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  ink_program_t* prog = (ink_program_t*)(void*)block;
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
  prog->prefilter_shift =
    desc->prefilter.kind == INK_PREFILTER_SETS ? (uint16_t*)(void*)(block + prefilter_shift_at) : NULL;
  prog->prefilter_teddy =
    desc->prefilter.kind == INK_PREFILTER_LITERALS ? (ink_teddy_t*)(void*)(block + prefilter_teddy_at) : NULL;
  if (scheme == NULL) {
    memcpy(block + heads_at, heads, sizeof(heads));
    prog->heads = (const bool*)(void*)(block + heads_at);
  } else {
    prog->heads = scheme->heads;
  }
  prog->prefilter_table = own_entries ? block + prefilter_table_at : scheme->entries;
  prog->match_limits = desc->match_limits != NULL ? *desc->match_limits : nk_match_limits_default();
  prog->match_options = desc->match_options != NULL ? *desc->match_options : nk_match_options_default();
  prog->memo_bases = (size_t*)(void*)(block + memo_bases_at);
  prog->memo_value_bits = (uint32_t*)(void*)(block + memo_value_bits_at);
  prog->memo_location_groups = (uint32_t*)(void*)(block + memo_location_groups_at);
  prog->memo_plain_keys = (size_t*)(void*)(block + memo_plain_keys_at);
  prog->memo_strides = (size_t*)(void*)(block + memo_strides_at);
  prog->absences = (ink_absence_t*)(void*)(block + absences_at);
  prog->absences_program = NULL;
  prog->memo_keys = 0;
  prog->memo_all_keys = 0;
  prog->memo_countdown_keys = 0;
  prog->size = size;

  if (desc->num_insns > 0) {
    memcpy(prog->insns, desc->insns, desc->num_insns * sizeof(ink_insn_t));
  }
  // The bottom choices of the tries, and the choice of a run of a loop of a
  // character, after the program (`ink_program_t`).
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
    if (n > 0) {
      memcpy(ranges, desc->sets[i].ranges, 2 * n * sizeof(uint32_t));
    }
    prog->sets[i].ranges = ranges;
    prog->sets[i].num_ranges = n;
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

  // The bits of the verifier: the first units of the instructions, and the
  // memo locations that they have.
  size_t starts_words = desc->num_insns / 64 + 1;
  size_t bits_size = (starts_words + desc->num_memo_locations / 64 + 1) * sizeof(uint64_t);
  uint64_t* bits = NARAKU_XMALLOC(bits_size);
  if (bits == NULL) {
    NARAKU_XFREE_SIZED(prog, size);
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  memset(bits, 0, bits_size);
  bool valid = program_valid(prog, bits, bits + starts_words) && memo_locations_valid(prog, bits);
  NARAKU_XFREE_SIZED(bits, bits_size);
  if (
    !valid || !prefilter_valid(prog) || !nfa_valid(prog, &prog->nfa) || !nfa_valid(prog, &prog->reverse_nfa) ||
    !alphabet_valid(prog) || !options_valid(prog)
  ) {
    NARAKU_XFREE_SIZED(prog, size);
    return NK_ERR_INVALID_PROGRAM;
  }
  nk_error_t err = new_absences_program(enc, desc, prog);
  if (err != NK_SUCCESS) {
    NARAKU_XFREE_SIZED(prog, size);
    return err;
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
  // By the DFA: the searches, but where the pattern begins with `.*` (the
  // virtual machine tries once, or once a line, where the DFA reads the
  // match forward and back), and the matchings at a position that record no
  // groups (the virtual machine would find them after the DFA).
  bool dfa = prog->alphabet.num_classes > 0;
  prog->auto_dfa_search = dfa && prog->search_next != INK_SEARCH_NEXT_SKIP;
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
  *out = prog;
  return NK_SUCCESS;
}

void ink_program_free(ink_program_t* prog) {
  if (prog != NULL) {
    ink_program_free(prog->absences_program);
    NARAKU_XFREE_SIZED(prog, prog->size);
  }
}

size_t ink_program_num_captures(const ink_program_t* prog) {
  return prog->num_captures;
}

bool ink_program_linear_time(const ink_program_t* prog) {
  return prog->memo_linear || prog->no_backtrack;
}

const nk_match_limits_t* ink_program_match_limits(const ink_program_t* prog) {
  return &prog->match_limits;
}

const nk_match_options_t* ink_program_match_options(const ink_program_t* prog) {
  return &prog->match_options;
}

bool ink_program_has_nfa(const ink_program_t* prog) {
  return prog->nfa.num_states > 0;
}

bool ink_program_has_dfa(const ink_program_t* prog) {
  return prog->alphabet.num_classes > 0;
}
