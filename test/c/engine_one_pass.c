#include "test_support.h"

#include <naraku/engine.h>
#include <naraku/internal/engine/engine.h>

#include <string.h>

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

void engine_one_pass_register(test_add_fn_t add) {
  add("engine_one_pass/one_pass_programs", test_one_pass_programs, NULL);
}
