---
translation: ../../../ja/spec/onigmo_quirks/collating_and_equivalence_brackets.md
translation_sha256: 6fc41474786094d2e67642e95466227afe76a28a8fffd20aaddcd6883502a0c7
---
# `[.a.]` and `[=a=]` read as nested character classes

## Current Onigmo/Ruby behavior

Onigmo does not support `[.a.]` and `[=a=]` in a character class (the collating elements and the equivalence classes of POSIX), and reads them as nested character classes.

```ruby
Regexp.new('[[.a.]]') =~ "a"  # => 0 (warning: character class has duplicated range)
Regexp.new('[[.a.]]') =~ "."  # => 0
Regexp.new('[[=a=]]') =~ "="  # => 0 (warning: character class has duplicated range)
```

`[[.a.]]` is the character class of `.` and `a`.

## Naraku's behavior

`[.char.]` and `[=char=]` are error `UNSUPPORTED_POSIX_BRACKET` ([Character classes](../classes.md#posix-brackets), test case `posix_bracket_unsupported`).

## Rationale

In the regular expressions of POSIX, `[.a.]` and `[=a=]` are constructs with a meaning different from nested character classes.
It is safer to report an error than to let a pattern written with the POSIX meaning silently pass as a different set.
When a nested character class is wanted, it can be written like `[.a]`.
