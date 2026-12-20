#include "test_support.h"

#include <naraku/engine.h>
#include <naraku/internal/engine/engine.h>
#include <naraku/internal/engine/interrupt.h>
#include <naraku/internal/engine/state.h>

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define UNWRITTEN ((size_t)0x5a5a5a5a)
#define MAX_GROUPS 2
#define MAX_MATCHES 3

typedef enum { UTF_8, SHIFT_JIS } encoding_t;

static const nk_encoding_t* encoding_of(encoding_t enc) {
  return enc == SHIFT_JIS ? &nk_encoding_shift_jis : &nk_encoding_utf_8;
}

static const char* const encoding_names[] = {"UTF-8", "Shift_JIS"};

static nk_program_t* compile(const char* source, encoding_t enc, bool fast, nk_encoding_cache_t* cache) {
  nk_pattern_options_t options = nk_pattern_options_default();
  options.match_options.upgrade_len = fast ? SIZE_MAX : 0;
  options.match_options.upgrade_ticks = fast ? SIZE_MAX : 0;
  nk_pattern_t* pattern = NULL;
  nk_program_t* program = NULL;
  nk_error_t err =
    nk_pattern_new((const uint8_t*)source, strlen(source), encoding_of(enc), options, cache, NULL, &pattern, &program);
  if (!CHECK_EQ(err, NK_SUCCESS, "nk_pattern_new of /%s/", source)) {
    return NULL;
  }
  if (program == NULL) {
    err = nk_program_new(pattern, encoding_of(enc), cache, NULL, &program);
  }
  nk_pattern_free(pattern);
  CHECK(err == NK_SUCCESS && program != NULL, "the program of /%s/", source);
  return program;
}

typedef enum { NO_FAST_COMPILE = -1, NOT_ONE_PASS, ONE_PASS } one_pass_t;

typedef struct {
  const char* source;
  encoding_t enc;
  one_pass_t fast;
  one_pass_t full;
} one_pass_case_t;

static const one_pass_case_t ONE_PASS_CASES[] = {
  {"(\\d+)-(\\d+)", UTF_8, ONE_PASS, ONE_PASS},
  {"(\\w+)@(\\w+)\\.com", UTF_8, ONE_PASS, ONE_PASS},
  {"hel+", UTF_8, ONE_PASS, ONE_PASS},
  {"(?=a)", UTF_8, ONE_PASS, ONE_PASS},
  {"\\bfoo\\b", UTF_8, ONE_PASS, ONE_PASS},
  {"(?i)(ss)(\\d+)", UTF_8, ONE_PASS, ONE_PASS},
  {"(\\d+)", UTF_8, ONE_PASS, ONE_PASS},
  {"A(\\d+)", SHIFT_JIS, ONE_PASS, ONE_PASS},
  {"\\A[a-z]+\\z", UTF_8, NOT_ONE_PASS, NOT_ONE_PASS},
  {"\\d+$", UTF_8, NOT_ONE_PASS, NOT_ONE_PASS},
  {"a*a", UTF_8, NOT_ONE_PASS, NOT_ONE_PASS},
  {"\\d+\\d", UTF_8, NOT_ONE_PASS, NOT_ONE_PASS},
  {"(a|ab)c", UTF_8, NOT_ONE_PASS, NOT_ONE_PASS},
  {"x(?:a|b)y", UTF_8, NOT_ONE_PASS, ONE_PASS},
  {"(?>a)", UTF_8, NOT_ONE_PASS, NOT_ONE_PASS},
  {"(?~a)", UTF_8, NO_FAST_COMPILE, NOT_ONE_PASS},
  {"(?i)(k+)-", UTF_8, NOT_ONE_PASS, NOT_ONE_PASS},
  {"(\xE3\x81\x82+)\xE3\x81\x84", UTF_8, NOT_ONE_PASS, NOT_ONE_PASS},
  {"(\x83\x41+)\x83\x43", SHIFT_JIS, NOT_ONE_PASS, NOT_ONE_PASS},
};

