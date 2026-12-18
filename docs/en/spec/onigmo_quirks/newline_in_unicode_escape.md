---
translation: ../../../ja/spec/onigmo_quirks/newline_in_unicode_escape.md
translation_sha256: a6b5803c95af94439cdf5af4eb8aa4c3230028a0557f3ac9b65303dbe293b156
---
# A newline can be used as a separator in `\u{...}`

## Current Onigmo/Ruby behavior

In `\u{...}` of a regular expression, a newline (`\n`) can be used as a separator of code points.
In `\u{...}` of a string literal of Ruby, a newline cannot be used as a separator, and is an error.

```ruby
Regexp.new("\\u{3042\n3044}") =~ "あい"   # => 0
"\u{3042
3044}"                                   # => SyntaxError
```

## Naraku's behavior

The separators that can be used are space (0x20), `\t`, `\v`, `\f` and `\r`, and a newline is error `INVALID_CODE_ESCAPE` ([Characters](../characters.md#unicode-escapes), test case `esc_unicode`).

## Rationale

This is to be consistent with `\u{...}` of the string literals of Ruby.
