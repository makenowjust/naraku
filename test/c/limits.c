// For pthread_attr_setstacksize.
#define _POSIX_C_SOURCE 200809L

#include "test_support.h"

#include <naraku/encoding.h>
#include <naraku/internal/compile.h>
#include <naraku/internal/syntax.h>
#include <naraku/limits.h>
#include <naraku/syntax.h>

#include <pthread.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

static void test_pattern_limits_default(const void* arg) {
  (void)arg;
  nk_pattern_limits_t limits = nk_pattern_limits_default();
  CHECK_EQ(limits.max_interval_bound, 100000u, "max_interval_bound");
  CHECK_EQ(limits.max_parse_depth, 1000u, "max_parse_depth");
  CHECK_EQ(limits.max_parse_arena_size, 1024u * 1024 * 1024, "max_parse_arena_size");
  CHECK_EQ(limits.max_parse_stack_size, SIZE_MAX, "max_parse_stack_size");
  CHECK_EQ(limits.max_nfa_size, 1024u * 1024, "max_nfa_size");
  CHECK_EQ(limits.max_dfa_cache_size, 2u * 1024 * 1024, "max_dfa_cache_size");
  CHECK_EQ(limits.max_pike_cache_size, 2u * 1024 * 1024, "max_pike_cache_size");
  CHECK_EQ(limits.max_alphabet_classes, 1024u, "max_alphabet_classes");
  CHECK_EQ(limits.max_alphabet_builtins, 64u, "max_alphabet_builtins");
}

static void test_match_limits_default(const void* arg) {
  (void)arg;
  nk_match_limits_t limits = nk_match_limits_default();
  CHECK_EQ(limits.max_match_stack_size, 64u * 1024 * 1024, "max_match_stack_size");
  CHECK_EQ(limits.max_memo_table_size, 64u * 1024 * 1024, "max_memo_table_size");
  CHECK_EQ(limits.match_timeout_ns, 0u, "match_timeout_ns");
}

