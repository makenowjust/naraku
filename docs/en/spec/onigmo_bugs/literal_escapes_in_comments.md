---
translation: ../../../ja/spec/onigmo_bugs/literal_escapes_in_comments.md
translation_sha256: a2d4c98704f36eba88ff95cbcd055a9c7009203ff9d2044f823c21ca4b537b46
---
# In a regexp literal, the escapes in a comment are also interpreted

## Current Onigmo/Ruby behavior

For a regexp literal of Ruby, the Ruby parser preprocesses the escapes before passing it to Onigmo.
The parser does not tell the comments of the pattern (`(?#...)`, and from `#` to the end of the line under the `x` flag) apart, so it also interprets the escapes in a comment.
Therefore, an invalid escape in a comment is a `SyntaxError`, and the result of replacing an escape can also change the end of the comment.

```ruby
/a(?#\x)b/                       # => SyntaxError (parse.y, invalid hex escape), SyntaxError (Prism, invalid hex escape sequence)
/a(?#\c)b/                       # => SyntaxError (end pattern in group: /a(?#\x09b/)
/a(?#\u{110000})b/ =~ "ab"       # => 0 (parse.y), SyntaxError (Prism, invalid Unicode escape sequence)
/a # \c
b/x.match("ab")[0]               # => "a"
Regexp.new('a(?#\x)b') =~ "ab"   # => 0
```

The `\c)` of `(?#\c)` is read as the control character of `)` (0x09) and replaced with `\x09`, and the `)` that closes the comment is gone.
`\c` and a newline in a comment under the `x` flag are read as the control character of a newline (0x0A) and replaced with `\x0A`, and the newline that ends the comment is gone.
parse.y passes the contents of `\u{...}` to Onigmo without interpreting them, but Prism interprets them and makes a code point outside the range of Unicode an error.
In a pattern passed to `Regexp.new`, Onigmo does not interpret the escapes in a comment.

## Naraku's behavior

In a comment, a `\` is skipped together with the next character, and is not interpreted as an escape ([Flags and switches](../flags-and-switches.md#whitespace-and-comments), test case `flag_comment_escapes`).
The result is the same on either path, a regexp literal or `Regexp.new`.

## Rationale

A comment is for writing an explanation without changing the meaning of the pattern.
The contents of a comment making the pattern an error, or changing the end of the comment, is a bug that no one wants.
In a pattern passed to `Regexp.new`, the current Ruby does not interpret the escapes in a comment either.
