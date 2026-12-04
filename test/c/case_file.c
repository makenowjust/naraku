// For opendir and readdir.
#define _POSIX_C_SOURCE 200809L

#include "case_file.h"

#include <ctype.h>
#include <dirent.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "test_support.h"

// ============================================================================
//
// Settings and counts
//
// ============================================================================

static const char* case_directory = "test/cases";
static bool emitting;
static size_t claim_count;
static size_t check_count;

void case_set_directory(const char* dir) {
  case_directory = dir;
}

void case_set_emit(bool emit) {
  emitting = emit;
}

void case_counts(size_t* claims, size_t* checks) {
  *claims = claim_count;
  *checks = check_count;
}

static char* xstrdup(const char* s) {
  size_t n = strlen(s);
  char* copy = test_xmalloc(n + 1);
  memcpy(copy, s, n + 1);
  return copy;
}

static char* xstrndup(const char* s, size_t n) {
  char* copy = test_xmalloc(n + 1);
  memcpy(copy, s, n);
  copy[n] = '\0';
  return copy;
}

// ============================================================================
//
// Reading the values of a claim
//
// ============================================================================

void case_bad_input(case_call_t* call, const char* fmt, ...) {
  char message[512];
  va_list args;
  va_start(args, fmt);
  vsnprintf(message, sizeof(message), fmt, args);
  va_end(args);
  test_fail(call->where, 0, "a claim that cannot be read", "%s: %s", call->op, message);
  call->failed = true;
}

const char* case_option(const case_call_t* call, const char* key, const char* fallback) {
  for (size_t i = 0; i < call->option_count; i++) {
    if (strcmp(call->option_keys[i], key) == 0) {
      return call->option_values[i];
    }
  }
  return fallback;
}

static void* call_alloc(case_call_t* call, size_t size) {
  void* p = test_xmalloc(size);
  if (call->allocation_count < sizeof(call->allocations) / sizeof(call->allocations[0])) {
    call->allocations[call->allocation_count++] = p;
  }
  return p;
}

bool case_hex(case_call_t* call, const char* token, uint32_t* out) {
  const char* p = token;
  if (p[0] == 'U' && p[1] == '+') {
    p += 2;
  }
  if (*p == '\0' || strlen(p) > 8) {
    case_bad_input(call, "not a hexadecimal number: %s", token);
    return false;
  }
  uint32_t value = 0;
  for (; *p != '\0'; p++) {
    if (!isxdigit((unsigned char)*p)) {
      case_bad_input(call, "not a hexadecimal number: %s", token);
      return false;
    }
    value = value * 16 + (uint32_t)(isdigit((unsigned char)*p) ? *p - '0' : (tolower((unsigned char)*p) - 'a' + 10));
  }
  *out = value;
  return true;
}

bool case_int(case_call_t* call, const char* token, uint64_t* out) {
  if (*token == '\0') {
    case_bad_input(call, "not a number: %s", token);
    return false;
  }
  uint64_t value = 0;
  for (const char* p = token; *p != '\0'; p++) {
    if (!isdigit((unsigned char)*p)) {
      case_bad_input(call, "not a number: %s", token);
      return false;
    }
    value = value * 10 + (uint64_t)(*p - '0');
  }
  *out = value;
  return true;
}

bool case_bool(case_call_t* call, const char* token, bool* out) {
  if (strcmp(token, "true") == 0) {
    *out = true;
    return true;
  }
  if (strcmp(token, "false") == 0) {
    *out = false;
    return true;
  }
  case_bad_input(call, "not true or false: %s", token);
  return false;
}

bool case_codes(case_call_t* call, const char* token, uint32_t* out, size_t cap, size_t* out_len) {
  *out_len = 0;
  if (strcmp(token, "-") == 0) {
    return true;
  }
  char* copy = xstrdup(token);
  bool ok = true;
  for (char* item = strtok(copy, "+"); item != NULL && ok; item = strtok(NULL, "+")) {
    if (*out_len == cap) {
      case_bad_input(call, "too many codes: %s", token);
      ok = false;
      break;
    }
    ok = case_hex(call, item, &out[(*out_len)++]);
  }
  free(copy);
  return ok;
}

