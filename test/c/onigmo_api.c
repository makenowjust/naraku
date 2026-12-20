#include <naraku_onigmo.h>

#include "test_support.h"

#include <naraku/encoding.h>
#include <naraku/error.h>
#include <naraku/internal/engine/engine.h>
#include <naraku/internal/engine/nfa.h>
#include <naraku/internal/error_messages.h>
#include <naraku/internal/onigmo_encodings.h>
#include <naraku/scheme.h>

#include <pthread.h>
#include <string.h>

#define CHECK_STR(actual, expected, ...) CHECK(strcmp((actual), (expected)) == 0, __VA_ARGS__)

static const OnigUChar* bytes(const char* s) {
  return (const OnigUChar*)s;
}

static OnigRegex
new_regex_with(const char* source, OnigOptionType option, OnigEncoding enc, const OnigSyntaxType* syntax) {
  OnigRegex reg = NULL;
  OnigErrorInfo einfo;
  int r = onig_new(&reg, bytes(source), bytes(source) + strlen(source), option, enc, syntax, &einfo);
  CHECK_EQ(r, ONIG_NORMAL, "onig_new of %s", source);
  return reg;
}

static OnigRegex new_regex(const char* source, OnigOptionType option) {
  return new_regex_with(source, option, ONIG_ENCODING_UTF_8, ONIG_SYNTAX_RUBY);
}

static OnigPosition search(OnigRegex reg, const char* str, size_t start, size_t range, OnigRegion* region) {
  const OnigUChar* s = bytes(str);
  return onig_search(reg, s, s + strlen(str), s + start, s + range, region, ONIG_OPTION_NONE);
}

static bool region_is(const OnigRegion* region, int num_regs, const OnigPosition* positions) {
  if (region->num_regs != num_regs) {
    return false;
  }
  for (int i = 0; i < num_regs; i++) {
    if (region->beg[i] != positions[2 * i] || region->end[i] != positions[2 * i + 1]) {
      return false;
    }
  }
  return true;
}

static void test_search(const void* arg) {
  (void)arg;
  OnigRegex reg = new_regex("(a)(b)?", ONIG_OPTION_NONE);
  if (reg == NULL) {
    return;
  }
  CHECK_EQ(onig_number_of_captures(reg), 2, "the groups");
  OnigRegion* region = onig_region_new();
  CHECK_EQ(search(reg, "xxab", 0, 4, region), 2, "a search");
  const OnigPosition found[] = {2, 4, 2, 3, 3, 4};
  CHECK(region_is(region, 3, found), "the region of a search");
  CHECK_EQ(search(reg, "xxa", 0, 3, region), 2, "a search without the second group");
  const OnigPosition unset[] = {2, 3, 2, 3, ONIG_REGION_NOTPOS, ONIG_REGION_NOTPOS};
  CHECK(region_is(region, 3, unset), "the region with a group not set");
  CHECK_EQ(search(reg, "xxab", 0, 1, region), ONIG_MISMATCH, "a search out of the range");
  CHECK_EQ(search(reg, "xxab", 0, 2, NULL), 2, "a search at the end of the range");
  CHECK_EQ(search(reg, "xxab", 4, 0, region), 2, "a backward search");
  CHECK(region_is(region, 3, found), "the region of a backward search");
  CHECK_EQ(search(reg, "axab", 4, 1, NULL), 2, "a backward search to the range");
  CHECK_EQ(search(reg, "axab", 1, 1, NULL), ONIG_MISMATCH, "a backward search out of the range");
  CHECK_EQ(search(reg, "xxab", 5, 5, NULL), ONIG_MISMATCH, "a search from out of the string");
  onig_region_free(region, 1);
  onig_free(reg);

  reg = new_regex("ab+c", ONIG_OPTION_NONE);
  if (reg != NULL) {
    region = onig_region_new();
    CHECK_EQ(search(reg, "xabbbc", 0, 1, region), 1, "a match past the range");
    const OnigPosition past[] = {1, 6};
    CHECK(region_is(region, 1, past), "the region of a match past the range");
    CHECK_EQ(search(reg, "abxabbc", 0, 2, NULL), ONIG_MISMATCH, "a match only after the range");
    CHECK_EQ(search(reg, "abxabbc", 0, 3, NULL), 3, "a match at the end of a narrow range");
    CHECK_EQ(search(reg, "abcxabbc", 8, 4, region), 4, "a backward search to a narrow range");
    const OnigPosition back[] = {4, 8};
    CHECK(region_is(region, 1, back), "the region of a backward search to a narrow range");
    CHECK_EQ(search(reg, "abcxabbc", 8, 5, NULL), ONIG_MISMATCH, "a backward match only before the range");
    CHECK_EQ(search(reg, "xabbbc", 2, 1, NULL), 1, "a backward match past the start");
    onig_region_free(region, 1);
    onig_free(reg);
  }

  reg = new_regex("a(?=b)", ONIG_OPTION_NONE);
  if (reg != NULL) {
    CHECK_EQ(search(reg, "xab", 0, 1, NULL), 1, "a lookahead past the range");
    CHECK_EQ(search(reg, "xab", 0, 0, NULL), ONIG_MISMATCH, "a lookahead out of the range");
    CHECK_EQ(search(reg, "abab", 3, 1, NULL), 2, "a backward search with a lookahead");
    CHECK_EQ(search(reg, "abxa", 3, 1, NULL), ONIG_MISMATCH, "a backward lookahead out of the range");
    onig_free(reg);
  }

  reg = new_regex("\\Ga", ONIG_OPTION_NONE);
  if (reg != NULL) {
    CHECK_EQ(search(reg, "ba", 1, 2, NULL), 1, "\\G at the start");
    CHECK_EQ(search(reg, "ba", 0, 2, NULL), ONIG_MISMATCH, "\\G at the start only");
    const OnigUChar* s = bytes("ba");
    CHECK_EQ(
      onig_search_gpos(reg, s, s + 2, s + 1, s + 1, s + 2, NULL, ONIG_OPTION_NONE),
      1,
      "a search at the global position"
    );
    CHECK_EQ(
      onig_search_gpos(reg, s, s + 2, s, s + 1, s + 2, NULL, ONIG_OPTION_NONE),
      ONIG_NO_SUPPORT_CONFIG,
      "a global position other than the start"
    );
    onig_free(reg);
  }
}