static void test_execution_settings(const void* arg) {
  (void)arg;
  const char* pattern =
    "(*max_parse_depth=5)(*class_sets)(*max_interval_bound=2)(*timeout=0.25)"
    "(**max_memo_table_size=0)(**foo)(**no_backtrack)(**memo_table=evict)a";
  nk_parser_options_t options = nk_parser_options_default();
  options.limits.max_interval_bound = 1;
  ink_parser_t parser;
  nk_error_t err = ink_parser_init(
    (const uint8_t*)pattern,
    (const uint8_t*)pattern + strlen(pattern),
    &nk_encoding_utf_8,
    NK_SCHEME_UTF_8,
    options,
    &parser
  );
  if (!CHECK(err == NK_SUCCESS, "init: %d", (int)err)) {
    return;
  }
  CHECK_EQ(ink_parser_execution_settings(&parser)->specified, 0u, "nothing specified before parsing");

  nk_node_t* node = NULL;
  err = ink_parser_parse(&parser, &node);
  CHECK(err == NK_SUCCESS, "parse: %d", (int)err);

  const nk_execution_settings_t* settings = ink_parser_execution_settings(&parser);
  CHECK_EQ(
    settings->specified,
    NK_EXECUTION_SETTING_MAX_PARSE_DEPTH | NK_EXECUTION_SETTING_MAX_INTERVAL_BOUND |
      NK_EXECUTION_SETTING_MATCH_TIMEOUT_NS | NK_EXECUTION_SETTING_MAX_MEMO_TABLE_SIZE |
      NK_EXECUTION_SETTING_NO_BACKTRACK | NK_EXECUTION_SETTING_MEMO_TABLE,
    "specified"
  );
  CHECK_EQ(settings->pattern_limits.max_parse_depth, 5u, "max_parse_depth");
  CHECK_EQ(settings->pattern_limits.max_interval_bound, 2u, "max_interval_bound");
  CHECK_EQ(settings->match_limits.match_timeout_ns, 250000000u, "match_timeout_ns");
  CHECK_EQ(settings->match_limits.max_memo_table_size, 0u, "max_memo_table_size");
  CHECK_EQ(settings->match_options.memo_table, NK_MEMO_TABLE_STRATEGY_EVICT, "memo_table");
  CHECK_EQ(settings->pattern_limits.max_parse_arena_size, 0u, "max_parse_arena_size");
  CHECK_EQ(settings->pattern_limits.max_nfa_size, 0u, "max_nfa_size");
  CHECK_EQ(settings->pattern_limits.max_dfa_cache_size, 0u, "max_dfa_cache_size");
  CHECK_EQ(settings->pattern_limits.max_pike_cache_size, 0u, "max_pike_cache_size");
  CHECK_EQ(settings->pattern_limits.max_alphabet_classes, 0u, "max_alphabet_classes");
  CHECK_EQ(settings->pattern_limits.max_alphabet_builtins, 0u, "max_alphabet_builtins");

  CHECK_EQ(parser.limits.max_parse_depth, 5u, "the limit of max_parse_depth");
  CHECK_EQ(parser.limits.max_interval_bound, 1u, "the limit of max_interval_bound");
  CHECK_EQ(parser.limits.max_parse_arena_size, NK_DEFAULT_MAX_PARSE_ARENA_SIZE, "the limit of max_parse_arena_size");
  CHECK_EQ(parser.limits.max_nfa_size, NK_DEFAULT_MAX_NFA_SIZE, "the limit of max_nfa_size");
  CHECK_EQ(parser.limits.max_dfa_cache_size, NK_DEFAULT_MAX_DFA_CACHE_SIZE, "the limit of max_dfa_cache_size");
  CHECK_EQ(parser.limits.max_pike_cache_size, NK_DEFAULT_MAX_PIKE_CACHE_SIZE, "the limit of max_pike_cache_size");
  CHECK_EQ(parser.limits.max_alphabet_classes, NK_DEFAULT_MAX_ALPHABET_CLASSES, "the limit of max_alphabet_classes");
  CHECK_EQ(parser.limits.max_alphabet_builtins, NK_DEFAULT_MAX_ALPHABET_BUILTINS, "the limit of max_alphabet_builtins");

  size_t warnings_len = 0;
  const nk_parser_warning_t* warnings = ink_parser_warnings(&parser, &warnings_len);
  if (CHECK_EQ(warnings_len, 1u, "warnings")) {
    CHECK_EQ(warnings[0].warning, NK_WARN_UNKNOWN_IMPLEMENTATION_SETTING, "warning");
    CHECK_EQ(warnings[0].length, 7u, "the span of the warning");
  }
  ink_parser_free(&parser);
}

static size_t* size_field(nk_pattern_limits_t* limits, size_t offset) {
  return (size_t*)(void*)((char*)limits + offset);
}

static void check_size_setting(
  const char* pattern,
  nk_execution_setting_t setting,
  size_t offset,
  size_t host_limit,
  size_t specified,
  size_t limit
) {
  nk_parser_options_t options = nk_parser_options_default();
  *size_field(&options.limits, offset) = host_limit;
  ink_parser_t parser;
  nk_error_t err = ink_parser_init(
    (const uint8_t*)pattern,
    (const uint8_t*)pattern + strlen(pattern),
    &nk_encoding_utf_8,
    NK_SCHEME_UTF_8,
    options,
    &parser
  );
  if (!CHECK(err == NK_SUCCESS, "init of %s: %d", pattern, (int)err)) {
    return;
  }
  nk_node_t* node = NULL;
  err = ink_parser_parse(&parser, &node);
  CHECK(err == NK_SUCCESS, "parse of %s: %d", pattern, (int)err);
  const nk_execution_settings_t* settings = ink_parser_execution_settings(&parser);
  nk_pattern_limits_t specified_limits = settings->pattern_limits;
  CHECK_EQ(settings->specified, setting, "specified by %s", pattern);
  CHECK_EQ(*size_field(&specified_limits, offset), specified, "the setting of %s", pattern);
  CHECK_EQ(*size_field(&parser.limits, offset), limit, "the limit of %s", pattern);
  ink_parser_free(&parser);
}

