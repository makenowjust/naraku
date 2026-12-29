#include <naraku/internal/engine/read.h>
#include <naraku/internal/engine/state.h>

#include <string.h>

#include "vm_dispatch.h"

typedef struct {
  size_t gap;
  size_t next;
  size_t last_exit;
} loop_scan_t;

// Out of the loop of `ink_vm_match_one_pass`, for which it would leave fewer registers.
static INK_NOINLINE size_t loop_scan(
  loop_scan_t* scan,
  const ink_insn_t* loop,
  const uint32_t* set,
  const uint8_t* table,
  const uint8_t* str,
  size_t len,
  size_t pos,
  size_t max
) {
  if (str[pos] >= 0x80) {
    scan->next = ink_loop_scan_next(pos, pos, len, len, &scan->gap);
    return pos;
  }
  size_t until = len - pos > max ? pos + max : len;
  size_t found = until - pos >= INK_BYTE_SET_SCAN_MIN ? ink_find_byte_not_in_ascii_set_rest(str, until, pos, set)
                                                      : ink_find_byte_not_in_ascii_set(str, until, pos, set);
  if (ink_insn_loop_scan(loop) == INK_LOOP_SCAN_EXITS) {
    for (size_t i = found; i > pos; i--) {
      if ((table[str[i - 1]] & 2) != 0) {
        scan->last_exit = i - 1;
        break;
      }
    }
  }
  scan->next = ink_loop_scan_next(pos, found, until, len, &scan->gap);
  return found;
}

INK_NOINLINE_COLD static nk_error_t one_pass_interrupt_point(const ink_program_body_t* prog, ink_match_state_t* st) {
  if (prog->fast_compile) {
    ink_program_add_ticks(st->program, INK_INTERRUPT_POINT_TICKS - st->interrupt.ticks);
  }
  st->interrupt.ticks = 0;
  nk_error_t err = ink_interrupt_point(&st->interrupt);
  if (err != NK_SUCCESS) {
    return err;
  }
  if (
    prog->fast_compile && st->program->full_compile_ops != NULL &&
    ink_program_accumulated_ticks(st->program) > st->match_options->upgrade_ticks
  ) {
    return INK_ERR_UPGRADE_NEEDED;
  }
  return NK_SUCCESS;
}

