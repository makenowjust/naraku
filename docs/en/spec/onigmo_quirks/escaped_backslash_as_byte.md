---
translation: ../../../ja/spec/onigmo_quirks/escaped_backslash_as_byte.md
translation_sha256: f887600985f628c919767c5d39fc2cfebfc33f8ce56211bd57792ccc560b3297
---
# `\\` in a series of byte escapes becomes a byte

## Current Onigmo/Ruby behavior

Ruby reads `\\` in the middle of a series of byte escapes as the byte 0x5C.
The escapes of control characters (`\n` and so on) do not join the series, and are an error.

```ruby
sjis = Encoding::Windows_31J
Regexp.new('\x95\\\\'.encode(sjis)) =~ "表".encode(sjis)   # => 0 (0x95 0x5C)
Regexp.new('\x95\n'.encode(sjis))                          # => RegexpError (invalid multibyte escape)
```

## Naraku's behavior

The byte escapes are only `\x`, octal, `\c`, `\C-` and `\M-`.
`\\` stands for the character `\`, so a series of byte escapes ends at `\\`.
Therefore, `\x95\\` is error `INCOMPLETE_ESCAPED_BYTE_SEQUENCE` ([Characters](../characters.md#byte-escapes), test case `esc_byte_sequences`).
A second byte of 0x5C is written as `\x95\x5C`.

## Rationale

This is because limiting the byte escapes to the defined forms makes the rules simple.
If `\\` is also read as a byte, that rule has to be kept apart from the rule that reads `\\` as a character in encodings that are not ASCII-compatible, such as UTF-16.
