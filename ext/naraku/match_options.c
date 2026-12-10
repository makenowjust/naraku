#include "naraku_ext.h"

#include <naraku/match_options.h>

// Not checked: the C API takes an invalid strategy.
nk_match_options_t naraku_c_match_options_get(VALUE value) {
  VALUE hash = naraku_c_struct(value, 3);
  nk_match_options_t options = {
    .memo_table = (nk_memo_table_strategy_t)NUM2INT(NARAKU_C_FIELD(hash, "memo_table")),
    .upgrade_len = NUM2SIZET(NARAKU_C_FIELD(hash, "upgrade_len")),
    .upgrade_ticks = NUM2SIZET(NARAKU_C_FIELD(hash, "upgrade_ticks")),
  };
  return options;
}

VALUE naraku_c_match_options_new(const nk_match_options_t* options) {
  VALUE h = rb_hash_new();
  rb_hash_aset(h, ID2SYM(rb_intern("memo_table")), INT2FIX(options->memo_table));
  rb_hash_aset(h, ID2SYM(rb_intern("upgrade_len")), SIZET2NUM(options->upgrade_len));
  rb_hash_aset(h, ID2SYM(rb_intern("upgrade_ticks")), SIZET2NUM(options->upgrade_ticks));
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
  rb_define_const(mC, "DEFAULT_UPGRADE_LEN", SIZET2NUM(NK_DEFAULT_UPGRADE_LEN));
  rb_define_const(mC, "DEFAULT_UPGRADE_TICKS", SIZET2NUM(NK_DEFAULT_UPGRADE_TICKS));
}
