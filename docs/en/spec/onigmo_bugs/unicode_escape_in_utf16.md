---
translation: ../../../ja/spec/onigmo_bugs/unicode_escape_in_utf16.md
translation_sha256: 13d961a5fe27565df7ed13c58496326b81c2a0795b4d07f67c8b11be9316dc5b
---
# `\uHHHH` in a UTF-16LE pattern does not match its character

## Current Onigmo/Ruby behavior

`\u3042` written in a UTF-16LE pattern does not match `あ` in a UTF-16LE string.
The cause has not been checked.

```ruby
Regexp.new('\u3042'.encode("UTF-16LE")) =~ "あ".encode("UTF-16LE")   # => nil
Regexp.new('\x42\x30'.encode("UTF-16LE")) =~ "あ".encode("UTF-16LE") # => 0
```

## Naraku's behavior

`\uHHHH` stands for the character of that code point in any Unicode encoding ([Encodings](../encoding.md#unicode-escapes), test case `enc_unicode_escapes`).

## Rationale

`\uHHHH` is a syntax that writes a character by its code point, so it should stand for the same character regardless of the pattern encoding.
