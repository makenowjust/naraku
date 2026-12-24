---
translation: ../../ja/spec/characters.md
translation_sha256: 523ab13f788e84a7f2d65f5587cf37f02441e575c8eb5bf99283f075f0c18ddf
---
# Characters

This file describes the constructs that read a character or a sequence of characters.
They are literals, escape sequences, dot, newline (`\R`) and grapheme clusters (`\X`).
Character classes and character types are described in [Character classes](./classes.md), and case-insensitive matching in [Case-insensitive matching](./case-folding.md).

## Literals

A character in a pattern that has no special meaning is a literal, and matches the character itself.
When reading forward, if the character that starts at the current position is that character, the matching advances to the end of that character.
When reading backward, if the character that ends at the current position is that character, the matching goes back to the start of that character.

The following characters have special meanings in a pattern.

- `.`: dot
- `*`, `+`, `?`, `{`: repetition
- `[`: character class
- `(`, `)`: group
- `|`: alternation
- `^`, `$`: beginning and end of a line
- `\`: escape
- `#` and whitespace: comments and the whitespace that is skipped (when the `x` flag is on)

> **Test case**: `lit_simple`
>
> * `/A/ =~ "A"` => MATCH `[(0, 1)]`
> * `/A/ =~ "B"` => NO MATCH
> * `/あ/ =~ "あ"` => MATCH `[(0, 3)]`

`]` and `}` are ordinary literals when there is no matching `[` or `{`.
`{` is also an ordinary literal unless it has the form of a repetition that gives the number of times.
`#` is also an ordinary literal unless the `x` flag is on.

> **Test case**: `lit_not_special`
>
> * `/]/ =~ "]"` => MATCH `[(0, 1)]`
> * `/}/ =~ "}"` => MATCH `[(0, 1)]`
> * `/{/ =~ "{"` => MATCH `[(0, 1)]`
> * `/a{1/ =~ "a{1"` => MATCH `[(0, 3)]`
> * `/a{,/ =~ "a{,"` => MATCH `[(0, 3)]`
> * `/#/ =~ "#"` => MATCH `[(0, 1)]`

The pattern is assumed to be a valid byte sequence in its encoding.
The result of a pattern with an invalid byte sequence is undefined ([`invalid_bytes`](./onigmo_quirks/invalid_bytes.md)).

> **Test case**: `lit_valid_bytes`
>
> * `/<x90>/ =~ "\x90"` (enc=ASCII-8BIT) => MATCH `[(0, 1)]`

## Escape sequences

### Special characters

A special character with `\` matches the character itself.

> **Test case**: `esc_special`
>
> * `/\./ =~ "."` => MATCH `[(0, 1)]`
> * `/\./ =~ "A"` => NO MATCH
> * `/\*/ =~ "*"` => MATCH `[(0, 1)]`
> * `/\+/ =~ "+"` => MATCH `[(0, 1)]`
> * `/\?/ =~ "?"` => MATCH `[(0, 1)]`
> * `/\{/ =~ "{"` => MATCH `[(0, 1)]`
> * `/\}/ =~ "}"` => MATCH `[(0, 1)]`
> * `/\[/ =~ "["` => MATCH `[(0, 1)]`
> * `/\]/ =~ "]"` => MATCH `[(0, 1)]`
> * `/\(/ =~ "("` => MATCH `[(0, 1)]`
> * `/\)/ =~ ")"` => MATCH `[(0, 1)]`
> * `/\|/ =~ "|"` => MATCH `[(0, 1)]`
> * `/\^/ =~ "^"` => MATCH `[(0, 1)]`
> * `/\$/ =~ "$"` => MATCH `[(0, 1)]`
> * `/\\/ =~ "\\"` => MATCH `[(0, 1)]`
> * `/\#/ =~ "#"` => MATCH `[(0, 1)]`

