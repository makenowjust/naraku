---
translation: ../../ja/spec/encoding.md
translation_sha256: cf681f7989c6b646f3cfe0079f7afca994ed339805cda980126635a2ee1beba2
---
# Encodings

This file describes the attributes of encodings, the encodings that a pattern and a string each have, the encoding in which a pattern matches a string, the charset that decides the attributes of characters and the rules that change with the encoding.

## Attributes of encodings

- ASCII-compatible: an encoding that represents ASCII characters with the same one byte (0x00 to 0x7F) as ASCII.
  UTF-8, EUC-JP, Windows-31J, ISO-8859-1, US-ASCII, ASCII-8BIT and so on are ASCII-compatible.
  UTF-16LE, UTF-32LE and so on are not ASCII-compatible.
- Unicode encoding: UTF-8, UTF-16, UTF-32 and so on.
  The charset that decides the attributes of characters differs between the Unicode encodings and the other encodings ([Charset](#charset)).

The encodings that can be used are in the [List of encodings](./encoding_list.md).

## Pattern encoding

A pattern has an encoding, and whether the encoding is fixed.

With `Regexp.new`, the encoding is the encoding of the string of the pattern, and is not fixed.
The arguments of `Regexp.new` change it as follows.

- `Regexp::FIXEDENCODING`: fixes the encoding.
- `Regexp::NOENCODING`: makes the encoding ASCII-8BIT.
  It does not fix it.

With a regexp literal, the encoding is the source encoding, and is not fixed.
The flags change it as follows.

- `u`, `e`, `s`: fix the encoding to UTF-8, EUC-JP and Windows-31J respectively (`Regexp::FIXEDENCODING` is set).
- `n`: the same as `Regexp::NOENCODING`.

### Automatic fixing of the encoding

Even if it is not fixed by an argument of `Regexp.new` or by a flag, the encoding is fixed when the pattern meets one of the following.

- The encoding is not ASCII-compatible.
- The characters that the pattern writes include a non-ASCII character.
  The characters that the pattern writes are the literals, the characters and the ends of ranges in character classes, and the characters that the escapes standing for characters (byte escapes, `\u{...}`, `\x{...}` and so on) stand for.
- `\p{...}` (including `\P{...}` and `\p{^...}`) or `\N{...}` under `(*character_names)` has a name that cannot be used in the charset of US-ASCII.
- A group name has a non-ASCII character.

What stands for a set of characters (`\w`, `[[:lower:]]`, `\X` and so on) does not fix the encoding even if it matches a non-ASCII character.
Comments (`(?#...)`, and the part from `#` to the end of the line under the `x` flag) do not write characters, so they do not fix the encoding even if they contain non-ASCII characters.
A group name does not write characters, but it goes out as a string in the pattern encoding (`Regexp#names` and so on), so it fixes the encoding if it has a non-ASCII character.
`\p{...}` also does not fix the encoding if its name can be used in the charset of US-ASCII (`\p{Alpha}` and so on).

This decision is made in the pattern encoding.
In a pattern whose encoding is not fixed, the names of `\p{...}` and `\N{...}`, and the sets of characters, are decided by the charset of the matching encoding.

A pattern whose encoding is not fixed matches a string in an ASCII-compatible encoding in the encoding of that string ([Matching encoding](#matching-encoding)).

Most errors of a pattern are decided by the pattern alone, in the pattern encoding.
The following errors may change with the matching encoding, so they are decided for each matching encoding.

- The complement of a set containing strings under `(*class_sets)` (`COMPLEMENT_OF_STRINGS`).
  A set closed under the `i` flag changes with the charset.
- The errors that the engine returns by the implementation settings ([Implementation settings](./flags-and-switches.md#implementation-settings)) and by the limits on the sizes of what it makes from the pattern.

If there is an error decided by the pattern alone, it is that error regardless of the matching encoding.

As in Ruby, a pattern whose encoding was fixed automatically also has `Regexp::FIXEDENCODING` (`Regexp#fixed_encoding?` is true).
A pattern whose encoding is not fixed shows US-ASCII as its encoding (`Regexp#encoding`).

> **Test case**: `encoding_not_fixed`
>
> * `/\A[[:lower:]]x/i =~ "ssx"` => MATCH `[(0, 3)]` (onigmo=NO MATCH)
> * `/\A[[:lower:]]x/i =~ "ssx"` (string_enc=Windows-31J) => NO MATCH
> * `/\p{Alpha}/ =~ "あa"` (string_enc=EUC-JP) => MATCH `[(2, 3)]` (onigmo=ERROR `"incompatible encoding regexp match (UTF-8 regexp with EUC-JP string)"`)
> * `/a(?#é)/ =~ "あa"` (string_enc=EUC-JP) => MATCH `[(2, 3)]` (onigmo=ERROR `"incompatible encoding regexp match (UTF-8 regexp with EUC-JP string)"`)
> * `/a#é/x =~ "あa"` (string_enc=EUC-JP) => MATCH `[(2, 3)]` (onigmo=ERROR `"incompatible encoding regexp match (UTF-8 regexp with EUC-JP string)"`)
> * `/(*class_sets)[^[:alpha:]]/i =~ "1"` (string_enc=Windows-31J) => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*class_sets)[^[:alpha:]]/i =~ "1"` => ERROR `COMPLEMENT_OF_STRINGS` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> In the first, the pattern matches the UTF-8 string in UTF-8, so `[[:lower:]]` reads `ss` as the lowercase string of `ß`.
> In the current Ruby, the pattern matched an ASCII-only string in US-ASCII, so the result of the match changed with the contents of the string ([`unfixed_pattern_on_ascii_string`](./onigmo_bugs/unfixed_pattern_on_ascii_string.md)).
> For the third to the fifth, in the current Ruby, `\p{...}` and comments fixed the encoding of the pattern ([`fixed_by_what_is_read`](./onigmo_quirks/fixed_by_what_is_read.md)).
> In the last two, in UTF-8, `[:alpha:]` closed under `i` contains the `ss` of `ß`, so the complement is an error.
> In Windows-31J, it contains no strings, so it is not an error.

> **Test case**: `group_names_fix_encoding`
>
> * `/(?<あ>.)/ =~ "あa"` (string_enc=EUC-JP) => ERROR `INCOMPATIBLE_ENCODING` (onigmo=ERROR `"incompatible encoding regexp match (UTF-8 regexp with EUC-JP string)"`)
> * `/(?<あ>.)/ =~ "a"` (string_enc=EUC-JP) => MATCH `[(0, 1), (0, 1)]`
> * `/(?<あ>.)/ =~ "あ"` (enc=EUC-JP) => MATCH `[(0, 2), (0, 2)]`
> * `/(?<あ>.)/ =~ "あ"` (enc=EUC-JP, string_enc=UTF-8) => ERROR `INCOMPATIBLE_ENCODING` (onigmo=ERROR `"incompatible encoding regexp match (EUC-JP regexp with UTF-8 string)"`)
> * `/(?<a>.)/ =~ "あ"` (string_enc=EUC-JP) => MATCH `[(0, 2), (0, 2)]`
>
> The `あ` of the name fixes the pattern encoding to UTF-8 or EUC-JP.
> A fixed pattern matches a string in another encoding when the string is ASCII-only.
> If the name has only ASCII characters, the encoding is not fixed.

### Promotion to UTF-8

When a pattern in a non-Unicode encoding writes a non-ASCII character with a Unicode escape (`\uHHHH`, `\u{H...}`), the pattern is promoted to a UTF-8 pattern, and its encoding is fixed to UTF-8.
This is the same as the string literal `"\u3042"` of Ruby becoming a UTF-8 string regardless of the source encoding.
For this reason, the fixed encoding sometimes differs from the encoding of the given pattern.

The pattern is promoted when it meets all of the following.

- The encoding is not fixed.
  There is no `Regexp::NOENCODING` (flag `n`) either.
- The bytes of the pattern are all ASCII.
- Byte escapes and `\x{...}` do not write non-ASCII characters.

When it is not promoted, the pattern is read in the original encoding, and a Unicode escape of a non-ASCII character is error `UNICODE_ESCAPE_IN_NON_UNICODE_ENCODING`.

> **Test case**: `unicode_escape_promotes_to_utf8`
>
> * `/\u3042/ =~ "あ"` (enc=EUC-JP, string_enc=UTF-8) => MATCH `[(0, 3)]`
> * `/\u3042/ =~ "あ"` (enc=EUC-JP) => ERROR `INCOMPATIBLE_ENCODING` (onigmo=ERROR `"incompatible encoding regexp match (UTF-8 regexp with EUC-JP string)"`)
> * `/\p{Hiragana}\u3042/ =~ "ああ"` (enc=Windows-31J, string_enc=UTF-8) => MATCH `[(0, 6)]`
> * `/\u3042/s =~ "a"` => ERROR `UNICODE_ESCAPE_IN_NON_UNICODE_ENCODING` (onigmo=ERROR `"incompatible character encoding"`)
> * `/\u3042/n =~ "a"` => ERROR `UNICODE_ESCAPE_IN_NON_UNICODE_ENCODING` (onigmo=ERROR `"incompatible character encoding"`)
> * `/あ\u3042/ =~ "a"` (enc=EUC-JP) => ERROR `UNICODE_ESCAPE_IN_NON_UNICODE_ENCODING` (onigmo=ERROR `"UTF-8 character in non UTF-8 regexp"`)
> * `/\u3042\xA4\xA2/ =~ "a"` (enc=EUC-JP) => ERROR `UNICODE_ESCAPE_IN_NON_UNICODE_ENCODING` (onigmo=ERROR `"escaped non ASCII character in UTF-8 regexp"`, onigmo/prism=ERROR `"UTF-8 mixed within EUC-JP source"`)
>
> In the first and the second, the EUC-JP pattern is promoted to UTF-8, so it matches the UTF-8 string, and cannot be matched against the EUC-JP `あ`.
> In the last two, the pattern also writes other non-ASCII characters, so it is not promoted.

### Promotion to ASCII-8BIT

When a US-ASCII pattern writes a byte of 0x80 or above with a byte escape (`\x80`, `\200`, `\M-a` and so on), the pattern is promoted to an ASCII-8BIT pattern, and its encoding is fixed to ASCII-8BIT ([Characters](./characters.md#byte-escapes)).
This is the same as the regexp literal `/\x80/` of Ruby becoming an ASCII-8BIT regular expression in a US-ASCII source.
For this reason, the fixed encoding sometimes differs from the encoding of the given pattern.

The pattern is promoted when it meets all of the following.

- The pattern encoding is US-ASCII.
- The encoding is not fixed.
- A byte escape writes a byte of 0x80 or above.

A promoted pattern is read in ASCII-8BIT as a whole.
`\x{80}`, which is error `CODE_POINT_OUT_OF_RANGE` in US-ASCII, is also the byte 0x80 in a promoted pattern.
`\x{...}` is not a byte escape, so `\x{80}` alone does not promote the pattern.
When a Unicode escape that writes a non-ASCII character is in the same pattern, the byte escape writes a non-ASCII character, so the pattern is not promoted to UTF-8 ([Promotion to UTF-8](#promotion-to-utf-8)), and the Unicode escape is error `UNICODE_ESCAPE_IN_NON_UNICODE_ENCODING` in the pattern promoted to ASCII-8BIT.

When it is not promoted, the pattern is read in US-ASCII, and a byte of 0x80 or above does not make a US-ASCII character, so it is error `INVALID_ESCAPED_BYTE_SEQUENCE`.

> **Test case**: `byte_escape_promotes_to_ascii_8bit`
>
> * `/\x80/ =~ "\x80"` (enc=US-ASCII, string_enc=ASCII-8BIT) => MATCH `[(0, 1)]`
> * `/[\200-\377]/ =~ "\xFF"` (enc=US-ASCII, string_enc=ASCII-8BIT) => MATCH `[(0, 1)]`
> * `/\M-a\C-\M-a/ =~ "\xE1\x81"` (enc=US-ASCII, string_enc=ASCII-8BIT) => MATCH `[(0, 2)]`
> * `/\x80|a/ =~ "a"` (enc=US-ASCII, string_enc=UTF-8) => MATCH `[(0, 1)]`
> * `/\xE3\x81\x82/ =~ "あ"` (enc=US-ASCII, string_enc=UTF-8) => ERROR `INCOMPATIBLE_ENCODING` (onigmo=MATCH `[(0, 3)]`, onigmo/literal=ERROR `"incompatible encoding regexp match (BINARY (ASCII-8BIT) regexp with UTF-8 string)"`)
> * `/\x{80}\x80/ =~ "\x80\x80"` (enc=US-ASCII, string_enc=ASCII-8BIT) => MATCH `[(0, 2)]` (onigmo=ERROR `"invalid hex escape"`, onigmo/prism=ERROR `"invalid hex escape sequence"`)
> * `/\u3042\x80/ =~ "a"` (enc=US-ASCII) => ERROR `UNICODE_ESCAPE_IN_NON_UNICODE_ENCODING` (onigmo=ERROR `"invalid code point value"`, onigmo/parse.y=ERROR `"escaped non ASCII character in UTF-8 regexp"`, onigmo/prism=ERROR `"UTF-8 mixed within US-ASCII source"`)
> * `/\x80\u3042/ =~ "a"` (enc=US-ASCII) => ERROR `UNICODE_ESCAPE_IN_NON_UNICODE_ENCODING` (onigmo=ERROR `"invalid code point value"`, onigmo/parse.y=ERROR `"UTF-8 character in non UTF-8 regexp"`, onigmo/prism=ERROR `"UTF-8 mixed within US-ASCII source"`)
> * `/\x80/ =~ "a"` => ERROR `INVALID_ESCAPED_BYTE_SEQUENCE` (onigmo=ERROR `"invalid multibyte escape"`)
>
> The fourth and the fifth show that a pattern fixed to ASCII-8BIT matches an ASCII-only string, and cannot be matched against the UTF-8 `あ`.
> In the current Ruby, a US-ASCII pattern passed to `Regexp.new` stayed US-ASCII without being fixed, and byte escapes were read in the string encoding ([`unfixed_byte_escapes_in_us_ascii`](./onigmo_quirks/unfixed_byte_escapes_in_us_ascii.md)).
> The `\x{...}` of the sixth is an extension of Naraku ([`code_escapes`](./naraku_extensions/code_escapes.md)).
> In the last, a UTF-8 pattern is not promoted, and `\x80` does not make a UTF-8 character, so it is an error.

## String encoding

A string has a byte sequence and its encoding.

A string in an ASCII-compatible encoding all of whose bytes are smaller than 0x80 is called an ASCII-only string.
An ASCII-only string is the same run of characters in whichever ASCII-compatible encoding it is read.

## Matching encoding

A pattern matches a string in the following encoding.

- If the string encoding is the same as the pattern encoding, that encoding.
- If the pattern encoding is not fixed and the string encoding is ASCII-compatible, the string encoding.
- If the pattern encoding is fixed, the encodings of the pattern and the string are both ASCII-compatible, and the string is ASCII-only, the pattern encoding.
- Otherwise, it is an error (`Encoding::CompatibilityError` of Ruby).

> **Test case**: `encoding_fixed`
>
> * `/é/ =~ "abc"` (string_enc=EUC-JP) => NO MATCH
> * `/é/ =~ "é"` (string_enc=EUC-JP) => ERROR `INCOMPATIBLE_ENCODING` (onigmo=ERROR `"incompatible encoding regexp match (UTF-8 regexp with EUC-JP string)"`)
> * `/\p{Lu}/ =~ "A"` (string_enc=EUC-JP) => MATCH `[(0, 1)]`
> * `/[[:alpha:]]/u =~ "a"` (string_enc=EUC-JP) => MATCH `[(0, 1)]`
> * `/[[:alpha:]]/u =~ "あ"` (string_enc=EUC-JP) => ERROR `INCOMPATIBLE_ENCODING` (onigmo=ERROR `"incompatible encoding regexp match (UTF-8 regexp with EUC-JP string)"`)
> * `/a/ =~ "a"` (enc=UTF-16LE, string_enc=UTF-8) => ERROR `INCOMPATIBLE_ENCODING` (onigmo=ERROR `"incompatible encoding regexp match (UTF-16LE regexp with UTF-8 string)"`)
>
> `\p{Lu}` has a name that cannot be used in the charset of US-ASCII, so the pattern encoding is fixed to UTF-8 automatically.
> `/[[:alpha:]]/u` is fixed to UTF-8 by the flag `u`.
> It matches `"a"` in EUC-JP because the string is ASCII-only, so the pattern matches in UTF-8.
> `"あ"` is not ASCII-only, so it is an error.

## Charset

The attributes of characters (character types, POSIX brackets, `\p{...}`, case folding and character names) are decided by the charset.
The charset of a Unicode encoding follows the Unicode Character Database.
The version of the Unicode Character Database is the same as that of Ruby, and is Unicode 18.0 now.

A non-Unicode encoding has two charsets.

- Compat charset (the default): keeps the behavior of the current Ruby.
  However, it corrects what gives different answers to the same question depending on the path, and obvious errors ([`compat_charset_fixes`](./onigmo_bugs/compat_charset_fixes.md)).
- Consistent charset (under `(*unicode_consistent)`): each character has the attributes of the character to which the mapping to Unicode maps it.

The charset is chosen for each pattern or group by the switch `(*unicode_consistent)` ([Flags and switches](./flags-and-switches.md#switches)).
The names that can be written in `\p{...}` are also decided by the charset ([Character classes](./classes.md#properties)).

> **Test case**: `charset_switch`
>
> * `/[[:alpha:]]/ =~ "あ"` (enc=EUC-JP) => NO MATCH
> * `/(*unicode_consistent)[[:alpha:]]/ =~ "あ"` (enc=EUC-JP) => MATCH `[(0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(?:(*unicode_consistent)[[:alpha:]])|[[:alpha:]]/ =~ "あ"` (enc=EUC-JP) => MATCH `[(0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(?:(*unicode_consistent)a)|[[:alpha:]]/ =~ "あ"` (enc=EUC-JP) => NO MATCH (onigmo=ERROR `"target of repeat operator is not specified"`)

## Rules that change with the encoding

The other files describe the rules for patterns and strings in UTF-8, US-ASCII and ASCII-8BIT, without the switch `(*unicode_consistent)`.
This section sums up how those rules change in the other encodings and under `(*unicode_consistent)`.

### Characters

A literal and a dot read one character of that encoding.

> **Test case**: `enc_chars`
>
> * `/あ/ =~ "あ"` (enc=Windows-31J) => MATCH `[(0, 2)]`
> * `/./ =~ "あ"` (enc=Windows-31J) => MATCH `[(0, 2)]`
> * `/表<LF>/ =~ "表\n"` (enc=Windows-31J) => MATCH `[(0, 3)]`
>
> The `表` of Windows-31J is 0x95 0x5C, and its second byte is not `\`.

### Byte escapes

A series of byte escapes is split into characters in the pattern encoding ([Characters](./characters.md#byte-escapes)).
Even in an encoding that is not ASCII-compatible, such as UTF-16, one character can be written with byte escapes in a row.
In UTF-16LE, `\x41` alone is an error, and `\x41\x00` is `A`.
This is why one character cannot be written by mixing escaped bytes and characters written as they are in the pattern.
Escapes of control characters (`\n` and so on) and escapes of special characters (`\\` and so on) stand for characters, not bytes.
`\n` in UTF-16LE is the one character U+000A (0x0A 0x00).

> **Test case**: `enc_byte_sequences`
>
> * `/\x95\x5C/ =~ "表"` (enc=Windows-31J) => MATCH `[(0, 2)]`
> * `/\x20\x00/ =~ " "` (enc=UTF-16LE) => MATCH `[(0, 2)]`
> * `/\x42\x30/ =~ "あ"` (enc=UTF-16LE) => MATCH `[(0, 2)]`
> * `/\x420/ =~ "あ"` (enc=UTF-16LE) => ERROR `INCOMPLETE_ESCAPED_BYTE_SEQUENCE` (onigmo=ERROR `"too short multibyte code string"`)
> * `/\x41/ =~ "A"` (enc=UTF-16LE) => ERROR `INCOMPLETE_ESCAPED_BYTE_SEQUENCE` (onigmo=ERROR `"too short multibyte code string"`)
> * `/\x00\xD8\x00\xDC/ =~ "\u{10000}"` (enc=UTF-16LE) => MATCH `[(0, 4)]`
> * `/\x00\xD8/ =~ "\u{10000}"` (enc=UTF-16LE) => ERROR `INCOMPLETE_ESCAPED_BYTE_SEQUENCE` (onigmo=ERROR `"too short multibyte code string"`)
> * `/\x90\x30\x81\x30/ =~ "\u{10000}"` (enc=GB18030) => MATCH `[(0, 4)]`
> * `/\x95\\/ =~ "表"` (enc=Windows-31J) => ERROR `INCOMPLETE_ESCAPED_BYTE_SEQUENCE` (onigmo=MATCH `[(0, 2)]`)
>
> `\x42\x30` is the byte sequence of `あ` (U+3042) in UTF-16LE.
> In `\x420`, the `0` after `\x42` is not a byte but a character (U+0030), so `\x42` alone does not make a character.
> The sixth is the surrogate pair of U+10000, and the seventh is only a high surrogate, so it does not make a character.
> The eighth is a four-byte character of GB18030 (U+10000).
> In the ninth, Onigmo read `\\` as the byte 0x5C, and it was the `表` of Windows-31J ([`escaped_backslash_as_byte`](./onigmo_quirks/escaped_backslash_as_byte.md)).

> **Test case**: `enc_control_escapes`
>
> * `/\n/ =~ "\n"` (enc=UTF-16LE) => MATCH `[(0, 2)]`
> * `/\\/ =~ "\\"` (enc=UTF-16LE) => MATCH `[(0, 2)]`
> * `/[\t]/ =~ "\t"` (enc=UTF-16LE) => MATCH `[(0, 2)]`
> * `/[\a-\e]/ =~ "\e"` (enc=UTF-16LE) => MATCH `[(0, 2)]`
> * `/\x41\n/ =~ "A\n"` (enc=UTF-16LE) => ERROR `INCOMPLETE_ESCAPED_BYTE_SEQUENCE` (onigmo=ERROR `"too short multibyte code string"`)
>
> The fifth is an error because the series of `\x41` ends at `\n`, and `\x41` alone does not make a character.

### Unicode escapes

A Unicode escape can write any character in a Unicode encoding (UTF-8, UTF-16, UTF-32 and so on) ([Characters](./characters.md#unicode-escapes)).
In the other encodings, it can write ASCII characters (up to U+007F).
When it writes a non-ASCII character, the pattern is promoted to a UTF-8 pattern ([Promotion to UTF-8](#promotion-to-utf-8)).
When the pattern is not promoted, it is error `UNICODE_ESCAPE_IN_NON_UNICODE_ENCODING`.

> **Test case**: `enc_unicode_escapes`
>
> * `/\u3042/ =~ "あ"` (enc=UTF-16LE) => MATCH `[(0, 2)]` (onigmo=NO MATCH)
> * `/\u0041/ =~ "A"` (enc=Windows-31J) => MATCH `[(0, 1)]`
> * `/\u3042/ =~ "あ"` (enc=Windows-31J, string_enc=UTF-8) => MATCH `[(0, 3)]`
>
> Unicode escapes in a UTF-16LE pattern did not match in Onigmo ([`unicode_escape_in_utf16`](./onigmo_bugs/unicode_escape_in_utf16.md)).

### Character codes

The value of `\x{H...}` is the code point in a Unicode encoding, and in Shift_JIS and EUC-JP, the value of the byte sequence of the character read as one number ([Characters](./characters.md#character-codes)).

> **Test case**: `enc_code_escapes`
>
> * `/\x{82A0}/ =~ "あ"` (enc=Windows-31J) => MATCH `[(0, 2)]` (onigmo=ERROR `"invalid hex escape"`, onigmo/prism=ERROR `"invalid hex escape sequence"`)
> * `/\x{A4A2}/ =~ "あ"` (enc=EUC-JP) => MATCH `[(0, 2)]` (onigmo=ERROR `"invalid hex escape"`, onigmo/prism=ERROR `"invalid hex escape sequence"`)
> * `/\x{3042}/ =~ "あ"` (enc=UTF-16LE) => MATCH `[(0, 2)]`
> * `/\x{FF}/ =~ "a"` (enc=Windows-31J) => ERROR `INVALID_CODE_POINT` (onigmo=ERROR `"invalid hex escape"`, onigmo/prism=ERROR `"invalid hex escape sequence"`)
>
> In a UTF-16LE pattern, `\x{...}` could be written in the current Ruby too.
> `\x{...}` is an extension of Naraku ([`code_escapes`](./naraku_extensions/code_escapes.md)).

### Character names

The name of `\N{name}` under `(*character_names)` is resolved in the charset of the matching encoding ([Characters](./characters.md#character-names)).
In Unicode encodings and under `(*unicode_consistent)`, the character names of Unicode can be used.
The name of a character that cannot be represented in that encoding is error `CHAR_NAME_NOT_IN_ENCODING_IN_PATTERN`.
In the compat charset of a non-Unicode encoding, character names cannot be used, and are error `UNSUPPORTED_CHAR_NAME_IN_PATTERN`.

> **Test case**: `enc_char_names`
>
> * `/(*unicode_consistent)(*character_names)\N{HIRAGANA LETTER A}/ =~ "あ"` (enc=Windows-31J) => MATCH `[(0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*character_names)\N{HIRAGANA LETTER A}/ =~ "あ"` (enc=Windows-31J) => ERROR `UNSUPPORTED_CHAR_NAME_IN_PATTERN` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*unicode_consistent)(*character_names)\N{LATIN SMALL LETTER E WITH ACUTE}/ =~ "a"` (enc=Windows-31J) => ERROR `CHAR_NAME_NOT_IN_ENCODING_IN_PATTERN` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*character_names)\N{LATIN SMALL LETTER A}/s =~ "a"` => ERROR `UNSUPPORTED_CHAR_NAME_IN_PATTERN` (onigmo=ERROR `"target of repeat operator is not specified"`)

### Character classes

The sets of POSIX brackets and character types in Unicode encodings are as in the table of [Character classes](./classes.md#posix-brackets).
The compat charset of a non-Unicode encoding keeps the sets of the current Ruby.

The names that can be written in `\p{...}` are decided by the charset and the encoding ([Character classes](./classes.md#properties)).

- In Unicode encodings and under `(*unicode_consistent)`, all the names of Unicode.
- In the Shift_JIS and EUC-JP encodings with the compat charset, the POSIX names, and `Latin`, `Greek`, `Cyrillic`, `Hiragana`, `Katakana` and `Han`.
- In the other compat charsets, only the POSIX names.

> **Test case**: `enc_prop_names`
>
> * `/\p{Hiragana}/ =~ "あ"` (enc=Windows-31J) => MATCH `[(0, 2)]`
> * `/\p{Lu}/ =~ "A"` (enc=Windows-31J) => ERROR `UNSUPPORTED_CHAR_PROPERTY_IN_PATTERN` (onigmo=ERROR `"invalid character property name {Lu}"`)
> * `/(*unicode_consistent)\p{Lu}/ =~ "aA"` (enc=Windows-31J) => MATCH `[(1, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/\p{RGI_Emoji}/ =~ "a"` (enc=EUC-JP) => ERROR `UNSUPPORTED_CHAR_PROPERTY_IN_PATTERN` (onigmo=ERROR `"invalid character property name {RGI_Emoji}"`)
> * `/(*string_escapes)\p{RGI_Emoji}/ =~ "a"` (enc=EUC-JP) => ERROR `UNSUPPORTED_CHAR_PROPERTY_IN_PATTERN` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> The switches `(*name)` are an extension of Naraku ([`switches`](./naraku_extensions/switches.md)).

In single-byte encodings too, `(?a)` limits the POSIX brackets to ASCII characters.

> **Test case**: `enc_ascii_posix_brackets`
>
> * `/(?a)[[:alpha:]]/ =~ "É"` (enc=ISO-8859-1) => NO MATCH (onigmo=MATCH `[(0, 1)]`)
> * `/(?a)[[:upper:]]/ =~ "É"` (enc=ISO-8859-1) => NO MATCH (onigmo=MATCH `[(0, 1)]`)
> * `/(?a)[[:alpha:]]/ =~ "ж"` (enc=KOI8-R) => NO MATCH (onigmo=MATCH `[(0, 1)]`)
> * `/[[:alpha:]]/ =~ "É"` (enc=ISO-8859-1) => MATCH `[(0, 1)]`
>
> In Onigmo, `(?a)` did not limit `alpha`, `alnum`, `upper`, `lower`, `punct`, `space`, `blank` and `cntrl` in single-byte encodings ([`ascii_flag_posix_bracket_single_byte`](./onigmo_bugs/ascii_flag_posix_bracket_single_byte.md)).

In single-byte encodings too, the character type `\s` is only the ASCII characters by default and under the flag `a` ([Character classes](./classes.md#character-types)).

> **Test case**: `enc_ascii_space`
>
> * `/\s/ =~ "\xA0"` (enc=ISO-8859-1) => NO MATCH (onigmo=MATCH `[(0, 1)]`)
> * `/[\s]/ =~ "\xA0"` (enc=ISO-8859-1) => NO MATCH (onigmo=MATCH `[(0, 1)]`)
> * `/\S/ =~ "\xA0"` (enc=ISO-8859-1) => MATCH `[(0, 1)]` (onigmo=NO MATCH)
> * `/\s/ =~ "\x9A"` (enc=KOI8-R) => NO MATCH (onigmo=MATCH `[(0, 1)]`)
> * `/(?u)\s/ =~ "\xA0"` (enc=ISO-8859-1) => MATCH `[(0, 1)]`
> * `/[[:space:]]/ =~ "\xA0"` (enc=ISO-8859-1) => MATCH `[(0, 1)]`
>
> In Onigmo, `\s` and `[\s]` matched a non-ASCII whitespace in single-byte encodings, and `\S` did not ([`ascii_flag_posix_bracket_single_byte`](./onigmo_bugs/ascii_flag_posix_bracket_single_byte.md)).

A character that `\w` matches also matches `[^\W]`, the negation of `\W`, and does not match `[\W]`.

> **Test case**: `enc_word_complement`
>
> * `/(?u)\w/ =~ "한"` (enc=EUC-KR) => MATCH `[(0, 2)]`
> * `/(?u)[^\W]/ =~ "한"` (enc=EUC-KR) => MATCH `[(0, 2)]` (onigmo=NO MATCH)
> * `/(?u)[^\W\d]/ =~ "中"` (enc=GBK) => MATCH `[(0, 2)]` (onigmo=NO MATCH)
> * `/(?u)[^\W]/ =~ "中"` (enc=Big5) => MATCH `[(0, 2)]` (onigmo=NO MATCH)
> * `/(?u)[\W]/ =~ "한"` (enc=EUC-KR) => NO MATCH (onigmo=MATCH `[(0, 2)]`)
>
> In Onigmo, the second to the fourth did not match, and the fifth matched ([`word_complement_in_multibyte`](./onigmo_bugs/word_complement_in_multibyte.md)).

### Newlines and grapheme clusters

In a Unicode encoding, `\R` also matches the one character U+0085, U+2028 or U+2029 ([Characters](./characters.md#newline)).

A grapheme cluster (`\X`, `\y`, `\Y`) in a Unicode encoding is an extended grapheme cluster of [UAX #29](https://www.unicode.org/reports/tr29/) ([Characters](./characters.md#grapheme-clusters)).
In a non-Unicode encoding, with the compat charset, it is `\r\n` or one character.
Under `(*unicode_consistent)`, UAX #29 is applied through the mapping to Unicode.

> **Test case**: `enc_grapheme_clusters`
>
> * `/\X/ =~ "あ"` (enc=Windows-31J) => MATCH `[(0, 2)]`
> * `/\X/ =~ "\r\n"` (enc=Windows-31J) => MATCH `[(0, 2)]`
> * `/\X\n/ =~ "\r\n"` (enc=Windows-31J) => NO MATCH
> * `/(*grapheme_cluster_boundaries)\r\Y\n/ =~ "\r\n"` (enc=Windows-31J) => MATCH `[(0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
