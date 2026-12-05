/**
 * Writes the seed inputs of the fuzz targets of the encodings, from the
 * texts and the names of the case files (test/cases): the sequences of code
 * points (`0044+0307`) and the quoted texts, written in the encodings (the
 * characters that an encoding has), and the names of the properties and of
 * the characters; and of the parser, the patterns of the test cases of the
 * specification (the Markdown files of docs/ja/spec) and random patterns of
 * the tests in C.
 *
 * Usage: seeds OUTPUT_DIRECTORY   (run at the top of the repository)
 *
 * Writes OUTPUT_DIRECTORY/<target>/seed-NNNNN, in the layout of the inputs of
 * each target (the comments at the top of the targets). The seeds start the
 * first runs of a target; the corpus kept in the repository (corpus/) is
 * what the runs grow from them, minimized.
 */

// For opendir, readdir and mkdir.
#define _POSIX_C_SOURCE 200809L

#include "fuzz_support.h"

#include <dirent.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

#define MAX_CODES 64
#define MAX_TEXTS 800
#define MAX_NAMES 1500
#define ENCODINGS_PER_TEXT 3
#define MAX_PARSER_PATTERNS 2000
#define SPEC_DIR "docs/ja/spec"
#define MAX_SPEC_PATTERN 1024
#define MAX_SPEC_PARENS 100000

typedef struct {
  uint32_t codes[MAX_CODES];
  size_t len;
} text_t;

static text_t* texts;
static size_t text_count;
static size_t text_cap;

static char** names;
static bool* names_of_chars;
static size_t name_count;
static size_t name_cap;

static void add_text(const uint32_t* codes, size_t len) {
  if (len == 0) {
    return;
  }
  if (text_count == text_cap) {
    text_cap = text_cap == 0 ? 1024 : text_cap * 2;
    texts = test_xrealloc(texts, text_cap * sizeof(text_t));
  }
  text_t* t = &texts[text_count++];
  t->len = len < MAX_CODES ? len : MAX_CODES;
  memcpy(t->codes, codes, t->len * sizeof(uint32_t));
}

static void add_name(const char* name, size_t len, bool of_char) {
  if (len == 0 || len > 200) {
    return;
  }
  if (name_count == name_cap) {
    name_cap = name_cap == 0 ? 1024 : name_cap * 2;
    names = test_xrealloc(names, name_cap * sizeof(char*));
    names_of_chars = test_xrealloc(names_of_chars, name_cap * sizeof(bool));
  }
  char* copy = test_xmalloc(len + 1);
  memcpy(copy, name, len);
  copy[len] = '\0';
  names[name_count] = copy;
  names_of_chars[name_count] = of_char;
  name_count++;
}

static int hex_value(char c) {
  if (c >= '0' && c <= '9') {
    return c - '0';
  }
  if (c >= 'a' && c <= 'f') {
    return c - 'a' + 10;
  }
  if (c >= 'A' && c <= 'F') {
    return c - 'A' + 10;
  }
  return -1;
}

// A sequence of code points of 4 to 6 digits joined with `+` (`0044+0307`).
static bool read_code_sequence(const char* token, size_t len, uint32_t* out, size_t* out_len) {
  size_t count = 0;
  size_t i = 0;
  while (i < len) {
    size_t digits = 0;
    uint32_t value = 0;
    while (i < len && hex_value(token[i]) >= 0) {
      value = value * 16 + (uint32_t)hex_value(token[i]);
      digits++;
      i++;
    }
    if (digits < 4 || digits > 6 || value > 0x10FFFF || count == MAX_CODES) {
      return false;
    }
    out[count++] = value;
    if (i < len) {
      if (token[i] != '+') {
        return false;
      }
      i++;
    }
  }
  *out_len = count;
  return count > 0;
}

