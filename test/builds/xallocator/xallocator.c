#include <naraku/encoding.h>
#include <naraku/internal/compiler/compile.h>
#include <naraku/internal/engine/engine.h>
#include <naraku/internal/engine/state.h>
#include <naraku/syntax.h>

#include "naraku_xallocator.h"
#include "naraku_xjmp.h"

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int failures;

static void check(int ok, const char* what) {
  if (!ok) {
    fprintf(stderr, "failed: %s\n", what);
    failures++;
  }
}

typedef struct {
  void* ptr;
  size_t size;
} block_t;

static block_t* blocks;
static size_t blocks_len;
static size_t blocks_cap;

static size_t allocations;
static size_t fail_at;  // SIZE_MAX: none
static size_t size_mismatches;
static size_t unsized_calls;
static size_t unknown_pointers;

static void add_block(void* ptr, size_t size) {
  if (blocks_len == blocks_cap) {
    blocks_cap = blocks_cap == 0 ? 64 : blocks_cap * 2;
    blocks = realloc(blocks, blocks_cap * sizeof(block_t));
    if (blocks == NULL) {
      abort();
    }
  }
  blocks[blocks_len++] = (block_t){.ptr = ptr, .size = size};
}

static void remove_block(void* ptr, size_t size, bool sized) {
  for (size_t i = blocks_len; i > 0; i--) {
    if (blocks[i - 1].ptr == ptr) {
      if (sized && blocks[i - 1].size != size) {
        size_mismatches++;
      }
      blocks[i - 1] = blocks[--blocks_len];
      return;
    }
  }
  unknown_pointers++;
}

static size_t longjmps;

void counting_longjmp(jmp_buf env, int val) {
  longjmps++;
  longjmp(env, val);
}

static bool fails(void) {
  return allocations++ == fail_at;
}

void* counting_malloc(size_t size) {
  if (fails()) {
    return NULL;
  }
  void* ptr = malloc(size);
  if (ptr != NULL) {
    add_block(ptr, size);
  }
  return ptr;
}

void* counting_realloc(void* ptr, size_t new_size, size_t old_size, bool sized) {
  if (!sized) {
    unsized_calls++;
  }
  if (fails()) {
    return NULL;
  }
  // Taken off before `realloc`: `ptr` is not to be used after it unless it fails.
  if (ptr != NULL) {
    remove_block(ptr, old_size, sized);
  }
  void* grown = realloc(ptr, new_size);
  if (grown == NULL) {
    if (ptr != NULL) {
      add_block(ptr, old_size);
    }
    return NULL;
  }
  add_block(grown, new_size);
  return grown;
}

void counting_free(void* ptr, size_t size, bool sized) {
  if (!sized) {
    unsized_calls++;
  }
  if (ptr == NULL) {
    return;
  }
  remove_block(ptr, size, sized);
  free(ptr);
}

static uint8_t* pattern;
static size_t pattern_len;

static void make_pattern(void) {
  static const char piece[] = "(a|[b-z\\p{Greek}]+?)";
  const size_t count = 3000;
  pattern_len = (sizeof(piece) - 1) * count + 2;
  pattern = malloc(pattern_len);
  if (pattern == NULL) {
    abort();
  }
  for (size_t i = 0; i < count; i++) {
    memcpy(pattern + i * (sizeof(piece) - 1), piece, sizeof(piece) - 1);
  }
  memcpy(pattern + pattern_len - 2, "\\1", 2);
}

static nk_error_t parse(void) {
  nk_parse_result_t* result;
  nk_error_t err = nk_parse(pattern, pattern_len, &nk_encoding_utf_8, nk_parser_options_default(), NULL, &result);
  nk_parse_result_free(result);
  return err;
}

