#ifndef NARAKU_INTERNAL_ENGINE_DFA_UTF_8_H
#define NARAKU_INTERNAL_ENGINE_DFA_UTF_8_H

#include <naraku/internal/engine/nfa.h>

#define INK_DFA_TRIE_ARITY 64

struct ink_dfa_utf_8 {
  uint16_t cols[256];
  uint32_t root[256];
  /** `INK_DFA_TRIE_ARITY` entries a node, by the continuation bytes from 0x80. */
  uint32_t* nodes;
  size_t num_nodes;
  uint32_t num_byte_classes;
  size_t bytes;
};

/** Builds a trie for the DFA alphabet and groups the bytes that it cannot distinguish.
 * The nodes may use up to `node_limit` bytes. If they exceed that limit or the whole
 * trie exceeds `available` bytes, returns success with `*out` set to NULL. */
nk_error_t
ink_dfa_utf_8_new(const ink_program_body_t* prog, size_t node_limit, size_t available, ink_dfa_utf_8_t** out);

void ink_dfa_utf_8_free(ink_dfa_utf_8_t* u);

#endif
