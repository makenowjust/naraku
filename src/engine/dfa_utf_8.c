// The trie of multibyte UTF-8 characters by the classes of the DFA alphabet.

#include <naraku/internal/allocator.h>
#include <naraku/internal/engine/dfa_utf_8.h>

#include <string.h>

void ink_dfa_utf_8_free(ink_dfa_utf_8_t* u) {
  if (u != NULL) {
    NARAKU_XFREE_SIZED(u->nodes, u->num_nodes * INK_DFA_TRIE_ARITY * sizeof(uint32_t));
    NARAKU_XFREE_SIZED(u, sizeof(*u));
  }
}

// An entry of a node of the trie is a node, the class of the character that
// the byte ends, or none for a byte that no valid character has there.
#define TRIE_LEAF (UINT32_C(1) << 31)
#define TRIE_NONE UINT32_MAX

typedef struct {
  const ink_program_body_t* prog;
  size_t range;
  uint32_t* nodes;
  size_t num_nodes;
  size_t cap_nodes;
  size_t max_nodes;
  uint32_t* table INK_COUNTED_BY(table_cap);
  size_t table_cap;
  bool too_large;
  nk_error_t err;
} trie_builder_t;

static size_t hash_of_node(const uint32_t* entries) {
  size_t h = 0;
  for (size_t i = 0; i < INK_DFA_TRIE_ARITY; i++) {
    h = (h ^ entries[i]) * 0x9E3779B1u;
  }
  return h ^ (h >> 16);
}

static bool trie_failed(const trie_builder_t* b) {
  return b->too_large || b->err != NK_SUCCESS;
}

static bool grow_node_table(trie_builder_t* b) {
  size_t cap = b->table_cap == 0 ? 64 : 2 * b->table_cap;
  uint32_t* table = NARAKU_XMALLOC(cap * sizeof(uint32_t));
  if (table == NULL) {
    b->err = NK_ERR_MEMORY_ALLOCATION_FAILED;
    return false;
  }
  memset(table, 0, cap * sizeof(uint32_t));
  for (size_t n = 0; n < b->num_nodes; n++) {
    size_t at = hash_of_node(b->nodes + n * INK_DFA_TRIE_ARITY) & (cap - 1);
    while (table[at] != 0) {
      at = (at + 1) & (cap - 1);
    }
    table[at] = (uint32_t)(n + 1);
  }
  NARAKU_XFREE_SIZED(b->table, b->table_cap * sizeof(uint32_t));
  b->table = table;
  b->table_cap = cap;
  return true;
}

static uint32_t intern_node(trie_builder_t* b, const uint32_t* entries) {
  if (trie_failed(b) || (2 * (b->num_nodes + 1) > b->table_cap && !grow_node_table(b))) {
    return TRIE_NONE;
  }
  size_t mask = b->table_cap - 1;
  size_t at = hash_of_node(entries) & mask;
  for (; b->table[at] != 0; at = (at + 1) & mask) {
    uint32_t n = b->table[at] - 1;
    if (memcmp(b->nodes + (size_t)n * INK_DFA_TRIE_ARITY, entries, INK_DFA_TRIE_ARITY * sizeof(uint32_t)) == 0) {
      return n;
    }
  }
  if (b->num_nodes == b->max_nodes) {
    b->too_large = true;
    return TRIE_NONE;
  }
  if (b->num_nodes == b->cap_nodes) {
    size_t cap = b->cap_nodes == 0 ? 16 : 2 * b->cap_nodes;
    uint32_t* nodes = NARAKU_XREALLOC_SIZED(
      b->nodes,
      cap * INK_DFA_TRIE_ARITY * sizeof(uint32_t),
      b->cap_nodes * INK_DFA_TRIE_ARITY * sizeof(uint32_t)
    );
    if (nodes == NULL) {
      b->err = NK_ERR_MEMORY_ALLOCATION_FAILED;
      return TRIE_NONE;
    }
    b->nodes = nodes;
    b->cap_nodes = cap;
  }
  memcpy(b->nodes + b->num_nodes * INK_DFA_TRIE_ARITY, entries, INK_DFA_TRIE_ARITY * sizeof(uint32_t));
  b->table[at] = (uint32_t)(b->num_nodes + 1);
  return (uint32_t)b->num_nodes++;
}

// `*end` is the first code after the range of `code`.
static uint32_t class_until(trie_builder_t* b, uint32_t code, uint32_t* end) {
  uint32_t c = ink_class_of_code(b->prog, code, &b->range);
  const ink_alphabet_t* a = &b->prog->alphabet;
  *end = b->range + 1 < a->num_ranges ? a->ranges[2 * (b->range + 1)] : UINT32_MAX;
  return c;
}

static uint32_t uniform_node(trie_builder_t* b, uint32_t c, unsigned levels) {
  uint32_t entry = levels == 1 ? TRIE_LEAF | c : uniform_node(b, c, levels - 1);
  if (trie_failed(b)) {
    return TRIE_NONE;
  }
  uint32_t entries[INK_DFA_TRIE_ARITY];
  for (size_t i = 0; i < INK_DFA_TRIE_ARITY; i++) {
    entries[i] = entry;
  }
  return intern_node(b, entries);
}