static void check_max_nfa_size_setting(const char* pattern, size_t host_limit, size_t specified, size_t limit) {
  size_t offset = offsetof(nk_pattern_limits_t, max_nfa_size);
  check_size_setting(pattern, NK_EXECUTION_SETTING_MAX_NFA_SIZE, offset, host_limit, specified, limit);
}

static void test_max_nfa_size_setting(const void* arg) {
  (void)arg;
  check_max_nfa_size_setting("(**max_nfa_size=4096)a", NK_DEFAULT_MAX_NFA_SIZE, 4096, 4096);
  check_max_nfa_size_setting("(**max_nfa_size=0)a", NK_DEFAULT_MAX_NFA_SIZE, 0, 0);
  check_max_nfa_size_setting("(**max_nfa_size=4096)a", 100, 4096, 100);
  check_max_nfa_size_setting("(**max_nfa_size=2097152)a", NK_DEFAULT_MAX_NFA_SIZE, 2097152, NK_DEFAULT_MAX_NFA_SIZE);
}

static void check_max_dfa_cache_size_setting(const char* pattern, size_t host_limit, size_t specified, size_t limit) {
  size_t offset = offsetof(nk_pattern_limits_t, max_dfa_cache_size);
  check_size_setting(pattern, NK_EXECUTION_SETTING_MAX_DFA_CACHE_SIZE, offset, host_limit, specified, limit);
}

static void test_max_dfa_cache_size_setting(const void* arg) {
  (void)arg;
  size_t whole = NK_DEFAULT_MAX_DFA_CACHE_SIZE;
  check_max_dfa_cache_size_setting("(**max_dfa_cache_size=4096)a", whole, 4096, 4096);
  check_max_dfa_cache_size_setting("(**max_dfa_cache_size=0)a", whole, 0, 0);
  check_max_dfa_cache_size_setting("(**max_dfa_cache_size=4096)a", 100, 4096, 100);
  check_max_dfa_cache_size_setting("(**max_dfa_cache_size=4194304)a", whole, 4194304, whole);
}

static void check_max_pike_cache_size_setting(const char* pattern, size_t host_limit, size_t specified, size_t limit) {
  size_t offset = offsetof(nk_pattern_limits_t, max_pike_cache_size);
  check_size_setting(pattern, NK_EXECUTION_SETTING_MAX_PIKE_CACHE_SIZE, offset, host_limit, specified, limit);
}

static void check_alphabet_settings(const char* pattern, uint32_t host_builtins, uint32_t classes, uint32_t builtins) {
  nk_parser_options_t options = nk_parser_options_default();
  options.limits.max_alphabet_builtins = host_builtins;
  ink_parser_t parser;
  nk_error_t err = ink_parser_init(
    (const uint8_t*)pattern,
    (const uint8_t*)pattern + strlen(pattern),
    &nk_encoding_utf_8,
    NK_SCHEME_UTF_8,
    options,
    &parser
  );
  if (!CHECK(err == NK_SUCCESS, "init of %s: %d", pattern, (int)err)) {
    return;
  }
  nk_node_t* node = NULL;
  err = ink_parser_parse(&parser, &node);
  CHECK(err == NK_SUCCESS, "parse of %s: %d", pattern, (int)err);
  const nk_execution_settings_t* settings = ink_parser_execution_settings(&parser);
  CHECK_EQ(
    settings->specified,
    NK_EXECUTION_SETTING_MAX_ALPHABET_CLASSES | NK_EXECUTION_SETTING_MAX_ALPHABET_BUILTINS,
    "specified by %s",
    pattern
  );
  CHECK_EQ(settings->pattern_limits.max_alphabet_classes, 8u, "the classes of %s", pattern);
  CHECK_EQ(settings->pattern_limits.max_alphabet_builtins, 4u, "the built-in sets of %s", pattern);
  CHECK_EQ(parser.limits.max_alphabet_classes, classes, "the limit of the classes of %s", pattern);
  CHECK_EQ(parser.limits.max_alphabet_builtins, builtins, "the limit of the built-in sets of %s", pattern);
  ink_parser_free(&parser);
}

