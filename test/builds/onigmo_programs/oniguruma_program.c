#include <oniguruma.h>

#include <string.h>

int main(void) {
#ifndef ONIGURUMA
  return 1;
#else
  const UChar* pattern = (const UChar*)"b+";
  const UChar* str = (const UChar*)"abbc";
  OnigRegex reg;
  OnigErrorInfo einfo;
  if (
    onig_new(&reg, pattern, pattern + 2, ONIG_OPTION_NONE, ONIG_ENCODING_ASCII, ONIG_SYNTAX_RUBY, &einfo) != ONIG_NORMAL
  ) {
    return 1;
  }
  OnigRegion* region = onig_region_new();
  OnigPosition r = onig_search(reg, str, str + 4, str, str + 4, region, ONIG_OPTION_NONE);
  int ok = r == 1 && region->beg[0] == 1 && region->end[0] == 3;
  onig_region_free(region, 1);
  onig_free(reg);
  onig_end();
  return ok ? 0 : 1;
#endif
}
