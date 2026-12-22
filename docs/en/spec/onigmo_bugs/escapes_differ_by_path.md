---
translation: ../../../ja/spec/onigmo_bugs/escapes_differ_by_path.md
translation_sha256: 6fa8b52bca891dbf7b112c45cd429665a1283f3eefe1332f788d16392310bcb9
---
# Escapes mean different things in a regexp literal and in `Regexp.new`

## Current Onigmo/Ruby behavior

For a regexp literal of Ruby, the Ruby parser preprocesses some of the escapes before passing it to Onigmo.
A string passed to `Regexp.new` is preprocessed by Ruby's `re.c`, and Onigmo reads the rest.
The two paths interpret the same escape separately, so the results sometimes differ.

```ruby
/\c?/ =~ "\x7F"                          # => 0 (0x7F)
Regexp.new('\c?') =~ "\x7F"              # => nil (0x1F)
/\xE3\C-\x81\M-\C-B/ =~ "あ"              # => 0
Regexp.new('\xE3\C-\x81\M-\C-B')         # => RegexpError (invalid multibyte escape)
/a\
b/ =~ "ab"                               # => 0 (removes the line continuation)
Regexp.new("a\\\nb") =~ "ab"             # => nil (reads it as a newline character)
```

## Naraku's behavior

Only the parser of Naraku interprets escapes, in one place.
The result is the same on either path, and in the examples above it is the same as for a regexp literal of Ruby ([Characters](../characters.md#byte-escapes), test cases `esc_bytes` and `esc_byte_sequences`).
Line continuations (`\` and a newline) are also removed on either path ([Characters](../characters.md#line-continuation), test case `esc_line_continuation`).
The bugs only of regexp literals are described in [`literal_escapes_in_comments`](./literal_escapes_in_comments.md) and [`literal_line_continuation_in_escapes`](./literal_line_continuation_in_escapes.md).

## Rationale

The meaning of the same pattern changing with the path that it takes is a bug that no one wants.
To agree with string literals, the interpretation follows that of the literal.

In TruffleRuby 40.1.0, `Regexp.new('\c?')` also matches 0x7F, like Naraku.
The examples of `\C-` and `\M-` give the same results as the current Ruby.
