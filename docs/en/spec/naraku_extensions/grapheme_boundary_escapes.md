---
translation: ../../../ja/spec/naraku_extensions/grapheme_boundary_escapes.md
translation_sha256: 38d62e1266830cf02963d16a8a54e1cd5c276259169d3659f82acc3ee65946e7
---
# Grapheme cluster boundaries `\y` and `\Y`

## Current Onigmo/Ruby behavior

`\y` and `\Y` are unknown escapes, and match the characters `y` and `Y` (a warning is emitted only with `-w`).

```ruby
/\y/ =~ "y"  # => 0
/\Y/ =~ "Y"  # => 0
```

## Naraku's behavior

Under `(*grapheme_cluster_boundaries)`, `\y` matches at a grapheme cluster boundary, and `\Y` matches at a position that is not a boundary ([Assertions](../assertions.md#grapheme-cluster-boundaries), test case `grapheme_boundary`).
Without the switch, they are unknown escapes, as in the current Ruby, and match the characters `y` and `Y`.

## Rationale

There is no way to check grapheme cluster boundaries now.
`\y` and `\Y` are the same syntax as Oniguruma and Swift.

In the current Ruby, an escape of a letter matches the character itself if its meaning is not defined, and the tests of Ruby (ruby/spec) also check that.
Therefore, the default meaning is not changed, and it can be chosen with a switch.