static void test_one_pass_programs(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "the encoding cache")) {
    return;
  }
  for (size_t i = 0; i < sizeof(ONE_PASS_CASES) / sizeof(ONE_PASS_CASES[0]); i++) {
    const one_pass_case_t* c = &ONE_PASS_CASES[i];
    for (int fast = 0; fast < 2; fast++) {
      nk_program_t* program = compile(c->source, c->enc, fast != 0, cache);
      if (program == NULL) {
        continue;
      }
      const ink_program_body_t* body = ink_program_body(program);
      one_pass_t want = fast != 0 ? c->fast : c->full;
      if (want == NO_FAST_COMPILE) {
        CHECK(!body->fast_compile, "/%s/ has no fast compile", c->source);
      } else {
        CHECK_EQ(body->fast_compile, fast != 0, "the compile of /%s/", c->source);
        CHECK_EQ(
          body->one_pass,
          want == ONE_PASS,
          "/%s/ in %s by the %s compile",
          c->source,
          encoding_names[c->enc],
          fast != 0 ? "fast" : "full"
        );
      }
      nk_program_free(program);
    }
  }
  nk_encoding_cache_free(cache);
}

typedef struct {
  const char* source;
  bool fast_compile;
  bool exists;
} one_pass_exists_case_t;

static const one_pass_exists_case_t ONE_PASS_EXISTS_CASES[] = {
  {"\\d{4}", true, true},
  {"\\w+", false, true},
  {"(\\w+)", true, true},
  {"a\\d+", true, true},
  {"\\d+x", true, false},
  {"\\d+-\\d+", true, false},
  {"[a-z]+\\d", true, false},
  {"a*a", true, false},
  {"(a|ab)c", true, false},
};

static void test_one_pass_exists_programs(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "the encoding cache")) {
    return;
  }
  for (size_t i = 0; i < sizeof(ONE_PASS_EXISTS_CASES) / sizeof(ONE_PASS_EXISTS_CASES[0]); i++) {
    const one_pass_exists_case_t* c = &ONE_PASS_EXISTS_CASES[i];
    for (int fast = 0; fast < 2; fast++) {
      nk_program_t* program = compile(c->source, UTF_8, fast != 0, cache);
      if (program == NULL) {
        continue;
      }
      const ink_program_body_t* body = ink_program_body(program);
      const char* name = fast != 0 ? "fast" : "full";
      CHECK_EQ(body->fast_compile, fast != 0 && c->fast_compile, "the %s compile of /%s/", name, c->source);
      CHECK_EQ(body->one_pass_exists, c->exists, "/%s/ by the %s compile", c->source, name);
      nk_program_free(program);
    }
  }
  nk_encoding_cache_free(cache);
}

typedef struct {
  const char* source;
  encoding_t enc;
  const char* str;
  size_t num_groups;
  size_t num_matches;
  nk_span_t matches[MAX_MATCHES][MAX_GROUPS + 1];
  size_t at;
  nk_span_t at_match[MAX_GROUPS + 1];
  nk_span_t backward[MAX_GROUPS + 1];
} result_case_t;

