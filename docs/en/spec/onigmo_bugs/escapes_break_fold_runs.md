---
translation: ../../../ja/spec/onigmo_bugs/escapes_break_fold_runs.md
translation_sha256: 96ef7bcce821c08855db59d2b26749fde2eb58c10a45077c33e319d59a63de66
---
# Characters written as escapes break the runs of characters under `i`

## Current Onigmo/Ruby behavior

Under `i`, the run of literals `ss` matches `ß`.
But when a character of the run is written with a byte escape (`\x73`, `\163`), or an ASCII character with `\u0073` or `\u{73}`, the run is broken and does not match `ß`.
Even for the same run of characters, the result changes with the syntax.

```ruby
/ss/i =~ "ß"          # => 0
/\u0073s/i =~ "ß"     # => nil
/\x73s/i =~ "ß"       # => nil
/\u{73}s/i =~ "ß"     # => nil
/\u{73 73}/i =~ "ß"   # => nil
```

## Naraku's behavior

Escapes that stand for characters are in runs of characters, as literals are, regardless of their syntax ([Case-insensitive matching](../case-folding.md#runs-of-characters), test case `fold_literal_runs`).

## Rationale

The meaning of the same run of characters changing with the escape that its characters are written with is a bug that no one wants.