static nk_error_t derive_ranges(void) {
  static const struct {
    const nk_encoding_t* enc;
    const char* name;
  } queries[] = {
    {&nk_encoding_shift_jis, "L"},
    {&nk_encoding_shift_jis, "Cn"},
    {&nk_encoding_gb18030, "L"},
    {&nk_encoding_gb18030, "Cn"},
    {&nk_encoding_euc_jp, "Greek"},
    {&nk_encoding_us_ascii, "Lu"},
    {&nk_encoding_us_ascii, "Ll"},
    {&nk_encoding_shift_jis, "L"},  // from the cache
  };
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (cache == NULL) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  nk_error_t err = NK_SUCCESS;
  for (size_t i = 0; i < sizeof(queries) / sizeof(queries[0]) && err == NK_SUCCESS; i++) {
    nk_prop_name_t prop;
    if (
      nk_prop_name_lookup((const uint8_t*)queries[i].name, strlen(queries[i].name), &prop) != NK_SUCCESS ||
      prop.kind != NK_PROP_NAME_CHAR
    ) {
      fprintf(stderr, "unknown property: %s\n", queries[i].name);
      abort();
    }
    nk_code_ranges_t ranges;
    err = nk_encoding_prop_ranges(queries[i].enc, NK_CHARSET_CONSISTENT, prop.char_prop, cache, &ranges);
    if (err == NK_SUCCESS && ranges.len == 0) {
      fprintf(stderr, "no ranges: %s\n", queries[i].name);
      abort();
    }
    if (err == NK_SUCCESS) {
      nk_code_ranges_t own;
      err = nk_encoding_prop_ranges(queries[i].enc, NK_CHARSET_CONSISTENT, prop.char_prop, NULL, &own);
      check(
        err != NK_SUCCESS ||
          (own.len == ranges.len && memcmp(own.ranges, ranges.ranges, own.len * sizeof(nk_code_range_t)) == 0),
        "the ranges without a cache"
      );
      nk_code_ranges_free(&own);
    }
  }
  nk_encoding_cache_free(cache);
  return err;
}

// More than the first room of the cache, which must still give the classes
// after a failing allocation.
static const struct {
  const nk_encoding_t* enc;
  nk_charset_mode_t mode;
  nk_case_fold_t case_fold;
} fold_class_queries[] = {
  {&nk_encoding_utf_8, NK_CHARSET_COMPAT, {NK_CASE_FOLD_FULL, NK_CASE_FOLD_LOCALE_NONE}},
  {&nk_encoding_utf_8, NK_CHARSET_COMPAT, {NK_CASE_FOLD_SIMPLE, NK_CASE_FOLD_LOCALE_TURKIC}},
  {&nk_encoding_shift_jis, NK_CHARSET_CONSISTENT, {NK_CASE_FOLD_FULL, NK_CASE_FOLD_LOCALE_NONE}},
  {&nk_encoding_shift_jis, NK_CHARSET_COMPAT, {NK_CASE_FOLD_FULL, NK_CASE_FOLD_LOCALE_NONE}},
  {&nk_encoding_us_ascii, NK_CHARSET_CONSISTENT, {NK_CASE_FOLD_SIMPLE, NK_CASE_FOLD_LOCALE_NONE}},
  {&nk_encoding_euc_jp, NK_CHARSET_COMPAT, {NK_CASE_FOLD_FULL, NK_CASE_FOLD_LOCALE_ASCII}},
  {&nk_encoding_utf_8, NK_CHARSET_COMPAT, {NK_CASE_FOLD_FULL, NK_CASE_FOLD_LOCALE_NONE}},  // from the cache
};

static nk_encoding_cache_t* expected_fold_classes;

static void build_expected_fold_classes(void) {
  fail_at = SIZE_MAX;
  expected_fold_classes = nk_encoding_cache_new();
  for (size_t i = 0; i < sizeof(fold_class_queries) / sizeof(fold_class_queries[0]); i++) {
    nk_fold_classes_t classes;
    if (
      expected_fold_classes == NULL ||
      nk_encoding_fold_classes(
        fold_class_queries[i].enc,
        fold_class_queries[i].mode,
        fold_class_queries[i].case_fold,
        expected_fold_classes,
        &classes
      ) != NK_SUCCESS ||
      classes.len == 0
    ) {
      fprintf(stderr, "the expected classes of case folding\n");
      abort();
    }
  }
}