// The first tries of the first two fail after they have set the first group.
static const result_case_t RESULT_CASES[] = {
  {"(\\d+)-(\\d+)",
   UTF_8,
   "1-x 12-345 6-7",
   2,
   2,
   {{{4, 10}, {4, 6}, {7, 10}}, {{11, 14}, {11, 12}, {13, 14}}},
   5,
   {{5, 10}, {5, 6}, {7, 10}},
   {{11, 14}, {11, 12}, {13, 14}}},
  {"(\\d+)-(\\d+)",
   UTF_8,
   "12-x 34-y",
   2,
   0,
   {{{NK_UNSET, NK_UNSET}}},
   0,
   {{NK_UNSET, NK_UNSET}},
   {{NK_UNSET, NK_UNSET}}},
  {"(?u)(\\w+)@(\\w+)\\.com",
   UTF_8,
   "x \xE3\x81\x82@\xE3\x81\x84.com y",
   2,
   1,
   {{{2, 13}, {2, 5}, {6, 9}}},
   2,
   {{2, 13}, {2, 5}, {6, 9}},
   {{2, 13}, {2, 5}, {6, 9}}},
  // The needle `@` is the second byte of U+30A1.
  {"(\\w+)@(\\w+)\\.com",
   SHIFT_JIS,
   "x\x83\x40y.com z@b.com",
   2,
   1,
   {{{9, 16}, {9, 10}, {11, 12}}},
   9,
   {{9, 16}, {9, 10}, {11, 12}},
   {{9, 16}, {9, 10}, {11, 12}}},
  // `A` is the second byte of U+30A2.
  {"A(\\d+)",
   SHIFT_JIS,
   "\x83\x41"
   "12A3",
   1,
   1,
   {{{4, 6}, {5, 6}}},
   4,
   {{4, 6}, {5, 6}},
   {{4, 6}, {5, 6}}},
  {"(?i)(ss)(\\d+)",
   UTF_8,
   "xSs1 sS22",
   2,
   2,
   {{{1, 4}, {1, 3}, {3, 4}}, {{5, 9}, {5, 7}, {7, 9}}},
   5,
   {{5, 9}, {5, 7}, {7, 9}},
   {{5, 9}, {5, 7}, {7, 9}}},
  {"hel+", UTF_8, "help hell hello", 0, 3, {{{0, 3}}, {{5, 9}}, {{10, 14}}}, 5, {{5, 9}}, {{10, 14}}},
};

typedef enum { BY_ONE_PASS, BY_VM, BY_PIKE } path_t;

static const char* const path_names[] = {"one-pass", "the virtual machine", "the Pike VM"};

static void set_path(ink_match_state_t* state, path_t path) {
  if (path == BY_VM) {
    ink_match_state_set_memo_mode(state, INK_MEMO_NEVER);
  } else if (path == BY_PIKE) {
    ink_match_state_set_engine(state, INK_ENGINE_PIKE);
  }
}

static void clear(nk_span_t* captures, nk_match_t* match) {
  for (size_t i = 0; i <= MAX_GROUPS; i++) {
    captures[i] = (nk_span_t){UNWRITTEN, UNWRITTEN};
  }
  match->tried_at = UNWRITTEN;
}

static void check_result(
  const result_case_t* c,
  const char* kind,
  const char* desc,
  nk_error_t err,
  bool matched,
  const nk_match_t* match,
  const nk_span_t* want
) {
  if (!CHECK_EQ(err, NK_SUCCESS, "%s of /%s/ on \"%s\" %s", kind, c->source, c->str, desc)) {
    return;
  }
  bool want_match = want[0].begin != NK_UNSET;
  if (!CHECK_EQ(matched, want_match, "%s of /%s/ on \"%s\" %s: a match", kind, c->source, c->str, desc)) {
    return;
  }
  size_t num = want_match ? c->num_groups + 1 : MAX_GROUPS + 1;
  for (size_t i = 0; i < num; i++) {
    nk_span_t expected = want_match ? want[i] : (nk_span_t){UNWRITTEN, UNWRITTEN};
    CHECK(
      match->captures[i].begin == expected.begin && match->captures[i].end == expected.end,
      "%s of /%s/ on \"%s\" %s: %zu is %zu to %zu",
      kind,
      c->source,
      c->str,
      desc,
      i,
      match->captures[i].begin,
      match->captures[i].end
    );
  }
  if (!want_match) {
    CHECK_EQ(match->tried_at, UNWRITTEN, "%s of /%s/ on \"%s\" %s: tried at", kind, c->source, c->str, desc);
  }
}