A character that is not alphanumeric matches the character itself even with `\`, unless it has a meaning as an escape.
The same holds for non-ASCII characters.

> **Test case**: `esc_not_special`
>
> * `/\"/ =~ "\""` => MATCH `[(0, 1)]`
> * `/\-/ =~ "-"` => MATCH `[(0, 1)]`
> * `/\あ/ =~ "あ"` => MATCH `[(0, 3)]`

A `\` at the end of the pattern is error `INCOMPLETE_ESCAPE`.

### Line continuation

When a newline (LF, or CR and LF) follows `\` immediately, the `\` and the newline are called a line continuation.
A line continuation is removed from the pattern, and the pattern is read with the remaining characters only.
It is the same as the line continuation of a string literal or a regexp literal of Ruby.

A line continuation is removed wherever it is in the pattern.
The same holds in a name (`(?<name>...)`, `\k<name>`, `\p{name}` and so on), in the middle of the syntax of a repetition or a group, in the middle of an escape, and in a comment.
The second `\` of `\\` does not start a line continuation.
A `\` followed only by CR (not followed by LF) is not a line continuation, and matches CR.

> **Test case**: `esc_line_continuation`
>
> * `/a\<LF>b/ =~ "ab"` => MATCH `[(0, 2)]` (onigmo=NO MATCH, onigmo/literal=MATCH `[(0, 2)]`)
> * `/a\<LF>b/ =~ "a\nb"` => NO MATCH (onigmo=MATCH `[(0, 3)]`, onigmo/literal=NO MATCH)
> * `/a\<CR><LF>b/ =~ "ab"` => MATCH `[(0, 2)]` (onigmo=NO MATCH, onigmo/literal=MATCH `[(0, 2)]`)
> * `/a\<LF>/ =~ "a"` => MATCH `[(0, 1)]` (onigmo=NO MATCH, onigmo/literal=MATCH `[(0, 1)]`)
> * `/a{2,\<LF>3}/ =~ "aaa"` => MATCH `[(0, 3)]` (onigmo=NO MATCH, onigmo/literal=MATCH `[(0, 3)]`)
> * `/\x4\<LF>1/ =~ "A"` => MATCH `[(0, 1)]` (onigmo=NO MATCH, onigmo/literal=MATCH `[(0, 1)]`)
> * `/(?<a\<LF>b>x)\k<ab>/ =~ "xx"` => MATCH `[(0, 2), (0, 1)]` (onigmo=ERROR `"undefined name <ab> reference"`, onigmo/literal=MATCH `[(0, 2), (0, 1)]`)
> * `/a#c\<LF>b/x =~ "a"` => MATCH `[(0, 1)]` (onigmo=NO MATCH, onigmo/literal=MATCH `[(0, 1)]`)
> * `/\\<LF>/ =~ "\\\n"` => MATCH `[(0, 2)]`
> * `/a\<CR>b/ =~ "a\rb"` => MATCH `[(0, 3)]`
>
> In a pattern passed to `Regexp.new`, Onigmo reads `\` and a newline as the newline character ([`escapes_differ_by_path`](./onigmo_bugs/escapes_differ_by_path.md)).

> **Test case**: `esc_line_continuation_in_escapes`
>
> * `/\C-\<LF>a/ =~ "\x01"` => MATCH `[(0, 1)]` (onigmo=ERROR `"unexpected escape sequence"`, onigmo/literal=NO MATCH)
> * `/\C-\<LF>a/ =~ "\na"` => NO MATCH (onigmo=ERROR `"unexpected escape sequence"`, onigmo/literal=MATCH `[(0, 2)]`)
> * `/\c\<LF>a/ =~ "\x01"` => MATCH `[(0, 1)]` (onigmo=ERROR `"unexpected escape sequence"`, onigmo/literal=NO MATCH)
> * `/\u{30\<LF>42}/ =~ "あ"` => MATCH `[(0, 3)]` (onigmo=ERROR `"invalid Unicode list"`, onigmo/prism=MATCH `[(0, 3)]`)
> * `/\u30\<LF>42/ =~ "あ"` => MATCH `[(0, 3)]` (onigmo=ERROR `"invalid Unicode escape"`, onigmo/literal=MATCH `[(0, 3)]`)
>
> The first three are `\C-a` and `\ca` with the line continuations removed, and match 0x01.
> In a regexp literal of Ruby, `\C-` and `\c` read the `\` and the newline of the line continuation as the escape of a newline and made 0x0A, followed by `a`.
> The fourth was an error by parse.y in a regexp literal of Ruby ([`literal_line_continuation_in_escapes`](./onigmo_bugs/literal_line_continuation_in_escapes.md)).

### Unknown escapes

When `\` is followed by an ASCII letter or digit and no meaning is defined for it as an escape, it matches the character itself by default (the parser returns a warning).
Under `(*strict_escapes)` it is error `UNKNOWN_ESCAPE` ([Flags and switches](./flags-and-switches.md)).
This is to keep the letters and the digits free for future escapes.

> **Test case**: `esc_unknown`
>
> * `/\i/ =~ "i"` => MATCH `[(0, 1)]`
> * `/\o{2}/ =~ "oo"` => MATCH `[(0, 2)]`
> * `/(*strict_escapes)\i/ =~ "i"` => ERROR `UNKNOWN_ESCAPE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*strict_escapes)\-/ =~ "-"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> The switches `(*name)` are an extension of Naraku ([`switches`](./naraku_extensions/switches.md)).

### Control characters

The following escapes stand for control characters, as in a string literal of Ruby.

| Escape | Character |
|---|---|
| `\a` | Bell (0x07) |
| `\t` | Horizontal tab (0x09) |
| `\n` | Newline (0x0A) |
| `\v` | Vertical tab (0x0B) |
| `\f` | Form feed (0x0C) |
| `\r` | Carriage return (0x0D) |
| `\e` | Escape (0x1B) |

`\b` stands for backspace (0x08) only in a character class.
Outside a character class it is a word boundary ([Assertions](./assertions.md)).
`\s`, unlike in a string literal of Ruby, is not a space but a character type ([Character classes](./classes.md)).