static nk_error_t build_fold_classes(void) {
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (cache == NULL) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  nk_error_t first = NK_SUCCESS;
  for (size_t i = 0; i < sizeof(fold_class_queries) / sizeof(fold_class_queries[0]); i++) {
    const nk_encoding_t* enc = fold_class_queries[i].enc;
    nk_charset_mode_t m = fold_class_queries[i].mode;
    nk_case_fold_t case_fold = fold_class_queries[i].case_fold;
    nk_fold_classes_t expected;
    if (nk_encoding_fold_classes(enc, m, case_fold, expected_fold_classes, &expected) != NK_SUCCESS) {
      abort();
    }
    for (int own = 0; own < 2; own++) {
      nk_fold_classes_t classes;
      nk_error_t err = nk_encoding_fold_classes(enc, m, case_fold, own ? NULL : cache, &classes);
      if (err == NK_SUCCESS) {
        check(
          classes.len == expected.len &&
            memcmp(classes.elements, expected.elements, classes.len * sizeof(uint32_t)) == 0,
          own ? "the classes without a cache" : "the classes of the cache"
        );
      } else if (first == NK_SUCCESS) {
        first = err;
      }
      nk_fold_classes_free(&classes);
    }
    bool folded = false;
    nk_error_t err = nk_encoding_folded_from_others(enc, m, case_fold, cache, 'a', &folded);
    if (err == NK_SUCCESS) {
      check(folded, "a is folded from A");
    } else if (first == NK_SUCCESS) {
      first = err;
    }
  }
  nk_encoding_cache_free(cache);
  return first;
}

static nk_error_t compile_pattern(const char* source, nk_program_t** out_prog) {
  const uint8_t* p = (const uint8_t*)source;
  nk_parse_result_t* result = NULL;
  nk_error_t err = nk_parse(p, strlen(source), &nk_encoding_utf_8, nk_parser_options_default(), NULL, &result);
  nk_encoding_cache_t* cache = NULL;
  if (err == NK_SUCCESS) {
    cache = nk_encoding_cache_new();
    if (cache == NULL) {
      err = NK_ERR_MEMORY_ALLOCATION_FAILED;
    }
  }
  if (err == NK_SUCCESS) {
    ink_compiler_t compiler;
    ink_compiler_init(&compiler, (size_t)1 << 30);
    ink_compile_options_t options = {
      .optimize = true,
      .max_linear_memo_keys_per_char = INK_LOWERING_DEFAULT_MAX_LINEAR_MEMO_KEYS_PER_CHAR,
    };
    err = ink_program_of(&compiler, result, &nk_encoding_utf_8, cache, &options, out_prog);
    ink_compiler_free(&compiler);
  }
  nk_encoding_cache_free(cache);
  nk_parse_result_free(result);
  return err;
}

static const char* const COMPILED = "(?i)\\A(?:(?=(a|ab))(?:a|a)|[\\p{Greek}c-f]{2,5}+|(?~xy))*?(?<!z)\\1b";

static nk_error_t compile(void) {
  nk_program_t* prog = NULL;
  nk_error_t err = compile_pattern(COMPILED, &prog);
  if (prog != NULL) {
    nk_program_free(prog);
  }
  return err;
}

static nk_error_t compile_by_api(void) {
  static const struct {
    const char* source;
    const nk_encoding_t* enc;
  } patterns[] = {
    {"(?i)\\A(?<x>a|ab)(?:[\\p{Greek}c-f]{2,5}+|(?~xy)|[aa])*?(?<!z)\\k<x>b", &nk_encoding_utf_8},
    {"\\u00E9(?<y>[\\p{Greek}c])\\k<y>", &nk_encoding_euc_jp},
  };
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (cache == NULL) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  nk_error_t err = NK_SUCCESS;
  for (size_t i = 0; i < sizeof(patterns) / sizeof(patterns[0]) && err == NK_SUCCESS; i++) {
    const uint8_t* p = (const uint8_t*)patterns[i].source;
    nk_pattern_t* pattern = NULL;
    nk_program_t* prog = NULL;
    nk_program_t* other = NULL;
    err = nk_pattern_new(
      p,
      strlen(patterns[i].source),
      patterns[i].enc,
      nk_pattern_options_default(),
      cache,
      NULL,
      &pattern,
      &prog
    );
    if (err == NK_SUCCESS && prog == NULL) {
      const nk_encoding_t* enc = nk_pattern_fixed_encoding(pattern) ? nk_pattern_encoding(pattern) : patterns[i].enc;
      err = nk_program_new(pattern, enc, cache, NULL, &prog);
    }
    if (err == NK_SUCCESS && !nk_pattern_fixed_encoding(pattern)) {
      err = nk_program_new(pattern, &nk_encoding_euc_jp, cache, NULL, &other);
    }
    nk_program_free(other);
    nk_program_free(prog);
    nk_pattern_free(pattern);
  }
  nk_encoding_cache_free(cache);
  return err;
}

static uint8_t subject[300];

static uint8_t api_subject[300];

