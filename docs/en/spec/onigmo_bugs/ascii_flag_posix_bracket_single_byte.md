---
translation: ../../../ja/spec/onigmo_bugs/ascii_flag_posix_bracket_single_byte.md
translation_sha256: b3a330285b9011f4bd22c16798952162df2898599721e75183f1bcbb76fa3408
---
# In single-byte encodings, `(?a)` does not limit some POSIX brackets to ASCII

## Current Onigmo/Ruby behavior

`(?a)` limits the POSIX brackets to ASCII characters.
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

So the same `(?a)` limits `[[:graph:]]` but does not limit `[[:alpha:]]`.

## Naraku's behavior

In single-byte encodings too, `(?a)` limits all the POSIX brackets to ASCII characters ([Encodings](../encoding.md#character-classes), test case `enc_ascii_posix_brackets`).

## Rationale

`(?a)` has one meaning, whatever the kind of the bracket or the encoding.
That it does not limit only some brackets is probably not a rule that someone chose but an omission of the implementation.
In Onigmo, the code that makes the brackets of single-byte encodings uses the bound that limits them to ASCII only in the branches of `graph`, `print` and `word`.