static void check_results(const result_case_t* c, nk_program_t* program, path_t path, nk_encoding_cache_t* cache) {
  const uint8_t* str = (const uint8_t*)c->str;
  size_t len = strlen(c->str);
  const ink_program_body_t* body = ink_program_body(program);
  char desc[64];
  snprintf(desc, sizeof(desc), "by %s (%s compile)", path_names[path], body->fast_compile ? "fast" : "full");
  nk_span_t captures[MAX_GROUPS + 1];
  nk_match_t match = {.captures = captures};
  bool matched;
  ink_match_state_t state;

  ink_match_state_init(&state, program, NULL);
  set_path(&state, path);
  if (path != BY_PIKE) {
    CHECK_EQ(ink_vm_one_pass(body, &state, &match), path == BY_ONE_PASS, "/%s/ %s: the path", c->source, desc);
  }
  clear(captures, &match);
  nk_error_t err = ink_match_by_state(&state, cache, str, len, (nk_span_t){0, len}, false, &match, &matched);
  check_result(
    c,
    "nk_match",
    desc,
    err,
    matched,
    &match,
    c->num_matches > 0 ? c->matches[0] : (nk_span_t[]){{NK_UNSET, NK_UNSET}}
  );
  ink_match_state_destroy(&state);

  ink_match_state_init(&state, program, NULL);
  set_path(&state, path);
  clear(captures, &match);
  err = ink_match_by_state(&state, cache, str, len, (nk_span_t){c->at, c->at}, false, &match, &matched);
  check_result(c, "nk_match at a position", desc, err, matched, &match, c->at_match);
  ink_match_state_destroy(&state);
  if (path == BY_ONE_PASS) {
    clear(captures, &match);
    err = nk_match(program, NULL, cache, str, len, (nk_span_t){c->at, c->at}, false, &match, &matched);
    check_result(c, "nk_match at a position", "by the API", err, matched, &match, c->at_match);
  }

  ink_match_state_init(&state, program, NULL);
  set_path(&state, path);
  clear(captures, &match);
  err = ink_match_backward_by_state(&state, cache, str, len, (nk_span_t){0, len}, false, &match, &matched);
  check_result(c, "nk_match_backward", desc, err, matched, &match, c->backward);
  ink_match_state_destroy(&state);

  ink_match_state_init(&state, program, NULL);
  set_path(&state, path);
  clear(captures, &match);
  err = ink_match_by_state(&state, cache, str, len, (nk_span_t){0, len}, true, &match, &matched);
  if (CHECK_EQ(err, NK_SUCCESS, "the whole match of /%s/ %s", c->source, desc)) {
    CHECK_EQ(matched, c->num_matches > 0, "the whole match of /%s/ %s: a match", c->source, desc);
    nk_span_t want = c->num_matches > 0 ? c->matches[0][0] : (nk_span_t){UNWRITTEN, UNWRITTEN};
    CHECK(
      captures[0].begin == want.begin && captures[0].end == want.end,
      "the whole match of /%s/ %s: %zu to %zu",
      c->source,
      desc,
      captures[0].begin,
      captures[0].end
    );
  }
  ink_match_state_destroy(&state);

  nk_match_iter_t iter;
  nk_match_iter_init(&iter, program, NULL, cache, str, len, (nk_span_t){0, len}, false);
  set_path(ink_match_iter_state(&iter), path);
  for (size_t i = 0; i <= c->num_matches; i++) {
    clear(captures, &match);
    err = nk_match_iter_next(&iter, &match, &matched);
    check_result(
      c,
      "nk_match_iter_next",
      desc,
      err,
      matched,
      &match,
      i < c->num_matches ? c->matches[i] : (nk_span_t[]){{NK_UNSET, NK_UNSET}}
    );
  }
  nk_match_iter_destroy(&iter);
}