static void test_max_alphabet_settings(const void* arg) {
  (void)arg;
  const char* pattern = "(**max_alphabet_classes=8)(**max_alphabet_builtins=4)a";
  check_alphabet_settings(pattern, NK_DEFAULT_MAX_ALPHABET_BUILTINS, 8, 4);
  check_alphabet_settings(pattern, 2, 8, 2);
}

static void test_max_pike_cache_size_setting(const void* arg) {
  (void)arg;
  size_t whole = NK_DEFAULT_MAX_PIKE_CACHE_SIZE;
  check_max_pike_cache_size_setting("(**max_pike_cache_size=4096)a", whole, 4096, 4096);
  check_max_pike_cache_size_setting("(**max_pike_cache_size=0)a", whole, 0, 0);
  check_max_pike_cache_size_setting("(**max_pike_cache_size=4096)a", 100, 4096, 100);
  check_max_pike_cache_size_setting("(**max_pike_cache_size=4194304)a", whole, 4194304, whole);
}

static nk_error_t parse_from(const char* pattern, uintptr_t stack_base, size_t limit, bool light) {
  nk_parser_options_t options = nk_parser_options_default();
  options.limits.max_parse_stack_size = limit;
  options.stack_base = stack_base;
  ink_parser_t parser;
  nk_error_t err = ink_parser_init(
    (const uint8_t*)pattern,
    (const uint8_t*)pattern + strlen(pattern),
    &nk_encoding_utf_8,
    NK_SCHEME_UTF_8,
    options,
    &parser
  );
  if (err == NK_SUCCESS) {
    if (light) {
      err = ink_parse_light(&parser);
    } else {
      nk_node_t* node = NULL;
      err = ink_parser_parse(&parser, &node);
    }
  }
  ink_parser_free(&parser);
  return err;
}

static void test_stack_base(const void* arg) {
  (void)arg;
  enum { LIMIT = 64 * 1024, FAR = 1024 * 1024 };
  uintptr_t here = ink_stack_address();
  const char* pattern = "(((a)))";
  for (int light = 0; light < 2; light++) {
    CHECK_EQ(parse_from(pattern, 0, LIMIT, light), NK_SUCCESS, "from where parsing begins (light: %d)", light);
    CHECK_EQ(parse_from(pattern, here, LIMIT, light), NK_SUCCESS, "from the host (light: %d)", light);
    CHECK_EQ(
      parse_from(pattern, here + LIMIT / 2, LIMIT, light),
      NK_SUCCESS,
      "from half of the limit above (light: %d)",
      light
    );
    CHECK_EQ(
      parse_from(pattern, here - LIMIT / 2, LIMIT, light),
      NK_SUCCESS,
      "from half of the limit below (light: %d)",
      light
    );
    CHECK_EQ(
      parse_from(pattern, here + FAR, LIMIT, light),
      NK_ERR_STACK_LIMIT_EXCEEDED,
      "from far above (light: %d)",
      light
    );
    CHECK_EQ(
      parse_from(pattern, here - FAR, LIMIT, light),
      NK_ERR_STACK_LIMIT_EXCEEDED,
      "from far below (light: %d)",
      light
    );
  }
}

static char* nested_groups(size_t depth) {
  char* pattern = test_xmalloc(2 * depth + 2);
  memset(pattern, '(', depth);
  pattern[depth] = 'a';
  memset(pattern + depth + 1, ')', depth);
  pattern[2 * depth + 1] = '\0';
  return pattern;
}

#ifndef NARAKU_TEST_INSTRUMENTED
static void test_stack_of_nesting(const void* arg) {
  (void)arg;
  enum { BYTES_PER_NESTING = 1000 };
  char* pattern = nested_groups(NK_DEFAULT_MAX_PARSE_DEPTH);
  for (int light = 0; light < 2; light++) {
    CHECK_EQ(
      parse_from(pattern, 0, NK_DEFAULT_MAX_PARSE_DEPTH * BYTES_PER_NESTING, light),
      NK_SUCCESS,
      "the deepest nesting (light: %d)",
      light
    );
  }
  free(pattern);
}
#endif

typedef struct {
  ink_parser_t parser;
  nk_node_t* root;
  nk_program_t* prog;
  nk_error_t err;
} deep_nesting_t;

