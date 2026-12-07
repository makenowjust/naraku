#include "test_support.h"

#include <naraku/encoding.h>
#include <naraku/limits.h>
#include <naraku/internal/syntax.h>
#include <naraku/syntax.h>

#include <stdint.h>
#include <string.h>

static void test_pattern_limits_default(const void* arg) {
  (void)arg;
  nk_pattern_limits_t limits = nk_pattern_limits_default();
  CHECK_EQ(limits.max_interval_bound, 100000u, "max_interval_bound");
  CHECK_EQ(limits.max_parse_depth, 1000u, "max_parse_depth");
  CHECK_EQ(limits.max_parse_arena_size, 1024u * 1024 * 1024, "max_parse_arena_size");
  CHECK_EQ(limits.max_parse_stack_size, SIZE_MAX, "max_parse_stack_size");
  CHECK_EQ(limits.max_nfa_size, 1024u * 1024, "max_nfa_size");
}

static void test_match_limits_default(const void* arg) {
  (void)arg;
  nk_match_limits_t limits = nk_match_limits_default();
  CHECK_EQ(limits.max_match_stack_size, 64u * 1024 * 1024, "max_match_stack_size");
  CHECK_EQ(limits.max_memo_table_size, 64u * 1024 * 1024, "max_memo_table_size");
  CHECK_EQ(limits.max_dfa_cache_size, 2u * 1024 * 1024, "max_dfa_cache_size");
  CHECK_EQ(limits.match_timeout_ns, 0u, "match_timeout_ns");
}

static void test_execution_settings(const void* arg) {
  (void)arg;
  const char* pattern =
    "(*max_parse_depth=5)(*class_sets)(*max_interval_bound=2)(*timeout=0.25)"
    "(**max_memo_table_size=0)(**foo)(**no_backtrack)(**memo_table=evict)a";
  nk_parser_options_t options = nk_parser_options_default();
  options.limits.max_interval_bound = 1;
  nk_parser_t parser;
  nk_error_t err = nk_parser_init(
    (const uint8_t*)pattern,
    (const uint8_t*)pattern + strlen(pattern),
    &nk_encoding_utf_8,
    options,
    &parser
  );
  if (!CHECK(err == NK_SUCCESS, "init: %d", (int)err)) {
    return;
  }
  CHECK_EQ(nk_parser_execution_settings(&parser)->written, 0u, "nothing written before parsing");

  nk_node_t* node = NULL;
  err = nk_parser_parse(&parser, &node);
  CHECK(err == NK_SUCCESS, "parse: %d", (int)err);

  const nk_execution_settings_t* settings = nk_parser_execution_settings(&parser);
  CHECK_EQ(
    settings->written,
    NK_EXECUTION_SETTING_MAX_PARSE_DEPTH | NK_EXECUTION_SETTING_MAX_INTERVAL_BOUND |
      NK_EXECUTION_SETTING_MATCH_TIMEOUT_NS | NK_EXECUTION_SETTING_MAX_MEMO_TABLE_SIZE |
      NK_EXECUTION_SETTING_NO_BACKTRACK | NK_EXECUTION_SETTING_MEMO_TABLE,
    "written"
  );
  CHECK_EQ(settings->pattern_limits.max_parse_depth, 5u, "max_parse_depth");
  CHECK_EQ(settings->pattern_limits.max_interval_bound, 2u, "max_interval_bound");
  CHECK_EQ(settings->match_limits.match_timeout_ns, 250000000u, "match_timeout_ns");
  CHECK_EQ(settings->match_limits.max_memo_table_size, 0u, "max_memo_table_size");
  CHECK_EQ(settings->match_options.memo_table, NK_MEMO_TABLE_STRATEGY_EVICT, "memo_table");
  CHECK_EQ(settings->pattern_limits.max_parse_arena_size, 0u, "max_parse_arena_size");
  CHECK_EQ(settings->pattern_limits.max_nfa_size, 0u, "max_nfa_size");
  CHECK_EQ(settings->match_limits.max_dfa_cache_size, 0u, "max_dfa_cache_size");

  CHECK_EQ(parser.limits.max_parse_depth, 5u, "the limit of max_parse_depth");
  CHECK_EQ(parser.limits.max_interval_bound, 1u, "the limit of max_interval_bound");
  CHECK_EQ(parser.limits.max_parse_arena_size, NK_DEFAULT_MAX_PARSE_ARENA_SIZE, "the limit of max_parse_arena_size");
  CHECK_EQ(parser.limits.max_nfa_size, NK_DEFAULT_MAX_NFA_SIZE, "the limit of max_nfa_size");

  size_t warnings_len = 0;
  const nk_parser_warning_t* warnings = nk_parser_warnings(&parser, &warnings_len);
  if (CHECK_EQ(warnings_len, 1u, "warnings")) {
    CHECK_EQ(warnings[0].warning, NK_WARN_UNKNOWN_IMPLEMENTATION_SETTING, "warning");
    CHECK_EQ(warnings[0].length, 7u, "the span of the warning");
  }
  nk_parser_free(&parser);
}

