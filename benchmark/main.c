#define _POSIX_C_SOURCE 200809L
#include <naraku.h>
#include <naraku/internal/compiler/compile.h>

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

static void check(nk_error_t error) {
  if (error != NK_SUCCESS) {
    fprintf(stderr, "Naraku error %d\n", (int)error);
    exit(EXIT_FAILURE);
  }
}

#ifdef NARAKU_XALLOCATOR
void memory_begin(void);
void memory_report(void);
void memory_check(void);
#else
static uint64_t now(void) {
  struct timespec t;
  if (clock_gettime(CLOCK_MONOTONIC, &t) != 0) {
    perror("clock_gettime");
    exit(EXIT_FAILURE);
  }
  return (uint64_t)t.tv_sec * 1000000000 + (uint64_t)t.tv_nsec;
}
#endif

int main(int argc, char** argv) {
  if (argc != 7) {
    fprintf(stderr, "usage: %s mode pattern input_bytes begin end last_start\n", argv[0]);
    return EXIT_FAILURE;
  }
  bool parse = strcmp(argv[1], "parse") == 0;
  bool single_walk = strcmp(argv[1], "single-walk") == 0;
  bool fast = strcmp(argv[1], "fast") == 0;
  bool full = strcmp(argv[1], "full") == 0;
  bool light = strcmp(argv[1], "light") == 0;
  bool fragments = strcmp(argv[1], "fragments") == 0;
  bool fallback = strcmp(argv[1], "fallback") == 0;
  bool first = strcmp(argv[1], "first") == 0;
  bool exists = strcmp(argv[1], "exists") == 0;
  bool whole = strcmp(argv[1], "whole") == 0;
  bool backward = strcmp(argv[1], "backward") == 0;
  bool iter = strcmp(argv[1], "iter") == 0;
  bool matching = exists || whole || backward || iter || strcmp(argv[1], "groups") == 0;
  if (!parse && !light && !fragments && !single_walk && !fallback && !first && !fast && !full && !matching)
    return EXIT_FAILURE;

  const uint8_t* source = (const uint8_t*)argv[2];
  size_t length = strlen(argv[2]);
  size_t bytes = strtoul(argv[3], NULL, 10);
  uint8_t* input = malloc(bytes + 1);
  if (!input || fread(input, 1, bytes, stdin) != bytes) return EXIT_FAILURE;
  input[bytes] = 0;
  nk_fragment_t* parts = NULL;
  if (fragments) {
    parts = calloc(length / 2, sizeof(nk_fragment_t));
    if (!parts) return EXIT_FAILURE;
    for (size_t i = 0; i < length / 2; i++) {
      parts[i] = (nk_fragment_t){.bytes = source + i * 2, .bytes_len = 2};
    }
  }

  nk_span_t starts = {0, strtoul(argv[6], NULL, 10)};
  bool expected = strcmp(argv[4], "-") != 0;
  nk_span_t span = {strtoul(argv[4], NULL, 10), strtoul(argv[5], NULL, 10)};
  const nk_encoding_t* enc = &nk_encoding_utf_8;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (cache == NULL) return EXIT_FAILURE;
  nk_pattern_t* pattern = NULL;
  nk_program_t* program = NULL;
  nk_match_t match = {0};
  if (first) {
    match.captures = calloc(1, sizeof(nk_span_t));
    if (!match.captures) return EXIT_FAILURE;
  }
  if (fast || full || matching) {
    check(nk_pattern_new(source, length, enc, nk_pattern_options_default(), cache, NULL, &pattern, NULL));
    if (nk_pattern_fixed_encoding(pattern)) enc = nk_pattern_encoding(pattern);
    if (matching) {
      check(nk_program_new(pattern, enc, cache, NULL, &program));
      match.captures = calloc(nk_program_num_captures(program) + 1, sizeof(nk_span_t));
      if (!match.captures) return EXIT_FAILURE;
    }
  }

  size_t count = 1;
#ifdef NARAKU_XALLOCATOR
  memory_begin();
#else
  bool warmed = false;
#endif
  for (;;) {
    bool found = false;
    size_t matches = 0;
#ifndef NARAKU_XALLOCATOR
    uint64_t start = now();
#endif
    for (size_t i = 0; i < count; i++) {
      if (parse) {
        nk_parse_result_t* result = NULL;
        check(nk_parse(source, length, enc, nk_parser_options_default(), NULL, &result));
        nk_parse_result_free(result);
      } else if (light) {
        check(nk_parse_light(source, length, enc, nk_parser_options_default(), false, false, NULL).error);
      } else if (fragments) {
        check(nk_parse_fragments(parts, length / 2, enc, nk_parser_options_default(), false, false, NULL).error);
      } else if (single_walk || fallback || first) {
        nk_pattern_t* parsed = NULL;
        nk_program_t* compiled = NULL;
        check(nk_pattern_new(source, length, enc, nk_pattern_options_default(), cache, NULL, &parsed, &compiled));
        if (!first && (compiled != NULL) != single_walk) {
          fprintf(stderr, "Unexpected single-walk decision for %s\n", argv[2]);
          return EXIT_FAILURE;
        }
        if (compiled == NULL) check(nk_program_new(parsed, enc, cache, NULL, &compiled));
        if (first) check(nk_match(compiled, NULL, cache, input, bytes, starts, true, &match, &found));
        nk_program_free(compiled);
        nk_pattern_free(parsed);
      } else if (fast || full) {
        nk_program_t* compiled = NULL;
        if (fast) {
          check(nk_program_new(pattern, enc, cache, NULL, &compiled));
        } else {
          check(ink_program_full_compile(pattern, enc, cache, NULL, &compiled));
        }
        nk_program_free(compiled);
      } else if (iter) {
        nk_match_iter_t iterator;
        nk_match_iter_init(&iterator, program, NULL, cache, input, bytes, starts, true);
        matches = 0;
        for (;;) {
          check(nk_match_iter_next(&iterator, &match, &found));
          if (!found) break;
          matches++;
        }
        nk_match_iter_destroy(&iterator);
      } else if (backward) {
        check(nk_match_backward(program, NULL, cache, input, bytes, starts, false, &match, &found));
      } else {
        check(nk_match(program, NULL, cache, input, bytes, starts, whole, exists ? NULL : &match, &found));
      }
    }
#ifndef NARAKU_XALLOCATOR
    uint64_t elapsed = now() - start;
#endif
    if (iter && matches != span.begin) {
      fprintf(stderr, "Expected %zu matches, got %zu\n", span.begin, matches);
      return EXIT_FAILURE;
    }
    if (
      (first || matching) && !iter &&
      (found != expected ||
       (found && !exists && (match.captures[0].begin != span.begin || match.captures[0].end != span.end)))
    ) {
      fprintf(stderr, "Unexpected match for %s\n", argv[2]);
      return EXIT_FAILURE;
    }
#ifdef NARAKU_XALLOCATOR
    memory_report();
    break;
#else
    if (warmed && elapsed >= 10000000) {
      printf("%.9f\n", (double)elapsed / (double)count);
      break;
    }
    warmed = true;
    count *= 2;
#endif
  }
  free(input);
  free(parts);
  free(match.captures);
  nk_program_free(program);
  nk_pattern_free(pattern);
  nk_encoding_cache_free(cache);
#ifdef NARAKU_XALLOCATOR
  memory_check();
#endif
  return EXIT_SUCCESS;
}
