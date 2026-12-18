---
translation: ../../../ja/spec/onigmo_quirks/absence_sees_shortened_end.md
translation_sha256: 29370ddd271491936170e94af1f8610679f55c57f622cb3bad873126b3068230
---
# Anchors in the absence operator see the end of the range as the end of the string

## Current Onigmo/Ruby behavior

When Onigmo finds a match of `X` of `(?~X)`, it shortens the end of the string to just before the last character of that match.
Therefore, the anchors and the lookaheads in `X` see the shortened end as the end of the string.
The result sometimes does not agree with the definition that it does not contain a match of `X`.

```ruby
/(?~\z)/.match("ab")[0]  # => "ab" (contains the match of \z at position 2)
/(?~$)/.match("ab")[0]   # => "ab"
/(?~\b)/ =~ "ab"         # => 1 (reads "b"; contains the match of \b at position 2)
```

## Naraku's behavior

`X` is read on the whole string, without splitting off the range ([Alternation and groups](../groups.md#absence-operator), test case `absence_anchors`).
`(?~\z)` reads only the ranges that do not contain the end of the string.

## Rationale

The meaning of `(?~X)` is defined as "a range that does not contain a match of `X`", and the behavior follows it.
Whether something is a match of `X` is decided on the whole string, as elsewhere.
The behavior of Onigmo comes from an implementation that rewrites the end of the string, and cannot be explained as a rule.