static void test_results(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "the encoding cache")) {
    return;
  }
  for (size_t i = 0; i < sizeof(RESULT_CASES) / sizeof(RESULT_CASES[0]); i++) {
    const result_case_t* c = &RESULT_CASES[i];
    for (int fast = 0; fast < 2; fast++) {
      nk_program_t* program = compile(c->source, c->enc, fast != 0, cache);
      if (program == NULL) {
        continue;
      }
      CHECK(ink_program_body(program)->one_pass, "/%s/ is one-pass", c->source);
      for (int path = BY_ONE_PASS; path <= BY_PIKE; path++) {
        check_results(c, program, (path_t)path, cache);
      }
      nk_program_free(program);
    }
  }
  nk_encoding_cache_free(cache);
}

typedef struct {
  const char* source;
  encoding_t enc;
  const char* str;
  bool matched;
} exists_case_t;

static const exists_case_t EXISTS_CASES[] = {
  {"\\d{4}", UTF_8, "x 1234", true},
  // The first try, at `1`, fails.
  {"\\d{4}", UTF_8, "1 22 333 4444", true},
  {"\\d{4}", UTF_8, "1 22 333", false},
  {"(\\w+)", UTF_8, "  ab", true},
  {"(\\w+)", UTF_8, " - ", false},
  {"a\\d+", UTF_8, "ab a1", true},
  {"a\\d+", UTF_8, "ab a", false},
  {"\xE3\x81\x82\\d+",
   UTF_8,
   "\xE3\x81\x82x \xE3\x81\x82"
   "12",
   true},
  {"\xE3\x81\x82\\d+", UTF_8, "\xE3\x81\x82x", false},
  // `A` is the second byte of U+30A2.
  {"A\\d+",
   SHIFT_JIS,
   "\x83\x41"
   "12A3",
   true},
  {"A\\d+",
   SHIFT_JIS,
   "\x83\x41"
   "12",
   false},
};

static void test_exists(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "the encoding cache")) {
    return;
  }
  for (size_t i = 0; i < sizeof(EXISTS_CASES) / sizeof(EXISTS_CASES[0]); i++) {
    const exists_case_t* c = &EXISTS_CASES[i];
    const uint8_t* str = (const uint8_t*)c->str;
    size_t len = strlen(c->str);
    nk_span_t starts = {0, len};
    for (int fast = 0; fast < 2; fast++) {
      nk_program_t* program = compile(c->source, c->enc, fast != 0, cache);
      if (program == NULL) {
        continue;
      }
      const char* name = fast != 0 ? "fast" : "full";
      CHECK(ink_program_body(program)->one_pass_exists, "/%s/ by the %s compile", c->source, name);
      for (int path = BY_ONE_PASS; path <= BY_PIKE; path++) {
        nk_span_t captures[MAX_GROUPS + 1];
        nk_match_t match = {.captures = captures};
        bool matched = !c->matched;
        ink_match_state_t state;
        ink_match_state_init(&state, program, NULL);
        set_path(&state, (path_t)path);
        nk_error_t err = ink_match_by_state(&state, cache, str, len, starts, false, NULL, &matched);
        ink_match_state_destroy(&state);
        if (CHECK_EQ(err, NK_SUCCESS, "/%s/ on \"%s\" by %s (%s compile)", c->source, c->str, path_names[path], name)) {
          CHECK_EQ(
            matched,
            c->matched,
            "/%s/ on \"%s\" by %s (%s compile): a match",
            c->source,
            c->str,
            path_names[path],
            name
          );
        }
        matched = !c->matched;
        ink_match_state_init(&state, program, NULL);
        set_path(&state, (path_t)path);
        err = ink_match_by_state(&state, cache, str, len, starts, false, &match, &matched);
        ink_match_state_destroy(&state);
        if (CHECK_EQ(err, NK_SUCCESS, "/%s/ on \"%s\" with the match by %s", c->source, c->str, path_names[path])) {
          CHECK_EQ(
            matched,
            c->matched,
            "/%s/ on \"%s\" with the match by %s (%s compile): a match",
            c->source,
            c->str,
            path_names[path],
            name
          );
        }
      }
      bool matched = !c->matched;
      nk_error_t err = nk_match(program, NULL, cache, str, len, starts, false, NULL, &matched);
      if (CHECK_EQ(err, NK_SUCCESS, "nk_match of /%s/ on \"%s\" (%s compile)", c->source, c->str, name)) {
        CHECK_EQ(matched, c->matched, "nk_match of /%s/ on \"%s\" (%s compile): a match", c->source, c->str, name);
      }
      nk_program_free(program);
    }
  }
  nk_encoding_cache_free(cache);
}

