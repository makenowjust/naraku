---
translation: ../../../ja/spec/naraku_extensions/character_names.md
translation_sha256: c11e3b99b35939b8d6dc7b6cfb2463912c543e1e63b06e92cc1e1f96e3eadbd9
---
# `\N{name}` that writes a character by its character name

## Current Onigmo/Ruby behavior

`\N` is an unknown escape, and matches `N`.
`\N{LATIN SMALL LETTER A}` matches the run of characters `N{LATIN SMALL LETTER A}`.

```ruby
Regexp.new('\N{LATIN SMALL LETTER A}') =~ "a"                        # => nil
Regexp.new('\N{LATIN SMALL LETTER A}') =~ "N{LATIN SMALL LETTER A}"  # => 0
```

## Naraku's behavior

Under `(*character_names)`, `\N{name}` stands for a character by its Unicode character name ([Characters](../characters.md#character-names), test cases `esc_char_name` and `enc_char_names`).

- Names are compared by the rule UAX44-LM2 of UAX #44.
- Several characters are written as `\N{...}` in a row.
- Named character sequences can be used only under `(*string_escapes)` ([`string_escapes`](./string_escapes.md)).
- `\N` not followed by `{` is an unknown escape, as now.

Without the switch, `\N` is an unknown escape, as in the current Ruby, and `{...}` is a run of characters after it (test case `esc_char_name_without_switch`).

## Rationale

With names, one can write patterns that are easier to read than with code points.
`\N{name}` is the same syntax as Perl, Python and Java.

There were no patterns that use alphanumeric unknown escapes in the surveyed corpus (the regexp literals of the standard library and 206 gems).
Still, making `\N{...}` character names by default changes the meaning of patterns that work in the current Ruby.
Therefore, by default, it is read as the current Ruby reads it, and a switch chooses whether it is read as a character name.

A hexadecimal code point cannot be written in `\N{...}`.
This is because there are character names made only of hexadecimal digits, such as `BED`, `FF` and `DC1`.
A code point is written with `\u{...}`, and a code in the encoding with `\x{...}` ([`code_escapes`](./code_escapes.md)).