typedef enum {
  API_MATCH,
  API_MATCH_NEXT,
  API_MATCH_BACKWARD,
  API_MATCH_EXISTS,
  API_MATCH_AT,
  API_CALL_COUNT,
} api_call_t;

static nk_error_t match_in_new_state(const nk_program_t* prog, api_call_t call) {
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (cache == NULL) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  nk_error_t err;
  const size_t len = sizeof(api_subject);
  nk_span_t captures[8];
  nk_match_t match = {.captures = captures, .tried_at = 0};
  bool matched = false;
  nk_span_t all = {0, len};
  switch (call) {
    case API_MATCH:
      err = nk_match(prog, NULL, cache, api_subject, len, all, false, &match, &matched);
      break;
    case API_MATCH_NEXT:
    {
      nk_match_iter_t iter;
      nk_match_iter_init(&iter, prog, NULL, cache, api_subject, len, all, false);
      err = nk_match_iter_next(&iter, &match, &matched);
      if (err == NK_SUCCESS && matched) {
        err = nk_match_iter_next(&iter, &match, &matched);
      }
      nk_match_iter_destroy(&iter);
      break;
    }
    case API_MATCH_BACKWARD:
      err = nk_match_backward(prog, NULL, cache, api_subject, len, all, false, &match, &matched);
      break;
    case API_MATCH_EXISTS:
      err = nk_match(prog, NULL, cache, api_subject, len, all, false, NULL, &matched);
      break;
    default:
      err = nk_match(prog, NULL, cache, api_subject, len, (nk_span_t){3, 3}, false, &match, &matched);
      break;
  }
  if (err == NK_SUCCESS && !matched) {
    fprintf(stderr, "no match by the API\n");
    abort();
  }
  nk_encoding_cache_free(cache);
  return err;
}

static nk_program_t* program_by_api(const char* source) {
  const uint8_t* p = (const uint8_t*)source;
  nk_pattern_t* pattern = NULL;
  nk_program_t* prog = NULL;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  nk_pattern_options_t options = nk_pattern_options_default();
  if (
    cache == NULL ||
    nk_pattern_new(p, strlen(source), &nk_encoding_utf_8, options, cache, NULL, &pattern, &prog) != NK_SUCCESS ||
    (prog == NULL && nk_program_new(pattern, &nk_encoding_utf_8, cache, NULL, &prog) != NK_SUCCESS)
  ) {
    fprintf(stderr, "the programs to match by the API\n");
    abort();
  }
  nk_pattern_free(pattern);
  nk_encoding_cache_free(cache);
  return prog;
}

static nk_error_t match_by_state(const nk_program_t* prog, ink_engine_t engine, ink_memo_mode_t memo) {
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (cache == NULL) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  ink_match_state_t state;
  ink_match_state_init(&state, prog, NULL);
  ink_match_state_set_engine(&state, engine);
  ink_match_state_set_memo_mode(&state, memo);
  nk_span_t captures[8];
  nk_match_t match = {.captures = captures, .tried_at = 0};
  bool matched = false;
  nk_span_t all = {0, sizeof(subject)};
  nk_error_t err = ink_match_by_state(&state, cache, subject, sizeof(subject), all, false, &match, &matched);
  if (err == NK_SUCCESS) {
    err = ink_match_again(&state, cache, subject, sizeof(subject), 1, 0, &match, &matched);
  }
  if (err == NK_SUCCESS && !matched) {
    fprintf(stderr, "no match\n");
    abort();
  }
  nk_encoding_cache_free(cache);
  ink_match_state_destroy(&state);
  return err;
}

static nk_error_t match_by_api(void) {
  size_t failing = fail_at;
  fail_at = SIZE_MAX;
  nk_program_t* by_api[2] = {
    program_by_api("(?<x>a)(?:\\k<x>|[\\p{Greek}c])*?b"),
    program_by_api("(?:a|a[\\p{Greek}c])*b"),
  };
  fail_at = failing;
  allocations = 0;
  nk_error_t err = NK_SUCCESS;
  for (size_t i = 0; i < sizeof(by_api) / sizeof(by_api[0]) && err == NK_SUCCESS; i++) {
    for (int call = 0; call < API_CALL_COUNT && err == NK_SUCCESS; call++) {
      err = match_in_new_state(by_api[i], (api_call_t)call);
    }
  }
  nk_program_free(by_api[1]);
  nk_program_free(by_api[0]);
  return err;
}

