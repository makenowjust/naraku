---
translation: ../../../ja/spec/onigmo_bugs/absence_capture_leaks.md
translation_sha256: 47b1acba52fc7ee52d115b13505019a7f4ecff8fd1cf9ddde631b432e15c98bd
---
# Captures in the absence operator stay and point outside the range of the match

## Current Onigmo/Ruby behavior

The captures in `X` of `(?~X)` stay with the values that they got while a match of `X` was looked for.
The values point outside the range of the match.

```ruby
m = /(?~(a))/.match("bba")
m[0]        # => "bb"
m.begin(1)  # => 2
```

When a match of `X` is found, the stack is unwound, but the values of the captures are not restored.

## Naraku's behavior

`X` only checks whether a range contains a match of `X`, so the captures made in `X` do not stay ([Alternation and groups](../groups.md#absence-operator), test case `absence_captures`).

## Rationale

`(?~X)` proceeds to what follows only when there was no match of `X`.
There is no reason for the captures of `X` to stay.
