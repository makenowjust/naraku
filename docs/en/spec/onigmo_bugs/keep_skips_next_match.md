---
translation: ../../../ja/spec/onigmo_bugs/keep_skips_next_match.md
translation_sha256: de2e2e1a1bf0ae832e49aa20efa542a12459dfc23ec92adcadef184b8300cebd
---
# After a match whose range is empty because of `\K`, the next match is skipped

## Current Onigmo/Ruby behavior

After a match whose range is empty, `String#gsub` and `String#scan` advance one character and start the next search.
A match whose range is empty because of `\K` has an empty range even if it read characters, so the next character is skipped.
When the same match is written with a lookbehind, nothing is skipped.

```ruby
"abcd 123456".gsub(/\w\K/, ":")      # => "a:bc:d 1:23:45:6"
"abcd 123456".gsub(/(?<=\w)/, ":")   # => "a:b:c:d: 1:2:3:4:5:6:"
```

This is the behavior not of Onigmo but of the repetition in Ruby's `string.c` (`str_gsub`, `scan_once`).
This is reported in [#152](https://github.com/k-takata/Onigmo/issues/152) of Onigmo.

## Naraku's behavior

In successive matches, the search advances one character only after a match that read nothing (the end of the match is the same as the position where its matching started) ([Rules of matching](../matching.md#successive-matches), test case `matches_keep`).
After a match whose range is empty because of `\K`, the next search starts from the end of the match.

## Rationale

The reason to advance one character after a match whose range is empty is to avoid repeating a match that reads nothing at the same position.
There is no reason to advance after a match that read characters.