static bool count_calls(void* data) {
  (*(size_t*)data)++;
  return false;
}

// Without the match, the try ends where the loop can first exit, so the run of
// the loop takes no ticks; with the match, it takes a tick for each letter after
// the first.
static void test_exists_in_a_loop(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  nk_program_t* program = cache != NULL ? compile("(\\w+)", UTF_8, false, cache) : NULL;
  if (!CHECK(program != NULL, "the program")) {
    nk_encoding_cache_free(cache);
    return;
  }
  size_t len = 3 * INK_INTERRUPT_POINT_TICKS;
  uint8_t* str = test_xmalloc(len);
  memset(str, 'a', len);
  for (int with_match = 0; with_match < 2; with_match++) {
    size_t calls = 0;
    nk_match_settings_t settings = {.interrupt_check = count_calls, .interrupt_data = &calls};
    nk_span_t captures[2];
    nk_match_t match = {.captures = captures};
    bool matched = false;
    ink_match_state_t state;
    ink_match_state_init(&state, program, &settings);
    nk_error_t err = ink_match_by_state(
      &state,
      cache,
      str,
      len,
      (nk_span_t){0, len},
      false,
      with_match != 0 ? &match : NULL,
      &matched
    );
    uint32_t engines_used = ink_match_state_engines_used(&state);
    ink_match_state_destroy(&state);
    const char* name = with_match != 0 ? "with the match" : "without the match";
    CHECK_EQ(err, NK_SUCCESS, "%s", name);
    CHECK(matched, "%s: a match", name);
    CHECK(
      (engines_used & (UINT32_C(1) << INK_ENGINE_BACKTRACK)) != 0,
      "%s: by the virtual machine, used %#x",
      name,
      (unsigned)engines_used
    );
    CHECK_EQ(calls, with_match != 0 ? 2 : 0, "%s: the interrupt points", name);
    if (with_match != 0) {
      CHECK(captures[0].begin == 0 && captures[0].end == len, "the match");
    }
  }
  free(str);
  nk_program_free(program);
  nk_encoding_cache_free(cache);
}

