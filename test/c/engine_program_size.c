#include "test_support.h"

#include <naraku/error.h>
#include <naraku/internal/engine/engine.h>

#include <string.h>

static uint32_t opcode(const char* name) {
  for (size_t op = 0; op < ink_insn_count(); op++) {
    if (strcmp(ink_insn_name(op), name) == 0) {
      return (uint32_t)op;
    }
  }
  CHECK(false, "no opcode %s", name);
  return 0;
}

static const ink_prefilter_t NO_PREFILTER = {
  .kind = INK_PREFILTER_NONE,
  .max_to_end = INK_PREFILTER_NO_BOUND,
  .max_reach = INK_PREFILTER_NO_BOUND,
};

static nk_program_t* new_program(const ink_program_desc_t* desc) {
  nk_program_t* prog = NULL;
  CHECK_EQ(ink_program_new(&nk_encoding_utf_8, desc, &prog), NK_SUCCESS, "the program");
  return prog;
}

static void check_search(const nk_program_t* prog, size_t begin, const char* name) {
  nk_match_state_t state;
  nk_match_state_init(&state, prog, NULL);
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (CHECK(cache != NULL, "the encoding cache")) {
    size_t captures[2];
    nk_match_t match = {.captures = captures, .tried_at = 0};
    bool matched = false;
    CHECK_EQ(nk_search(&state, cache, (const uint8_t*)"xxa", 3, 0, &match, &matched), NK_SUCCESS, "%s", name);
    CHECK(matched && captures[0] == begin, "the match of %s", name);
  }
  nk_encoding_cache_free(cache);
  nk_match_state_destroy(&state);
}

// `a`, with a PEEK of the head of the prefilter before it if `peek`.
static nk_program_t* new_head_program(bool head, bool peek) {
  static uint8_t table[INK_PEEK_SIZE];
  table['a'] = 1;
  const ink_bytes_t strs[] = {{(const uint8_t*)"a", 1}, {table, INK_PEEK_SIZE}};
  ink_insn_t insns[3];
  const uint32_t operands[] = {1, 0};
  size_t n = 0;
  if (peek) {
    CHECK(ink_insn_encode(opcode("peek"), &operands[0], &insns[n++]), "PEEK");
  }
  CHECK(ink_insn_encode(opcode("str"), &operands[1], &insns[n++]), "STR");
  CHECK(ink_insn_encode(opcode("match"), NULL, &insns[n++]), "MATCH");
  ink_program_desc_t desc = {.insns = insns, .num_insns = n, .strs = strs, .num_strs = 2, .prefilter = NO_PREFILTER};
  if (head) {
    desc.prefilter.flags = INK_PREFILTER_HEAD;
    desc.prefilter.head = 1;
  }
  return new_program(&desc);
}

static void test_head_of_prefilter(const void* arg) {
  (void)arg;
  nk_program_t* without_head = new_head_program(false, false);
  nk_program_t* head = new_head_program(true, false);
  nk_program_t* peek = new_head_program(false, true);
  nk_program_t* head_and_peek = new_head_program(true, true);
  if (without_head != NULL && head != NULL) {
    CHECK_EQ(nk_program_size(head), nk_program_size(without_head), "the table in the place of the head");
  }
  if (peek != NULL && head_and_peek != NULL) {
    CHECK_EQ(nk_program_size(head_and_peek), nk_program_size(peek) + INK_PEEK_SIZE, "the table apart from the PEEK");
  }
  const nk_program_t* heads[] = {head, head_and_peek};
  for (size_t i = 0; i < 2; i++) {
    if (heads[i] == NULL) {
      continue;
    }
    const uint8_t* entries = heads[i]->body->prefilter_table;
    CHECK(entries['a'] == 1 && entries['x'] == 0 && entries[INK_PEEK_SIZE - 1] == 0, "the table %zu", i);
    check_search(heads[i], 2, i == 0 ? "the head" : "the head and the PEEK");
  }
  nk_program_free(without_head);
  nk_program_free(head);
  nk_program_free(peek);
  nk_program_free(head_and_peek);
}

static void test_classes_without_dfa(const void* arg) {
  (void)arg;
  ink_insn_t insn;
  CHECK(ink_insn_encode(opcode("match"), NULL, &insn), "MATCH");
  ink_program_desc_t desc = {.insns = &insn, .num_insns = 1, .prefilter = NO_PREFILTER};
  nk_program_t* prog = new_program(&desc);
  if (prog != NULL) {
    CHECK(
      nk_program_size(prog) - sizeof(nk_program_t) - offsetof(ink_program_body_t, ascii_classes) <
        0x80 * sizeof(uint16_t),
      "the size %zu",
      nk_program_size(prog)
    );
  }
  nk_program_free(prog);
}

static nk_program_t* new_set_program(uint32_t last) {
  const uint32_t ranges[] = {0, last};
  const ink_code_set_t sets[] = {{.num_ranges = 1, .ranges = ranges}};
  ink_insn_t insns[2];
  const uint32_t set = 0;
  CHECK(ink_insn_encode(opcode("set"), &set, &insns[0]), "SET");
  CHECK(ink_insn_encode(opcode("match"), NULL, &insns[1]), "MATCH");
  ink_program_desc_t desc = {.insns = insns, .num_insns = 2, .sets = sets, .num_sets = 1, .prefilter = NO_PREFILTER};
  return new_program(&desc);
}