static void test_match(const void* arg) {
  (void)arg;
  OnigRegex reg = new_regex("a+", ONIG_OPTION_NONE);
  if (reg == NULL) {
    return;
  }
  const OnigUChar* s = bytes("baab");
  OnigRegion region;
  onig_region_init(&region);
  CHECK_EQ(onig_match(reg, s, s + 4, s + 1, &region, ONIG_OPTION_NONE), 2, "the length of a match");
  const OnigPosition matched[] = {1, 3};
  CHECK(region_is(&region, 1, matched), "the region of a match");
  CHECK_EQ(onig_match(reg, s, s + 4, s, &region, ONIG_OPTION_NONE), ONIG_MISMATCH, "a match at a mismatch");
  CHECK_EQ(onig_match(reg, s, s + 4, s + 1, NULL, ONIG_OPTION_NOTBOL), ONIG_NO_SUPPORT_CONFIG, "ONIG_OPTION_NOTBOL");
  CHECK(onig_region_memsize(&region) >= sizeof(OnigRegion) + 2 * sizeof(OnigPosition), "the memory size");
  CHECK_EQ(onig_region_memsize(NULL), 0, "the memory size of no region");
  onig_region_free(&region, 0);
  onig_free(reg);
}

static void test_options(const void* arg) {
  (void)arg;
  struct {
    const char* source;
    OnigOptionType option;
    const char* str;
    OnigPosition expected;
  } cases[] = {
    {"a", ONIG_OPTION_IGNORECASE, "A", 0},
    {"a", ONIG_OPTION_NONE, "A", ONIG_MISMATCH},
    {".", ONIG_OPTION_MULTILINE, "\n", 0},
    {".", ONIG_OPTION_NONE, "\n", ONIG_MISMATCH},
    {"a b", ONIG_OPTION_EXTEND, "ab", 0},
    {"\\w", ONIG_OPTION_NONE, "\xC3\xA9", ONIG_MISMATCH},
    {"[[:alpha:]]", ONIG_OPTION_NONE, "\xC3\xA9", 0},
  };
  for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
    OnigRegex reg = new_regex(cases[i].source, cases[i].option);
    if (reg != NULL) {
      size_t len = strlen(cases[i].str);
      CHECK_EQ(search(reg, cases[i].str, 0, len, NULL), cases[i].expected, "the case %zu", i);
      onig_free(reg);
    }
  }

  OnigSyntaxType syntax;
  onig_copy_syntax(&syntax, ONIG_SYNTAX_RUBY);
  onig_set_syntax_options(&syntax, ONIG_OPTION_NONE);
  OnigRegex reg = new_regex_with("\\w", ONIG_OPTION_NONE, ONIG_ENCODING_UTF_8, &syntax);
  if (reg != NULL) {
    CHECK_EQ(search(reg, "\xC3\xA9", 0, 2, NULL), 0, "\\w of Unicode");
    onig_free(reg);
  }
  reg = new_regex_with("[[:alpha:]]", ONIG_OPTION_ASCII_RANGE, ONIG_ENCODING_UTF_8, &syntax);
  if (reg != NULL) {
    CHECK_EQ(search(reg, "\xC3\xA9", 0, 2, NULL), ONIG_MISMATCH, "[[:alpha:]] of ASCII");
    CHECK_EQ(onig_get_options(reg), ONIG_OPTION_ASCII_RANGE, "the options");
    onig_free(reg);
  }
}

static void test_unsupported(const void* arg) {
  (void)arg;
  const OnigUChar* p = bytes("a");
  OnigRegex reg = NULL;
  CHECK_EQ(
    onig_new(&reg, p, p + 1, ONIG_OPTION_NONE, ONIG_ENCODING_UTF_8, ONIG_SYNTAX_PERL, NULL),
    ONIG_NO_SUPPORT_CONFIG,
    "the syntax of Perl"
  );
  CHECK(reg == NULL, "no regex of the syntax of Perl");
  OnigOptionType options[] = {
    ONIG_OPTION_FIND_LONGEST,
    ONIG_OPTION_FIND_NOT_EMPTY,
    ONIG_OPTION_CAPTURE_GROUP,
    ONIG_OPTION_NEWLINE_CRLF,
    ONIG_OPTION_SINGLELINE
  };
  for (size_t i = 0; i < sizeof(options) / sizeof(options[0]); i++) {
    CHECK_EQ(
      onig_new(&reg, p, p + 1, options[i], ONIG_ENCODING_UTF_8, ONIG_SYNTAX_RUBY, NULL),
      ONIG_NO_SUPPORT_CONFIG,
      "the option %zu",
      i
    );
  }
  CHECK_EQ(
    onig_new(
      &reg,
      p,
      p + 1,
      ONIG_OPTION_CAPTURE_GROUP | ONIG_OPTION_DONT_CAPTURE_GROUP,
      ONIG_ENCODING_UTF_8,
      ONIG_SYNTAX_RUBY,
      NULL
    ),
    ONIGERR_INVALID_COMBINATION_OF_OPTIONS,
    "the options of capturing together"
  );
  CHECK_EQ(
    onig_new(&reg, p, p + 1, ONIG_OPTION_NONE, ONIG_ENCODING_UNDEF, ONIG_SYNTAX_RUBY, NULL),
    ONIGERR_DEFAULT_ENCODING_IS_NOT_SET,
    "no encoding"
  );
  OnigEncodingType unknown;
  onig_copy_encoding(&unknown, ONIG_ENCODING_UTF_8);
  unknown.naraku_encoding = NULL;
  CHECK_EQ(
    onig_new(&reg, p, p + 1, ONIG_OPTION_NONE, &unknown, ONIG_SYNTAX_RUBY, NULL),
    ONIG_NO_SUPPORT_CONFIG,
    "an encoding that Naraku does not have"
  );
  OnigCompileInfo ci = {
    sizeof(OnigCompileInfo),
    ONIG_ENCODING_UTF_8,
    ONIG_ENCODING_UTF_16LE,
    ONIG_SYNTAX_RUBY,
    ONIG_OPTION_NONE,
    ONIGENC_CASE_FOLD_DEFAULT,
  };
  CHECK_EQ(onig_new_deluxe(&reg, p, p + 1, &ci, NULL), ONIGERR_NOT_SUPPORTED_ENCODING_COMBINATION, "two encodings");
  ci.target_enc = ONIG_ENCODING_UTF_8;
  CHECK_EQ(onig_new_deluxe(&reg, p, p + 1, &ci, NULL), ONIG_NORMAL, "onig_new_deluxe");
  onig_free(reg);
  CHECK(onig_get_capture_tree(NULL) == NULL, "no capture tree");
}

