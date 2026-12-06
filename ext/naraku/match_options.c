#include "naraku_ext.h"

#include <naraku/match_options.h>

// ============================================================================
//
// `Naraku::C`: the options of the matchings (`naraku/match_options.h`).
//
// ============================================================================

VALUE naraku_c_match_options_new(const nk_match_options_t* options) {
  VALUE h = rb_hash_new();
  rb_hash_aset(h, ID2SYM(rb_intern("memo_table")), INT2FIX(options->memo_table));
  return h;
}

#define DEFINE_CONSTANT(name) rb_define_const(mC, &(#name)[sizeof("NK_") - 1], INT2FIX(name))

void Init_naraku_match_options(void) {
  VALUE mNaraku = rb_define_module("Naraku");
  VALUE mC = rb_define_module_under(mNaraku, "C");

  DEFINE_CONSTANT(NK_MEMO_TABLE_STRATEGY_AUTO);
  DEFINE_CONSTANT(NK_MEMO_TABLE_STRATEGY_KEEP_ALL);
  DEFINE_CONSTANT(NK_MEMO_TABLE_STRATEGY_EVICT);
  DEFINE_CONSTANT(NK_MEMO_TABLE_STRATEGY_NONE);

  rb_define_const(mC, "DEFAULT_MEMO_TABLE_STRATEGY", INT2FIX(NK_DEFAULT_MEMO_TABLE_STRATEGY));
}