// The bytes of a token: quoted texts and hexadecimal digits, concatenated
// (e.g. `'abc'e381'z'`), or `-` for none.
static bool parse_bytes(const char* token, uint8_t* out, size_t* out_len) {
  size_t n = 0;
  if (strcmp(token, "-") == 0) {
    *out_len = 0;
    return true;
  }
  const char* p = token;
  while (*p != '\0') {
    if (*p == '\'') {
      p++;
      while (*p != '\0' && *p != '\'') {
        if (*p == '\\' && (p[1] == '\'' || p[1] == '\\')) {
          p++;
        }
        if (out != NULL) {
          out[n] = (uint8_t)*p;
        }
        n++;
        p++;
      }
      if (*p != '\'') {
        return false;
      }
      p++;
    } else {
      if (!isxdigit((unsigned char)p[0]) || !isxdigit((unsigned char)p[1])) {
        return false;
      }
      if (out != NULL) {
        char pair[3] = {p[0], p[1], '\0'};
        out[n] = (uint8_t)strtoul(pair, NULL, 16);
      }
      n++;
      p += 2;
    }
  }
  *out_len = n;
  return true;
}

uint8_t* case_bytes(case_call_t* call, const char* token, size_t* out_len) {
  size_t n;
  if (!parse_bytes(token, NULL, &n)) {
    case_bad_input(call, "not bytes: %s", token);
    return NULL;
  }
  uint8_t* bytes = call_alloc(call, n);
  parse_bytes(token, bytes, out_len);
  return bytes;
}

bool case_scheme(case_call_t* call, const char* name, nk_scheme_t* out) {
  for (int s = 0; s < NK_SCHEME_COUNT; s++) {
    if (strcmp(test_scheme_name((nk_scheme_t)s), name) == 0) {
      *out = (nk_scheme_t)s;
      return true;
    }
  }
  case_bad_input(call, "unknown scheme: %s", name);
  return false;
}

bool case_scheme_of(case_call_t* call, const char* name, nk_scheme_t* out) {
  if (strncmp(name, "scheme:", 7) == 0) {
    return case_scheme(call, name + 7, out);
  }
  const nk_encoding_t* enc = case_encoding(call, name);
  if (enc == NULL) {
    return false;
  }
  *out = enc->scheme;
  return true;
}

const nk_encoding_t* case_encoding(case_call_t* call, const char* name) {
  for (size_t i = 0; i < test_encoding_count; i++) {
    if (strcmp(test_encodings[i].name, name) == 0) {
      return test_encodings[i].encoding;
    }
  }
  if (strcmp(name, "linear-test") == 0) {
    return test_linear_encoding();
  }
  case_bad_input(call, "unknown encoding: %s", name);
  return NULL;
}

// ============================================================================
//
// Results
//
// ============================================================================

static void push_result(case_call_t* call, const char* key, case_result_type_t type, char* value) {
  if (call->result_count == CASE_MAX_RESULTS) {
    free(value);
    case_bad_input(call, "too many results");
    return;
  }
  call->results[call->result_count++] = (case_result_t){key, type, value};
}

void case_result_code(case_call_t* call, const char* key, uint32_t code) {
  char buf[16];
  snprintf(buf, sizeof(buf), "%X", (unsigned)code);
  push_result(call, key, CASE_RESULT_CODE, xstrdup(buf));
}

void case_result_bytes(case_call_t* call, const char* key, const uint8_t* p, size_t n) {
  if (n == 0) {
    push_result(call, key, CASE_RESULT_BYTES, xstrdup("-"));
    return;
  }
  char* hex = test_xmalloc(n * 2 + 1);
  for (size_t i = 0; i < n; i++) {
    snprintf(hex + i * 2, 3, "%02x", p[i]);
  }
  push_result(call, key, CASE_RESULT_BYTES, hex);
}

void case_result_int(case_call_t* call, const char* key, uint64_t n) {
  char buf[32];
  snprintf(buf, sizeof(buf), "%llu", (unsigned long long)n);
  push_result(call, key, CASE_RESULT_INT, xstrdup(buf));
}

void case_result_word(case_call_t* call, const char* key, const char* word) {
  push_result(call, key, CASE_RESULT_WORD, xstrdup(word));
}

void case_result_bool(case_call_t* call, const char* key, bool b) {
  case_result_word(call, key, b ? "true" : "false");
}

void case_result_none(case_call_t* call) {
  push_result(call, NULL, CASE_RESULT_WORD, xstrdup("-"));
}