> **Test case**: `esc_control_chars`
>
> * `/\a/ =~ "\a"` => MATCH `[(0, 1)]`
> * `/\t/ =~ "\t"` => MATCH `[(0, 1)]`
> * `/\n/ =~ "\n"` => MATCH `[(0, 1)]`
> * `/\v/ =~ "\v"` => MATCH `[(0, 1)]`
> * `/\f/ =~ "\f"` => MATCH `[(0, 1)]`
> * `/\r/ =~ "\r"` => MATCH `[(0, 1)]`
> * `/\e/ =~ "\e"` => MATCH `[(0, 1)]`
> * `/[\b]/ =~ "\b"` => MATCH `[(0, 1)]`

### Byte escapes

The following escapes stand for one byte.

- `\xH`, `\xHH`: a byte in one or two hexadecimal digits.
- `\0`, `\0O`, `\0OO`: a byte in octal of up to three digits, starting with `0`.
- `\OOO`: a byte in octal of up to three digits, starting with `1` to `7`.
  However, `\1` to `\9`, and an escape whose following digits as a whole are the number of an existing group, are back references ([Back references](./references.md#back-references)).
  A value that does not fit in one byte (`\400` and so on) is error `TOO_LARGE_OCTAL_ESCAPE`.
- `\cX`, `\C-X`: a control character.
  From the value `x` of the byte of `X`, it stands for the byte `x & 0x9F`.
  However, `\c?` and `\C-?` are 0x7F.
- `\M-X`: a meta character.
  From the value `x` of the byte of `X`, it stands for the byte `x | 0x80`.

The `X` of `\cX`, `\C-X` and `\M-X` is a one-byte character or an escape that stands for one byte.
The escapes that stand for one byte are the byte escapes, the escapes of control characters such as `\n` and `\t`, and the escapes of special characters such as `\\`.
`X` is read as the value of the byte that the escape stands for (`\c\\` is 0x1C from 0x5C of `\`).
As `X`, `\s` is a space (0x20) and `\b` is a backspace (0x08).
The other escapes of an ASCII letter or digit are [unknown escapes](#unknown-escapes) as `X`, also those with a meaning elsewhere such as `\d` and `\p{...}` (`\c\d` stands for the same byte as `\cd`).
When `X` is a non-ASCII character or an escape that stands for a character (`\u...`, `\x{...}`), it is error `INVALID_CONTROL_ESCAPE_CODE` (`INVALID_META_ESCAPE_CODE` with `\M-`), and when there is no `X`, it is error `INCOMPLETE_CONTROL_ESCAPE`.
They can also be combined, as in `\M-\C-X`.

> **Test case**: `esc_bytes`
>
> * `/\x41/ =~ "A"` => MATCH `[(0, 1)]`
> * `/\x9/ =~ "\t"` => MATCH `[(0, 1)]`
> * `/\101/ =~ "A"` => MATCH `[(0, 1)]`
> * `/\0/ =~ "\0"` => MATCH `[(0, 1)]`
> * `/\011/ =~ "\t"` => MATCH `[(0, 1)]`
> * `/\cA/ =~ "\x01"` => MATCH `[(0, 1)]`
> * `/\C-a/ =~ "\x01"` => MATCH `[(0, 1)]`
> * `/\c\\/ =~ "\x1C"` => MATCH `[(0, 1)]`
> * `/\c\x41/ =~ "\x01"` => MATCH `[(0, 1)]`
> * `/\cあ/ =~ "a"` => ERROR `INVALID_CONTROL_ESCAPE_CODE` (onigmo=ERROR `"too short control escape"`, onigmo/literal=ERROR `"Invalid escape character syntax"`)
> * `/\c\u3042/ =~ "a"` => ERROR `INVALID_CONTROL_ESCAPE_CODE` (onigmo=ERROR `"unexpected escape sequence"`, onigmo/literal=ERROR `"Invalid escape character syntax"`)
> * `/\C-\u{41}/ =~ "a"` => ERROR `INVALID_CONTROL_ESCAPE_CODE` (onigmo=ERROR `"unexpected escape sequence"`, onigmo/literal=ERROR `"Invalid escape character syntax"`)
> * `/\M-\u0041/ =~ "a"` => ERROR `INVALID_META_ESCAPE_CODE` (onigmo=ERROR `"unexpected escape sequence"`, onigmo/literal=ERROR `"Invalid escape character syntax"`)
> * `/\c\x{41}/ =~ "a"` => ERROR `INVALID_CONTROL_ESCAPE_CODE` (onigmo=ERROR `"invalid hex escape"`, onigmo/prism=ERROR `"invalid hex escape sequence"`)
> * `/\c\s/ =~ "\0"` => MATCH `[(0, 1)]` (onigmo=ERROR `"unexpected escape sequence"`, onigmo/literal=MATCH `[(0, 1)]`)
> * `/\c\b/ =~ "\x08"` => MATCH `[(0, 1)]` (onigmo=ERROR `"unexpected escape sequence"`, onigmo/literal=MATCH `[(0, 1)]`)
> * `/\c\i/ =~ "\t"` => MATCH `[(0, 1)]` (onigmo=ERROR `"unexpected escape sequence"`, onigmo/literal=MATCH `[(0, 1)]`)
> * `/\C-\d/ =~ "\x04"` => MATCH `[(0, 1)]` (onigmo=ERROR `"unexpected escape sequence"`, onigmo/literal=MATCH `[(0, 1)]`)
> * `/(*strict_escapes)\c\i/ =~ "\t"` => ERROR `UNKNOWN_ESCAPE` (onigmo=ERROR `"unexpected escape sequence"`, onigmo/literal=ERROR `"target of repeat operator is not specified"`)
> * `/(*strict_escapes)\C-\d/ =~ "\x04"` => ERROR `UNKNOWN_ESCAPE` (onigmo=ERROR `"unexpected escape sequence"`, onigmo/literal=ERROR `"target of repeat operator is not specified"`)
> * `/\c?/ =~ "\x7F"` => MATCH `[(0, 1)]` (onigmo=NO MATCH, onigmo/literal=MATCH `[(0, 1)]`)
> * `/\M-A/ =~ "\xC1"` (enc=ASCII-8BIT) => MATCH `[(0, 1)]`
> * `/\M-\C-A/ =~ "\x81"` (enc=ASCII-8BIT) => MATCH `[(0, 1)]`
> * `/\C-\M-A/ =~ "\x81"` (enc=ASCII-8BIT) => MATCH `[(0, 1)]`
> * `/\400/ =~ "\x00"` => ERROR `TOO_LARGE_OCTAL_ESCAPE` (onigmo=ERROR `"invalid escape code"`)
>
> `\c?` is 0x7F in a regexp literal of Ruby (`/\c?/`), but it was 0x1F in `Regexp.new('\c?')`.
> In Naraku both are 0x7F ([`escapes_differ_by_path`](./onigmo_bugs/escapes_differ_by_path.md)).

A series of byte escapes written in a row is first collected into a byte sequence, and that byte sequence is split into characters from its head in the pattern encoding.
A series ends where something other than a byte escape appears.
The escapes of control characters (`\n` and so on), the escapes of special characters (`\\` and so on) and `\1` to `\9` that are back references are not byte escapes either, so a series ends there.
A multibyte character can be written as escaped bytes in a row.
The split characters must be valid characters in that encoding.
An invalid character is error `INVALID_ESCAPED_BYTE_SEQUENCE`.
However, when a US-ASCII pattern writes a byte of 0x80 or more, the pattern is promoted to an ASCII-8BIT pattern, and the byte is an ASCII-8BIT character ([Promotion to ASCII-8BIT](./encoding.md#promotion-to-ascii-8bit)).
When a series ends in the middle of a character, it is error `INCOMPLETE_ESCAPED_BYTE_SEQUENCE`.
Therefore, one character cannot be written by mixing escaped bytes and characters written in the pattern as they are.
A quantifier attaches to the last character of the series (`\xE3\x81\x82+` is `あ+`).
The same holds in a character class, and each split character is one item.

> **Test case**: `esc_byte_sequences`
>
> * `/\xE3\x81\x82/ =~ "あ"` => MATCH `[(0, 3)]`
> * `/\xE3\C-\x81\M-\C-B/ =~ "あ"` => MATCH `[(0, 3)]` (onigmo=ERROR `"invalid multibyte escape"`, onigmo/literal=MATCH `[(0, 3)]`)
> * `/\xED/ =~ "a"` => ERROR `INCOMPLETE_ESCAPED_BYTE_SEQUENCE` (onigmo=ERROR `"too short escaped multibyte character"`)
> * `/\xED\xA0\xBD/ =~ "a"` => ERROR `INVALID_ESCAPED_BYTE_SEQUENCE` (onigmo=ERROR `"invalid multibyte escape"`)
> * `/\xE3\x81\x82+/ =~ "ああ"` => MATCH `[(0, 6)]`
> * `/\xE3\x81\x82\n/ =~ "あ\n"` => MATCH `[(0, 4)]`
> * `/\xE3\x81\n/ =~ "a"` => ERROR `INCOMPLETE_ESCAPED_BYTE_SEQUENCE` (onigmo=ERROR `"invalid multibyte escape"`)
> * `/(a)\xE3\1/ =~ "a"` => ERROR `INCOMPLETE_ESCAPED_BYTE_SEQUENCE` (onigmo=ERROR `"invalid multibyte escape"`)
>
> `\xE3\C-\x81\M-\C-B` was an error in `Regexp.new` ([`escapes_differ_by_path`](./onigmo_bugs/escapes_differ_by_path.md)).

### Unicode escapes

The following escapes stand for characters by Unicode code points.

- `\uHHHH`: the character of the code point in four hexadecimal digits.
- `\u{H...}`: the character of the code point in one to six hexadecimal digits.
  Several characters can be written in a row, separated by whitespace.
  The separators that can be used are space (0x20), `\t`, `\v`, `\f` and `\r`.
  Newline (`\n`) cannot be used.

By default, `\u{...}` with several characters is the same as the characters written in a row, each with an escape of one character.
A quantifier attaches only to the last character (`\u{61 62}+` is `a` and `b+`).
In a character class, each character is one item, and only the characters next to `-` are ends of a range (`[\u{61 62}-z]` is `a` and `b-z`).
The same holds for `\x{...}`.

Under `(*string_escapes)`, `\u{...}` and `\x{...}` with several characters stand for the string of those characters in a row ([Flags and switches](./flags-and-switches.md#switches)).
Outside a character class, a quantifier attaches to the whole string (`\u{61 62}+` is `(?:ab)+`).
In a character class it is one string item ([Character classes](./classes.md#string-items-string_escapes)).
When there is one character in the braces, it is one character even under the switch (`\u{ 61 }` is `a`).

> **Test case**: `string_escapes_unicode`
>
> * `/(*string_escapes)\A\u{61 62}+\z/ =~ "abab"` => MATCH `[(0, 4)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)\A\u{61 62}+\z/ =~ "abb"` => NO MATCH (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)\A\u{3042 3044}?\z/ =~ "あ"` => NO MATCH (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)\A\x{61 62}{2}\z/ =~ "abab"` => MATCH `[(0, 4)]` (onigmo=ERROR `"invalid hex escape"`, onigmo/prism=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)\A\u{ 61 }+\z/ =~ "aa"` => MATCH `[(0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)\A(?:(*string_escapes=off)\u{61 62}+)\z/ =~ "abb"` => MATCH `[(0, 3)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/[^\u{61 62}]/ =~ "abc"` => MATCH `[(2, 3)]`
> * `/[\u{00ad 034f}\u{180b}-\u{180d}]/ =~ "\u{180c}"` => MATCH `[(0, 3)]`
>
> The third is `あい?` by default, and matches `あ`.
> The last two are the syntax that lists characters in a character class, without the switch.
> The switch `(*string_escapes)` is an extension of Naraku ([`string_escapes`](./naraku_extensions/string_escapes.md)).

A surrogate (U+D800 to U+DFFF) is error `INVALID_CODE_POINT`, and a value larger than U+10FFFF is error `CODE_POINT_OUT_OF_RANGE`.
When the braces of `\u{...}` are empty, it is error `EMPTY_CODE_ESCAPE_BRACE`, a character other than hexadecimal digits and separators is error `INVALID_CODE_ESCAPE`, and when the braces are not closed, it is error `UNTERMINATED_CODE_ESCAPE`.
When a US-ASCII or ASCII-8BIT pattern writes a non-ASCII character with a Unicode escape, the pattern is promoted to a UTF-8 pattern, and its encoding is fixed to UTF-8 ([Promotion to UTF-8](./encoding.md#promotion-to-utf-8)).
This is the same as the string literal `"\u3042"` of Ruby becoming a UTF-8 string regardless of the source encoding.
When the pattern also writes other non-ASCII characters (non-ASCII bytes, byte escapes, `\x{...}`), and with the flag `n`, the pattern is not promoted, and a Unicode escape of a non-ASCII character is error `UNICODE_ESCAPE_IN_NON_UNICODE_ENCODING`.

> **Test case**: `esc_unicode`
>
> * `/\u0041/ =~ "A"` => MATCH `[(0, 1)]`
> * `/\u3042/ =~ "あ"` => MATCH `[(0, 3)]`
> * `/\u{3042}/ =~ "あ"` => MATCH `[(0, 3)]`
> * `/\u{3042 3044}/ =~ "あい"` => MATCH `[(0, 6)]`
> * `/\u{ 3042 <TAB> 3044 }/ =~ "あい"` => MATCH `[(0, 6)]`
> * `/\A\u{61 62}+\z/ =~ "abb"` => MATCH `[(0, 3)]`
> * `/\A\u{61 62}+\z/ =~ "abab"` => NO MATCH
> * `/[\u{61 62}-z]/ =~ "c"` => MATCH `[(0, 1)]`
> * `/\u{3042<LF>3044}/ =~ "あい"` => ERROR `INVALID_CODE_ESCAPE` (onigmo=MATCH `[(0, 6)]`)
> * `/\u{}/ =~ "a"` => ERROR `EMPTY_CODE_ESCAPE_BRACE` (onigmo=ERROR `"invalid Unicode list"`)
> * `/\u{3042/ =~ "a"` => ERROR `UNTERMINATED_CODE_ESCAPE` (onigmo=ERROR `"invalid Unicode list"`)
> * `/\uD83D/ =~ "a"` => ERROR `INVALID_CODE_POINT` (onigmo=ERROR `"invalid Unicode range"`, onigmo/prism=ERROR `"invalid Unicode escape sequence"`)
> * `/\u{110000}/ =~ "a"` => ERROR `CODE_POINT_OUT_OF_RANGE` (onigmo=ERROR `"invalid Unicode range"`, onigmo/prism=ERROR `"invalid Unicode escape sequence"`)
> * `/\u0041/ =~ "A"` (enc=US-ASCII) => MATCH `[(0, 1)]`
> * `/\u3042/ =~ "あ"` (enc=US-ASCII, string_enc=UTF-8) => MATCH `[(0, 3)]`
> * `/\u{80}/ =~ "a"` (enc=ASCII-8BIT) => NO MATCH
> * `/\xE3\x81\x82\u3042/ =~ "a"` (enc=ASCII-8BIT) => ERROR `UNICODE_ESCAPE_IN_NON_UNICODE_ENCODING` (onigmo=ERROR `"UTF-8 character in non UTF-8 regexp"`, onigmo/prism=ERROR `"UTF-8 mixed within ASCII-8BIT source"`)
> * `/\u3042/n =~ "a"` => ERROR `UNICODE_ESCAPE_IN_NON_UNICODE_ENCODING` (onigmo=ERROR `"incompatible character encoding"`)
>
> A newline as a separator could be used in Onigmo ([`newline_in_unicode_escape`](./onigmo_quirks/newline_in_unicode_escape.md)).

### Character codes

`\x{H...}` stands for a character by its character code (hexadecimal) in the pattern encoding.
In UTF-8 it is the code point, and in US-ASCII and ASCII-8BIT it is the value of the byte.
As with `\u{...}`, several characters can be written in a row, separated by whitespace.
It can also be written at an end of a range of a character class.

A code can be written with up to eight digits.
A value that is not a character code of the encoding is error `INVALID_CODE_POINT`, and a value beyond the range of the codes of the encoding and a code of more than eight digits are error `CODE_POINT_OUT_OF_RANGE`.
A mistake in the braces is the same error as for `\u{...}`.

> **Test case**: `esc_code`
>
> * `/\x{41}/ =~ "A"` => MATCH `[(0, 1)]` (onigmo=ERROR `"invalid hex escape"`, onigmo/prism=ERROR `"invalid hex escape sequence"`)
> * `/\x{3042 3044}/ =~ "あい"` => MATCH `[(0, 6)]` (onigmo=ERROR `"invalid hex escape"`, onigmo/prism=ERROR `"invalid hex escape sequence"`)
> * `/\x{E3}/ =~ "\xE3"` (enc=ASCII-8BIT) => MATCH `[(0, 1)]` (onigmo=ERROR `"invalid hex escape"`, onigmo/prism=ERROR `"invalid hex escape sequence"`)
> * `/[\x{3041}-\x{3093}]/ =~ "い"` => MATCH `[(0, 3)]` (onigmo=ERROR `"invalid hex escape"`, onigmo/prism=ERROR `"invalid hex escape sequence"`)
> * `/\x{D800}/ =~ "a"` => ERROR `INVALID_CODE_POINT` (onigmo=ERROR `"invalid hex escape"`, onigmo/prism=ERROR `"invalid hex escape sequence"`)
> * `/\x{110000}/ =~ "a"` => ERROR `CODE_POINT_OUT_OF_RANGE` (onigmo=ERROR `"invalid hex escape"`, onigmo/prism=ERROR `"invalid hex escape sequence"`)
> * `/\x{100}/ =~ "a"` (enc=ASCII-8BIT) => ERROR `CODE_POINT_OUT_OF_RANGE` (onigmo=ERROR `"invalid hex escape"`, onigmo/prism=ERROR `"invalid hex escape sequence"`)
> * `/\x{80}/ =~ "a"` (enc=US-ASCII) => ERROR `CODE_POINT_OUT_OF_RANGE` (onigmo=ERROR `"invalid hex escape"`, onigmo/prism=ERROR `"invalid hex escape sequence"`)
> * `/\x{123456789}/ =~ "a"` => ERROR `CODE_POINT_OUT_OF_RANGE` (onigmo=ERROR `"invalid hex escape"`, onigmo/prism=ERROR `"invalid hex escape sequence"`)
> * `/\x{}/ =~ "a"` => ERROR `EMPTY_CODE_ESCAPE_BRACE` (onigmo=ERROR `"invalid hex escape"`, onigmo/prism=ERROR `"invalid hex escape sequence"`)
> * `/\x{4G}/ =~ "a"` => ERROR `INVALID_CODE_ESCAPE` (onigmo=ERROR `"invalid hex escape"`, onigmo/prism=ERROR `"invalid hex escape sequence"`)
>
> `\x{...}` is an extension of Naraku ([`code_escapes`](./naraku_extensions/code_escapes.md)).

### Character names

Under `(*character_names)`, `\N{name}` stands for a character by its Unicode character name (e.g., `\N{LATIN SMALL LETTER A}`).
Names are compared with the rule UAX44-LM2 of [UAX #44](https://www.unicode.org/reports/tr44/).
The comparison ignores uppercase and lowercase, whitespace and `_`, and ignores `-` only in the middle of a word.
Even under the switch, `\N` not followed by `{` is an [unknown escape](#unknown-escapes).

Several characters are written as `\N{...}` in a row.
Named character sequences (the names of `NamedSequences.txt`) can be used only under `(*string_escapes)`.
Elsewhere they are error `STRING_ESCAPES_REQUIRED`.
Under `(*string_escapes)`, as `\u{...}` with several characters does, it stands for the string of the sequence ([Unicode escapes](#unicode-escapes)).

Names are resolved in the matching encoding ([Encodings](./encoding.md#matching-encoding)).
A name that is not the name of any character is error `INVALID_CHAR_NAME_IN_PATTERN`.
In US-ASCII and ASCII-8BIT, character names cannot be used, and they are error `UNSUPPORTED_CHAR_NAME_IN_PATTERN`.
When the name is empty, it is error `EMPTY_CHAR_NAME`, and when it is not closed, it is error `UNTERMINATED_CHAR_NAME`.

> **Test case**: `esc_char_name`
>
> * `/(*character_names)\N{LATIN SMALL LETTER A}/ =~ "a"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*character_names)\N{latin_small_letter_a}/ =~ "a"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*character_names)\N{HIRAGANA LETTER A}\N{HIRAGANA LETTER I}/ =~ "あい"` => MATCH `[(0, 6)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*character_names)\N{BED}/ =~ "\u{1F6CF}"` => MATCH `[(0, 4)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*character_names)\N{NO SUCH NAME}/ =~ "a"` => ERROR `INVALID_CHAR_NAME_IN_PATTERN` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*character_names)\N{LATIN SMALL LETTER A}/ =~ "a"` (enc=US-ASCII) => ERROR `UNSUPPORTED_CHAR_NAME_IN_PATTERN` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*character_names)\N{KEYCAP NUMBER SIGN}/ =~ "#\u{FE0F}\u{20E3}"` => ERROR `STRING_ESCAPES_REQUIRED` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*class_sets)(*character_names)\N{KEYCAP NUMBER SIGN}/ =~ "#\u{FE0F}\u{20E3}"` => ERROR `STRING_ESCAPES_REQUIRED` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*character_names)(*string_escapes)\N{KEYCAP NUMBER SIGN}/ =~ "#\u{FE0F}\u{20E3}"` => MATCH `[(0, 7)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*character_names)\N{}/ =~ "a"` => ERROR `EMPTY_CHAR_NAME` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*character_names)\N/ =~ "N"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> Some names consist only of hexadecimal digits, as `\N{BED}` does.
> `\N{name}` and the switches `(*name)` are extensions of Naraku ([`character_names`](./naraku_extensions/character_names.md), [`switches`](./naraku_extensions/switches.md)).

> **Test case**: `string_escapes_named_sequences`
>
> * `/(*character_names)(*string_escapes)\A\N{KEYCAP NUMBER SIGN}+\z/ =~ "#\u{FE0F}\u{20E3}#\u{FE0F}\u{20E3}"` => MATCH `[(0, 14)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*character_names)(*string_escapes)[a\N{KEYCAP NUMBER SIGN}]/ =~ "#\u{FE0F}\u{20E3}"` => MATCH `[(0, 7)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*character_names)(*string_escapes)\A[\N{KEYCAP NUMBER SIGN}#]\z/ =~ "#\u{FE0F}\u{20E3}"` => MATCH `[(0, 7)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*character_names)(*string_escapes)[\q{\N{KEYCAP NUMBER SIGN}!}]/ =~ "#\u{FE0F}\u{20E3}!"` => MATCH `[(0, 8)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*character_names)(*string_escapes)[\N{KEYCAP NUMBER SIGN}-z]/ =~ "a"` => ERROR `INVALID_CHAR_CLASS_RANGE` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> A named character sequence can be written in a character class even without `(*class_sets)`.
> The third reads the one character `#` first, and `\z` fails, so it goes back to the string ([Character classes](./classes.md#string-items-string_escapes)).
> The switch `(*string_escapes)` is an extension of Naraku ([`string_escapes`](./naraku_extensions/string_escapes.md)).

Without `(*character_names)`, `\N` is an unknown escape even when `{` follows, and `{...}` is read as the run of characters after it.
The same holds in a character class.

> **Test case**: `esc_char_name_without_switch`
>
> * `/\N{LATIN SMALL LETTER A}/ =~ "N{LATIN SMALL LETTER A}"` => MATCH `[(0, 23)]`
> * `/\N{LATIN SMALL LETTER A}/ =~ "a"` => NO MATCH
> * `/\N{3}/ =~ "NNN"` => MATCH `[(0, 3)]`
> * `/\N/ =~ "N"` => MATCH `[(0, 1)]`
> * `/[\N{A}]+/ =~ "N{A}"` => MATCH `[(0, 4)]`
> * `/[\N{LATIN SMALL LETTER A}-\N{LATIN SMALL LETTER C}]/ =~ "a"` => ERROR `CHAR_CLASS_RANGE_OUT_OF_ORDER` (onigmo=ERROR `"empty range in char class"`)
> * `/(*strict_escapes)\N{LATIN SMALL LETTER A}/ =~ "a"` => ERROR `UNKNOWN_ESCAPE` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> The third is a repetition of `N` three times.
> In the sixth, the range from `}` to `N` is in reverse order.

## Dot

`.` matches any one character except newline (`\n`).
When the `m` flag is on, it also matches newline.

> **Test case**: `dot_simple`
>
> * `/./ =~ "A"` => MATCH `[(0, 1)]`
> * `/./ =~ "\n"` => NO MATCH
> * `/./ =~ "\r"` => MATCH `[(0, 1)]`
> * `/./m =~ "\n"` => MATCH `[(0, 1)]`
> * `/(?m)./ =~ "\n"` => MATCH `[(0, 1)]`
> * `/./ =~ "あ"` => MATCH `[(0, 3)]`

## Newline

`\R` matches a newline.
It is `\r\n` (CR LF), or one character from `\n` (0x0A) to `\r` (0x0D).
In UTF-8, it also matches the one character U+0085, U+2028 or U+2029.
`\R` is atomic, and even when what follows fails after it matched `\r\n`, it does not go back to the candidate that matches only `\r`.
The same holds when it reads backward in a lookbehind, and when what precedes the current position is `\r\n`, it reads the whole `\r\n` and does not go back to the candidate that reads only `\n`.

> **Test case**: `newline_simple`
>
> * `/\R/ =~ "A"` => NO MATCH
> * `/\R/ =~ "\n"` => MATCH `[(0, 1)]`
> * `/\R/ =~ "\v"` => MATCH `[(0, 1)]`
> * `/\R/ =~ "\f"` => MATCH `[(0, 1)]`
> * `/\R/ =~ "\r"` => MATCH `[(0, 1)]`
> * `/\R/ =~ "\r\n"` => MATCH `[(0, 2)]`
> * `/\R\n/ =~ "\r\n"` => NO MATCH
> * `/(?<=\R)x/ =~ "\r\nx"` => MATCH `[(2, 3)]` (onigmo=ERROR `"invalid pattern in look-behind"`)
> * `/(?<=\r\R)x/ =~ "\r\nx"` => NO MATCH (onigmo=ERROR `"invalid pattern in look-behind"`)
> * `/\R/ =~ "\u{85}"` => MATCH `[(0, 2)]`
> * `/\R/ =~ "\u{2028}"` => MATCH `[(0, 3)]`
> * `/(?a)\R/ =~ "\u{2029}"` => MATCH `[(0, 3)]`
>
> `\R` in a lookbehind could not be written in Onigmo ([`unrestricted_lookbehind`](./naraku_extensions/unrestricted_lookbehind.md)).

## Grapheme clusters

`\X` matches from the current position to the next grapheme cluster boundary.
When it reads backward in a lookbehind, it matches from the current position to the previous boundary.
It does not match at the end of the string (at the head when backward).

The boundaries are found by splitting the whole string from its head, not from the position where the matching started.
Therefore, even when it starts in the middle of a grapheme cluster, `\X` matches the rest of that cluster.
They are the same boundaries as `\y` (grapheme cluster boundary) under `(*grapheme_cluster_boundaries)` ([Assertions](./assertions.md#grapheme-cluster-boundaries)).

In UTF-8, a grapheme cluster is an extended grapheme cluster of [UAX #29](https://www.unicode.org/reports/tr29/).
In US-ASCII and ASCII-8BIT, it is `\r\n` or one character.
The `a` flag does not affect it.

> **Test case**: `gc_simple`
>
> * `/\X/ =~ "a"` => MATCH `[(0, 1)]`
> * `/\X/ =~ "か\u{309A}"` => MATCH `[(0, 6)]`
> * `/\X/ =~ "\u{1100}\u{1161}\u{11A8}"` => MATCH `[(0, 9)]`
> * `/\X/ =~ "\u{1F1EF}\u{1F1F5}"` => MATCH `[(0, 8)]`
> * `/\X/ =~ "\r\n"` => MATCH `[(0, 2)]`
> * `/\X/ =~ ""` => NO MATCH
> * `/(?a)\X/ =~ "か\u{309A}"` => MATCH `[(0, 6)]`
> * `/\X/ =~ "\r\n"` (enc=ASCII-8BIT) => MATCH `[(0, 2)]`
> * `/\X\n/ =~ "\r\n"` (enc=ASCII-8BIT) => NO MATCH

> **Test case**: `gc_from_inside`
>
> * `/\X/ =~ "\u{1F1EF}\u{1F1F5}\u{1F1FA}\u{1F1F8}"` at 4 => MATCH `[(4, 8)]` (onigmo=MATCH `[(4, 12)]`)
> * `/\X/ =~ "e\u{301}x"` at 1 => MATCH `[(1, 3)]`
>
> The first is the flags of Japan and the United States.
> Position 4 is the start of the second regional indicator of the flag of Japan, and is not a grapheme cluster boundary.
> `\X` matches the rest of the flag of Japan (up to position 8).
> Onigmo regards position 4 as the start of a cluster, so it reads the second and the third regional indicators as one cluster ([`grapheme_cluster_from_inside`](./onigmo_bugs/grapheme_cluster_from_inside.md)).

> **Test case**: `gc_backward`
>
> * `/(?<=\X)x/ =~ "か\u{309A}x"` => MATCH `[(6, 7)]` (onigmo=ERROR `"invalid pattern in look-behind"`)
> * `/(?<=\A\X)x/ =~ "か\u{309A}x"` => MATCH `[(6, 7)]` (onigmo=ERROR `"invalid pattern in look-behind"`)
>
> `\X` in a lookbehind was an error in Onigmo ([`unrestricted_lookbehind`](./naraku_extensions/unrestricted_lookbehind.md)).
