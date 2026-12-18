---
translation: ../../../ja/spec/onigmo_bugs/empty_absence_matches_at_end.md
translation_sha256: d22817e71e29366a6427ef6235fd595e79845828a5f212b8660e22bdbd4c99c3
---
# An absence operator whose contents may match the empty string matches only at the end of the string

## Current Onigmo/Ruby behavior

When `X` of `(?~X)` may match the empty string, `(?~X)` does not match in the middle of the string and matches only at the end of the string.
At the end of the string, it matches without checking `X`.

```ruby
/(?~)/ =~ "abc"    # => 3
"".match?(/(?~)/)  # => true
/a(?~)/ =~ "a"     # => 0
/a(?~)b/ =~ "ab"   # => nil
```

This started to happen in Ruby 3.2, with the change that introduced the matching cache (memoization) (b8e542b463).
In the upstream Onigmo, none of them match.

## Naraku's behavior

When `X` matches the empty string at every position, every range contains a match of `X`, so `(?~X)` matches nowhere ([Alternation and groups](../groups.md#absence-operator), test case `absence_empty`).

## Rationale

`(?~)` is "a string that does not contain the empty string", and no such string exists.
A rule whose meaning changes with the position cannot be explained.