void case_expect_by_default(case_call_t* call, const char* key, const char* value) {
  if (call->default_count < CASE_MAX_OPTIONS) {
    call->default_keys[call->default_count] = key;
    snprintf(call->default_values[call->default_count], sizeof(call->default_values[0]), "%s", value);
    call->default_count++;
  }
}

// The canonical form of an expected token for a result of `type`, or NULL if
// the token cannot be read as one.
static char* canonical(const char* token, case_result_type_t type) {
  char buf[32];
  switch (type) {
    case CASE_RESULT_CODE:
    {
      if (strcmp(token, "-") == 0) {
        return xstrdup("-");
      }
      const char* p = token[0] == 'U' && token[1] == '+' ? token + 2 : token;
      if (*p == '\0' || strlen(p) > 8 || strspn(p, "0123456789abcdefABCDEF") != strlen(p)) {
        return NULL;
      }
      snprintf(buf, sizeof(buf), "%lX", strtoul(p, NULL, 16));
      return xstrdup(buf);
    }
    case CASE_RESULT_BYTES:
    {
      size_t n;
      if (!parse_bytes(token, NULL, &n)) {
        return NULL;
      }
      if (n == 0) {
        return xstrdup("-");
      }
      uint8_t* bytes = test_xmalloc(n);
      parse_bytes(token, bytes, &n);
      char* hex = test_xmalloc(n * 2 + 1);
      for (size_t i = 0; i < n; i++) {
        snprintf(hex + i * 2, 3, "%02x", bytes[i]);
      }
      free(bytes);
      return hex;
    }
    case CASE_RESULT_INT:
      if (*token == '\0' || strspn(token, "0123456789") != strlen(token)) {
        return NULL;
      }
      snprintf(buf, sizeof(buf), "%llu", strtoull(token, NULL, 10));
      return xstrdup(buf);
    case CASE_RESULT_WORD:
    {
      char* copy = xstrdup(token);
      for (char* p = copy; *p != '\0'; p++) {
        *p = (char)tolower((unsigned char)*p);
      }
      return copy;
    }
  }
  return NULL;
}

static bool same_value(const char* expected, const case_result_t* actual) {
  char* c = canonical(expected, actual->type);
  bool same = c != NULL && strcmp(c, actual->value) == 0;
  if (!same && c != NULL && actual->type == CASE_RESULT_WORD) {
    // A word compared without case.
    char* a = canonical(actual->value, CASE_RESULT_WORD);
    same = strcmp(c, a) == 0;
    free(a);
  }
  free(c);
  return same;
}

// ============================================================================
//
// Lines
//
// ============================================================================

#define MAX_TOKENS 512

typedef struct {
  char* tokens[MAX_TOKENS];
  size_t count;
} token_list_t;

static void free_tokens(token_list_t* list) {
  for (size_t i = 0; i < list->count; i++) {
    free(list->tokens[i]);
  }
  list->count = 0;
}

// Splits a line into tokens; returns false for an unterminated quote.
static bool tokenize(const char* line, token_list_t* out) {
  out->count = 0;
  const char* p = line;
  while (*p != '\0') {
    while (*p == ' ' || *p == '\t' || *p == '\r' || *p == '\n') {
      p++;
    }
    if (*p == '\0' || *p == '#') {
      break;
    }
    const char* start = p;
    bool quoted = false;
    while (*p != '\0' && (quoted || (*p != ' ' && *p != '\t' && *p != '\r' && *p != '\n'))) {
      if (*p == '\'') {
        quoted = !quoted;
      } else if (quoted && *p == '\\' && p[1] != '\0') {
        p++;
      }
      p++;
    }
    if (quoted) {
      return false;
    }
    if (out->count == MAX_TOKENS) {
      return false;
    }
    out->tokens[out->count++] = xstrndup(start, (size_t)(p - start));
  }
  return true;
}

typedef struct {
  char* name;
  token_list_t items;
} group_t;

#define MAX_GROUPS 64

typedef struct {
  group_t groups[MAX_GROUPS];
  size_t group_count;
} file_state_t;

// The items of an argument: the items of a list, the numbers of a range, and
// the items of a group.
typedef struct {
  char** items;
  size_t count;
  size_t cap;
} item_list_t;

static void items_push(item_list_t* list, char* item) {
  if (list->count == list->cap) {
    list->cap = list->cap == 0 ? 8 : list->cap * 2;
    list->items = test_xrealloc(list->items, list->cap * sizeof(char*));
  }
  list->items[list->count++] = item;
}