// The code points of UTF-8 bytes (an invalid byte is skipped).
static size_t utf_8_codes(const uint8_t* p, size_t n, uint32_t* out) {
  size_t count = 0;
  for (size_t i = 0; i < n && count < MAX_CODES;) {
    nk_char_t c = nk_scheme_next(NK_SCHEME_UTF_8, p + i, n - i);
    if (c.status == NK_CHAR_VALID) {
      out[count++] = c.code;
    }
    i += c.len;
  }
  return count;
}

static bool is_name_char(char c) {
  return (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '_' || c == '-';
}

// Reads a line of a case file: its sequences of code points, its quoted texts
// (quoted parts and hexadecimal bytes joined: 'abc'e381'z'), and its words.
static void read_line(const char* line, bool names_of_chars_file, bool texts_wanted) {
  size_t len = strlen(line);
  if (len == 0 || line[0] == '#') {
    return;
  }
  size_t i = 0;
  size_t token_index = 0;
  while (i < len) {
    while (i < len && (line[i] == ' ' || line[i] == ',' || line[i] == '\t' || line[i] == '\n')) {
      i++;
    }
    if (i >= len || line[i] == '#') {
      return;
    }
    size_t start = i;
    bool quoted = false;
    uint8_t bytes[512];
    size_t byte_count = 0;
    // A token: up to a space or a comma outside the quotes.
    while (i < len && line[i] != ' ' && line[i] != ',' && line[i] != '\t' && line[i] != '\n') {
      if (line[i] == '\'') {
        quoted = true;
        i++;
        while (i < len && line[i] != '\'') {
          if (line[i] == '\\' && i + 1 < len) {
            i++;
          }
          if (byte_count < sizeof(bytes)) {
            bytes[byte_count++] = (uint8_t)line[i];
          }
          i++;
        }
        i++;
      } else if (quoted && i + 1 < len && hex_value(line[i]) >= 0 && hex_value(line[i + 1]) >= 0) {
        if (byte_count < sizeof(bytes)) {
          bytes[byte_count++] = (uint8_t)(hex_value(line[i]) * 16 + hex_value(line[i + 1]));
        }
        i += 2;
      } else {
        i++;
      }
    }
    const char* token = line + start;
    size_t token_len = i - start;
    token_index++;
    if (quoted) {
      uint32_t codes[MAX_CODES];
      if (texts_wanted) {
        add_text(codes, utf_8_codes(bytes, byte_count, codes));
      }
      if (names_of_chars_file) {
        add_name((const char*)bytes, byte_count, true);
      }
      continue;
    }
    uint32_t codes[MAX_CODES];
    size_t code_count;
    if (texts_wanted && read_code_sequence(token, token_len, codes, &code_count)) {
      add_text(codes, code_count);
      continue;
    }
    // A word after the operation: a name of a property, an encoding, an option.
    bool word = token_index >= 2 && token_len >= 1 && token[0] != '@';
    for (size_t k = 0; word && k < token_len; k++) {
      word = is_name_char(token[k]);
    }
    if (word && !names_of_chars_file) {
      add_name(token, token_len, false);
    }
  }
}

static void read_case_files(const char* dir) {
  DIR* d = opendir(dir);
  if (d == NULL) {
    fprintf(stderr, "cannot open %s\n", dir);
    exit(1);
  }
  char** files = NULL;
  size_t count = 0;
  struct dirent* e;
  while ((e = readdir(d)) != NULL) {
    size_t len = strlen(e->d_name);
    if (len > 4 && strcmp(e->d_name + len - 4, ".txt") == 0) {
      files = test_xrealloc(files, (count + 1) * sizeof(char*));
      files[count] = test_xmalloc(strlen(dir) + len + 2);
      sprintf(files[count], "%s/%s", dir, e->d_name);
      count++;
    }
  }
  closedir(d);
  for (size_t f = 0; f < count; f++) {
    FILE* fp = fopen(files[f], "r");
    if (fp == NULL) {
      fprintf(stderr, "cannot open %s\n", files[f]);
      exit(1);
    }
    bool char_names = strstr(files[f], "char_names") != NULL;
    // The long generated files: a sample of their lines.
    bool long_file = strstr(files[f], "_ucd.txt") != NULL || strstr(files[f], "normalization_test") != NULL;
    char line[4096];
    size_t line_number = 0;
    while (fgets(line, sizeof(line), fp) != NULL) {
      line_number++;
      if (long_file && line_number % 97 != 0) {
        continue;
      }
      read_line(line, char_names, !char_names);
    }
    fclose(fp);
    free(files[f]);
  }
  free(files);
}

// ============================================================================
//
// The patterns of the test cases of the specification
//
// ============================================================================

// A pattern of a test case: its text (in UTF-8, as written), the name of its
// encoding (that of the script, or of its flag), the encoding of the script,
// and the bits of its flags (`test_parser_options`).
typedef struct {
  char text[MAX_SPEC_PATTERN];
  size_t len;
  char encoding[32];
  char script[32];
  uint32_t bits;
} spec_pattern_t;

static spec_pattern_t* spec_patterns;
static size_t spec_pattern_count;
static size_t spec_pattern_cap;

static bool starts_with(const char* s, const char* prefix) {
  return strncmp(s, prefix, strlen(prefix)) == 0;
}

static void copy_name(char* out, size_t cap, const char* p, size_t len) {
  if (len >= cap) {
    len = cap - 1;
  }
  memcpy(out, p, len);
  out[len] = '\0';
}

/**
 * Reads a test case of a line, as the format of docs/ja/spec/README.md and
 * the reader of the tests of the reference implementation: `` > * `/<pattern>/<flags> =~ "<string>"` (enc=<encoding>,
 * ...) ... ``. The pattern is up to the `/` outside a class (`[...]`) and an escape, and
 * `\/` in it is `/`.
 */
static void read_spec_line(const char* line) {
  const char* p = line;
  if (*p++ != '>') {
    return;
  }
  while (*p == ' ' || *p == '\t') {
    p++;
  }
  if (*p++ != '*') {
    return;
  }
  while (*p == ' ' || *p == '\t') {
    p++;
  }
  if (!starts_with(p, "`/")) {
    return;
  }
  p += 2;
  const char* begin = p;
  while (*p != '\0' && *p != '/') {
    if (*p == '\\' && p[1] != '\0') {
      p += 2;
    } else if (*p == '[') {
      p++;
      while (*p != '\0' && *p != ']') {
        p += *p == '\\' && p[1] != '\0' ? 2 : 1;
      }
      if (*p == ']') {
        p++;
      }
    } else {
      p++;
    }
  }
  if (*p != '/' || (size_t)(p - begin) >= MAX_SPEC_PATTERN) {
    return;
  }
  spec_pattern_t pattern = {.len = 0, .bits = 0};
  for (const char* q = begin; q < p; q++) {
    if (q[0] == '\\' && q + 1 < p && q[1] == '/') {
      q++;
    }
    pattern.text[pattern.len++] = *q;
  }

  copy_name(pattern.script, sizeof(pattern.script), "UTF-8", 5);
  const char* options = strstr(p, "(enc=");
  const char* enc = options != NULL ? options + 1 : strstr(p, " enc=");
  if (enc != NULL) {
    enc += enc[0] == ' ' ? 5 : 4;
    size_t len = strcspn(enc, ",)");
    copy_name(pattern.script, sizeof(pattern.script), enc, len);
  }
  copy_name(pattern.encoding, sizeof(pattern.encoding), pattern.script, strlen(pattern.script));
  // The flags: the options, and the encodings of `u`, `e`, `s` and `n`.
  for (p++; *p >= 'a' && *p <= 'z'; p++) {
    const char* flag_encoding = NULL;
    switch (*p) {
      case 'x':
        pattern.bits |= 1;
        break;
      case 'i':
        pattern.bits |= 2;
        break;
      case 'm':
        pattern.bits |= 4;
        break;
      case 'a':
        pattern.bits |= 16 | 32;
        break;
      case 'u':
        flag_encoding = "UTF-8";
        break;
      case 'e':
        flag_encoding = "EUC-JP";
        break;
      case 's':
        flag_encoding = "Windows-31J";
        break;
      case 'n':
        flag_encoding = "ASCII-8BIT";
        break;
      default:
        break;
    }
    if (flag_encoding != NULL) {
      copy_name(pattern.encoding, sizeof(pattern.encoding), flag_encoding, strlen(flag_encoding));
    }
  }

  if (spec_pattern_count == spec_pattern_cap) {
    spec_pattern_cap = spec_pattern_cap == 0 ? 256 : spec_pattern_cap * 2;
    spec_patterns = test_xrealloc(spec_patterns, spec_pattern_cap * sizeof(spec_pattern_t));
  }
  spec_patterns[spec_pattern_count++] = pattern;
}

// Reads the test cases of the files of the specification (`*.md` of `dir`,
// outside the blocks of code), if they are there.
static void read_spec_files(const char* dir) {
  DIR* d = opendir(dir);
  if (d == NULL) {
    return;
  }
  struct dirent* e;
  while ((e = readdir(d)) != NULL) {
    size_t len = strlen(e->d_name);
    if (len <= 3 || strcmp(e->d_name + len - 3, ".md") != 0) {
      continue;
    }
    char path[1024];
    snprintf(path, sizeof(path), "%s/%s", dir, e->d_name);
    FILE* fp = fopen(path, "r");
    if (fp == NULL) {
      fprintf(stderr, "cannot open %s\n", path);
      exit(1);
    }
    char line[8192];
    bool in_code_block = false;
    while (fgets(line, sizeof(line), fp) != NULL) {
      if (starts_with(line, "```")) {
        in_code_block = !in_code_block;
      } else if (!in_code_block) {
        read_spec_line(line);
      }
    }
    fclose(fp);
  }
  closedir(d);
}

static const test_encoding_t* find_test_encoding(const char* name, size_t* out_index) {
  for (size_t i = 0; i < test_encoding_count; i++) {
    if (strcmp(test_encodings[i].name, name) == 0) {
      *out_index = i;
      return &test_encodings[i];
    }
  }
  return NULL;
}

/**
 * Appends a text of the script (UTF-8 bytes `p[0..n)`) in the encoding of the
 * pattern, as the tests of the reference implementation do: in ASCII-8BIT, the
 * bytes of the text in the encoding of the script. False if a character has
 * no code in the encoding.
 */
static bool append_spec_text(
  const test_encoding_t* enc,
  const test_encoding_t* script,
  const uint8_t* p,
  size_t n,
  test_buf_t* out
) {
  const test_encoding_t* target = strcmp(enc->name, "ASCII-8BIT") == 0 ? script : enc;
  if (strcmp(target->name, "ASCII-8BIT") == 0) {
    test_buf_append(out, p, n);
    return true;
  }
  test_buf_t one = {NULL, 0, 0};
  bool ok = true;
  for (size_t i = 0; i < n && ok;) {
    nk_char_t c = nk_scheme_next(NK_SCHEME_UTF_8, p + i, n - i);
    ok = c.status == NK_CHAR_VALID && test_unicode_to_text(target->encoding, &c.code, 1, &one);
    if (ok) {
      test_buf_append(out, one.bytes, one.len);
    }
    i += c.len;
  }
  test_buf_free(&one);
  return ok;
}

/**
 * The width of a placeholder `<PARENS*N>` at `text[i]`, with `N` in
 * `out_count`; 0 if there is none (or `N` is above `MAX_SPEC_PARENS`).
 */
static size_t parens_placeholder_width(const char* text, size_t len, size_t i, size_t* out_count) {
  static const char prefix[] = "<PARENS*";
  size_t k = i + sizeof(prefix) - 1;
  if (k > len || strncmp(text + i, prefix, sizeof(prefix) - 1) != 0) {
    return 0;
  }
  size_t count = 0;
  size_t digits_begin = k;
  while (k < len && text[k] >= '0' && text[k] <= '9' && count <= MAX_SPEC_PARENS) {
    count = count * 10 + (size_t)(text[k] - '0');
    k++;
  }
  if (k == digits_begin || k >= len || text[k] != '>' || count > MAX_SPEC_PARENS) {
    return 0;
  }
  *out_count = count;
  return k + 1 - i;
}

/**
 * The bytes of a pattern of a test case, in its encoding: the placeholders
 * `<TAB>`, `<LF>`, `<VT>`, `<FF>` and `<CR>` are those characters, `<xHH>` is
 * the byte itself, and `<PARENS*N>` is `()` repeated `N` times. False if a
 * character has no code in the encoding.
 */
static bool encode_spec_pattern(
  const spec_pattern_t* pattern,
  const test_encoding_t* enc,
  const test_encoding_t* script,
  test_buf_t* out
) {
  static const struct {
    const char* name;
    char c;
  } placeholders[] = {{"<TAB>", '\t'}, {"<LF>", '\n'}, {"<VT>", '\v'}, {"<FF>", '\f'}, {"<CR>", '\r'}};
  out->len = 0;
  const char* text = pattern->text;
  size_t start = 0;
  size_t i = 0;
  while (i < pattern->len) {
    size_t width = 0;
    char c = 0;
    bool is_byte = false;
    bool is_parens = false;
    size_t parens_count = 0;
    if (text[i] == '<') {
      if (
        i + 5 <= pattern->len && text[i + 1] == 'x' && hex_value(text[i + 2]) >= 0 && hex_value(text[i + 3]) >= 0 &&
        text[i + 4] == '>'
      ) {
        width = 5;
        c = (char)(hex_value(text[i + 2]) * 16 + hex_value(text[i + 3]));
        is_byte = true;
      }
      for (size_t k = 0; width == 0 && k < sizeof(placeholders) / sizeof(placeholders[0]); k++) {
        size_t len = strlen(placeholders[k].name);
        if (i + len <= pattern->len && strncmp(text + i, placeholders[k].name, len) == 0) {
          width = len;
          c = placeholders[k].c;
        }
      }
      if (width == 0) {
        width = parens_placeholder_width(text, pattern->len, i, &parens_count);
        is_parens = width > 0;
      }
    }
    if (width == 0) {
      i++;
      continue;
    }
    if (!append_spec_text(enc, script, (const uint8_t*)text + start, i - start, out)) {
      return false;
    }
    if (is_byte) {
      test_buf_append(out, (const uint8_t*)&c, 1);
    } else if (is_parens) {
      for (size_t k = 0; k < parens_count; k++) {
        if (!append_spec_text(enc, script, (const uint8_t*)"()", 2, out)) {
          return false;
        }
      }
    } else if (!append_spec_text(enc, script, (const uint8_t*)&c, 1, out)) {
      return false;
    }
    i += width;
    start = i;
  }
  return append_spec_text(enc, script, (const uint8_t*)text + start, pattern->len - start, out);
}

// ============================================================================
//
// Writing the seeds
//
// ============================================================================

static void make_dir(const char* path) {
  if (mkdir(path, 0777) != 0 && errno != EEXIST) {
    fprintf(stderr, "cannot make %s\n", path);
    exit(1);
  }
}

static size_t written;

static void write_seed(const char* out_dir, const char* target, size_t index, const uint8_t* p, size_t n) {
  char path[1024];
  snprintf(path, sizeof(path), "%s/%s", out_dir, target);
  make_dir(path);
  snprintf(path, sizeof(path), "%s/%s/seed-%05zu", out_dir, target, index);
  FILE* fp = fopen(path, "wb");
  if (fp == NULL || fwrite(p, 1, n, fp) != n || fclose(fp) != 0) {
    fprintf(stderr, "cannot write %s\n", path);
    exit(1);
  }
  written++;
}

// The text in the encoding: the characters that it has.
static void encode_text(const nk_encoding_t* enc, const text_t* t, test_buf_t* out) {
  test_buf_t one = {NULL, 0, 0};
  out->len = 0;
  for (size_t i = 0; i < t->len; i++) {
    if (test_unicode_to_text(enc, &t->codes[i], 1, &one)) {
      test_buf_append(out, one.bytes, one.len);
    }
  }
  test_buf_free(&one);
}

static void put_u64(test_buf_t* buf, uint64_t v) {
  for (int i = 7; i >= 0; i--) {
    uint8_t b = (uint8_t)(v >> (8 * i));
    test_buf_append(buf, &b, 1);
  }
}

static void write_text_seeds(const char* out_dir) {
  size_t step = text_count / MAX_TEXTS + 1;
  test_buf_t text = {NULL, 0, 0};
  test_buf_t seed = {NULL, 0, 0};
  size_t index = 0;
  for (size_t i = 0; i < text_count; i += step) {
    for (size_t k = 0; k < ENCODINGS_PER_TEXT; k++) {
      // UTF-8 for the first, then other encodings in turn.
      size_t e = k == 0 ? 2 : (i * 7 + k * 31) % test_encoding_count;
      const nk_encoding_t* enc = test_encodings[e].encoding;
      encode_text(enc, &texts[i], &text);
      if (text.len == 0) {
        continue;
      }
      uint8_t mode = (uint8_t)((i + k) & 1);
      uint8_t enc_byte = (uint8_t)e;
      index++;

      // scheme: the scheme, the options (one copy), one word of cache, a code.
      seed.len = 0;
      uint8_t scheme_header[] = {(uint8_t)enc->scheme, (uint8_t)(index & 7), 1, 0, 0, 0, 0x41};
      test_buf_append(&seed, scheme_header, sizeof(scheme_header));
      test_buf_append(&seed, text.bytes, text.len);
      write_seed(out_dir, "scheme", index, seed.bytes, seed.len);

      // charset: the encoding, the mode, a property (by turns).
      seed.len = 0;
      uint16_t prop = (uint16_t)((index * 37) % (NK_MAX_CHAR_PROP + 1));
      uint8_t charset_header[] = {enc_byte, mode, (uint8_t)(prop >> 8), (uint8_t)prop};
      test_buf_append(&seed, charset_header, sizeof(charset_header));
      test_buf_append(&seed, text.bytes, text.len);
      write_seed(out_dir, "charset", index, seed.bytes, seed.len);

      // case_map: the encoding, the mode, the operation and the locale (by turns), a seed.
      seed.len = 0;
      uint8_t op = (uint8_t)(index % 5);
      uint8_t locale = (uint8_t)((index / 5) % 4);
      uint8_t case_map_header[] = {enc_byte, (uint8_t)(mode | op << 1 | locale << 4)};
      test_buf_append(&seed, case_map_header, sizeof(case_map_header));
      put_u64(&seed, index);
      test_buf_append(&seed, text.bytes, text.len);
      write_seed(out_dir, "case_map", index, seed.bytes, seed.len);

      // normalize: the encoding, the mode, the form (by turns), a seed.
      seed.len = 0;
      uint8_t normalize_header[] = {enc_byte, (uint8_t)(mode | (index % 4) << 1)};
      test_buf_append(&seed, normalize_header, sizeof(normalize_header));
      put_u64(&seed, index);
      test_buf_append(&seed, text.bytes, text.len);
      write_seed(out_dir, "normalize", index, seed.bytes, seed.len);

      // grapheme: the encoding, the mode, a seed.
      seed.len = 0;
      uint8_t grapheme_header[] = {enc_byte, mode};
      test_buf_append(&seed, grapheme_header, sizeof(grapheme_header));
      put_u64(&seed, index);
      test_buf_append(&seed, text.bytes, text.len);
      write_seed(out_dir, "grapheme", index, seed.bytes, seed.len);
    }
  }
  test_buf_free(&text);
  test_buf_free(&seed);
}

static void write_name_seeds(const char* out_dir) {
  size_t step = name_count / MAX_NAMES + 1;
  test_buf_t seed = {NULL, 0, 0};
  size_t index = 0;
  for (size_t i = 0; i < name_count; i += step) {
    index++;
    size_t e = index % 4 == 0 ? 2 : (index * 13) % test_encoding_count;
    uint8_t header[] = {(uint8_t)names_of_chars[i], (uint8_t)e, (uint8_t)(index & 1)};
    seed.len = 0;
    test_buf_append(&seed, header, sizeof(header));
    test_buf_append(&seed, (const uint8_t*)names[i], strlen(names[i]));
    write_seed(out_dir, "names", index, seed.bytes, seed.len);
  }
  test_buf_free(&seed);
}

// parser: random patterns of the tests (`test_random_parser_pattern`), in
// the encodings in turn (UTF-8 for one of four), with random options.
static void write_parser_seeds(const char* out_dir) {
  test_rng_t rng = test_rng_new(0x7365656473ULL);
  test_buf_t pattern = {NULL, 0, 0};
  test_buf_t seed = {NULL, 0, 0};
  for (size_t index = 1; index <= MAX_PARSER_PATTERNS; index++) {
    size_t e = index % 4 == 0 ? 2 : (index * 13) % test_encoding_count;
    test_random_parser_pattern(test_encodings[e].encoding, &rng, &pattern);
    uint32_t bits = test_rng_below(&rng, 1u << TEST_PARSER_OPTION_BITS);
    uint8_t header[] = {(uint8_t)e, (uint8_t)(bits >> 8), (uint8_t)bits};
    seed.len = 0;
    test_buf_append(&seed, header, sizeof(header));
    test_buf_append(&seed, pattern.bytes, pattern.len);
    write_seed(out_dir, "parser", index, seed.bytes, seed.len);
  }
  test_buf_free(&pattern);
  test_buf_free(&seed);
}

// parser: the patterns of the test cases of the specification, in their
// encodings and with their flags (after the random patterns).
static size_t write_spec_parser_seeds(const char* out_dir) {
  test_buf_t pattern = {NULL, 0, 0};
  test_buf_t seed = {NULL, 0, 0};
  size_t index = MAX_PARSER_PATTERNS;
  for (size_t i = 0; i < spec_pattern_count; i++) {
    const spec_pattern_t* p = &spec_patterns[i];
    size_t e;
    size_t script_index;
    const test_encoding_t* enc = find_test_encoding(p->encoding, &e);
    const test_encoding_t* script = find_test_encoding(p->script, &script_index);
    if (enc == NULL || script == NULL || !encode_spec_pattern(p, enc, script, &pattern)) {
      continue;
    }
    uint8_t header[] = {(uint8_t)e, (uint8_t)(p->bits >> 8), (uint8_t)p->bits};
    seed.len = 0;
    test_buf_append(&seed, header, sizeof(header));
    test_buf_append(&seed, pattern.bytes, pattern.len);
    write_seed(out_dir, "parser", ++index, seed.bytes, seed.len);
  }
  test_buf_free(&pattern);
  test_buf_free(&seed);
  return index - MAX_PARSER_PATTERNS;
}

int main(int argc, char** argv) {
  if (argc != 2) {
    fprintf(stderr, "usage: %s OUTPUT_DIRECTORY\n", argv[0]);
    return 2;
  }
  read_case_files("test/cases");
  read_spec_files(SPEC_DIR);
  make_dir(argv[1]);
  write_text_seeds(argv[1]);
  write_name_seeds(argv[1]);
  write_parser_seeds(argv[1]);
  size_t spec_seeds = write_spec_parser_seeds(argv[1]);
  printf(
    "%zu texts, %zu names and %zu patterns of the specification (%zu written) read; %zu seeds written to %s\n",
    text_count,
    name_count,
    spec_pattern_count,
    spec_seeds,
    written,
    argv[1]
  );
  for (size_t i = 0; i < name_count; i++) {
    free(names[i]);
  }
  free(names);
  free(names_of_chars);
  free(texts);
  free(spec_patterns);
  return 0;
}