static void test_set_of_all_codes(const void* arg) {
  (void)arg;
  nk_program_t* all = new_set_program(UINT32_MAX);
  nk_program_t* unicode = new_set_program(0x10FFFF);
  if (all != NULL && unicode != NULL) {
    CHECK_EQ(nk_program_size(all) + 2 * sizeof(uint32_t), nk_program_size(unicode), "the ranges shared");
  }
  if (all != NULL) {
    const ink_code_set_t* set = &all->body->sets[0];
    CHECK(set->num_ranges == 1 && set->ranges[0] == 0 && set->ranges[1] == UINT32_MAX, "the ranges");
    CHECK(set->ascii[0] == UINT32_MAX && set->ascii[3] == UINT32_MAX, "the ASCII characters");
    check_search(all, 0, "the set of all the codes");
  }
  nk_program_free(all);
  nk_program_free(unicode);
}

// Whether the heads of `s` are those of all bytes, of UTF-8, or of no byte.
static bool shared_heads(nk_scheme_t s) {
  bool all = true;
  bool utf_8 = true;
  bool none = true;
  for (unsigned b = 0; b < 256; b++) {
    bool head = !nk_scheme_can_be_non_first_byte(s, (uint8_t)b);
    all = all && head;
    utf_8 = utf_8 && head == ((b & 0xC0) != 0x80);
    none = none && !head;
  }
  return all || utf_8 || none;
}

static void test_heads_of_schemes(const void* arg) {
  (void)arg;
  ink_insn_t match;
  CHECK(ink_insn_encode(opcode("match"), NULL, &match), "MATCH");
  ink_program_desc_t desc = {.insns = &match, .num_insns = 1, .prefilter = NO_PREFILTER};
  bool seen[NK_SCHEME_COUNT] = {false};
  for (size_t e = 0; e < test_encoding_count; e++) {
    const nk_encoding_t* enc = test_encodings[e].encoding;
    nk_scheme_t s = enc->scheme;
    if (seen[s]) {
      continue;
    }
    seen[s] = true;
    nk_program_t* first = NULL;
    nk_program_t* second = NULL;
    CHECK_EQ(ink_program_new(enc, &desc, &first), NK_SUCCESS, "%s: the first program", test_encodings[e].name);
    CHECK_EQ(ink_program_new(enc, &desc, &second), NK_SUCCESS, "%s: the second program", test_encodings[e].name);
    if (first != NULL && second != NULL) {
      for (unsigned b = 0; b < 256; b++) {
        CHECK_EQ(
          first->body->heads[b],
          !nk_scheme_can_be_non_first_byte(s, (uint8_t)b),
          "%s: the head %02X",
          test_encodings[e].name,
          b
        );
      }
      CHECK_EQ(first->body->heads == second->body->heads, shared_heads(s), "%s: shared heads", test_encodings[e].name);
    }
    nk_program_free(first);
    nk_program_free(second);
  }
}

static void test_prefilter_bytes_of_schemes(const void* arg) {
  (void)arg;
  ink_insn_t match;
  CHECK(ink_insn_encode(opcode("match"), NULL, &match), "MATCH");
  ink_program_desc_t desc = {.insns = &match, .num_insns = 1, .prefilter = NO_PREFILTER};
  bool seen[NK_SCHEME_COUNT] = {false};
  for (size_t e = 0; e < test_encoding_count; e++) {
    const nk_encoding_t* enc = test_encodings[e].encoding;
    if (seen[enc->scheme]) {
      continue;
    }
    seen[enc->scheme] = true;
    nk_program_t* prog = NULL;
    CHECK_EQ(ink_program_new(enc, &desc, &prog), NK_SUCCESS, "%s: the program", test_encodings[e].name);
    if (prog == NULL) {
      continue;
    }
    const ink_program_body_t* body = prog->body;
    size_t num_bytes = 0;
    uint8_t bytes[3] = {0};
    for (unsigned b = 0; b < 256; b++) {
      if (body->prefilter_table[b] != 0) {
        if (num_bytes < 3) {
          bytes[num_bytes] = (uint8_t)b;
        }
        num_bytes++;
      }
    }
    CHECK_EQ(body->prefilter_num_bytes, num_bytes, "%s: the number of the bytes", test_encodings[e].name);
    for (size_t k = 0; k < 3; k++) {
      CHECK_EQ(body->prefilter_bytes[k], bytes[k], "%s: the byte %zu", test_encodings[e].name, k);
    }
    nk_program_free(prog);
  }
}

void engine_program_size_register(test_add_fn_t add) {
  add("engine_program_size/heads_of_schemes", test_heads_of_schemes, NULL);
  add("engine_program_size/prefilter_bytes_of_schemes", test_prefilter_bytes_of_schemes, NULL);
  add("engine_program_size/set_of_all_codes", test_set_of_all_codes, NULL);
  add("engine_program_size/head_of_prefilter", test_head_of_prefilter, NULL);
  add("engine_program_size/classes_without_dfa", test_classes_without_dfa, NULL);
}