static void items_free(item_list_t* list) {
  for (size_t i = 0; i < list->count; i++) {
    free(list->items[i]);
  }
  free(list->items);
  list->items = NULL;
  list->count = 0;
  list->cap = 0;
}

static bool is_hex(const char* s, size_t n) {
  if (n == 0 || n > 8) {
    return false;
  }
  for (size_t i = 0; i < n; i++) {
    if (!isxdigit((unsigned char)s[i])) {
      return false;
    }
  }
  return true;
}

static bool expand_item(const char* item, const file_state_t* state, item_list_t* out, char* error, size_t error_cap) {
  if (item[0] == '@') {
    for (size_t g = 0; g < state->group_count; g++) {
      if (strcmp(state->groups[g].name, item + 1) == 0) {
        for (size_t i = 0; i < state->groups[g].items.count; i++) {
          if (!expand_item(state->groups[g].items.tokens[i], state, out, error, error_cap)) {
            return false;
          }
        }
        return true;
      }
    }
    snprintf(error, error_cap, "unknown group: %s", item);
    return false;
  }
  const char* dots = strstr(item, "..");
  if (dots != NULL && is_hex(item, (size_t)(dots - item)) && is_hex(dots + 2, strlen(dots + 2))) {
    // A range of hexadecimal numbers, written with the width of its first end.
    int width = (int)(dots - item);
    unsigned long lo = strtoul(item, NULL, 16);
    unsigned long hi = strtoul(dots + 2, NULL, 16);
    if (lo > hi || hi - lo > 0x200000) {
      snprintf(error, error_cap, "a bad range: %s", item);
      return false;
    }
    for (unsigned long v = lo; v <= hi; v++) {
      char buf[16];
      snprintf(buf, sizeof(buf), "%0*lX", width, v);
      items_push(out, xstrdup(buf));
    }
    return true;
  }
  items_push(out, xstrdup(item));
  return true;
}

// The items of a token: the items separated by the commas out of the quoted
// texts, each expanded (a quoted text is not expanded).
static bool
expand_token(const char* token, const file_state_t* state, item_list_t* out, char* error, size_t error_cap) {
  char* copy = xstrdup(token);
  bool ok = true;
  char* item = copy;
  bool quoted = false;
  for (char* p = copy;; p++) {
    if (quoted && *p == '\\' && (p[1] == '\'' || p[1] == '\\')) {
      p++;
    } else if (*p == '\'') {
      quoted = !quoted;
    } else if (*p == '\0' || (*p == ',' && !quoted)) {
      bool end = *p == '\0';
      *p = '\0';
      if (*item != '\0') {
        ok = strchr(item, '\'') != NULL ? (items_push(out, xstrdup(item)), true)
                                        : expand_item(item, state, out, error, error_cap);
      }
      if (end || !ok) {
        break;
      }
      item = p + 1;
    }
  }
  free(copy);
  return ok;
}

// Whether a token is an option or a named result (`key=value`, the key a word).
static const char* option_value(const char* token) {
  if (token[0] == '\'') {
    return NULL;
  }
  const char* eq = strchr(token, '=');
  if (eq == NULL || eq == token) {
    return NULL;
  }
  for (const char* p = token; p < eq; p++) {
    if (!isalnum((unsigned char)*p) && *p != '_') {
      return NULL;
    }
  }
  return eq + 1;
}

static const case_op_t* find_op(const char* name) {
  for (size_t i = 0; i < case_encoding_op_count; i++) {
    if (strcmp(case_encoding_ops[i].name, name) == 0) {
      return &case_encoding_ops[i];
    }
  }
  return NULL;
}

static bool option_allowed(const case_op_t* op, const char* key, size_t key_len) {
  const char* p = op->options;
  while (p != NULL && *p != '\0') {
    const char* end = strchr(p, ' ');
    size_t len = end != NULL ? (size_t)(end - p) : strlen(p);
    if (len == key_len && strncmp(p, key, len) == 0) {
      return true;
    }
    p = end != NULL ? end + 1 : NULL;
  }
  return false;
}

typedef struct {
  const char* where;
  const case_op_t* op;
  size_t arg_count;
  item_list_t args[CASE_MAX_ARGS];
  size_t option_count;
  char* option_keys[CASE_MAX_OPTIONS];
  item_list_t option_values[CASE_MAX_OPTIONS];
  // The expected results: the positional ones and the named ones.
  size_t expected_count;
  const char* expected[CASE_MAX_RESULTS];
  size_t named_count;
  char* named_keys[CASE_MAX_OPTIONS];
  const char* named_values[CASE_MAX_OPTIONS];
} claim_t;

