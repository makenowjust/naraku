---
translation: ../../../ja/spec/onigmo_bugs/escapes_break_fold_runs.md
translation_sha256: e901ed2573f262215b7377838175f0632ff5f1d92154f94e3a9966f208780a61
---
# Characters written as escapes break the runs of characters under `i`

## Current Onigmo/Ruby behavior

Under `i`, the run of literals `ss` matches `ß`.
But when a character of the run is written with a byte escape (`\x73`, `\163`) or `\u{...}`, the run is broken and does not match `ß`.
When it is written with `\uHHHH`, the run is not broken.
Even for the same run of characters, the result changes with the syntax.

```ruby
/ss/i =~ "ß"          # => 0
/\u0073s/i =~ "ß"     # => 0
/\x73s/i =~ "ß"       # => nil
/\u{73}s/i =~ "ß"     # => nil
/\u{73 73}/i =~ "ß"   # => nil
```

## Naraku's behavior

Escapes that stand for characters are in runs of characters, as literals are, regardless of their syntax ([Case-insensitive matching](../case-folding.md#runs-of-characters), test case `fold_literal_runs`).

## Rationale

The meaning of the same run of characters changing with the escape that its characters are written with is a bug that no one wants.
