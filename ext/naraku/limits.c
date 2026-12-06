#include "naraku_ext.h"

#include <naraku/limits.h>

// ============================================================================
//
// `Naraku::C`: the limits (`naraku/limits.h`).
//
// ============================================================================

#define SET(h, key, value) rb_hash_aset((h), ID2SYM(rb_intern(key)), (value))

nk_pattern_limits_t naraku_c_pattern_limits_get(VALUE value) {
  VALUE hash = naraku_c_struct(value, 5);
  nk_pattern_limits_t limits = {
    .max_interval_bound = NUM2UINT(NARAKU_C_FIELD(hash, "max_interval_bound")),
    .max_parse_depth = NUM2UINT(NARAKU_C_FIELD(hash, "max_parse_depth")),
    .max_parse_arena_size = NUM2SIZET(NARAKU_C_FIELD(hash, "max_parse_arena_size")),
    .max_parse_stack_size = NUM2SIZET(NARAKU_C_FIELD(hash, "max_parse_stack_size")),
    .max_nfa_size = NUM2SIZET(NARAKU_C_FIELD(hash, "max_nfa_size")),
  };
  return limits;
}

VALUE naraku_c_pattern_limits_new(const nk_pattern_limits_t* limits) {
  VALUE h = rb_hash_new();
  SET(h, "max_interval_bound", UINT2NUM(limits->max_interval_bound));
  SET(h, "max_parse_depth", UINT2NUM(limits->max_parse_depth));
  SET(h, "max_parse_arena_size", SIZET2NUM(limits->max_parse_arena_size));
  SET(h, "max_parse_stack_size", SIZET2NUM(limits->max_parse_stack_size));
  SET(h, "max_nfa_size", SIZET2NUM(limits->max_nfa_size));
  return h;
}

VALUE naraku_c_match_limits_new(const nk_match_limits_t* limits) {
  VALUE h = rb_hash_new();
  SET(h, "max_match_stack_size", SIZET2NUM(limits->max_match_stack_size));
  SET(h, "max_memo_table_size", SIZET2NUM(limits->max_memo_table_size));
  SET(h, "max_dfa_cache_size", SIZET2NUM(limits->max_dfa_cache_size));
  SET(h, "match_timeout_ns", ULL2NUM(limits->match_timeout_ns));
  return h;
}

void Init_naraku_limits(void) {
  VALUE mNaraku = rb_define_module("Naraku");
  VALUE mC = rb_define_module_under(mNaraku, "C");

  /*
   * The default limit of the largest number in an interval
   * (`NK_DEFAULT_MAX_INTERVAL_BOUND`), the `max_interval_bound` of an
   * `nk_pattern_limits_t`.
   */
  rb_define_const(mC, "DEFAULT_MAX_INTERVAL_BOUND", UINT2NUM(NK_DEFAULT_MAX_INTERVAL_BOUND));
  /*
   * The default limit of the deepest nesting of groups and character classes
   * (`NK_DEFAULT_MAX_PARSE_DEPTH`), the `max_parse_depth` of an
   * `nk_pattern_limits_t`.
   */
  rb_define_const(mC, "DEFAULT_MAX_PARSE_DEPTH", UINT2NUM(NK_DEFAULT_MAX_PARSE_DEPTH));
  /*
   * The default limit of the memory for the tree, in bytes
   * (`NK_DEFAULT_MAX_PARSE_ARENA_SIZE`), the `max_parse_arena_size` of an
   * `nk_pattern_limits_t`.
   */
  rb_define_const(mC, "DEFAULT_MAX_PARSE_ARENA_SIZE", SIZET2NUM(NK_DEFAULT_MAX_PARSE_ARENA_SIZE));
  /*
   * The default limit of the stack that parsing may use, in bytes
   * (`NK_DEFAULT_MAX_PARSE_STACK_SIZE`), the `max_parse_stack_size` of an
   * `nk_pattern_limits_t`. It is `SIZE_MAX`, which does not check the stack.
   */
  rb_define_const(mC, "DEFAULT_MAX_PARSE_STACK_SIZE", SIZET2NUM(NK_DEFAULT_MAX_PARSE_STACK_SIZE));
  /*
   * The default limit of the memory of the NFA of a pattern, in bytes
   * (`NK_DEFAULT_MAX_NFA_SIZE`), the `max_nfa_size` of an
   * `nk_pattern_limits_t`.
   */
  rb_define_const(mC, "DEFAULT_MAX_NFA_SIZE", SIZET2NUM(NK_DEFAULT_MAX_NFA_SIZE));
  /*
   * The default limit of the memory of the stacks of a matching, in bytes
   * (`NK_DEFAULT_MAX_MATCH_STACK_SIZE`), the `max_match_stack_size` of an
   * `nk_match_limits_t`.
   */
  rb_define_const(mC, "DEFAULT_MAX_MATCH_STACK_SIZE", SIZET2NUM(NK_DEFAULT_MAX_MATCH_STACK_SIZE));
  /*
   * The default limit of the memory of the memo table of a matching, in bytes
   * (`NK_DEFAULT_MAX_MEMO_TABLE_SIZE`), the `max_memo_table_size` of an
   * `nk_match_limits_t`.
   */
  rb_define_const(mC, "DEFAULT_MAX_MEMO_TABLE_SIZE", SIZET2NUM(NK_DEFAULT_MAX_MEMO_TABLE_SIZE));
  /*
   * The default limit of the memory of the states of each DFA of a matching,
   * in bytes (`NK_DEFAULT_MAX_DFA_CACHE_SIZE`), the `max_dfa_cache_size` of
   * an `nk_match_limits_t`.
   */
  rb_define_const(mC, "DEFAULT_MAX_DFA_CACHE_SIZE", SIZET2NUM(NK_DEFAULT_MAX_DFA_CACHE_SIZE));
  /*
   * The default timeout of a matching, in nanoseconds
   * (`NK_DEFAULT_MATCH_TIMEOUT_NS`), the `match_timeout_ns` of an
   * `nk_match_limits_t`. It is 0, no timeout.
   */
  rb_define_const(mC, "DEFAULT_MATCH_TIMEOUT_NS", ULL2NUM(NK_DEFAULT_MATCH_TIMEOUT_NS));
}
