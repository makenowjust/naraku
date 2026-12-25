---
translation: ../../../ja/spec/onigmo_bugs/latin1_numbers_as_word.md
translation_sha256: 2cb76b9bdfa764aa9f9af8faaa5b65ffc064e7132ed7799f5b727e8feb26eff4
---
# In UTF-8, `\b`, `\B` and `(?u)\w` take `²`, `³`, `¹`, `¼`, `½` and `¾` as word characters

## Current Onigmo/Ruby behavior

In UTF-8, `²` (U+00B2), `³` (U+00B3), `¹` (U+00B9), `¼` (U+00BC), `½` (U+00BD) and `¾` (U+00BE) do not match `[[:word:]]` and `\p{Word}`.
They are characters of the general category `No`, and are neither letters nor decimal digits.
But `(?u)\w` outside a character class matches these characters, and `(?u)\W` does not.
`(?u)[\w]` inside a character class does not match them, and `(?u)[\W]` does.
`\b` and `\B` also take these characters as word characters.

```ruby
Regexp.new("(?u)\\w") =~ "²"      # => 0
Regexp.new("(?u)[\\w]") =~ "²"    # => nil
Regexp.new("(?u)\\W") =~ "²"      # => nil
Regexp.new("(?u)[\\W]") =~ "²"    # => 0
Regexp.new("[[:word:]]") =~ "²"   # => nil
Regexp.new("\\p{Word}") =~ "²"    # => nil
Regexp.new("x\\b") =~ "x²"        # => nil (takes ² as a word character)
```

Of all the code points, these six characters are the only ones for which `(?u)\w` and `[[:word:]]` give different answers.
`µ` (U+00B5) and `º` (U+00BA) are letters, so they are word characters in both.

The cause is that Onigmo answers the same question with different data, depending on the code.
`\w` outside a character class, `\b` and `\B` look up the handwritten table `EncUNICODE_ISO_8859_1_CtypeTable` of `enc/unicode.c` for the code points below 256.
In this table, the six characters have only the bit of word characters set.
`\w` inside a character class, `[[:word:]]` and `\p{Word}` use the ranges made from the Unicode data.

## Naraku's behavior

In UTF-8, the six characters are not word characters in any of `\w`, `[\w]`, `[[:word:]]`, `\p{Word}`, `\b` and `\B` ([Character classes](../classes.md#posix-brackets), [Assertions](../assertions.md#word-boundaries), test cases `char_type_ascii` and `word_boundary`).
The word characters are the set `word`, and the six characters are not in this set.

That the default `\b` takes non-ASCII characters as word characters is the same as Onigmo ([`word_boundary_not_ascii`](../onigmo_quirks/word_boundary_not_ascii.md)).
What differs in this entry is only whether the six characters are word characters.

In ISO-8859-1 of the compat charset, 0xB2 and the others are word characters both in `[[:word:]]` and in `\b`, as in the current Ruby.

## Rationale

Whether a character is a word character should have one answer, whatever the syntax.
That `\w` and `[\w]` give different answers is behavior that no one wants.
The six characters are symbols that stand for numbers, and are neither letters nor decimal digits, so they are not included in the word characters, as the Unicode data says.