// The first run takes a tick for each digit after the first, so the try of the
// fast compile upgrades it at its second interrupt point.
static void test_upgrade_by_ticks(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "the encoding cache")) {
    return;
  }
  size_t digits = 3 * INK_INTERRUPT_POINT_TICKS;
  size_t len = digits + 2;
  uint8_t* str = test_xmalloc(len);
  memset(str, '1', digits);
  memcpy(str + digits, "-2", 2);
  nk_pattern_options_t options = nk_pattern_options_default();
  options.match_options.upgrade_len = SIZE_MAX;
  options.match_options.upgrade_ticks = INK_INTERRUPT_POINT_TICKS + 3;
  nk_pattern_t* pattern = NULL;
  nk_program_t* program = NULL;
  const char* source = "(\\d+)-(\\d+)";
  nk_error_t err = nk_pattern_new(
    (const uint8_t*)source,
    strlen(source),
    &nk_encoding_utf_8,
    options,
    cache,
    NULL,
    &pattern,
    &program
  );
  if (CHECK_EQ(err, NK_SUCCESS, "nk_pattern_new") && CHECK(program != NULL, "the single-walk program")) {
    const ink_program_body_t* body = ink_program_body(program);
    CHECK(body->fast_compile && body->one_pass, "a one-pass fast compile");
    for (int i = 0; i < 2; i++) {
      nk_span_t captures[3];
      nk_match_t match = {.captures = captures};
      bool matched = false;
      err = nk_match(program, NULL, cache, str, len, (nk_span_t){0, 0}, false, &match, &matched);
      CHECK_EQ(err, NK_SUCCESS, "matching %d", i);
      CHECK(
        matched && captures[0].begin == 0 && captures[0].end == len && captures[1].begin == 0 &&
          captures[1].end == digits && captures[2].begin == digits + 1 && captures[2].end == len,
        "matching %d: the match",
        i
      );
      CHECK(!ink_program_body(program)->fast_compile, "matching %d: upgraded", i);
      CHECK_EQ(ink_program_accumulated_ticks(program), 2 * INK_INTERRUPT_POINT_TICKS, "matching %d: the ticks", i);
    }
    nk_program_free(program);
  }
  nk_pattern_free(pattern);
  free(str);
  nk_encoding_cache_free(cache);
}

// The first search takes a tick for each digit after the first, so the fast
// compile upgrades at its second interrupt point.
static void test_exists_upgrade_by_ticks(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "the encoding cache")) {
    return;
  }
  size_t len = 3 * INK_INTERRUPT_POINT_TICKS;
  uint8_t* str = test_xmalloc(len);
  memset(str, '1', len);
  nk_pattern_options_t options = nk_pattern_options_default();
  options.match_options.upgrade_len = SIZE_MAX;
  options.match_options.upgrade_ticks = INK_INTERRUPT_POINT_TICKS + 3;
  nk_pattern_t* pattern = NULL;
  nk_program_t* program = NULL;
  const char* source = "(\\d+)";
  nk_error_t err = nk_pattern_new(
    (const uint8_t*)source,
    strlen(source),
    &nk_encoding_utf_8,
    options,
    cache,
    NULL,
    &pattern,
    &program
  );
  if (CHECK_EQ(err, NK_SUCCESS, "nk_pattern_new") && CHECK(program != NULL, "the single-walk program")) {
    const ink_program_body_t* body = ink_program_body(program);
    CHECK(body->fast_compile && body->one_pass_exists, "a fast compile of `one_pass_exists`");
    for (int i = 0; i < 2; i++) {
      bool matched = false;
      err = nk_match(program, NULL, cache, str, len, (nk_span_t){0, len}, false, NULL, &matched);
      CHECK_EQ(err, NK_SUCCESS, "matching %d", i);
      CHECK(matched, "matching %d: a match", i);
      CHECK(!ink_program_body(program)->fast_compile, "matching %d: upgraded", i);
      CHECK_EQ(ink_program_accumulated_ticks(program), 2 * INK_INTERRUPT_POINT_TICKS, "matching %d: the ticks", i);
    }
    nk_program_free(program);
  }
  nk_pattern_free(pattern);
  free(str);
  nk_encoding_cache_free(cache);
}

void engine_one_pass_register(test_add_fn_t add) {
  add("engine_one_pass/one_pass_programs", test_one_pass_programs, NULL);
  add("engine_one_pass/one_pass_exists_programs", test_one_pass_exists_programs, NULL);
  add("engine_one_pass/results", test_results, NULL);
  add("engine_one_pass/exists", test_exists, NULL);
  add("engine_one_pass/exists_in_a_loop", test_exists_in_a_loop, NULL);
  add("engine_one_pass/upgrade_by_ticks", test_upgrade_by_ticks, NULL);
  add("engine_one_pass/exists_upgrade_by_ticks", test_exists_upgrade_by_ticks, NULL);
}
