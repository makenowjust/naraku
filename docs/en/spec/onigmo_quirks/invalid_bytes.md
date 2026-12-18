---
translation: ../../../ja/spec/onigmo_quirks/invalid_bytes.md
translation_sha256: dcf61cf1e7706bc4a29b595827b15a3dd4098a470134d08fe65d55bb387d2a29
---
# Strings and patterns with invalid byte sequences

## Current Onigmo/Ruby behavior

Before a matching, Ruby checks the whole string, and raises `ArgumentError` if it has an invalid byte sequence in its encoding.
It is an error even when the sequence is in a part that the matching does not read.
`String#scan`, `String#gsub` and `StringScanner` are the same.

An invalid byte sequence in a pattern is a `RegexpError`.

```ruby
/a/ =~ "a\xFF"          # => ArgumentError (invalid byte sequence in UTF-8)
"a\xFFa".scan(/a/)      # => ArgumentError (invalid byte sequence in UTF-8)
Regexp.new("a\xE3")     # => RegexpError (invalid multibyte character)
```

## Naraku's behavior

The matching result on a string with an invalid byte sequence, and the result of a pattern with an invalid byte sequence, are undefined ([Rules of matching](../matching.md#characters-and-positions), [Characters](../characters.md#literals)).
The reference implementation makes it error `INVALID_BYTE_SEQUENCE` where the matching reads an invalid byte sequence of the string.
When the sequence is in a part that the matching does not read, the reference implementation does not make it an error.
The reference implementation makes an invalid byte sequence of the pattern error `INVALID_BYTE_SEQUENCE_IN_PATTERN` in the parse, wherever it is.

## Rationale

An invalid byte sequence is not a run of characters, so the meaning of matching, which is defined on characters, cannot be given to it.
