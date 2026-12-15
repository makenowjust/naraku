#include "naraku_ext.h"

#include <naraku/match_options.h>

void Init_naraku_match_options(void) {
  VALUE mNaraku = rb_define_module("Naraku");
  VALUE mC = rb_define_module_under(mNaraku, "C");

  rb_define_const(mC, "DEFAULT_MEMO_TABLE_STRATEGY", INT2FIX(NK_DEFAULT_MEMO_TABLE_STRATEGY));
  rb_define_const(mC, "DEFAULT_UPGRADE_LEN", SIZET2NUM(NK_DEFAULT_UPGRADE_LEN));
  rb_define_const(mC, "DEFAULT_UPGRADE_TICKS", SIZET2NUM(NK_DEFAULT_UPGRADE_TICKS));
}
