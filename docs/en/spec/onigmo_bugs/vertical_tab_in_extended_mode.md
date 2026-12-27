---
translation: ../../../ja/spec/onigmo_bugs/vertical_tab_in_extended_mode.md
translation_sha256: 7b44a480975e73a04b93692bb51763354bf97e983ef1866ede874e7f7ef585cd
---
# Under the `x` flag, the vertical tab is not ignored

## Current Onigmo/Ruby behavior

The whitespace ignored under the `x` flag is space (0x20), `\t`, `\n`, `\f` and `\r`.
The vertical tab (0x0B) is not ignored, and is read as a character.

```ruby
Regexp.new("a\tb", Regexp::EXTENDED).match?("ab")     # => true
Regexp.new("a\vb", Regexp::EXTENDED).match?("ab")     # => false
Regexp.new("a\vb", Regexp::EXTENDED).match?("a\vb")   # => true
```

In the other places of Ruby, the vertical tab is whitespace.
`\s` and `[[:space:]]` match the vertical tab, and `\u{...}` of a regexp can be separated by vertical tabs.
`String#split`, `String#strip`, `Integer()`, `%w(...)` and the lexer of Ruby code also treat the vertical tab as whitespace.

The cause is that the list of the characters that `fetch_token` of Onigmo's `regparse.c` ignores does not have the vertical tab.
The list of `regex.c` of Ruby 1.8 did not have it either.

## Naraku's behavior

Under the `x` flag, the vertical tab is ignored as the other whitespace is ([Flags and switches](../flags-and-switches.md#whitespace-and-comments), test case `flag_extended`).

`\v` written as an escape matches the vertical tab under the `x` flag too.
`Regexp.escape` turns the vertical tab into `\v`, so its result matches the vertical tab also when it is embedded in a pattern with the `x` flag.

## Rationale

The `x` flag is the flag that ignores the whitespace in the pattern.
Of the characters that `\s` takes as whitespace, there is no reason not to ignore only the vertical tab.
Perl, PCRE2, Python, Java and .NET also ignore the vertical tab in the same feature.