static void* parse_deep_nesting(void* arg) {
  deep_nesting_t* deep = arg;
  deep->err = ink_parser_parse(&deep->parser, &deep->root);
  if (deep->err == NK_SUCCESS) {
    deep->err = ink_parser_postprocess(&deep->parser, deep->root);
  }
  return NULL;
}

static void* compile_deep_nesting(void* arg) {
  deep_nesting_t* deep = arg;
  ink_compiler_t compiler;
  ink_compiler_init(&compiler, (size_t)1 << 30);
  ink_compile_options_t options = {
    .optimize = true,
    .max_linear_memo_keys_per_char = INK_LOWERING_DEFAULT_MAX_LINEAR_MEMO_KEYS_PER_CHAR,
  };
  nk_encoding_cache_t* encoding_cache = nk_encoding_cache_new();
  if (encoding_cache == NULL) {
    deep->err = NK_ERR_MEMORY_ALLOCATION_FAILED;
  } else {
    deep->err =
      ink_program_of(&compiler, &deep->parser, deep->root, &nk_encoding_utf_8, encoding_cache, &options, &deep->prog);
    nk_encoding_cache_free(encoding_cache);
  }
  ink_compiler_free(&compiler);
  return NULL;
}

static bool run_on_stack(void* (*fn)(void*), void* arg, size_t stack_size) {
  pthread_attr_t attr;
  if (pthread_attr_init(&attr) != 0) {
    return false;
  }
  pthread_t thread;
  bool started = pthread_attr_setstacksize(&attr, stack_size) == 0 && pthread_create(&thread, &attr, fn, arg) == 0;
  pthread_attr_destroy(&attr);
  return started && pthread_join(thread, NULL) == 0;
}

static void test_compile_deep_nesting_on_a_small_stack(const void* arg) {
  (void)arg;
  enum { DEPTH = 10000 };
  char* pattern = nested_groups(DEPTH);
  nk_parser_options_t options = nk_parser_options_default();
  options.limits.max_parse_depth = DEPTH;
  deep_nesting_t deep = {.root = NULL, .prog = NULL, .err = NK_SUCCESS};
  nk_error_t err = ink_parser_init(
    (const uint8_t*)pattern,
    (const uint8_t*)pattern + strlen(pattern),
    &nk_encoding_utf_8,
    NK_SCHEME_UTF_8,
    options,
    &deep.parser
  );
  if (
    CHECK_EQ(err, NK_SUCCESS, "init") && CHECK(run_on_stack(parse_deep_nesting, &deep, (size_t)64 << 20), "parse") &&
    CHECK_EQ(deep.err, NK_SUCCESS, "the parsing") &&
    CHECK(run_on_stack(compile_deep_nesting, &deep, (size_t)128 << 10), "compile") &&
    CHECK_EQ(deep.err, NK_SUCCESS, "the compiling")
  ) {
    CHECK_EQ(nk_program_num_captures(deep.prog), DEPTH, "the groups");
  }
  if (deep.prog != NULL) {
    nk_program_free(deep.prog);
  }
  ink_parser_free(&deep.parser);
  free(pattern);
}

void limits_register(test_add_fn_t add) {
  add("limits/pattern_limits_default", test_pattern_limits_default, NULL);
  add("limits/match_limits_default", test_match_limits_default, NULL);
  add("limits/execution_settings", test_execution_settings, NULL);
  add("limits/max_nfa_size_setting", test_max_nfa_size_setting, NULL);
  add("limits/max_dfa_cache_size_setting", test_max_dfa_cache_size_setting, NULL);
  add("limits/max_pike_cache_size_setting", test_max_pike_cache_size_setting, NULL);
  add("limits/max_alphabet_settings", test_max_alphabet_settings, NULL);
  add("limits/stack_base", test_stack_base, NULL);
#ifndef NARAKU_TEST_INSTRUMENTED
  add("limits/stack_of_nesting", test_stack_of_nesting, NULL);
#endif
  add("limits/compile_deep_nesting_on_a_small_stack", test_compile_deep_nesting_on_a_small_stack, NULL);
}
