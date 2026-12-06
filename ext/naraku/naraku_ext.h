#ifndef NARAKU_EXT_H
#define NARAKU_EXT_H

#include <ruby.h>

#include <naraku/encoding.h>
#include <naraku_prism.h>
#include <naraku/syntax.h>

#define NK_RBOOL(x) ((x) ? Qtrue : Qfalse)

extern VALUE rb_mNaraku;
extern VALUE rb_eNarakuError;
extern VALUE rb_eNarakuParseError;

NORETURN(void naraku_raise_error(nk_error_t err));

const nk_encoding_t* naraku_encoding_get(VALUE obj);

// The encoding for prism of the same name as `enc`, or `NULL`.
const nk_prism_encoding_t* naraku_prism_encoding_of(const nk_encoding_t* enc);

// The case folding of `[mode, locale]` (the values of `nk_case_fold_mode_t`
// and `nk_case_fold_locale_t`), as `Naraku::CaseFold#to_ext` gives it.
nk_case_fold_t naraku_case_fold_get(VALUE pair);

// The case folding as a `Naraku::CaseFold`.
VALUE naraku_case_fold_new(nk_case_fold_t case_fold);

void Init_naraku_encoding(void);
void Init_naraku_parser(void);

#endif  // NARAKU_EXT_H
