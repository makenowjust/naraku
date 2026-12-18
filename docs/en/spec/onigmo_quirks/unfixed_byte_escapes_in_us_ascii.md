---
translation: ../../../ja/spec/onigmo_quirks/unfixed_byte_escapes_in_us_ascii.md
translation_sha256: 8200fb46c1e2441d03d02a6b44c320f0ceba5de89c40fe29bc687bfeb1e0b325
---
# Non-ASCII byte escapes of a US-ASCII pattern do not fix the encoding, depending on the path

## Current Onigmo/Ruby behavior

A regexp literal `/\x80/` in a US-ASCII source is fixed to ASCII-8BIT.
On the other hand, when a US-ASCII string is passed to `Regexp.new`, the pattern stays US-ASCII and its encoding is not fixed, even when it has a byte escape of 0x80 or more, such as `\x80`.
The byte escapes are read as bytes of the encoding of the string that is matched.

```ruby
r = Regexp.new('\xE3\x81\x82'.force_encoding('US-ASCII'))
r.encoding          # => US-ASCII
r.fixed_encoding?   # => false
r =~ "あ"           # => 0 (あ of a UTF-8 string)
```

Also in a literal, a byte escape that comes in by the string of an interpolation gives different results with the syntax of the regular expression and with the parser of Ruby (Prism and parse.y).

```ruby
# -*- encoding: US-ASCII -*-
/a#{%q"\x80"}/.encoding   # => ASCII-8BIT
/#{%q"\x80"}/.encoding    # => US-ASCII
/#{%q"\x80"}a/.encoding   # => US-ASCII (Prism), ASCII-8BIT (parse.y)
```

`re.c` only checks the byte escapes of a US-ASCII pattern, and does not fix the encoding.
A literal in a US-ASCII source is fixed because the parser relabels the string parts of the regular expression as ASCII-8BIT.
The strings of interpolations are sometimes not relabeled, and the range that is relabeled also differs between parse.y and Prism.

## Naraku's behavior

When a US-ASCII pattern writes a byte of 0x80 or more by a byte escape, the pattern is promoted to an ASCII-8BIT pattern, and its encoding is fixed to ASCII-8BIT ([Encodings](../encoding.md#promotion-to-ascii-8bit), test case `byte_escape_promotes_to_ascii_8bit`).
This is the same for a literal, for what comes in by an interpolation and for a US-ASCII string passed to `Regexp.new`.

## Rationale

This is to avoid the same pattern having a different encoding by the path that makes the pattern.
US-ASCII has no bytes of 0x80 or more, so a pattern that writes one is seen as an ASCII-8BIT pattern, which reads the bytes as they are, and is consistent with the literal `/\x80/`.
A `Regexp.new` pattern that matched characters of the string encoding in the current Ruby (such as `\xE3\x81\x82`, which matches `あ` of a UTF-8 string) becomes error `INCOMPATIBLE_ENCODING`.
