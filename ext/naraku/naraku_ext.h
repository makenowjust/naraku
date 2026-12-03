#ifndef NARAKU_EXT_H
#define NARAKU_EXT_H

#include <ruby.h>

#include <naraku_encoding.h>
#include <naraku_prism.h>
#include <naraku_syntax.h>

#define NK_RBOOL(x) ((x) ? Qtrue : Qfalse)

extern VALUE rb_mNaraku;
extern VALUE rb_eNarakuError;
extern VALUE rb_eNarakuParseError;

NORETURN(void naraku_raise_error(nk_error_t err));

const nk_encoding_t* naraku_encoding_get(VALUE obj);

void Init_naraku_encoding(void);
void Init_naraku_parser(void);

#endif  // NARAKU_EXT_H