static nk_error_t match(void) {
  size_t failing = fail_at;
  fail_at = SIZE_MAX;
  nk_program_t* backtracked = NULL;
  nk_program_t* automata = NULL;
  if (
    compile_pattern("(?:(?=(a|ab))(?:a|a)|(?~xy))*b", &backtracked) != NK_SUCCESS ||
    compile_pattern("(?:a|b[\\p{Greek}c])*b", &automata) != NK_SUCCESS
  ) {
    fprintf(stderr, "the programs to match\n");
    abort();
  }
  fail_at = failing;
  allocations = 0;
  nk_error_t err = match_by_state(backtracked, INK_ENGINE_BACKTRACK, INK_MEMO_ALWAYS);
  if (err == NK_SUCCESS) {
    err = match_by_state(automata, INK_ENGINE_PIKE, INK_MEMO_NEVER);
  }
  if (err == NK_SUCCESS) {
    err = match_by_state(automata, INK_ENGINE_DFA, INK_MEMO_NEVER);
  }
  nk_program_free(automata);
  nk_program_free(backtracked);
  return err;
}

static uint8_t upgrade_subjects[2][NK_DEFAULT_UPGRADE_LEN + 3];

// A fast compile made without failing allocations upgrades, on a short string
// by the visits of its memo places and on a long one from the start.
static nk_error_t upgrade(void) {
  size_t failing = fail_at;
  fail_at = SIZE_MAX;
  static const char* const source = "\\A(?:(a|ab|b)*c|(?:ab)*d)";
  nk_program_t* progs[2] = {program_by_api(source), program_by_api(source)};
  check(
    ink_program_body(progs[0])->fast_compile && ink_program_body(progs[1])->fast_compile,
    "upgrade: the programs are fast compiles"
  );
  fail_at = failing;
  allocations = 0;
  static const size_t lens[2] = {31, sizeof(upgrade_subjects[1])};
  nk_error_t err = NK_SUCCESS;
  for (size_t i = 0; i < 2 && err == NK_SUCCESS; i++) {
    nk_encoding_cache_t* cache = nk_encoding_cache_new();
    if (cache == NULL) {
      err = NK_ERR_MEMORY_ALLOCATION_FAILED;
      break;
    }
    nk_span_t captures[2];
    nk_match_t match = {.captures = captures, .tried_at = 0};
    bool matched = false;
    nk_span_t all = {0, lens[i]};
    err = nk_match(progs[i], NULL, cache, upgrade_subjects[i], lens[i], all, false, &match, &matched);
    if (err == NK_SUCCESS) {
      check(matched && captures[0].begin == 0 && captures[0].end == lens[i], "upgrade: matches the whole string");
      check(!ink_program_body(progs[i])->fast_compile, "upgrade: upgraded");
    }
    nk_encoding_cache_free(cache);
  }
  nk_program_free(progs[1]);
  nk_program_free(progs[0]);
  return err;
}

static void check_normalize(void) {
  static uint8_t text[1 + 200 * 4];
  size_t n = 0;
  text[n++] = 'a';
  for (size_t i = 0; i < 200; i++) {
    memcpy(text + n, "\xCC\x81\xCC\x96", 4);
    n += 4;
  }
  static uint8_t out[4096];
  fail_at = SIZE_MAX;
  for (int form = NK_NORMALIZATION_NFC; form <= NK_NORMALIZATION_NFKD; form++) {
    allocations = 0;
    size_t read = 0;
    bool modified = false;
    while (read < n) {
      nk_normalize_t r = nk_encoding_normalize(
        &nk_encoding_utf_8,
        NK_CHARSET_COMPAT,
        (nk_normalization_form_t)form,
        text + read,
        n - read,
        out,
        sizeof(out)
      );
      if (r.error != NK_SUCCESS || r.no_room || r.read == 0) {
        check(0, "normalize: reads all the text");
        break;
      }
      read += r.read;
      modified = modified || r.modified;
    }
    check(modified, "normalize: reorders the marks");
    check(allocations == 0, "normalize: allocates nothing");
  }
}

