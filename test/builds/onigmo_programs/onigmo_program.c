#include <onigmo.h>

#include <stdio.h>
#include <string.h>

static int failures = 0;

static void check(int ok, const char* what) {
  if (!ok) {
    fprintf(stderr, "failed: %s\n", what);
    failures++;
  }
}

static const UChar* bytes(const char* s) {
  return (const UChar*)s;
}

static int add_name(const UChar* name, const UChar* name_end, int n, int* nums, OnigRegex reg, void* arg) {
  (void)reg;
  char* names = arg;
  strncat(names, (const char*)name, (size_t)(name_end - name));
  for (int i = 0; i < n; i++) {
    char num[16];
    snprintf(num, sizeof(num), ":%d", nums[i]);
    strcat(names, num);
  }
  strcat(names, ",");
  return 0;
}

static int stop(const UChar* name, const UChar* name_end, int n, int* nums, OnigRegex reg, void* arg) {
  (void)name;
  (void)name_end;
  (void)n;
  (void)nums;
  (void)reg;
  (void)arg;
  return 7;
}

static void check_names(void) {
  const UChar* pattern = bytes("(?<x>a)|(?<y>b)(?<x>c)");
  OnigRegex reg;
  OnigErrorInfo einfo;
  int r = onig_new(
    &reg,
    pattern,
    pattern + strlen((const char*)pattern),
    ONIG_OPTION_DEFAULT,
    ONIG_ENCODING_UTF8,
    ONIG_SYNTAX_DEFAULT,
    &einfo
  );
  check(r == ONIG_NORMAL, "onig_new");
  if (r != ONIG_NORMAL) {
    return;
  }
  check(onig_number_of_names(reg) == 2, "onig_number_of_names");
  check(onig_number_of_captures(reg) == 3, "onig_number_of_captures");
  check(onig_noname_group_capture_is_active(reg) == 0, "onig_noname_group_capture_is_active");
  char names[64] = "";
  check(onig_foreach_name(reg, add_name, names) == 0, "onig_foreach_name");
  check(strcmp(names, "x:1:3,y:2,") == 0, "the names");
  check(onig_foreach_name(reg, stop, NULL) == 7, "onig_foreach_name stopped");

  const UChar* x = bytes("x");
  const UChar* z = bytes("z");
  int* nums;
  check(onig_name_to_group_numbers(reg, x, x + 1, &nums) == 2 && nums[0] == 1 && nums[1] == 3, "the groups of x");
  check(onig_name_to_group_numbers(reg, z, z + 1, &nums) == ONIGERR_UNDEFINED_NAME_REFERENCE, "an undefined name");
  check(onig_name_to_backref_number(reg, x, x + 1, NULL) == 3, "the last x");

  OnigRegion* region = onig_region_new();
  const UChar* str = bytes("-a-bc");
  check(onig_search(reg, str, str + 5, str, str + 5, region, ONIG_OPTION_NONE) == 1, "a search of the first x");
  check(region->num_regs == 4 && region->beg[1] == 1 && region->end[1] == 2, "the region of the first x");
  check(region->beg[2] == ONIG_REGION_NOTPOS && region->end[3] == ONIG_REGION_NOTPOS, "the groups not set");
  check(onig_name_to_backref_number(reg, x, x + 1, region) == 1, "the first x set");
  check(onig_search(reg, str, str + 5, str + 2, str + 5, region, ONIG_OPTION_NONE) == 3, "a search of the second x");
  check(region->beg[0] == 3 && region->end[0] == 5 && region->beg[3] == 4, "the region of the second x");
  check(onig_name_to_backref_number(reg, x, x + 1, region) == 3, "the second x set");
  check(onig_match(reg, str, str + 5, str + 3, region, ONIG_OPTION_NONE) == 2, "onig_match");
  check(onig_match(reg, str, str + 5, str, region, ONIG_OPTION_NONE) == ONIG_MISMATCH, "onig_match at a mismatch");
  onig_region_free(region, 1);
  onig_free(reg);
}

static void check_regions(void) {
  OnigRegion region;
  onig_region_init(&region);
  check(onig_region_resize(&region, 10) == ONIG_NORMAL, "onig_region_resize");
  check(region.num_regs == 10 && region.allocated >= 10, "the size of the region");
  check(onig_region_set(&region, 9, 3, 5) == ONIG_NORMAL, "onig_region_set");
  OnigRegion* copy = onig_region_new();
  onig_region_copy(copy, &region);
  check(copy->num_regs == 10 && copy->beg[9] == 3 && copy->end[9] == 5, "onig_region_copy");
  onig_region_clear(copy);
  check(copy->beg[9] == ONIG_REGION_NOTPOS && copy->end[9] == ONIG_REGION_NOTPOS, "onig_region_clear");
  onig_region_free(copy, 1);
  onig_region_free(&region, 0);
  check(region.allocated == 0, "onig_region_free");
}

static void check_errors(void) {
  const UChar* pattern = bytes("ab)");
  OnigRegex reg = NULL;
  OnigErrorInfo einfo;
  int r = onig_new(&reg, pattern, pattern + 3, ONIG_OPTION_NONE, ONIG_ENCODING_UTF8, ONIG_SYNTAX_RUBY, &einfo);
  check(ONIG_IS_PATTERN_ERROR(r) && reg == NULL, "an error of the pattern");
  UChar message[ONIG_MAX_ERROR_MESSAGE_LEN];
  check(onig_error_code_to_str(message, r, &einfo) > 0, "the message of the error");
  check(strcmp((const char*)message, "undefined error code") != 0, "a message of the error of the pattern");
}

int main(void) {
  OnigEncoding encodings[] = {ONIG_ENCODING_UTF8};
  check(onig_initialize(encodings, 1) == ONIG_NORMAL, "onig_initialize");
  check_names();
  check_regions();
  check_errors();
  onig_end();
  return failures == 0 ? 0 : 1;
}