static void test_errors(const void* arg) {
  (void)arg;
  const OnigUChar* p = bytes("ab)");
  OnigRegex reg = NULL;
  OnigErrorInfo einfo;
  int r = onig_new(&reg, p, p + 3, ONIG_OPTION_NONE, ONIG_ENCODING_UTF_8, ONIG_SYNTAX_RUBY, &einfo);
  CHECK(einfo.par == p + 2 && einfo.par_end == p + 3, "the place of the error: %d", r);
  p = bytes("(*class_sets)[^[:alpha:]]");
  r = onig_new(&reg, p, p + 25, ONIG_OPTION_IGNORECASE, ONIG_ENCODING_UTF_8, ONIG_SYNTAX_RUBY, &einfo);
  CHECK_EQ(r, -(int)NK_ERR_COMPLEMENT_OF_STRINGS, "an error of compiling in the encoding");
  CHECK(einfo.par == p + 13 && einfo.par_end == p + 25, "the place of the error of compiling");
  r = onig_new(&reg, p, p + 25, ONIG_OPTION_IGNORECASE, ONIG_ENCODING_ASCII, ONIG_SYNTAX_RUBY, &einfo);
  CHECK_EQ(r, ONIG_NORMAL, "no error of compiling in US-ASCII");
  onig_free(reg);
  OnigUChar message[ONIG_MAX_ERROR_MESSAGE_LEN];

#define CHECK_MESSAGE(err, text)                                                                  \
  {                                                                                               \
    nk_error_category_t category = nk_error_category(err);                                        \
    if (                                                                                          \
      category == NK_ERROR_CATEGORY_PATTERN || category == NK_ERROR_CATEGORY_LIMIT ||             \
      category == NK_ERROR_CATEGORY_INPUT                                                         \
    ) {                                                                                           \
      CHECK(ONIG_IS_PATTERN_ERROR(-(int)err), "%s in the range of the errors of patterns", #err); \
      int len = onig_error_code_to_str(message, -(OnigPosition)err);                              \
      CHECK_STR((const char*)message, text, "the message of %s", #err);                           \
      CHECK_EQ((size_t)len, strlen(text), "the length of the message of %s", #err);               \
    }                                                                                             \
  }
  INK_PARSER_ERROR_MESSAGES(CHECK_MESSAGE)
  INK_NON_PARSER_ERROR_MESSAGES(CHECK_MESSAGE)
#undef CHECK_MESSAGE

  OnigPosition codes[] = {
    ONIG_MISMATCH,
    ONIG_NO_SUPPORT_CONFIG,
    ONIGERR_MEMORY,
    ONIGERR_PARSER_BUG,
    ONIGERR_MATCH_STACK_LIMIT_OVER,
    ONIGERR_PARSE_DEPTH_LIMIT_OVER,
    ONIGERR_TIMEOUT,
    ONIGERR_DEFAULT_ENCODING_IS_NOT_SET,
    ONIGERR_INVALID_ARGUMENT,
    ONIGERR_UNDEFINED_NAME_REFERENCE,
    ONIGERR_NOT_SUPPORTED_ENCODING_COMBINATION,
    ONIGERR_INVALID_COMBINATION_OF_OPTIONS
  };
  for (size_t i = 0; i < sizeof(codes) / sizeof(codes[0]); i++) {
    onig_error_code_to_str(message, codes[i]);
    CHECK(strcmp((const char*)message, "undefined error code") != 0, "the message of %ld", (long)codes[i]);
  }
  onig_error_code_to_str(message, -9999);
  CHECK_STR((const char*)message, "undefined error code", "an unknown code");
}

static int count_match(OnigPosition n, OnigPosition r, OnigRegion* region, void* arg) {
  OnigPosition* found = arg;
  found[2 * n] = r;
  found[2 * n + 1] = region->end[0];
  return 0;
}

static void test_scan(const void* arg) {
  (void)arg;
  OnigRegex reg = new_regex("a*", ONIG_OPTION_NONE);
  if (reg == NULL) {
    return;
  }
  const OnigUChar* s = bytes("baa");
  OnigPosition found[8] = {0};
  OnigRegion* region = onig_region_new();
  CHECK_EQ(onig_scan(reg, s, s + 3, region, ONIG_OPTION_NONE, count_match, found), 3, "the matches of a scan");
  const OnigPosition expected[] = {0, 0, 1, 3, 3, 3};
  CHECK(memcmp(found, expected, sizeof(expected)) == 0, "the places of the matches of a scan");
  onig_region_free(region, 1);
  onig_free(reg);
}

static void test_full_compile(const void* arg) {
  (void)arg;
  // The last is of the single-walk compile.
  static const char* const sources[] = {
    "\\A(?:(a|ab|b)*c|(?:ab)*d)",
    "(**upgrade_len=8)\\A(?:(a|ab|b)*c|(?:ab)*d)",
    "a[bc]+d",
  };
  for (size_t k = 0; k < sizeof(sources) / sizeof(sources[0]); k++) {
    OnigRegex reg = new_regex(sources[k], ONIG_OPTION_NONE);
    OnigRegex copy = NULL;
    if (reg != NULL) {
      CHECK_EQ(onig_reg_copy(&copy, reg), ONIG_NORMAL, "/%s/: a copy", sources[k]);
    }
    OnigRegex regs[] = {reg, copy};
    for (size_t r = 0; r < 2; r++) {
      if (regs[r] == NULL) {
        continue;
      }
      const nk_program_t* program = regs[r]->program;
      CHECK(!program->body->fast_compile, "/%s/: a full compile", sources[k]);
      CHECK(program->fast_compile_body == NULL, "/%s/: no body of a fast compile", sources[k]);
      CHECK(
        program->full_compile_ops == NULL && program->tail_size == 0,
        "/%s/: no source of a full compile, which only a fast compile keeps",
        sources[k]
      );
      CHECK_EQ(program->stateless_status, INK_STATELESS_STATUS_CACHE_PER_MATCH, "/%s/: a cache per match", sources[k]);
    }
    onig_free(copy);
    onig_free(reg);
  }
  OnigRegex reg = new_regex(sources[0], ONIG_OPTION_NONE);
  if (reg == NULL) {
    return;
  }
  static char str[NK_DEFAULT_UPGRADE_LEN + 4];
  OnigRegion* region = onig_region_new();
  const size_t lens[] = {3, 31, sizeof(str) - 1};
  for (size_t i = 0; i < sizeof(lens) / sizeof(lens[0]); i++) {
    size_t len = lens[i];
    for (size_t j = 0; j + 1 < len; j++) {
      str[j] = j % 2 == 0 ? 'a' : 'b';
    }
    str[len - 1] = 'd';
    str[len] = '\0';
    CHECK_EQ(search(reg, str, 0, len, region), 0, "a search of %zu bytes", len);
    const OnigPosition found[] = {0, (OnigPosition)len, -1, -1};
    CHECK(region_is(region, 2, found), "the region of a search of %zu bytes", len);
    str[len - 1] = 'c';
    CHECK_EQ(search(reg, str, 0, len, region), 0, "a search of %zu bytes by the loop", len);
    const OnigPosition looped[] = {0, (OnigPosition)len, (OnigPosition)len - 2, (OnigPosition)len - 1};
    CHECK(region_is(region, 2, looped), "the region of a search of %zu bytes by the loop", len);
  }
  CHECK_EQ(onig_check_linear_time(reg), 1, "linear time by the full compile");
  CHECK(!reg->program->body->fast_compile, "still a full compile");
  onig_region_free(region, 1);
  onig_free(reg);
}

static void test_no_program_cache(const void* arg) {
  (void)arg;
  static const char* const sources[] = {"a[bc]+d", "(**no_backtrack)a([bc]+)d", "a(?~bb)d"};
  static char str[NK_DEFAULT_UPGRADE_LEN + 8];
  size_t len = sizeof(str) - 1;
  memset(str, 'x', len - 5);
  memcpy(str + len - 5, "abcbd", 6);
  const OnigUChar* s = bytes(str);
  for (size_t k = 0; k < sizeof(sources) / sizeof(sources[0]); k++) {
    OnigRegex reg = new_regex(sources[k], ONIG_OPTION_NONE);
    if (reg == NULL) {
      continue;
    }
    CHECK_EQ(
      reg->program->stateless_status,
      INK_STATELESS_STATUS_CACHE_PER_MATCH,
      "/%s/: a cache per match",
      sources[k]
    );
    CHECK(nk_program_stateless(reg->program), "/%s/: stateless", sources[k]);
    CHECK_EQ(search(reg, str, 0, len, NULL), (OnigPosition)(len - 5), "/%s/: the first search", sources[k]);
    CHECK_EQ(search(reg, str, 0, len, NULL), (OnigPosition)(len - 5), "/%s/: the second search", sources[k]);
    CHECK_EQ(onig_match(reg, s, s + len, s + len - 5, NULL, ONIG_OPTION_NONE), 5, "/%s/: a match", sources[k]);
    CHECK(reg->program->cache == NULL, "/%s/: no cache in the program", sources[k]);
    onig_free(reg);
  }
}

#define THREADS 4
#define ROUNDS 1000

static const char THREADS_STR[] = "xx foo123 bar 2024-01-02 aaaaaaaaaaaaaaaaaaaaaaaaab";

static const struct {
  const char* source;
  OnigPosition begin;
  OnigPosition end;
} THREAD_CASES[] = {
  {"(\\d{4})-(\\d\\d)-(\\d\\d)", 14, 24},
  {"foo\\d+", 3, 9},
  {"(a+)+b", 25, 51},
  {"(?i)foo|bar", 3, 6},
  {"(**no_backtrack)(\\d+)-(\\d+)", 14, 21},
  {"\\d+-(?~ )", 14, 24},
  {"(o)\\1", 4, 6},
};

#define NUM_THREAD_CASES (sizeof(THREAD_CASES) / sizeof(THREAD_CASES[0]))

typedef struct {
  OnigRegex* regs;
  size_t wrong;
} onig_worker_t;

static void* run_onig_worker(void* arg) {
  onig_worker_t* w = arg;
  const OnigUChar* s = bytes(THREADS_STR);
  const OnigUChar* end = s + sizeof(THREADS_STR) - 1;
  OnigRegion* region = onig_region_new();
  for (size_t round = 0; round < ROUNDS; round++) {
    for (size_t k = 0; k < NUM_THREAD_CASES; k++) {
      OnigRegex reg = w->regs[k];
      if (reg == NULL) {
        continue;
      }
      OnigPosition begin = THREAD_CASES[k].begin;
      OnigPosition found = onig_search(reg, s, end, s + round % 4, end, region, ONIG_OPTION_NONE);
      if (found != begin || region->beg[0] != begin || region->end[0] != THREAD_CASES[k].end) {
        w->wrong++;
      }
      OnigPosition len = onig_match(reg, s, end, s + begin, region, ONIG_OPTION_NONE);
      if (len != THREAD_CASES[k].end - begin) {
        w->wrong++;
      }
    }
  }
  onig_region_free(region, 1);
  return NULL;
}

static void test_threads(const void* arg) {
  (void)arg;
  OnigRegex regs[NUM_THREAD_CASES];
  for (size_t k = 0; k < NUM_THREAD_CASES; k++) {
    regs[k] = new_regex(THREAD_CASES[k].source, ONIG_OPTION_NONE);
  }
  onig_worker_t workers[THREADS];
  pthread_t threads[THREADS];
  bool started[THREADS];
  for (size_t t = 0; t < THREADS; t++) {
    workers[t] = (onig_worker_t){.regs = regs, .wrong = 0};
    started[t] = pthread_create(&threads[t], NULL, run_onig_worker, &workers[t]) == 0;
    CHECK(started[t], "the thread %zu", t);
  }
  for (size_t t = 0; t < THREADS; t++) {
    if (started[t]) {
      pthread_join(threads[t], NULL);
      CHECK_EQ(workers[t].wrong, 0, "the wrong matches of the thread %zu", t);
    }
  }
  for (size_t k = 0; k < NUM_THREAD_CASES; k++) {
    if (regs[k] != NULL) {
      CHECK(regs[k]->program->cache == NULL, "/%s/: no cache in the program", THREAD_CASES[k].source);
      CHECK(!regs[k]->program->body->fast_compile, "/%s/: a full compile", THREAD_CASES[k].source);
      CHECK(nk_program_stateless(regs[k]->program), "/%s/: stateless", THREAD_CASES[k].source);
      onig_free(regs[k]);
    }
  }
}

static void test_copy(const void* arg) {
  (void)arg;
  OnigRegex reg = new_regex("(?<x>A)", ONIG_OPTION_IGNORECASE);
  if (reg == NULL) {
    return;
  }
  reg->timelimit = 5;
  OnigRegex copy = NULL;
  CHECK_EQ(onig_reg_copy(&copy, reg), ONIG_NORMAL, "onig_reg_copy");
  onig_free(reg);
  if (copy != NULL) {
    CHECK_EQ(search(copy, "xa", 0, 2, NULL), 1, "a search of the copy");
    CHECK_EQ(onig_number_of_names(copy), 1, "the names of the copy");
    CHECK_EQ(onig_get_options(copy) & ONIG_OPTION_IGNORECASE, ONIG_OPTION_IGNORECASE, "the options of the copy");
    CHECK_EQ(copy->timelimit, 5, "the timelimit of the copy");
    onig_free(copy);
  }
}

static void test_timelimit(const void* arg) {
  (void)arg;
  OnigRegex reg = new_regex("\\A(a)(?:\\1|ab)*c", ONIG_OPTION_NONE);
  if (reg == NULL) {
    return;
  }
  CHECK_EQ(reg->timelimit, 0, "the timelimit of a new regex");
  static OnigUChar str[1 << 18];
  memset(str, 'a', sizeof(str));
  reg->timelimit = 1;
  const OnigUChar* end = str + sizeof(str);
  CHECK_EQ(onig_search(reg, str, end, str, end, NULL, ONIG_OPTION_NONE), ONIG_MISMATCH, "a search with a timelimit");
  CHECK_EQ(onig_match(reg, str, end, str, NULL, ONIG_OPTION_NONE), ONIG_MISMATCH, "a match with a timelimit");
  onig_free(reg);
}

static void test_onig_encodings(const void* arg) {
  (void)arg;
  struct {
    OnigEncoding enc;
    const nk_encoding_t* naraku_encoding;
  } encodings[] = {
#define ENCODING(symbol, name) {&OnigEncoding##symbol, &nk_encoding_##name},
    INK_ONIGMO_ENCODINGS(ENCODING)
#undef ENCODING
  };
  for (size_t i = 0; i < sizeof(encodings) / sizeof(encodings[0]); i++) {
    OnigEncoding enc = encodings[i].enc;
    CHECK(enc->naraku_encoding == encodings[i].naraku_encoding, "the encoding of Naraku of %s", ONIGENC_NAME(enc));
    const nk_scheme_info_t* info = nk_scheme_info(enc->naraku_encoding->scheme);
    CHECK_EQ(ONIGENC_MBC_MAXLEN(enc), info->max_len, "the maximum length of %s", ONIGENC_NAME(enc));
    CHECK_EQ(ONIGENC_MBC_MINLEN(enc), info->min_len, "the minimum length of %s", ONIGENC_NAME(enc));
    CHECK_EQ(
      ONIGENC_IS_UNICODE(enc) != 0,
      (info->flags & NK_SCHEME_FLAG_UNICODE_CODES) != 0,
      "the flag of Unicode of %s",
      ONIGENC_NAME(enc)
    );
  }

  OnigEncoding utf_8 = ONIG_ENCODING_UTF_8;
  const OnigUChar* s = bytes("a\xE3\x81\x82\xE3");
  CHECK_EQ(ONIGENC_PRECISE_MBC_ENC_LEN(utf_8, s + 1, s + 5), 3, "the length of a character");
  CHECK(ONIGENC_MBCLEN_NEEDMORE_P(ONIGENC_PRECISE_MBC_ENC_LEN(utf_8, s + 4, s + 5)), "an incomplete character");
  CHECK_EQ(onigenc_mbclen(s + 4, s + 5, utf_8), 1, "the length of an incomplete character");
  CHECK_EQ(ONIGENC_MBC_TO_CODE(utf_8, s + 1, s + 5), 0x3042, "the code of a character");
  CHECK(ONIGENC_LEFT_ADJUST_CHAR_HEAD(utf_8, s, s + 3, s + 5) == s + 1, "the head of a character");
  CHECK(onigenc_get_right_adjust_char_head(utf_8, s, s + 2, s + 5) == s + 4, "the next head of a character");
  CHECK(onigenc_get_prev_char_head(utf_8, s, s + 4, s + 5) == s + 1, "the head of the previous character");
  CHECK(onigenc_step_back(utf_8, s, s + 4, s + 5, 2) == s, "two characters back");
  CHECK_EQ(onigenc_strlen(utf_8, s, s + 4), 2, "the characters");
  CHECK_EQ(onigenc_strlen_null(utf_8, s), 3, "the characters before NUL");
  CHECK_EQ(onigenc_str_bytelen_null(ONIG_ENCODING_UTF_16LE, bytes("a\0b\0\0")), 4, "the bytes before NUL of UTF-16");
  OnigUChar buf[ONIGENC_CODE_TO_MBC_MAXLEN];
  CHECK_EQ(ONIGENC_CODE_TO_MBC(utf_8, 0x3042, buf), 3, "the bytes of a code");
  CHECK_EQ(ONIGENC_CODE_TO_MBCLEN(utf_8, 0x3042), 3, "the length of a code");
  CHECK(ONIGENC_IS_CODE_WORD(utf_8, 0x3042), "a character of a word");
  const OnigUChar* word = bytes("A_!\xC3\xA9");
  CHECK(ONIGENC_IS_MBC_ASCII_WORD(utf_8, word, word + 5), "an ASCII letter");
  CHECK(ONIGENC_IS_MBC_ASCII_WORD(utf_8, word + 1, word + 5), "underscore");
  CHECK(!ONIGENC_IS_MBC_ASCII_WORD(utf_8, word + 2, word + 5), "ASCII punctuation");
  CHECK(!ONIGENC_IS_MBC_ASCII_WORD(utf_8, word + 3, word + 5), "a non-ASCII letter");
  CHECK(!ONIGENC_IS_CODE_DIGIT(utf_8, 'a'), "a character that is not a digit");
  CHECK(ONIGENC_IS_MBC_NEWLINE(utf_8, bytes("\n"), bytes("\n") + 1), "a newline");
  CHECK(ONIGENC_IS_UNICODE(utf_8) && !ONIGENC_IS_UNICODE(ONIG_ENCODING_ASCII), "the flags of Unicode");
  const OnigUChar* alpha = bytes("Alpha");
  int ctype = ONIGENC_PROPERTY_NAME_TO_CTYPE(utf_8, alpha, alpha + 5);
  CHECK(ctype >= 0 && ONIGENC_IS_CODE_CTYPE(utf_8, 0x3042, (OnigCtype)ctype), "a property by its name");

  OnigUChar mapped[4];
  const OnigUChar* from = bytes("aB");
  OnigCaseFoldType flags = ONIGENC_CASE_UPCASE;
  int len = ONIG_ENCODING_ASCII->case_map(&flags, &from, from + 2, mapped, mapped + 4, ONIG_ENCODING_ASCII);
  CHECK(len == 2 && memcmp(mapped, "AB", 2) == 0, "the case map of ASCII");
  CHECK(flags & ONIGENC_CASE_MODIFIED, "the case map modified");

  OnigRegex reg = new_regex_with("\\p{Hiragana}+", ONIG_OPTION_IGNORECASE, ONIG_ENCODING_EUC_JP, ONIG_SYNTAX_RUBY);
  if (reg != NULL) {
    CHECK_EQ(search(reg, "x\xA4\xA2\xA4\xA4", 0, 5, NULL), 1, "a search in EUC-JP");
    CHECK(onig_get_encoding(reg) == ONIG_ENCODING_EUC_JP, "the encoding of the regex");
    onig_free(reg);
  }
}

static bool
has_fold_item(const OnigCaseFoldCodeItem items[], int count, int bytes, int len, const OnigCodePoint* codes) {
  for (int i = 0; i < count; i++) {
    if (
      items[i].byte_len == bytes && items[i].code_len == len &&
      memcmp(items[i].code, codes, (size_t)len * sizeof(*codes)) == 0
    ) {
      return true;
    }
  }
  return false;
}

static void test_fold_codes(const void* arg) {
  (void)arg;
  OnigCaseFoldCodeItem items[ONIGENC_GET_CASE_FOLD_CODES_MAX_NUM];
  const OnigCaseFoldType full = INTERNAL_ONIGENC_CASE_FOLD_MULTI_CHAR;
  const OnigUChar* a = bytes("A");
  int n = ONIGENC_GET_CASE_FOLD_CODES_BY_STR(ONIG_ENCODING_ASCII, full, a, a + 1, items);
  CHECK(n == 1 && has_fold_item(items, n, 1, 1, (OnigCodePoint[]){'a'}), "the fold of ASCII A");

  const OnigUChar* sharp_s = bytes("\xC3\x9F");
  n = ONIGENC_GET_CASE_FOLD_CODES_BY_STR(ONIG_ENCODING_UTF_8, full, sharp_s, sharp_s + 2, items);
  CHECK(has_fold_item(items, n, 2, 2, (OnigCodePoint[]){'s', 'S'}), "sharp S unfolds to sS");
  CHECK(has_fold_item(items, n, 2, 1, (OnigCodePoint[]){0x1E9E}), "sharp S unfolds to capital sharp S");
  n = ONIGENC_GET_CASE_FOLD_CODES_BY_STR(ONIG_ENCODING_UTF_8, 0, sharp_s, sharp_s + 2, items);
  CHECK(has_fold_item(items, n, 2, 1, (OnigCodePoint[]){0x1E9E}), "the simple fold class includes capital sharp S");
  CHECK(!has_fold_item(items, n, 2, 2, (OnigCodePoint[]){'s', 'S'}), "a simple fold has one code");

  const OnigUChar* ffi = bytes("Ffi");
  n = ONIGENC_GET_CASE_FOLD_CODES_BY_STR(ONIG_ENCODING_UTF_8, full, ffi, ffi + 3, items);
  CHECK(has_fold_item(items, n, 2, 1, (OnigCodePoint[]){0xFB00}), "the ff ligature consumes two bytes");
  CHECK(has_fold_item(items, n, 3, 1, (OnigCodePoint[]){0xFB03}), "the ffi ligature consumes three bytes");

  const OnigUChar* ss = bytes("S\0s\0");
  n = ONIGENC_GET_CASE_FOLD_CODES_BY_STR(ONIG_ENCODING_UTF_16LE, full, ss, ss + 4, items);
  CHECK(has_fold_item(items, n, 2, 1, (OnigCodePoint[]){'s'}), "the first UTF-16 character alone");
  CHECK(has_fold_item(items, n, 4, 1, (OnigCodePoint[]){0xDF}), "Ss consumes four bytes of UTF-16");
  n = ONIGENC_GET_CASE_FOLD_CODES_BY_STR(ONIG_ENCODING_UTF_16LE, full, ss, ss + 3, items);
  CHECK(has_fold_item(items, n, 2, 1, (OnigCodePoint[]){'s'}), "a valid first code before an incomplete one");
  CHECK(!has_fold_item(items, n, 4, 1, (OnigCodePoint[]){0xDF}), "the incomplete code is not consumed");
  CHECK_EQ(ONIGENC_GET_CASE_FOLD_CODES_BY_STR(ONIG_ENCODING_UTF_16LE, full, ss, ss + 1, items), 0, "incomplete input");

  const OnigUChar* i = bytes("I");
  n = ONIGENC_GET_CASE_FOLD_CODES_BY_STR(ONIG_ENCODING_UTF_8, full | ONIGENC_CASE_FOLD_TURKISH_AZERI, i, i + 1, items);
  CHECK(n == 1 && has_fold_item(items, n, 1, 1, (OnigCodePoint[]){0x131}), "Turkic I");
  n = ONIGENC_GET_CASE_FOLD_CODES_BY_STR(
    ONIG_ENCODING_UTF_8,
    full | ONIGENC_CASE_ASCII_ONLY,
    sharp_s,
    sharp_s + 2,
    items
  );
  CHECK_EQ(n, 0, "sharp S has no ASCII-only folds");
}

static bool check_mbc_case_fold(
  OnigEncoding enc,
  OnigCaseFoldType flag,
  const char* s,
  size_t len,
  const char* folded,
  int folded_len,
  int consumed
) {
  OnigUChar buf[ONIGENC_MBC_CASE_FOLD_MAXLEN];
  memset(buf, 1, sizeof(buf));
  const OnigUChar* p = bytes(s);
  int r = ONIGENC_MBC_CASE_FOLD(enc, flag, &p, bytes(s) + len, buf);
  return r == folded_len && memcmp(buf, folded, (size_t)r) == 0 && buf[r] == 1 && p - bytes(s) == consumed;
}

static void test_mbc_case_fold(const void* arg) {
  (void)arg;
  const OnigCaseFoldType fold = ONIGENC_CASE_FOLD;
  const OnigCaseFoldType full = ONIGENC_CASE_FOLD | INTERNAL_ONIGENC_CASE_FOLD_MULTI_CHAR;
  OnigEncoding utf_8 = ONIG_ENCODING_UTF_8;
  CHECK(check_mbc_case_fold(utf_8, fold, "lower", 5, "l", 1, 1), "a lowercase letter");
  CHECK(check_mbc_case_fold(utf_8, fold, "Upper", 5, "u", 1, 1), "an uppercase letter");
  CHECK(check_mbc_case_fold(utf_8, fold, "BC", 2, "b", 1, 1), "only the first character");
  CHECK(check_mbc_case_fold(utf_8, fold, "\xC3\x89", 2, "\xC3\xA9", 2, 2), "a non-ASCII letter");
  CHECK(check_mbc_case_fold(utf_8, full, "\xC3\x9F", 2, "ss", 2, 2), "sharp S folds to ss");
  CHECK(check_mbc_case_fold(utf_8, fold, "\xC3\x9F", 2, "ss", 2, 2), "sharp S folds to ss without MULTI_CHAR");
  CHECK(check_mbc_case_fold(utf_8, full, "\xEF\xAC\x83", 3, "ffi", 3, 3), "the ffi ligature");
  CHECK(
    check_mbc_case_fold(utf_8, fold | ONIGENC_CASE_FOLD_TURKISH_AZERI, "I", 1, "\xC4\xB1", 2, 1),
    "Turkic I folds to dotless i"
  );
  CHECK(check_mbc_case_fold(utf_8, fold, "\xFF\x41", 2, "\xFF", 1, 1), "an invalid byte");

  OnigEncoding binary = ONIG_ENCODING_ASCII;
  CHECK(check_mbc_case_fold(binary, fold, "Upper", 5, "u", 1, 1), "an uppercase letter of binary");
  CHECK(check_mbc_case_fold(binary, fold, "\xC9", 1, "\xC9", 1, 1), "a non-ASCII byte of binary");

  OnigEncoding utf_16be = ONIG_ENCODING_UTF_16BE;
  CHECK(check_mbc_case_fold(utf_16be, fold, "\0$", 2, "\0$", 2, 2), "a character of UTF-16BE");
  CHECK(check_mbc_case_fold(utf_16be, fold, "\0A\0B", 4, "\0a", 2, 2), "a letter of UTF-16BE");
  CHECK(check_mbc_case_fold(utf_16be, full, "\0\xDF", 2, "\0s\0s", 4, 2), "sharp S of UTF-16BE");
  CHECK(check_mbc_case_fold(utf_16be, fold, "\0\xDF", 2, "\0s\0s", 4, 2), "sharp S of UTF-16BE without MULTI_CHAR");

  OnigEncoding latin_1 = ONIG_ENCODING_ISO_8859_1;
  CHECK(check_mbc_case_fold(latin_1, fold, "\xC9", 1, "\xE9", 1, 1), "a letter of ISO-8859-1");
  CHECK(check_mbc_case_fold(latin_1, full, "\xDF", 1, "ss", 2, 1), "sharp S of ISO-8859-1");
  CHECK(check_mbc_case_fold(latin_1, fold, "\xDF", 1, "\xDF", 1, 1), "a simple fold of sharp S of ISO-8859-1");

  CHECK(
    check_mbc_case_fold(ONIG_ENCODING_EUC_JP, fold, "\xA3\xC1", 2, "\xA3\xE1", 2, 2),
    "a fullwidth letter of EUC-JP"
  );
}

static char warning[256];

static void keep_warning(const char* s) {
  strncpy(warning, s, sizeof(warning) - 1);
}

static void test_warnings(const void* arg) {
  (void)arg;
  onig_set_warn_func(keep_warning);
  warning[0] = '\0';
  OnigRegex reg = new_regex("a]/\x01", ONIG_OPTION_NONE);
  CHECK_STR(warning, "literal `]` outside character class: /a]\\/\\x01/", "the warning: %s", warning);
  onig_free(reg);
  regex_t buf;
  warning[0] = '\0';
  const OnigUChar* p = bytes("\\/]");
  int r =
    onig_new_with_source(&buf, p, p + 3, ONIG_OPTION_NONE, ONIG_ENCODING_UTF_8, ONIG_SYNTAX_RUBY, NULL, "f.rb", 3);
  CHECK_EQ(r, ONIG_NORMAL, "onig_new_with_source");
  CHECK_STR(warning, "f.rb:3: literal `]` outside character class: /\\/]/", "the warning with its place: %s", warning);
  onig_free_body(&buf);
  onig_set_warn_func(onig_null_warn);
}

static void test_limits(const void* arg) {
  (void)arg;
  unsigned int depth = onig_get_parse_depth_limit();
  CHECK_EQ(onig_set_parse_depth_limit(2), ONIG_NORMAL, "a limit of the depth");
  const OnigUChar* p = bytes("(((a)))");
  OnigRegex reg = NULL;
  CHECK_EQ(
    onig_new(&reg, p, p + 7, ONIG_OPTION_NONE, ONIG_ENCODING_UTF_8, ONIG_SYNTAX_RUBY, NULL),
    ONIGERR_PARSE_DEPTH_LIMIT_OVER,
    "a pattern too deep"
  );
  onig_set_parse_depth_limit(0);
  CHECK_EQ(onig_get_parse_depth_limit(), depth, "the default limit of the depth");

  reg = new_regex("(a)(b)(c)(d)(e)(f)(g)(h)(i)(j)(k)(l)(m)(n)(o)(p)(q)(r)(s)(t)", ONIG_OPTION_NONE);
  if (reg != NULL) {
    OnigRegion* region = onig_region_new();
    CHECK_EQ(search(reg, "-abcdefghijklmnopqrst", 0, 21, region), 1, "a search of many groups");
    CHECK(region->num_regs == 21 && region->beg[20] == 20 && region->end[20] == 21, "the last group");
    onig_region_free(region, 1);
    onig_free(reg);
  }
}

void onigmo_api_register(test_add_fn_t add) {
  add("onigmo_api/search", test_search, NULL);
  add("onigmo_api/match", test_match, NULL);
  add("onigmo_api/options", test_options, NULL);
  add("onigmo_api/unsupported", test_unsupported, NULL);
  add("onigmo_api/errors", test_errors, NULL);
  add("onigmo_api/scan", test_scan, NULL);
  add("onigmo_api/copy", test_copy, NULL);
  add("onigmo_api/timelimit", test_timelimit, NULL);
  add("onigmo_api/full_compile", test_full_compile, NULL);
  add("onigmo_api/no_program_cache", test_no_program_cache, NULL);
  add("onigmo_api/threads", test_threads, NULL);
  add("onigmo_api/encodings", test_onig_encodings, NULL);
  add("onigmo_api/fold_codes", test_fold_codes, NULL);
  add("onigmo_api/mbc_case_fold", test_mbc_case_fold, NULL);
  add("onigmo_api/warnings", test_warnings, NULL);
  add("onigmo_api/limits", test_limits, NULL);
}
