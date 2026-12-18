---
translation: ../../../ja/spec/onigmo_quirks/possessive_interval.md
translation_sha256: 1be0258a45c37c2ce22288d37c361ab96612dbd8a7bf4bfdc6a639bb873281d4
---
# `+` after an interval is not possessive but a repetition of a repetition

## Current Onigmo/Ruby behavior

`*+`, `++` and `?+` are possessive, but `+` after an interval (`{n,m}`, `{n,}` and `{n}`) further repeats the repetition of the interval one or more times.

```ruby
"aaaa"[/a{1,2}+/]       # => "aaaa" (the same as a+)
"aa" =~ /a{1,2}+a/      # => 0
"abcd" =~ /\A\h{2}+\z/  # => 0 (an even number of hexadecimal digits)
```

`a{3,4}+` becomes "3 times, 4 times or 6 or more times" (excluding only 5 times).

## Naraku's behavior

As in Onigmo, `+` after an interval further repeats the repetition of the interval one or more times ([Repetition](../quantifiers.md#quantifiers), test case `quant_interval_plus`).
`a{1,2}+` is the same as `(?:a{1,2})+`.

Under `(*possessive_intervals)`, `+` after an interval is also possessive, as after the other quantifiers (test case `quant_interval_possessive`).
`a{1,2}+` is the same as `(?>a{1,2})`, and `a{2}+` is the same as `(?>a{2})`.

## Rationale

Almost no form is meaningful in the current way of reading.
Writers are thought to write it intending the possessive meaning, as in Perl, PCRE2 and Java.
Even `{n}+`, with an exact number of times, has a possessive meaning when the body that it repeats has branches.
In the surveyed corpus (the regexp literals of the standard library and 206 gems), there was no `+` right after an interval.

However, the current Ruby reads this as a repetition of a repetition, and the tests of Ruby (ruby/spec and the tests of Ruby itself) also check it.
Therefore, by default, it is read as Onigmo reads it, and a switch chooses whether it is possessive.