static void print_claim_values(FILE* out, const case_call_t* call) {
  fprintf(out, "%s", call->op);
  for (size_t i = 0; i < call->arg_count; i++) {
    fprintf(out, " %s", call->args[i]);
  }
  for (size_t i = 0; i < call->option_count; i++) {
    fprintf(out, " %s=%s", call->option_keys[i], call->option_values[i]);
  }
}

static void format_results(const case_call_t* call, char* buf, size_t cap) {
  size_t n = 0;
  buf[0] = '\0';
  for (size_t i = 0; i < call->result_count && n < cap; i++) {
    const case_result_t* r = &call->results[i];
    int w = r->key != NULL ? snprintf(buf + n, cap - n, "%s%s=%s", n > 0 ? " " : "", r->key, r->value)
                           : snprintf(buf + n, cap - n, "%s%s", n > 0 ? " " : "", r->value);
    if (w < 0) {
      break;
    }
    n += (size_t)w;
  }
}

static const case_result_t* find_result(const case_call_t* call, const char* key) {
  for (size_t i = 0; i < call->result_count; i++) {
    if (call->results[i].key != NULL && strcmp(call->results[i].key, key) == 0) {
      return &call->results[i];
    }
  }
  return NULL;
}

static void compare_results(const claim_t* claim, case_call_t* call) {
  // The positional results.
  size_t positional = 0;
  for (size_t i = 0; i < call->result_count; i++) {
    positional += call->results[i].key == NULL;
  }
  bool skip = claim->expected_count == 1 && strcmp(claim->expected[0], "*") == 0;
  bool same = true;
  if (!skip) {
    same = claim->expected_count == positional;
    size_t k = 0;
    for (size_t i = 0; same && i < call->result_count; i++) {
      if (call->results[i].key == NULL) {
        same = same_value(claim->expected[k++], &call->results[i]);
      }
    }
    check_count += positional > 0 ? positional : 1;
  }
  bool named_same = true;
  for (size_t j = 0; j < claim->named_count; j++) {
    const case_result_t* found = find_result(call, claim->named_keys[j]);
    check_count++;
    if (found == NULL) {
      case_bad_input(call, "no result named %s", claim->named_keys[j]);
      return;
    }
    named_same = named_same && same_value(claim->named_values[j], found);
  }
  // The named results expected by default, unless the file names them.
  char defaults_failed[512] = "";
  for (size_t j = 0; j < call->default_count; j++) {
    bool named = false;
    for (size_t k = 0; k < claim->named_count; k++) {
      named = named || strcmp(claim->named_keys[k], call->default_keys[j]) == 0;
    }
    const case_result_t* found = find_result(call, call->default_keys[j]);
    if (named || found == NULL) {
      continue;
    }
    check_count++;
    if (!same_value(call->default_values[j], found)) {
      named_same = false;
      size_t len = strlen(defaults_failed);
      snprintf(
        defaults_failed + len,
        sizeof(defaults_failed) - len,
        " %s=%s",
        call->default_keys[j],
        call->default_values[j]
      );
    }
  }
  if (!same || !named_same) {
    char actual[2048];
    char expected[2048];
    format_results(call, actual, sizeof(actual));
    size_t n = 0;
    expected[0] = '\0';
    for (size_t i = 0; i < claim->expected_count && n < sizeof(expected); i++) {
      int w = snprintf(expected + n, sizeof(expected) - n, "%s%s", i > 0 ? " " : "", claim->expected[i]);
      n += w > 0 ? (size_t)w : 0;
    }
    for (size_t j = 0; j < claim->named_count && n < sizeof(expected); j++) {
      int w = snprintf(expected + n, sizeof(expected) - n, " %s=%s", claim->named_keys[j], claim->named_values[j]);
      n += w > 0 ? (size_t)w : 0;
    }
    if (n < sizeof(expected)) {
      snprintf(expected + n, sizeof(expected) - n, "%s", defaults_failed);
    }
    char values[1024] = "";
    size_t v = 0;
    v += (size_t)snprintf(values + v, sizeof(values) - v, "%s", call->op);
    for (size_t i = 0; i < call->arg_count && v < sizeof(values); i++) {
      v += (size_t)snprintf(values + v, sizeof(values) - v, " %s", call->args[i]);
    }
    for (size_t i = 0; i < call->option_count && v < sizeof(values); i++) {
      v += (size_t)snprintf(values + v, sizeof(values) - v, " %s=%s", call->option_keys[i], call->option_values[i]);
    }
    test_fail(call->where, 0, values, "expected %s; Naraku gives %s", expected, actual);
  }
}

