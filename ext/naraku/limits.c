#include "naraku_ext.h"

#include <naraku/limits.h>

#define SET(h, key, value) rb_hash_aset((h), ID2SYM(rb_intern(key)), (value))

nk_pattern_limits_t naraku_c_pattern_limits_get(VALUE value) {
  VALUE hash = naraku_c_struct(value, 9);
  nk_pattern_limits_t limits = {
    .max_interval_bound = NUM2UINT(NARAKU_C_FIELD(hash, "max_interval_bound")),
    .max_parse_depth = NUM2UINT(NARAKU_C_FIELD(hash, "max_parse_depth")),
    .max_parse_arena_size = NUM2SIZET(NARAKU_C_FIELD(hash, "max_parse_arena_size")),
    .max_parse_stack_size = NUM2SIZET(NARAKU_C_FIELD(hash, "max_parse_stack_size")),
    .max_nfa_size = NUM2SIZET(NARAKU_C_FIELD(hash, "max_nfa_size")),
    .max_dfa_cache_size = NUM2SIZET(NARAKU_C_FIELD(hash, "max_dfa_cache_size")),
    .max_pike_cache_size = NUM2SIZET(NARAKU_C_FIELD(hash, "max_pike_cache_size")),
    .max_alphabet_classes = NUM2UINT(NARAKU_C_FIELD(hash, "max_alphabet_classes")),
    .max_alphabet_builtins = NUM2UINT(NARAKU_C_FIELD(hash, "max_alphabet_builtins")),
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
  SET(h, "max_dfa_cache_size", SIZET2NUM(limits->max_dfa_cache_size));
  SET(h, "max_pike_cache_size", SIZET2NUM(limits->max_pike_cache_size));
  SET(h, "max_alphabet_classes", UINT2NUM(limits->max_alphabet_classes));
  SET(h, "max_alphabet_builtins", UINT2NUM(limits->max_alphabet_builtins));
  return h;
}

nk_match_limits_t naraku_c_match_limits_get(VALUE value) {
  VALUE hash = naraku_c_struct(value, 3);
  nk_match_limits_t limits = {
    .max_match_stack_size = NUM2SIZET(NARAKU_C_FIELD(hash, "max_match_stack_size")),
    .max_memo_table_size = NUM2SIZET(NARAKU_C_FIELD(hash, "max_memo_table_size")),
    .match_timeout_ns = NUM2ULL(NARAKU_C_FIELD(hash, "match_timeout_ns")),
  };
  return limits;
}

VALUE naraku_c_match_limits_new(const nk_match_limits_t* limits) {
  VALUE h = rb_hash_new();
  SET(h, "max_match_stack_size", SIZET2NUM(limits->max_match_stack_size));
  SET(h, "max_memo_table_size", SIZET2NUM(limits->max_memo_table_size));
  SET(h, "match_timeout_ns", ULL2NUM(limits->match_timeout_ns));
  return h;
}

void Init_naraku_limits(void) {
  VALUE mNaraku = rb_define_module("Naraku");
  VALUE mC = rb_define_module_under(mNaraku, "C");

  rb_define_const(mC, "DEFAULT_MAX_INTERVAL_BOUND", UINT2NUM(NK_DEFAULT_MAX_INTERVAL_BOUND));
  rb_define_const(mC, "DEFAULT_MAX_PARSE_DEPTH", UINT2NUM(NK_DEFAULT_MAX_PARSE_DEPTH));
  rb_define_const(mC, "DEFAULT_MAX_PARSE_ARENA_SIZE", SIZET2NUM(NK_DEFAULT_MAX_PARSE_ARENA_SIZE));
  rb_define_const(mC, "DEFAULT_MAX_PARSE_STACK_SIZE", SIZET2NUM(NK_DEFAULT_MAX_PARSE_STACK_SIZE));
  rb_define_const(mC, "DEFAULT_MAX_NFA_SIZE", SIZET2NUM(NK_DEFAULT_MAX_NFA_SIZE));
  rb_define_const(mC, "DEFAULT_MAX_DFA_CACHE_SIZE", SIZET2NUM(NK_DEFAULT_MAX_DFA_CACHE_SIZE));
  rb_define_const(mC, "DEFAULT_MAX_PIKE_CACHE_SIZE", SIZET2NUM(NK_DEFAULT_MAX_PIKE_CACHE_SIZE));
  rb_define_const(mC, "DEFAULT_MAX_ALPHABET_CLASSES", UINT2NUM(NK_DEFAULT_MAX_ALPHABET_CLASSES));
  rb_define_const(mC, "DEFAULT_MAX_ALPHABET_BUILTINS", UINT2NUM(NK_DEFAULT_MAX_ALPHABET_BUILTINS));
  rb_define_const(mC, "DEFAULT_MAX_MATCH_STACK_SIZE", SIZET2NUM(NK_DEFAULT_MAX_MATCH_STACK_SIZE));
  rb_define_const(mC, "DEFAULT_MAX_MEMO_TABLE_SIZE", SIZET2NUM(NK_DEFAULT_MAX_MEMO_TABLE_SIZE));
  rb_define_const(mC, "DEFAULT_MATCH_TIMEOUT_NS", ULL2NUM(NK_DEFAULT_MATCH_TIMEOUT_NS));
}
