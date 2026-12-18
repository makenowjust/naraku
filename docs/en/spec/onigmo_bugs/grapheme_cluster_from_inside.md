---
translation: ../../../ja/spec/onigmo_bugs/grapheme_cluster_from_inside.md
translation_sha256: a535c1f4eab8bbb1274c96f38748c963155cbf11115937908aa87110f404f45e
---
# From the middle of a grapheme cluster, `\X` reads a different cluster

## Current Onigmo/Ruby behavior

The `\X` of Onigmo is the rules of extended grapheme clusters of [UAX #29](https://www.unicode.org/reports/tr29/) expanded into a regular expression, and it reads with the current position taken as the beginning of a cluster.
So when it starts in the middle of a cluster, it splits differently from `String#grapheme_clusters`.

```ruby
flags = "\u{1F1EF}\u{1F1F5}\u{1F1FA}\u{1F1F8}"  # the flags of Japan and the United States
flags.grapheme_clusters                        # => two flags
flags.match(/\X/, 1)[0]                        # => the second regional indicator of Japan and the first of the United States
```

## Naraku's behavior

`\X` matches from the current position to the next boundary in the splitting of the whole string from its head ([Characters](../characters.md#grapheme-clusters), test case `gc_from_inside`).
When it starts at a boundary (the usual use, such as `scan`), the result does not change.

## Rationale

Splitting differently from `String#grapheme_clusters` depending on the position where it starts is a bug in which the answer differs by the path.
If the boundaries are found from the whole string, the definition is the same forward and backward (in a lookbehind), and it also agrees with `\y`.