// The allocations of `nk_program_new` for a pattern that the single-walk
// compile does not take, made by `nk_pattern_new` with
// `out_single_walk_program` if `tried`.
static size_t program_allocations(const char* source, bool tried) {
  fail_at = SIZE_MAX;
  const uint8_t* p = (const uint8_t*)source;
  nk_pattern_t* pattern = NULL;
  nk_program_t* prog = NULL;
  if (
    nk_pattern_new(
      p,
      strlen(source),
      &nk_encoding_utf_8,
      nk_pattern_options_default(),
      NULL,
      NULL,
      &pattern,
      tried ? &prog : NULL
    ) != NK_SUCCESS ||
    prog != NULL
  ) {
    fprintf(stderr, "the pattern without a single-walk program\n");
    abort();
  }
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  allocations = 0;
  if (cache == NULL || nk_program_new(pattern, &nk_encoding_utf_8, cache, NULL, &prog) != NK_SUCCESS) {
    fprintf(stderr, "the program of the pattern\n");
    abort();
  }
  size_t n = allocations;
  nk_program_free(prog);
  nk_encoding_cache_free(cache);
  nk_pattern_free(pattern);
  return n;
}

// The walk of the single-walk compile refuses a loop whose body may be empty,
// in a block of its own, which `nk_program_new` allocates only if
// `nk_pattern_new` has not tried the walk.
static void check_single_walk_once(void) {
  static const char* const source = "(?:a?c?)*b";
  check(
    program_allocations(source, false) == program_allocations(source, true) + 1,
    "nk_program_new does not walk again the nodes that the walk of nk_pattern_new refused"
  );
}

static void check_use(nk_error_t (*use)(void), const char* name) {
  char what[256];
  size_t kept = blocks_len;
  fail_at = SIZE_MAX;
  allocations = 0;
  nk_error_t err = use();
  size_t total = allocations;
  snprintf(what, sizeof(what), "%s: succeeds (%d)", name, (int)err);
  check(err == NK_SUCCESS, what);
  snprintf(what, sizeof(what), "%s: allocates through the allocator of the host", name);
  check(total > 1, what);
  snprintf(what, sizeof(what), "%s: frees every block (%zu left)", name, blocks_len - kept);
  check(blocks_len == kept, what);

  for (size_t n = 0; n < total; n++) {
    fail_at = n;
    allocations = 0;
    err = use();
    snprintf(what, sizeof(what), "%s, allocation %zu of %zu failing: fails by it (%d)", name, n, total, (int)err);
    check(err == NK_ERR_MEMORY_ALLOCATION_FAILED, what);
    snprintf(
      what,
      sizeof(what),
      "%s, allocation %zu of %zu failing: frees every block (%zu left)",
      name,
      n,
      total,
      blocks_len - kept
    );
    check(blocks_len == kept, what);
  }
  printf("%s: %zu allocations\n", name, total);
}

int main(void) {
  make_pattern();
  check_use(parse, "parse");
  check_use(derive_ranges, "derive_ranges");
  build_expected_fold_classes();
  check_use(build_fold_classes, "build_fold_classes");
  nk_encoding_cache_free(expected_fold_classes);
  check_use(compile, "compile");
  check(longjmps > 0, "the compiler gives its errors through NARAKU_XJMP");
  memset(subject, 'a', sizeof(subject));
  subject[sizeof(subject) - 1] = 'b';
  check_use(match, "match");
  check_use(compile_by_api, "compile_by_api");
  for (size_t i = 0; i < sizeof(api_subject); i++) {
    api_subject[i] = i % 3 == 2 ? 'b' : 'a';
  }
  check_use(match_by_api, "match_by_api");
  for (size_t i = 0; i < 2; i++) {
    for (size_t j = 0; j < sizeof(upgrade_subjects[i]); j++) {
      upgrade_subjects[i][j] = j % 2 == 0 ? 'a' : 'b';
    }
  }
  upgrade_subjects[0][30] = 'd';
  upgrade_subjects[1][sizeof(upgrade_subjects[1]) - 1] = 'd';
  check_use(upgrade, "upgrade");
  check_normalize();
  check_single_walk_once();
  check(size_mismatches == 0, "the sizes given to the sized functions are those of the blocks");
  check(unsized_calls == 0, "Naraku gives the sizes (no call of NARAKU_XREALLOC or NARAKU_XFREE)");
  check(unknown_pointers == 0, "Naraku frees only the blocks of the allocator");
  free(pattern);
  free(blocks);
  if (failures == 0) {
    printf("Naraku allocates and frees through NARAKU_XALLOCATOR\n");
  }
  return failures == 0 ? 0 : 1;
}
