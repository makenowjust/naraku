---
translation: ../../../ja/spec/onigmo_bugs/absence_range_contains_x.md
translation_sha256: bcc9b898474bf4cccc648e4567ff826908a5950475369fce9e62a5d250a54c1c
---
# The absence operator reads a range that contains a match of `X`

## Current Onigmo/Ruby behavior

`(?~X)` sometimes reads a range that contains a match of `X`.
The result changes with the order of the alternatives of `X` and with whether a quantifier is greedy or reluctant, and the ranges that it reads differ even between `ab|a` and `a|ab`, which match the same strings.

```ruby
/\A(?~ab|a)/.match("ab")[0]    # => "a" ("" with /\A(?~a|ab)/)
/\A(?~a+)/.match("aab")[0]     # => "a" ("" with /\A(?~a+?)/)
/(?~ab|a)/.match("xab")[0]     # => "xa"
/(?~abc|ab)/.match("abc")[0]   # => "ab"
/(?~.*)/.match("abcdef")[0]    # => "abc"
```

This is reported in [#150](https://github.com/k-takata/Onigmo/issues/150) of Onigmo.

## Naraku's behavior

`(?~X)` reads only the ranges that contain no match of `X` ([groups](../groups.md#absence-operator), test cases `absence_any_reading` and `absence_empty`).
Any way of reading `X` counts, and it does not depend on the order of the alternatives or on whether a quantifier is greedy or reluctant.
`\A(?~ab|a)` and `\A(?~a|ab)` both read the empty range at the head of `"ab"`.

## Rationale

The absence operator is a construct that reads a range that contains no match of `X`.
It is a bug for a range that it reads to contain a match of `X`.

Of the 4,608 regular expressions surveyed, two use the absence operator, and in both of them `X` is a run of characters (`-->`), so the result does not change.
