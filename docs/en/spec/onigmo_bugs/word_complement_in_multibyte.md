---
translation: ../../../ja/spec/onigmo_bugs/word_complement_in_multibyte.md
translation_sha256: 00273573b54a1be1d684753cab7927de98f03c5597437e4faded5b2dc98dcf10
---
# In EUC-KR, GBK and Big5, `[\W]` and `[^\W]` disagree with `\w`

## Current Onigmo/Ruby behavior

A character that `\w` matches should also match `[^\W]`, the negation of `\W`, and should not match `[\W]`.
For the two-byte characters of EUC-KR, GBK and Big5, these disagree under `(?u)`.
`[^\W]` does not match the characters that `(?u)\w` matches, and `[\W]` matches them.
EUC-JP and Windows-31J work correctly.

```ruby
s = "한".encode("EUC-KR")
Regexp.new("(?u)\\w".encode("EUC-KR")) =~ s         # => 0
Regexp.new("(?u)[\\w]".encode("EUC-KR")) =~ s       # => 0
Regexp.new("(?u)[^\\W]".encode("EUC-KR")) =~ s      # => nil
Regexp.new("(?u)[^\\W\\d]".encode("EUC-KR")) =~ s   # => nil
Regexp.new("(?u)[\\W]".encode("EUC-KR")) =~ s       # => 0
```

The cause is in how Onigmo makes `\W`.
Onigmo checks the 256 bytes and puts the bytes that are not word characters into `\W`.
The `code_to_mbclen` of EUC-KR, GBK and Big5 returns 1 for every value up to `0xFF`, so the first bytes of the two-byte characters also go in as bytes that are not word characters.
The `code_to_mbclen` of EUC-JP returns an error for `0x80` to `0xFF`, so they do not go in.
A character class that has only one-byte characters also matches a two-byte character by its first byte.
So `[\W]` matches these characters, and its complement `[^\W]` does not.

## Naraku's behavior

A character that `\w` matches also matches `[^\W]` and does not match `[\W]` ([Encodings](../encoding.md#character-classes), test case `enc_word_complement`).

## Rationale

That `\w` and the complement of its complement give different answers is behavior that no one wants.
Whether a character is a word character should have one answer, whatever the syntax.