static void run_call(const claim_t* claim, case_call_t* call) {
  claim->op->fn(call);
  if (!call->failed) {
    if (emitting) {
      char results[4096];
      format_results(call, results, sizeof(results));
      print_claim_values(stdout, call);
      printf(" => %s\n", results);
    } else {
      claim_count++;
      compare_results(claim, call);
    }
  }
  for (size_t i = 0; i < call->result_count; i++) {
    free(call->results[i].value);
  }
  for (size_t i = 0; i < call->allocation_count; i++) {
    free(call->allocations[i]);
  }
}

// Makes a call for every combination of the items of the arguments and the options.
static void run_claim(const claim_t* claim) {
  size_t dims = claim->arg_count + claim->option_count;
  for (size_t d = 0; d < dims; d++) {
    if ((d < claim->arg_count ? claim->args[d].count : claim->option_values[d - claim->arg_count].count) == 0) {
      return;
    }
  }
  size_t index[CASE_MAX_ARGS + CASE_MAX_OPTIONS] = {0};
  for (;;) {
    case_call_t call;
    memset(&call, 0, sizeof(call));
    call.where = claim->where;
    call.op = claim->op->name;
    call.arg_count = claim->arg_count;
    for (size_t i = 0; i < claim->arg_count; i++) {
      call.args[i] = claim->args[i].items[index[i]];
    }
    call.option_count = claim->option_count;
    for (size_t i = 0; i < claim->option_count; i++) {
      call.option_keys[i] = claim->option_keys[i];
      call.option_values[i] = claim->option_values[i].items[index[claim->arg_count + i]];
    }
    run_call(claim, &call);

    size_t d = dims;
    while (d > 0) {
      d--;
      size_t size = d < claim->arg_count ? claim->args[d].count : claim->option_values[d - claim->arg_count].count;
      if (++index[d] < size) {
        break;
      }
      index[d] = 0;
      if (d == 0) {
        return;
      }
    }
    if (dims == 0) {
      return;
    }
  }
}

static void run_line(const char* where, token_list_t* tokens, file_state_t* state) {
  char error[256] = "";
  if (strcmp(tokens->tokens[0], "group") == 0) {
    if (tokens->count < 3 || strcmp(tokens->tokens[2], "=") != 0 || state->group_count == MAX_GROUPS) {
      test_fail(where, 0, "a group", "write `group NAME = ITEM ...`");
      return;
    }
    group_t* g = &state->groups[state->group_count++];
    g->name = xstrdup(tokens->tokens[1]);
    g->items.count = 0;
    for (size_t i = 3; i < tokens->count; i++) {
      g->items.tokens[g->items.count++] = xstrdup(tokens->tokens[i]);
    }
    return;
  }

  claim_t claim;
  memset(&claim, 0, sizeof(claim));
  claim.where = where;
  claim.op = find_op(tokens->tokens[0]);
  if (claim.op == NULL) {
    test_fail(where, 0, tokens->tokens[0], "unknown operation");
    return;
  }
  size_t arrow = 0;
  for (size_t i = 1; i < tokens->count; i++) {
    if (strcmp(tokens->tokens[i], "=>") == 0) {
      arrow = i;
      break;
    }
  }
  if (arrow == 0) {
    test_fail(where, 0, tokens->tokens[0], "no `=>`");
    return;
  }
  bool ok = true;
  for (size_t i = 1; i < arrow && ok; i++) {
    const char* value = option_value(tokens->tokens[i]);
    if (value != NULL) {
      size_t key_len = (size_t)(value - 1 - tokens->tokens[i]);
      if (!option_allowed(claim.op, tokens->tokens[i], key_len) || claim.option_count == CASE_MAX_OPTIONS) {
        snprintf(error, sizeof(error), "an option that the operation does not take: %s", tokens->tokens[i]);
        ok = false;
        break;
      }
      claim.option_keys[claim.option_count] = xstrndup(tokens->tokens[i], key_len);
      ok = expand_token(value, state, &claim.option_values[claim.option_count++], error, sizeof(error));
    } else {
      if (claim.arg_count == CASE_MAX_ARGS) {
        snprintf(error, sizeof(error), "too many arguments");
        ok = false;
        break;
      }
      ok = expand_token(tokens->tokens[i], state, &claim.args[claim.arg_count++], error, sizeof(error));
    }
  }
  if (ok && (claim.arg_count < claim.op->min_args || claim.arg_count > claim.op->max_args)) {
    snprintf(error, sizeof(error), "%zu arguments", claim.arg_count);
    ok = false;
  }
  for (size_t i = arrow + 1; i < tokens->count && ok; i++) {
    const char* value = option_value(tokens->tokens[i]);
    if (value != NULL) {
      if (claim.named_count == CASE_MAX_OPTIONS) {
        ok = false;
        break;
      }
      claim.named_keys[claim.named_count] = xstrndup(tokens->tokens[i], (size_t)(value - 1 - tokens->tokens[i]));
      claim.named_values[claim.named_count++] = value;
    } else if (claim.expected_count < CASE_MAX_RESULTS) {
      claim.expected[claim.expected_count++] = tokens->tokens[i];
    }
  }
  if (ok) {
    run_claim(&claim);
  } else {
    test_fail(where, 0, tokens->tokens[0], "%s", error[0] != '\0' ? error : "a bad claim");
  }
  for (size_t i = 0; i < claim.arg_count; i++) {
    items_free(&claim.args[i]);
  }
  for (size_t i = 0; i < claim.option_count; i++) {
    free(claim.option_keys[i]);
    items_free(&claim.option_values[i]);
  }
  for (size_t i = 0; i < claim.named_count; i++) {
    free(claim.named_keys[i]);
  }
}

