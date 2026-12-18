---
translation: ../../../ja/spec/onigmo_quirks/g_anchor_in_successive_matches.md
translation_sha256: d3067c1c4f5b1b3b045156aff4cca38c9f8b259067dca5c82122f3b378a26087
---
# In successive matches, `\G` matches at the start position of each search

## Current Onigmo/Ruby behavior

`\G` of Onigmo matches at the start position of the search.
After a match whose range is empty, `String#gsub` and `String#scan` pass the position one character ahead as the start position of the next search, so `\G` matches at that position, not at the end of the previous match.

```ruby
"ab".gsub(/\G/, "-")   # => "-a-b-"
```

## Naraku's behavior

In successive matches, `\G` matches at the end of the previous match ([Rules of matching](../matching.md#successive-matches), test case `matches_g_anchor`).
`/\G/` stops matching after the empty match at position 0.

## Rationale

`\G` is a construct for taking only the matches that continue from the previous match.
Matching at the position one character ahead takes a match that does not continue from the previous match.
`\G` of Perl also matches at the end of the previous match (`pos`).
