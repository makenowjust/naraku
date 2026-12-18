---
translation: ../../../ja/spec/onigmo_quirks/optional_exact_interval.md
translation_sha256: 6094cfe9ca32013404c5a6b853aaf26916bae72ca39395cfaccda6e72386424e
---
# `{n}?` is not reluctant, and means that it can be omitted

## Current Onigmo/Ruby behavior

`{n,m}?` and `{n,}?` are reluctant, but `{n}?` is the same as `(?:a{n})?`, and the whole repetition of `n` times can be omitted.

```ruby
"aaa"[/a{2}?/]   # => "aa"
"b" =~ /a{2}?/   # => 0 (matches the empty string)
```

## Naraku's behavior

This is the same as Onigmo ([Repetition](../quantifiers.md#quantifiers), test case `quant_kinds`).

## Rationale

Being reluctant has no meaning for a repetition with an exact number of times, so it is given a meaning different from the other quantifiers.
There are patterns written with this meaning (such as `[-+]\d{2}?` of ActiveSupport), so it is kept for compatibility.
