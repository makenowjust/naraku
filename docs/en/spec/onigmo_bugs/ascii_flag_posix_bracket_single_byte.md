---
translation: ../../../ja/spec/onigmo_bugs/ascii_flag_posix_bracket_single_byte.md
translation_sha256: c34206ee801c9cfac62028dd75ee23c2a98ebb467fdbbc356e24ad935e746105
---
# In single-byte encodings, `\s` and some POSIX brackets under `(?a)` are not limited to ASCII

## Current Onigmo/Ruby behavior

`(?a)` limits the POSIX brackets to ASCII characters.
The character type `\s` is only the ASCII characters by default and under the flag `a`.
In UTF-8, it works so.

In single-byte encodings (checked with ISO-8859-1, ISO-8859-2, ISO-8859-15, Windows-1252, Windows-1251 and KOI8-R), `alpha`, `alnum`, `upper`, `lower`, `punct`, `space`, `blank` and `cntrl` match non-ASCII characters even under `(?a)`.
`graph`, `print` and `word` are limited correctly.
(`digit` and `xdigit` have no such characters outside ASCII, so no difference shows.)

```ruby
e = Encoding::ISO_8859_1
Regexp.new("(?a)[[:alpha:]]".encode(e)) =~ "É".encode(e)   # => 0 (not limited to ASCII)
Regexp.new("(?a)[[:graph:]]".encode(e)) =~ "É".encode(e)   # => nil
Regexp.new("(?a)\\w".encode(e)) =~ "É".encode(e)           # => nil
```

So under the same `(?a)`, `[[:graph:]]` is limited to ASCII characters, and `[[:alpha:]]` is not.

In all the ASCII-compatible single-byte encodings (27 of them), `\s` and `[\s]` also match the byte 0xA0 (0x9A in KOI8-R and KOI8-U), a non-ASCII whitespace, both by default and under the flag `a`.
`\S` does not match this byte.
This is the only byte outside ASCII for which this happens.
In UTF-8, `\s` does not match U+00A0.

```ruby
e = Encoding::ISO_8859_1
s = "\u00A0".encode(e)
Regexp.new("\\s".encode(e)) =~ s     # => 0 (not limited to ASCII)
Regexp.new("[\\s]".encode(e)) =~ s   # => 0
Regexp.new("\\S".encode(e)) =~ s     # => nil
Regexp.new("\\s") =~ "\u00A0"        # => nil (UTF-8)
```

The cause is in the code of Onigmo that makes the brackets of single-byte encodings.
This code uses the bound that limits them to ASCII only in the branches of `graph`, `print` and `word`.
Onigmo makes `\s` outside a character class with the same code as `(?a)[[:space:]]`, with the request to limit it to ASCII.
So `\s`, like `(?a)[[:space:]]`, is not limited to ASCII.

## Naraku's behavior

In single-byte encodings too, `(?a)` limits all the POSIX brackets to ASCII characters ([Encodings](../encoding.md#character-classes), test case `enc_ascii_posix_brackets`).
By default and under the flag `a`, `\s` and `[\s]` contain only ASCII characters in every encoding, and `\S` matches 0xA0 ([Character classes](../classes.md#character-types), [Encodings](../encoding.md#character-classes), test case `enc_ascii_space`).
`[[:space:]]` and `(?u)\s` match 0xA0.

## Rationale

`(?a)` has one meaning, whatever the kind of the bracket or the encoding.
That `\s` is only the ASCII characters by default does not depend on the encoding either.
That only some brackets and `\s` are not limited to ASCII is probably not a rule that someone chose but an omission of the implementation.
