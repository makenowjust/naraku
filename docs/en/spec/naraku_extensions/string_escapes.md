---
translation: ../../../ja/spec/naraku_extensions/string_escapes.md
translation_sha256: 07859707c87d8228b72ee8e2fbb99ee67b9810a6950177187707f621cb185eac
---
# The switch `(*string_escapes)` for escapes that write strings

## Current Onigmo/Ruby behavior

`\u{61 62}` is the same as `\u{61}\u{62}`, two characters written in a row.
A quantifier attaches only to the last character, and in a character class each character is one item.
`re.c` rewrites `\u{...}` before it passes the pattern to Onigmo.
ASCII characters become byte escapes such as `\x61\x62`, and non-ASCII characters become their byte sequences.
Therefore, Onigmo does not see a `\u{...}` that writes multiple characters as one escape.

On the other hand, in the string literals of Ruby, `"\u{61 62}"` is the string `ab`.

There is no way to write a string in a character class.
`\q` is an unknown escape, and matches `q`.
`(*` is an error ([`switches`](./switches.md)).

```ruby
Regexp.new('\A\u{61 62}+\z') =~ "abb"      # => 0
Regexp.new('\A\u{61 62}+\z') =~ "abab"     # => nil
Regexp.new('[\u{61 62}-z]') =~ "c"         # => 0
Regexp.new('[\q{ab}]+').match("q{ab}")     # => #<MatchData "q{ab}">
"\u{61 62}"                                # => "ab"
Regexp.new('(*string_escapes)\u{61 62}')   # => RegexpError (target of repeat operator is not specified)
```

## Naraku's behavior

Under `(*string_escapes)`, an escape that writes multiple characters stands for a string ([Characters](../characters.md#unicode-escapes), [Character classes](../classes.md#string-items-string_escapes), test cases `string_escapes_unicode`, `string_escapes_named_sequences`, `string_escapes_class`, `string_escapes_disjunction`, `string_escapes_unknown_q`, `string_escapes_operators`, `string_escapes_errors`, `string_escapes_fold_runs` and `string_escapes_fold_class`).

- `\u{...}` and `\x{...}` that write multiple characters are strings.
  Outside a character class, a quantifier attaches to the whole string (`\u{61 62}+` is `(?:ab)+`).
  Inside a character class, it is one string item.
- Named character sequences (`\N{...}` under `(*character_names)`) are also strings.
  `(*class_sets)` is not needed.
- `\q{...|...}` in a character class is a string disjunction.
- Without `(*class_sets)`, a character class containing strings tries one character first, and then the strings from the shorter ones.
  Under `(*class_sets)`, it tries the strings from the longer ones.
- Properties of strings (such as `\p{RGI_Emoji}`) need both `(*string_escapes)` and `(*class_sets)`.

Without the switch, `\u{61 62}` is the same as `\u{61}\u{62}`, as in the current Ruby (test case `esc_unicode`).
`\q` is an unknown escape.
`\q` outside a character class is an unknown escape even under the switch.
Named character sequences and properties of strings written without the switch are error `STRING_ESCAPES_REQUIRED`.

## Rationale

In the string literals of Ruby, `"\u{61 62}"` is the string `ab`.
That the same syntax splits into two characters in a pattern is the result of `re.c` rewriting the escape before Onigmo, not a chosen meaning.
When it is read as a string, a quantifier attaches to the whole, and strings can be written in character classes.

Still, there may be patterns and tests that depend on the current meaning.
Even if it seems unused, changing it by default changes the meaning of patterns that work now.
In fact, the tables of stringprep of net-imap use this syntax to put characters in a row in a character class, as in `[\u{00ad 034f 1806 2060 feff}\u{180b}-\u{180d}]`.
They also use it in negated character classes (`[^\u{05be 05c0 ...}]`).
Therefore, the default meaning is not changed, and a switch chooses whether it is read as a string.

A named character sequence is also one string written in the pattern, like a `\u{...}` that writes multiple characters.
Therefore, it is made usable under `(*string_escapes)`, not under `(*class_sets)`.

Properties of strings also need `(*class_sets)`.
This is because, without `(*class_sets)`, one character is tried first, so a property of strings matches only the first character of an emoji sequence.

`\q{...}` is the same syntax as the `v` flag of JavaScript.
