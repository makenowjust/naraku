---
translation: ../../../ja/spec/onigmo_bugs/fullwidth_digits_in_interval.md
translation_sha256: 748779b61cb70487eb75ae00d59765d02015f222a5aec3a54abe0872fc9f3c3c
---
# Fullwidth digits in an interval are read as a different number

## Current Onigmo/Ruby behavior

When non-ASCII digits (such as the fullwidth `１`) are written as the digits of an interval, they are read as an interval.
The value of the number is the code of the character minus the code of `0` (0x30).

```ruby
Regexp.new("a{１}") =~ "a{１}"           # => nil
Regexp.new("a{１}").match("a" * 70000)[0].size  # => 65249 (U+FF11 - U+0030)
```

## Naraku's behavior

The digits of an interval are only ASCII digits.
`a{１}` does not have the form of an interval, so it is a run of characters ([Repetition](../quantifiers.md#interval-syntax), test case `quant_interval_syntax`).

## Rationale

Reading the fullwidth `１` as 65249 is behavior that no one wants.

TruffleRuby 40.1.0, like Naraku, reads `a{１}` as a run of characters.
