---
translation: ../../../ja/spec/naraku_extensions/code_escapes.md
translation_sha256: d9b4b082dc745447792d99c37e534adce2a14e42b7bf08f3556d0d6f3c2540ca
---
# `\x{H...}` that writes a character by its character code in the encoding

## Current Onigmo/Ruby behavior

In a pattern of an ASCII-compatible encoding, `\x{...}` is an error.
Onigmo can read `\x{...}`, but the preprocessing of `re.c` makes it an error before that.
In a pattern of an encoding that is not ASCII-compatible (such as UTF-16), there is no preprocessing, so Onigmo reads it.

On the other hand, `inspect` of Ruby outputs in this form the characters that cannot be displayed in regular expressions and strings.
The form that it outputs cannot be parsed.

```ruby
Regexp.new('\x{41}')                                       # => RegexpError (invalid hex escape)
Regexp.new("\\x{3042}".encode("UTF-16LE")) =~ "あ".encode("UTF-16LE")  # => 0
Regexp.new("\x93\xA1".force_encoding("Windows-31J"))       # => /\x{93A1}/
Regexp.new('\x{93A1}'.encode("Windows-31J"))               # => RegexpError (invalid hex escape)
```

## Naraku's behavior

`\x{H...}` stands for a character by its character code in the pattern encoding, in any encoding ([Characters](../characters.md#character-codes), test cases `esc_code` and `enc_code_escapes`).

- It is the code point in Unicode encodings, the value of the bytes of the character read as one number in Shift_JIS and EUC-JP, and the value of the byte in ASCII-8BIT.
- Multiple characters can be written, separated by whitespace, as with `\u{...}`.
- It can also be written at an end of a range of a character class.

## Rationale

A character of a non-Unicode encoding can be written as one value, without putting byte escapes in a row.
The form that `inspect` outputs can be parsed as it is.
In ASCII-compatible encodings, `\x{...}` is a syntax that is an error now, so no pattern that works now changes.
