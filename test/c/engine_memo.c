#include "test_support.h"

#include <naraku/engine.h>
#include <naraku/error.h>
#include <naraku/internal/engine.h>
#include <naraku/internal/engine_state.h>

#include <string.h>

static nk_program_t* compile(const char* source) {
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "the encoding cache")) {
    return NULL;
  }
  const uint8_t* bytes = (const uint8_t*)source;
  nk_pattern_t* pattern = NULL;
  nk_program_t* prog = NULL;
  nk_error_t err = nk_pattern_new(
    bytes,
    bytes + strlen(source),
    &nk_encoding_utf_8,
    nk_pattern_options_default(),
    cache,
    NULL,
    &pattern,
    &prog
  );
  if (CHECK_EQ(err, NK_SUCCESS, "nk_pattern_new of %s", source)) {
    if (prog == NULL) {
      err = nk_program_new(pattern, &nk_encoding_utf_8, cache, NULL, &prog);
    }
    CHECK(err == NK_SUCCESS && prog != NULL, "the program of %s", source);
    nk_pattern_free(pattern);
  }
  nk_encoding_cache_free(cache);
  return prog;
}

static size_t check_match_at(const nk_program_t* prog, nk_match_state_t* state, const uint8_t* str, size_t len) {
  size_t captures[4];
  nk_match_t match = {.captures = captures, .tried_at = 0};
  bool matched = false;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  ink_match_state_set_engine(state, INK_ENGINE_BACKTRACK);
  ink_match_state_set_memo_mode(state, INK_MEMO_ALWAYS);
  nk_error_t err = cache == NULL ? NK_ERR_MEMORY_ALLOCATION_FAILED
                                 : nk_match_at(prog, NULL, state, cache, str, len, 0, &match, &matched);
  nk_encoding_cache_free(cache);
  CHECK_EQ(err, NK_SUCCESS, "%zu bytes: the error", len);
  if (CHECK(matched, "%zu bytes: a match", len)) {
    CHECK_EQ(captures[0], 0, "%zu bytes: the beginning", len);
    CHECK_EQ(captures[1], len, "%zu bytes: the end", len);
  }
  return ink_match_state_memo_visits(state);
}

static void test_stack_freed_when_the_memo_table_stops(const void* arg) {
  (void)arg;
  nk_program_t* prog = compile("(**max_match_stack_size=16384)(**memo_table=evict)\\A(a)(?>[ab]*)c\\1");
  if (prog == NULL) {
    return;
  }
  enum { LONG_LEN = 1002, SHORT_LEN = 12 };
  uint8_t str[LONG_LEN];
  memset(str, 'a', LONG_LEN);
  str[LONG_LEN - 2] = 'c';
  nk_match_state_t short_state = {0};
  CHECK(
    check_match_at(prog, &short_state, str + LONG_LEN - SHORT_LEN, SHORT_LEN) > 0,
    "the visits of the short string"
  );
  const ink_match_state_t* st = ink_match_state_of(&short_state);
  CHECK(st->extra != NULL && st->extra->memo.stack != NULL, "the stack of the waiting keys without a stop");
  nk_match_state_destroy(&short_state);
  nk_match_state_t state = {0};
  CHECK(check_match_at(prog, &state, str, LONG_LEN) > 0, "the visits of the long string");
  st = ink_match_state_of(&state);
  if (CHECK(st->extra != NULL, "the memo table of the long string")) {
    CHECK(st->extra->memo.stack == NULL, "the stack of the waiting keys after the stop");
    CHECK_EQ(st->extra->memo.stack_cap, 0, "the capacity of the stack after the stop");
  }
  nk_match_state_destroy(&state);
  nk_program_free(prog);
}

void engine_memo_register(test_add_fn_t add) {
  add("engine_memo/stack_freed_when_the_memo_table_stops", test_stack_freed_when_the_memo_table_stops, NULL);
}
