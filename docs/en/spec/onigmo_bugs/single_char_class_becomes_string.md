---
translation: ../../../ja/spec/onigmo_bugs/single_char_class_becomes_string.md
translation_sha256: 25da357bec71bcd6074c5742d8dd21a76d9509049c43ff8df9e068f9855c60df
---
# Under `i`, a class of only one character becomes a run of characters

## Current Onigmo/Ruby behavior

Under `i`, a character class of only one character is replaced with the character itself, forms a run with the neighboring characters and reads a different character by case folding.
A class whose set operations result in one character is also replaced, so the restriction of items defined as ASCII (no widening between ASCII characters and non-ASCII characters) is lost.

```ruby
/[s]s/i =~ "ß"               # => 0
/[k&&\w]/i =~ "\u{212A}"     # => 0
/[kl&&\w]/i =~ "\u{212A}"    # => nil (a class of two characters stays a class)
```

## Naraku's behavior

A class of only one character also stays a class, and reads one character ([Case-insensitive matching](../case-folding.md#default), test case `fold_class_default`).
`[s]s` does not read `ß`, and `[k&&\w]` does not read U+212A.

## Rationale

A character class is a construct that reads one character of the string (under `i`, when the case folding of a character of the set is several characters, that string).
The meaning changing as a result of the replacement with a character by an optimization is a bug.

TruffleRuby 40.1.0, like Naraku, does not read `ß` with `[s]s`.
