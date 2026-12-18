---
translation: ../../../ja/spec/onigmo_bugs/keep_in_lookaround.md
translation_sha256: ffd785a812e148d6804a5c1d3a0e3d5ace196ee87a6adda57a4240af00b8f9f7
---
# `\K` in a lookaround moves the start of the match

## Current Onigmo/Ruby behavior

`\K` can be written in a lookaround.
`\K` moves the start of the match to a position in a lookbehind or a position in a lookahead.
The start of the match comes before the start position of the search, or matches overlap one another.

```ruby
"xab".match(/b(?<=\Kab)/, 2).offset(0)  # => [1, 3] (from before the start position 2)
"aaaa".scan(/a(?<=\Kaa)/)               # => ["aa", "aa", "aa"]
```

## Naraku's behavior

`\K` in a lookaround, including one reached by a subexpression call, is error `KEEP_IN_LOOKAROUND` ([Assertions](../assertions.md#lookahead-and-lookbehind), test case `lookaround_keep`).

## Rationale

When the start of the match moves after the end of the match or before the start position of the search, it has no meaning as the range of a match.
PCRE2 also makes `\K` in a lookaround an error by default.
