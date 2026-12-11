#include <naraku_onigmo.h>

#include "naraku_onigmo_xcheck.h"

#include <stdio.h>
#include <string.h>

static int failures;

static void check(int ok, const char* what) {
  if (!ok) {
    fprintf(stderr, "failed: %s\n", what);
    failures++;
  }
}

static uint64_t now;
static uint64_t step;
static size_t clock_calls;
static size_t interrupt_after;
static size_t interrupt_calls;
uint64_t host_timeout_ns;

uint64_t counting_clock(void* user_data) {
  check(user_data == NULL, "the clock takes NULL");
  clock_calls++;
  uint64_t t = now;
  now += step;
  return t;
}

bool counting_interrupt_check(void* user_data) {
  check(user_data == NULL, "the interrupt check takes NULL");
  return ++interrupt_calls > interrupt_after;
}

static void reset(uint64_t clock_step, uint64_t timeout_ns, size_t interrupt_at) {
  now = 1000;
  step = clock_step;
  clock_calls = 0;
  interrupt_after = interrupt_at;
  interrupt_calls = 0;
  host_timeout_ns = timeout_ns;
}

static OnigRegex new_regex(const char* source) {
  OnigRegex reg = NULL;
  const OnigUChar* p = (const OnigUChar*)source;
  int r = onig_new(&reg, p, p + strlen(source), ONIG_OPTION_NONE, ONIG_ENCODING_UTF_8, ONIG_SYNTAX_RUBY, NULL);
  check(r == ONIG_NORMAL, source);
  return reg;
}

#define LONG_PATTERN "\\A(a)(?:\\1|ab)*c"
static OnigUChar subject[1 << 18];

static OnigPosition search(OnigRegex reg) {
  return onig_search(
    reg,
    subject,
    subject + sizeof(subject),
    subject,
    subject + sizeof(subject),
    NULL,
    ONIG_OPTION_NONE
  );
}

static OnigPosition match(OnigRegex reg) {
  return onig_match(reg, subject, subject + sizeof(subject), subject, NULL, ONIG_OPTION_NONE);
}

int main(void) {
  memset(subject, 'a', sizeof(subject));
  OnigRegex reg = new_regex(LONG_PATTERN);
  OnigRegex quick = new_regex("b");
  OnigRegex switched = new_regex("(*timeout=1)" LONG_PATTERN);
  if (reg == NULL || quick == NULL || switched == NULL) {
    return 1;
  }
  check(reg->timelimit == 0, "a new regex has no timelimit");

  reset(1, 0, SIZE_MAX);
  check(search(reg) == ONIG_MISMATCH, "no timeout without the timeouts");
  check(clock_calls == 0, "no clock without the timeouts");
  check(interrupt_calls > 8, "the interrupt check without the timeouts");

  reset(1, 0, SIZE_MAX);
  reg->timelimit = 5;
  check(search(reg) == ONIGERR_TIMEOUT, "the timelimit stops a search");
  check(clock_calls == 7, "the clock until the timelimit");

  reset(1, 0, SIZE_MAX);
  check(match(reg) == ONIGERR_TIMEOUT, "the timelimit stops a match");
  check(clock_calls == 7, "the clock until the timelimit of a match");

  reset(1, 3, SIZE_MAX);
  reg->timelimit = 0;
  check(search(reg) == ONIGERR_TIMEOUT, "the timeout of the host stops a search");
  check(clock_calls == 5, "the clock until the timeout of the host");

  reset(1, 3, SIZE_MAX);
  reg->timelimit = 5;
  check(search(reg) == ONIGERR_TIMEOUT, "the timelimit over the timeout of the host");
  check(clock_calls == 7, "the clock until the timelimit, not the timeout of the host");

  reset(1000000000, 0, SIZE_MAX);
  switched->timelimit = 2000000000;
  check(search(switched) == ONIGERR_TIMEOUT, "the timelimit, longer than the timeout of the switch");
  check(clock_calls == 4, "the clock until the timelimit longer than the switch");

  reset(1000000000, 0, SIZE_MAX);
  switched->timelimit = 500000000;
  check(search(switched) == ONIGERR_TIMEOUT, "the timelimit, shorter than the timeout of the switch");
  check(clock_calls == 2, "the clock until the timelimit shorter than the switch");

  reset(1000000000, 2000000000, SIZE_MAX);
  switched->timelimit = 0;
  check(search(switched) == ONIGERR_TIMEOUT, "the timeout of the host, longer than the timeout of the switch");
  check(clock_calls == 4, "the clock until the timeout of the host longer than the switch");

  reset(1000000000, 0, SIZE_MAX);
  check(search(switched) == ONIGERR_TIMEOUT, "the timeout of the switch alone stops a search");
  check(clock_calls == 3, "the clock until the timeout of the switch alone");

  reset(1000000000, 0, SIZE_MAX);
  check(match(switched) == ONIGERR_TIMEOUT, "the timeout of the switch alone stops a match");
  check(clock_calls == 3, "the clock until the timeout of the switch alone in a match");

  reset(1, 0, 3);
  reg->timelimit = 0;
  check(search(reg) == ONIGERR_TIMEOUT, "the interrupt check stops a search");
  check(interrupt_calls == 4, "the interrupt check until it stops");

  reset(1, 0, 3);
  reg->timelimit = 1000;
  check(search(reg) == ONIGERR_TIMEOUT, "the interrupt check stops a search with a timelimit");
  check(interrupt_calls == 4, "the interrupt check until it stops, with a timelimit");

  reset(1000, 1, 0);
  const OnigUChar* b = (const OnigUChar*)"ab";
  check(onig_search(quick, b, b + 2, b, b + 2, NULL, ONIG_OPTION_NONE) == 1, "a quick search");
  check(clock_calls == 0 && interrupt_calls == 0, "a quick search never checks");

  reg->timelimit = 5;
  OnigRegex copy = NULL;
  check(onig_reg_copy(&copy, reg) == ONIG_NORMAL, "onig_reg_copy");
  if (copy != NULL) {
    check(copy->timelimit == 5, "the copy has the timelimit");
    reset(1, 0, SIZE_MAX);
    check(search(copy) == ONIGERR_TIMEOUT, "the timelimit of the copy stops a search");
    check(clock_calls == 7, "the clock until the timelimit of the copy");
    onig_free(copy);
  }

  onig_free(switched);
  onig_free(quick);
  onig_free(reg);
  if (failures == 0) {
    printf("the API of Onigmo checks by NARAKU_ONIGMO_XCHECK\n");
  }
  return failures == 0 ? 0 : 1;
}