// The node of the codes from `base` with `levels` more bytes, the next one
// from `lo` to `hi`.
static uint32_t build_node(trie_builder_t* b, uint32_t base, unsigned levels, unsigned lo, unsigned hi) {
  uint32_t entries[INK_DFA_TRIE_ARITY];
  unsigned bits = 6 * (levels - 1);
  for (unsigned i = 0; i < INK_DFA_TRIE_ARITY; i++) {
    if (0x80 + i < lo || 0x80 + i > hi) {
      entries[i] = TRIE_NONE;
      continue;
    }
    uint32_t code = base + ((uint32_t)i << bits);
    uint32_t end;
    uint32_t c = class_until(b, code, &end);
    if (levels == 1) {
      entries[i] = TRIE_LEAF | c;
    } else if (end - code >= (UINT32_C(1) << bits)) {
      entries[i] = uniform_node(b, c, levels - 1);
    } else {
      entries[i] = build_node(b, code, levels - 1, 0x80, 0xBF);
    }
    if (trie_failed(b)) {
      return TRIE_NONE;
    }
  }
  return intern_node(b, entries);
}

// Splits the classes `cls` of the bytes from 0x80 by `by`, the value of each
// byte; returns the number of the classes.
static uint32_t split_byte_classes(uint16_t* cls, const uint32_t* by) {
  uint32_t keys[256][2];
  uint16_t ids[256];
  bool used[256] = {false};
  uint16_t next[128];
  uint32_t n = 0;
  for (size_t i = 0; i < 128; i++) {
    size_t at = ((cls[i] * 0x9E3779B1u) ^ by[i]) * 0x85EBCA6Bu >> 8 & 255;
    while (used[at] && (keys[at][0] != cls[i] || keys[at][1] != by[i])) {
      at = (at + 1) & 255;
    }
    if (!used[at]) {
      used[at] = true;
      keys[at][0] = cls[i];
      keys[at][1] = by[i];
      ids[at] = (uint16_t)n++;
    }
    next[i] = ids[at];
  }
  memcpy(cls, next, sizeof(next));
  return n;
}

nk_error_t
ink_dfa_utf_8_new(const ink_program_body_t* prog, size_t node_limit, size_t available, ink_dfa_utf_8_t** out) {
  *out = NULL;
  ink_dfa_utf_8_t* u = NARAKU_XMALLOC(sizeof(*u));
  if (u == NULL) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  trie_builder_t b = {.prog = prog, .max_nodes = node_limit / (INK_DFA_TRIE_ARITY * sizeof(uint32_t))};
  for (unsigned byte = 0; byte < 256 && !trie_failed(&b); byte++) {
    if (byte >= 0xC2 && byte <= 0xDF) {
      u->root[byte] = build_node(&b, (uint32_t)(byte & 0x1F) << 6, 1, 0x80, 0xBF);
    } else if (byte >= 0xE0 && byte <= 0xEF) {
      unsigned lo = byte == 0xE0 ? 0xA0 : 0x80;
      unsigned hi = byte == 0xED ? 0x9F : 0xBF;
      u->root[byte] = build_node(&b, (uint32_t)(byte & 0x0F) << 12, 2, lo, hi);
    } else if (byte >= 0xF0 && byte <= 0xF4) {
      unsigned lo = byte == 0xF0 ? 0x90 : 0x80;
      unsigned hi = byte == 0xF4 ? 0x8F : 0xBF;
      u->root[byte] = build_node(&b, (uint32_t)(byte & 0x07) << 18, 3, lo, hi);
    } else {
      u->root[byte] = TRIE_NONE;
    }
  }
  NARAKU_XFREE_SIZED(b.table, b.table_cap * sizeof(uint32_t));
  if (!trie_failed(&b) && b.num_nodes < b.cap_nodes) {
    uint32_t* nodes = NARAKU_XREALLOC_SIZED(
      b.nodes,
      b.num_nodes * INK_DFA_TRIE_ARITY * sizeof(uint32_t),
      b.cap_nodes * INK_DFA_TRIE_ARITY * sizeof(uint32_t)
    );
    if (nodes == NULL) {
      b.err = NK_ERR_MEMORY_ALLOCATION_FAILED;
    } else {
      b.nodes = nodes;
      b.cap_nodes = b.num_nodes;
    }
  }
  u->nodes = b.nodes;
  u->num_nodes = b.cap_nodes;
  u->bytes = sizeof(*u) + b.cap_nodes * INK_DFA_TRIE_ARITY * sizeof(uint32_t);
  if (trie_failed(&b) || u->bytes > available) {
    ink_dfa_utf_8_free(u);
    return b.err;
  }
  uint16_t cls[128] = {0};
  uint32_t by[128];
  // The continuation bytes are apart from the other bytes that begin no character.
  for (size_t i = 0; i < 128; i++) {
    by[i] = i < 0x40 ? TRIE_LEAF : u->root[0x80 + i];
  }
  uint32_t n = split_byte_classes(cls, by);
  for (size_t node = 0; node < u->num_nodes; node++) {
    for (size_t i = 0; i < 128; i++) {
      by[i] = i < 0x40 ? u->nodes[node * INK_DFA_TRIE_ARITY + i] : TRIE_NONE;
    }
    n = split_byte_classes(cls, by);
  }
  for (size_t byte = 0; byte < 256; byte++) {
    u->cols[byte] = byte < 0x80 ? prog->ascii_classes[byte] : (uint16_t)(prog->alphabet.num_classes + cls[byte - 0x80]);
  }
  u->num_byte_classes = n;
  *out = u;
  return NK_SUCCESS;
}