// It ticks where `ink_vm_run` would, so that both reach the same interrupt points.
VM_LOOP_ATTRIBUTES INK_VM_DIRECT_CALLS_ONLY nk_error_t ink_vm_match_one_pass(
  const ink_program_body_t* prog,
  ink_match_state_t* st,
  const uint8_t* str,
  size_t len,
  size_t start,
  size_t end_of_previous_match,
  nk_match_t* match,
  bool* matched
) {
  nk_scheme_t s = prog->enc->scheme;
  bool ascii = (prog->scheme_flags & NK_SCHEME_FLAG_ASCII_COMPATIBLE) != 0;
  nk_span_t groups[INK_ONE_PASS_MAX_GROUPS + 1];
  for (size_t i = 1; i <= prog->num_captures; i++) {
    groups[i] = (nk_span_t){NK_UNSET, NK_UNSET};
  }
  const ink_insn_t* insns = prog->insns;
  const ink_insn_t* pc = insns;
  size_t pos = start;
  size_t ticks_left = INK_INTERRUPT_POINT_TICKS - st->interrupt.ticks;
  nk_error_t err = NK_SUCCESS;

#if VM_THREADED
#define LABEL(NAME) &&L_##NAME,
#define UNSUPPORTED(NAME) &&fail,
  static const void* const labels[INK_OP_ALL_COUNT] = {INK_ONE_PASS_INSNS(LABEL, LABEL, UNSUPPORTED)};
#undef UNSUPPORTED
#undef LABEL
#endif
#define TICK()                                                                  \
  do {                                                                          \
    if (UNLIKELY(--ticks_left == 0)) {                                          \
      ticks_left = INK_INTERRUPT_POINT_TICKS;                                   \
      if (UNLIKELY((err = one_pass_interrupt_point(prog, st)) != NK_SUCCESS)) { \
        goto end;                                                               \
      }                                                                         \
    }                                                                           \
  } while (0)

  DISPATCH();
  VM_BEGIN

  INSN(MATCH) {
    if (match != NULL) {
      match->captures[0] = (nk_span_t){start, pos};
      // Avoid a variable-size memcpy for a few captures.
      switch (prog->num_captures) {
        case 6:
          match->captures[6] = groups[6];
          INK_FALLTHROUGH;
        case 5:
          match->captures[5] = groups[5];
          INK_FALLTHROUGH;
        case 4:
          match->captures[4] = groups[4];
          INK_FALLTHROUGH;
        case 3:
          match->captures[3] = groups[3];
          INK_FALLTHROUGH;
        case 2:
          match->captures[2] = groups[2];
          INK_FALLTHROUGH;
        case 1:
          match->captures[1] = groups[1];
          break;
        case 0:
          break;
        default:
          memcpy(match->captures + 1, groups + 1, prog->num_captures * sizeof(nk_span_t));
      }
      match->tried_at = start;
    }
    *matched = true;
    goto end;
  }

  INSN(JUMP) {
    TICK();
    pc = insns + ARG(JUMP, TARGET);
    DISPATCH();
  }

  // Greedy: where the run of the set stops at a character after which the loop
  // cannot go on, it goes back to its last exit, which only a match follows.
  INSN(LOOP_SET) {
    const uint8_t* table = ink_str_bytes(prog, ARG(LOOP_SET, PEEK));
    const ink_code_set_t* set = &prog->sets[ARG(LOOP_SET, SET)];
    // Without the match, the program is `one_pass_exists`, where an exit ends the try.
    if (UNLIKELY(match == NULL) && (table[pos < len ? str[pos] : INK_PEEK_SIZE - 1] & 2) != 0) {
      NEXT_OF(LOOP_SET);
    }
    size_t last_exit = SIZE_MAX;
    loop_scan_t scan;
    scan.gap = INK_LOOP_SCAN_GAP;
    size_t scan_at = SIZE_MAX;
    if (ink_insn_loop_scan(pc) != INK_LOOP_SCAN_NONE) {
      size_t from = pos;
      // Leave the character at the next interrupt point to TICK.
      size_t until = len - pos >= ticks_left ? pos + (ticks_left - 1) : len;
      pos = ink_scan_ascii_set(str, until, pos, set->ascii, INK_LOOP_SCAN_INLINE);
      ticks_left -= pos - from;
      // An exit here supersedes every earlier exit in the scanned run.
      if (NARAKU_LIKELY(table[pos < len ? str[pos] : INK_PEEK_SIZE - 1] == 2)) {
        NEXT_OF(LOOP_SET);
      }
      if (ink_insn_loop_scan(pc) == INK_LOOP_SCAN_EXITS) {
        for (size_t i = pos; i > from; i--) {
          if ((table[str[i - 1]] & 2) != 0) {
            last_exit = i - 1;
            break;
          }
        }
      }
      scan_at = ink_loop_scan_next(from, pos, until, len, &scan.gap);
    }
    for (;;) {
      if (pos >= scan_at && pos < len) {
        scan.last_exit = last_exit;
        size_t found = loop_scan(&scan, pc, set->ascii, table, str, len, pos, ticks_left - 1);
        last_exit = scan.last_exit;
        scan_at = scan.next;
        ticks_left -= found - pos;
        pos = found;
        continue;
      }
      uint8_t ways = table[pos < len ? str[pos] : INK_PEEK_SIZE - 1];
      if ((ways & 1) != 0 && pos < len) {
        size_t clen;
        if (ink_set_has(set, ink_read_char(s, ascii, str, len, pos, &clen))) {
          if ((ways & 2) != 0) {
            last_exit = pos;
          }
          TICK();
          pos += clen;
          continue;
        }
      }
      if ((ways & 2) != 0) {
        NEXT_OF(LOOP_SET);
      }
      if (last_exit == SIZE_MAX) {
        goto fail;
      }
      TICK();
      pos = last_exit;
      NEXT_OF(LOOP_SET);
    }
  }

  INSN(SPLIT_PEEK) {
    const uint8_t* table = ink_str_bytes(prog, ARG(SPLIT_PEEK, PEEK));
    uint8_t ways = table[pos < len ? str[pos] : INK_PEEK_SIZE - 1];
    if ((ways & 1) != 0) {
      NEXT();
    }
    if (ways == 0) {
      goto fail;
    }
    TICK();
    pc = insns + ARG(SPLIT_PEEK, TARGET);
    DISPATCH();
  }

  INSN(MEMO) {
    NEXT();
  }

  INSN(STR) {
    const uint8_t* bytes = ink_str_bytes(prog, ARG(STR, STR));
    size_t n = prog->strs[ARG(STR, STR)].len;
    if (len - pos < n || !ink_str_matches(str + pos, bytes, n)) {
      goto fail;
    }
    pos += n;
    NEXT();
  }

  INSN(SET) {
    if (pos >= len) {
      goto fail;
    }
    size_t clen;
    uint32_t c = ink_read_char(s, ascii, str, len, pos, &clen);
    if (!ink_set_has(&prog->sets[ARG(SET, SET)], c)) {
      goto fail;
    }
    pos += clen;
    NEXT();
  }

  INSN(ANY) {
    if (pos >= len) {
      goto fail;
    }
    size_t clen;
    ink_read_char(s, ascii, str, len, pos, &clen);
    pos += clen;
    NEXT();
  }

  INSN(ANY_BUT_NEWLINE) {
    if (pos >= len) {
      goto fail;
    }
    size_t clen;
    if (ink_read_char(s, ascii, str, len, pos, &clen) == INK_NEWLINE) {
      goto fail;
    }
    pos += clen;
    NEXT();
  }

  INSN(STR_FOLD) {
    pos = ink_str_fold_end(prog, s, ascii, pc, str, len, pos);
    if (pos == SIZE_MAX) {
      goto fail;
    }
    NEXT();
  }

  INSN(BEGIN_LINE) {
    if (pos != 0 && (pos == len || ink_char_before(s, ascii, str, len, pos) != INK_NEWLINE)) {
      goto fail;
    }
    NEXT();
  }

  INSN(END_LINE) {
    size_t clen;
    if (pos != len && ink_read_char(s, ascii, str, len, pos, &clen) != INK_NEWLINE) {
      goto fail;
    }
    NEXT();
  }

  INSN(BEGIN_STRING) {
    if (pos != 0) {
      goto fail;
    }
    NEXT();
  }

  INSN(END_STRING) {
    if (pos != len) {
      goto fail;
    }
    NEXT();
  }

  INSN(END_STRING_LOOSE) {
    if (!ink_end_string_loose(s, ascii, str, len, pos)) {
      goto fail;
    }
    NEXT();
  }

  INSN(END_PREVIOUS_MATCH) {
    if (pos != end_of_previous_match) {
      goto fail;
    }
    NEXT();
  }

  INSN(PEEK) {
    const uint8_t* table = ink_str_bytes(prog, ARG(PEEK, PEEK));
    if ((table[pos < len ? str[pos] : INK_PEEK_SIZE - 1] & 1) == 0) {
      goto fail;
    }
    NEXT();
  }

  INSN(WORD_BOUNDARY) {
    if (!ink_word_boundary(&prog->sets[ARG(WORD_BOUNDARY, WORD)], s, ascii, str, len, pos)) {
      goto fail;
    }
    NEXT();
  }

  INSN(NOT_WORD_BOUNDARY) {
    if (ink_word_boundary(&prog->sets[ARG(NOT_WORD_BOUNDARY, WORD)], s, ascii, str, len, pos)) {
      goto fail;
    }
    NEXT();
  }

  // A try that begins a group ends it before the match, as no jump leaves the
  // code of a group.
  INSN(CAPTURE_BEGIN) {
    groups[ARG(CAPTURE_BEGIN, GROUP)].begin = pos;
    NEXT();
  }

  INSN(CAPTURE_END) {
    groups[ARG(CAPTURE_END, GROUP)].end = pos;
    NEXT();
  }

  INSN(FAIL) {
    goto fail;
  }

  VM_END

fail:
  // The bottom choice.
  TICK();
end:
  ink_vm_save_ticks(prog, st, ticks_left);
  return err;

#undef TICK
}