static void check_max_nfa_size_setting(const char* pattern, size_t host_limit, size_t written, size_t limit) {
  nk_parser_options_t options = nk_parser_options_default();
  options.limits.max_nfa_size = host_limit;
  nk_parser_t parser;
  nk_error_t err = nk_parser_init(
    (const uint8_t*)pattern,
    (const uint8_t*)pattern + strlen(pattern),
    &nk_encoding_utf_8,
    options,
    &parser
  );
  if (!CHECK(err == NK_SUCCESS, "init of %s: %d", pattern, (int)err)) {
    return;
  }
  nk_node_t* node = NULL;
  err = nk_parser_parse(&parser, &node);
  CHECK(err == NK_SUCCESS, "parse of %s: %d", pattern, (int)err);
  const nk_execution_settings_t* settings = nk_parser_execution_settings(&parser);
  CHECK_EQ(settings->written, NK_EXECUTION_SETTING_MAX_NFA_SIZE, "written by %s", pattern);
  CHECK_EQ(settings->pattern_limits.max_nfa_size, written, "max_nfa_size of %s", pattern);
  CHECK_EQ(parser.limits.max_nfa_size, limit, "the limit of max_nfa_size of %s", pattern);
  nk_parser_free(&parser);
}

static void test_max_nfa_size_setting(const void* arg) {
  (void)arg;
  check_max_nfa_size_setting("(**max_nfa_size=4096)a", NK_DEFAULT_MAX_NFA_SIZE, 4096, 4096);
  check_max_nfa_size_setting("(**max_nfa_size=0)a", NK_DEFAULT_MAX_NFA_SIZE, 0, 0);
  check_max_nfa_size_setting("(**max_nfa_size=4096)a", 100, 4096, 100);
  check_max_nfa_size_setting("(**max_nfa_size=2097152)a", NK_DEFAULT_MAX_NFA_SIZE, 2097152, NK_DEFAULT_MAX_NFA_SIZE);
}

static nk_error_t parse_from(const char* pattern, uintptr_t stack_base, size_t limit, bool light) {
  nk_parser_options_t options = nk_parser_options_default();
  options.limits.max_parse_stack_size = limit;
  options.stack_base = stack_base;
  nk_parser_t parser;
  nk_error_t err = nk_parser_init(
    (const uint8_t*)pattern,
    (const uint8_t*)pattern + strlen(pattern),
    &nk_encoding_utf_8,
    options,
    &parser
  );
  if (err == NK_SUCCESS) {
    if (light) {
      err = ink_parse_light(&parser);
    } else {
      nk_node_t* node = NULL;
      err = nk_parser_parse(&parser, &node);
    }
  }
  nk_parser_free(&parser);
  return err;
}

static void test_stack_base(const void* arg) {
  (void)arg;
  enum { LIMIT = 64 * 1024, FAR = 1024 * 1024 };
  volatile char host = 0;
  uintptr_t here = (uintptr_t)&host;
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

void limits_register(test_add_fn_t add) {
  add("limits/pattern_limits_default", test_pattern_limits_default, NULL);
  add("limits/match_limits_default", test_match_limits_default, NULL);
  add("limits/execution_settings", test_execution_settings, NULL);
  add("limits/max_nfa_size_setting", test_max_nfa_size_setting, NULL);
  add("limits/stack_base", test_stack_base, NULL);
}
