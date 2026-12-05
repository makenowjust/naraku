/**
 * The limits (`include/naraku/limits.h`): `nk_match_limits_default` gives the
 * default of each limit of a matching; the switches at the head of a pattern
 * write the execution settings (`nk_parser_execution_settings`) and lower the
 * limits of parsing, but not below those of the options, and an unknown
 * setting of the implementation is ignored.
 */

#include "test_support.h"

#include <naraku/encoding.h>
#include <naraku/limits.h>
#include <naraku/syntax.h>

#include <string.h>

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
    "(*max_parse_depth=5)(*class_sets)(*range_quantifier_max_repetition=2)(*timeout=0.25)"
    "(**max_memo_table_size=0)(**foo)(**no_backtrack)(**memo_table_strategy=evict)a";
  nk_parser_options_t options = nk_parser_options_default();
  options.limits.range_quantifier_max_repetition = 1;
  nk_parser_t parser;
  nk_error_t err = nk_parser_init(
    &nk_encoding_utf_8,
    (const uint8_t*)pattern,
    (const uint8_t*)pattern + strlen(pattern),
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
    NK_EXECUTION_SETTING_MAX_PARSE_DEPTH | NK_EXECUTION_SETTING_RANGE_QUANTIFIER_MAX_REPETITION |
      NK_EXECUTION_SETTING_MATCH_TIMEOUT_NS | NK_EXECUTION_SETTING_MAX_MEMO_TABLE_SIZE |
      NK_EXECUTION_SETTING_NO_BACKTRACK | NK_EXECUTION_SETTING_MEMO_TABLE_STRATEGY,
    "written"
  );
  CHECK_EQ(settings->pattern_limits.max_parse_depth, 5u, "max_parse_depth");
  CHECK_EQ(settings->pattern_limits.range_quantifier_max_repetition, 2u, "range_quantifier_max_repetition");
  CHECK_EQ(settings->match_limits.match_timeout_ns, 250000000u, "match_timeout_ns");
  CHECK_EQ(settings->match_limits.max_memo_table_size, 0u, "max_memo_table_size");
  CHECK_EQ(settings->match_options.memo_table_strategy, NK_MEMO_TABLE_STRATEGY_EVICT, "memo_table_strategy");
  // The fields not written are 0.
  CHECK_EQ(settings->pattern_limits.max_parse_arena_size, 0u, "max_parse_arena_size");
  CHECK_EQ(settings->match_limits.max_dfa_cache_size, 0u, "max_dfa_cache_size");

  // The limits of parsing are the smaller of the pattern's and the options'.
  CHECK_EQ(parser.limits.max_parse_depth, 5u, "the limit of max_parse_depth");
  CHECK_EQ(parser.limits.range_quantifier_max_repetition, 1u, "the limit of range_quantifier_max_repetition");
  CHECK_EQ(parser.limits.max_parse_arena_size, NK_DEFAULT_MAX_PARSE_ARENA_SIZE, "the limit of max_parse_arena_size");

  // The unknown setting of the implementation is ignored with a warning.
  size_t warnings_len = 0;
  const nk_parser_warning_t* warnings = nk_parser_warnings(&parser, &warnings_len);
  if (CHECK_EQ(warnings_len, 1u, "warnings")) {
    CHECK_EQ(warnings[0].warning, NK_WARN_UNKNOWN_IMPLEMENTATION_SETTING, "warning");
    CHECK_EQ(warnings[0].length, 7u, "the span of the warning");
  }
  nk_parser_free(&parser);
}

void limits_register(test_add_fn_t add) {
  add("limits/match_limits_default", test_match_limits_default, NULL);
  add("limits/execution_settings", test_execution_settings, NULL);
}
