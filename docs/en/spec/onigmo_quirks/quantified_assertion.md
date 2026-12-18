---
translation: ../../../ja/spec/onigmo_quirks/quantified_assertion.md
translation_sha256: 865da3d416816d3a5a22cbb58395d5479c36ea173fed0da789f9a7dc2d4647ad
---
# Anchors and lookarounds can be repeated

## Current Onigmo/Ruby behavior

Quantifiers can be attached to anchors (`^`, `$`, `\A`, `\b` and so on) and to lookarounds.
No warning is emitted either.

```ruby
/^*/ =~ "a"      # => 0
/\b+/ =~ "a"     # => 0
/(?=a)*/ =~ "a"  # => 0
```

## Naraku's behavior

As in Onigmo, quantifiers can be attached to anchors and lookarounds ([Repetition](../quantifiers.md#repetition-of-assertions), test case `quant_assertion`).
The meaning of the repetition is decided by the rules of empty iterations, as for the other atoms.

Under `(*strict_assertion_quantifiers)`, a quantifier attached to an anchor or a lookaround is error `QUANTIFIED_ASSERTION`, including when the anchor or the lookaround is wrapped in a non-capturing group ([Repetition](../quantifiers.md#what-cannot-be-repeated), test case `quant_assertion_strict`).

## Rationale

Repeating something that reads no characters has almost no meaning.
`^*` always matches the empty string, and `\b+` is the same as `\b`.
The upstream Oniguruma makes it an error.

However, the current Ruby lets it pass, and the tests of Ruby (ruby/spec) also check that it passes.
Therefore, by default, it passes, and a switch chooses whether it is an error.