static void run_file(const void* arg) {
  const char* path = arg;
  size_t claims_before = claim_count;
  size_t checks_before = check_count;
  FILE* f = fopen(path, "r");
  if (!CHECK(f != NULL, "cannot open %s", path)) {
    return;
  }
  file_state_t* state = test_xcalloc(1, sizeof(file_state_t));
  char line[8192];
  size_t lineno = 0;
  token_list_t tokens;
  tokens.count = 0;
  while (fgets(line, sizeof(line), f) != NULL) {
    lineno++;
    char where[512];
    snprintf(where, sizeof(where), "%s:%zu", path, lineno);
    if (!tokenize(line, &tokens)) {
      test_fail(where, 0, "a line", "an unterminated quote or too many tokens");
      free_tokens(&tokens);
      continue;
    }
    if (tokens.count > 0) {
      run_line(where, &tokens, state);
    }
    free_tokens(&tokens);
  }
  fclose(f);
  for (size_t g = 0; g < state->group_count; g++) {
    free(state->groups[g].name);
    free_tokens(&state->groups[g].items);
  }
  free(state);
  if (!emitting) {
    printf(
      "     %s: %zu claims, %zu compared values\n",
      path,
      claim_count - claims_before,
      check_count - checks_before
    );
  }
}

// ============================================================================
//
// Registration
//
// ============================================================================

static int compare_names(const void* a, const void* b) {
  return strcmp(*(char* const*)a, *(char* const*)b);
}

static char* paths[256];
static size_t path_count;

void case_files_register(test_add_fn_t add) {
  DIR* dir = opendir(case_directory);
  if (dir == NULL) {
    return;
  }
  char* names[256];
  size_t name_count = 0;
  struct dirent* entry;
  while ((entry = readdir(dir)) != NULL && name_count < 256) {
    size_t len = strlen(entry->d_name);
    if (len > 4 && strcmp(entry->d_name + len - 4, ".txt") == 0) {
      names[name_count++] = xstrdup(entry->d_name);
    }
  }
  closedir(dir);
  qsort(names, name_count, sizeof(char*), compare_names);
  for (size_t i = 0; i < name_count && path_count < 256; i++) {
    size_t len = strlen(case_directory) + strlen(names[i]) + 2;
    char* path = test_xmalloc(len);
    snprintf(path, len, "%s/%s", case_directory, names[i]);
    paths[path_count++] = path;
    char test_name[300];
    snprintf(test_name, sizeof(test_name), "cases/%.*s", (int)(strlen(names[i]) - 4), names[i]);
    add(test_name, run_file, path);
    free(names[i]);
  }
}

void case_files_free(void) {
  for (size_t i = 0; i < path_count; i++) {
    free(paths[i]);
  }
  path_count = 0;
}
