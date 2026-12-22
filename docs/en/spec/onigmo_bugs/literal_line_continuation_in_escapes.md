---
translation: ../../../ja/spec/onigmo_bugs/literal_line_continuation_in_escapes.md
translation_sha256: 47cd5890f4cc6f5f244689f79402530c4d230c7fca043b8eb6390bc546346841
---
# In a regexp literal, a line continuation in the middle of an escape is not removed

## Current Onigmo/Ruby behavior

A regexp literal of Ruby removes the line continuations (`\` and a newline) from the pattern.
However, a line continuation right after `\C-` and `\c` is not removed.
The `\` and the newline are read as the escape of a newline character, and become its control character (0x0A).
parse.y passes a line continuation in `\u{...}` to Onigmo without removing it either, and Onigmo makes it an error.
Prism removes a line continuation in `\u{...}`.

```ruby
/\C-\
a/ =~ "\na"                    # => 0 (0x0A and a)
/\c\
a/ =~ "\x01"                   # => nil
/\u{30\
42}/ =~ "あ"                   # => SyntaxError (parse.y, invalid Unicode list), 0 (Prism)
Regexp.new("\\C-\\\na")        # => RegexpError (unexpected escape sequence)
```

This is the behavior not of Onigmo but of the Ruby parser.
In a pattern passed to `Regexp.new`, no line continuation is removed anywhere ([`escapes_differ_by_path`](./escapes_differ_by_path.md)).

## Naraku's behavior

Line continuations are removed wherever they are in the pattern, including in the middle of an escape ([Characters](../characters.md#line-continuation), test case `esc_line_continuation_in_escapes`).
`\C-`, a line continuation and `a` are `\C-a` (0x01).

## Rationale

A line continuation is for writing a pattern on several lines, and does not change the meaning of the pattern.
A line continuation becoming a character only in the middle of an escape is a bug that no one wants.
A line continuation in `\u{...}` gives different results with parse.y and Prism.
