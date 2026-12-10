#ifndef NARAKU_XJMP_H
#define NARAKU_XJMP_H

#include <setjmp.h>

void counting_longjmp(jmp_buf env, int val);

#define NARAKU_XJMP_BUF jmp_buf
#define NARAKU_XSETJMP(env) setjmp(env)
#define NARAKU_XLONGJMP(env, val) counting_longjmp((env), (val))

#endif  // NARAKU_XJMP_H
