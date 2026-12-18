---
translation: ../../../ja/spec/onigmo_bugs/fold_across_quantifier.md
translation_sha256: 56b86d8c35f8de904c8cae5a1bc6f07103cd15aa5cfe50b84a923a2a2dbb7768
---
# Under `i`, a repetition of a character reads a different character as a run of characters

## Current Onigmo/Ruby behavior

Under `i`, a repetition of a character is expanded into a run of characters up to its lower bound (two for `{2}` and `{2,}`), which reads a different character by case folding.
`+` and repetitions of a capturing group do not read it.

```ruby
/s{2}/i =~ "ß"      # => 0
/(?:s){2}/i =~ "ß"  # => 0
/s{2,}/i =~ "ß"     # => 0
/s+/i =~ "ß"        # => nil
/(s){2}/i =~ "ß"    # => nil
```

## Naraku's behavior

A quantifier breaks a run of characters.
`s{2}` reads `s` twice and does not read `ß` ([Case-insensitive matching](../case-folding.md#runs-of-characters), test case `fold_literal_runs`).

## Rationale

Each iteration of a repetition ends at a character boundary of the string.
`ß` is one character, so it cannot be read as `s` twice.
That `s{2}` reads `ß` and `s+` does not is due to the implementation, which expands repetitions.

TruffleRuby 40.1.0, like Naraku, does not read `ß` with `s{2}`, `(?:s){2}` or `s{2,}`.
