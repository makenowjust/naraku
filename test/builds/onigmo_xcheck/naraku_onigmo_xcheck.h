#ifndef NARAKU_ONIGMO_XCHECK_H
#define NARAKU_ONIGMO_XCHECK_H

#include <stdbool.h>
#include <stdint.h>

uint64_t counting_clock(void* user_data);
bool counting_interrupt_check(void* user_data);
extern uint64_t host_timeout_ns;

#define NARAKU_ONIGMO_XCLOCK counting_clock
#define NARAKU_ONIGMO_XINTERRUPT_CHECK counting_interrupt_check
#define NARAKU_ONIGMO_XTIMEOUT_NS host_timeout_ns

#endif  // NARAKU_ONIGMO_XCHECK_H
