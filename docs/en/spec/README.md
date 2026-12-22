---
translation: ../../ja/spec/README.md
translation_sha256: 970ca4a186404868e829c655375e7286d0779a0a993e9bcb39cbb9ce9a5e39ed
---
# Specification of the regular expressions of Naraku

## Contents

- [Rules of matching](./matching.md): the overall rules that decide the matching result
- [Characters](./characters.md): literals, escape sequences, dot, newline, grapheme clusters
- [Character classes](./classes.md): character classes, character types, Unicode properties
- [Repetition](./quantifiers.md): quantifiers, interval syntax, empty iterations
- [Groups](./groups.md): alternation, captures, non-capturing groups, atomic groups, absence operator
- [Assertions](./assertions.md): anchors, word boundaries, grapheme cluster boundaries, lookaround
- [References](./references.md): back references, subexpression calls, conditions
- [Flags and switches](./flags-and-switches.md): inline flags, switches, extended mode, comments
- [Case-insensitive matching](./case-folding.md): case folding, runs of characters, back references, character classes
- [Encodings](./encoding.md): pattern and string encodings, automatic fixing of the encoding, charset
- [List of encodings](./encoding_list.md): the encodings that can be used for patterns and strings

The files other than the two files on encodings write the rules for the patterns and the strings in UTF-8, US-ASCII and ASCII-8BIT.
An implementation for an environment that handles only UTF-8 needs to support only these three encodings.
The rules for the other encodings and the rules under the switch `(*unicode_consistent)` are collected in [Encodings](./encoding.md#rules-that-change-with-the-encoding).

The behavior that differs from Onigmo is described in the following three directories.
What this specification calls "the current Onigmo/Ruby" or "the current Ruby" is Ruby 4.0.10 (CRuby).

- `onigmo_bugs/`: bugs of Onigmo.
  Naraku corrects them.
- `onigmo_quirks/`: unintuitive behavior of Onigmo (what is not a bug).
  Naraku changes some of it and, by default, keeps some of it.
- `naraku_extensions/`: extensions of Naraku.
  They give a meaning to a syntax that is an error in Onigmo, or give a new meaning under a switch to a syntax that Onigmo reads as a run of characters (`\N{...}`, `\y`, `\Y` and so on).

## File format

These files are structured so that they can be parsed mechanically to generate tests automatically.
The test cases are written in the body of each file.

Each test case is a Markdown blockquote like the following.

```markdown
> **Test case**: `<name>`
>
> * <match_assert>
> * <match_assert>
> * ...
>
> <description>
```

Each `<...>` means the following.

- `<name>`: the name of the test case.
  It is an ID unique across all the files
- `<match_assert>`: a test of a regular expression matching.
  One test case can have more than one of them.
  The detailed format is described below
- `<description>` (optional): the explanation of the test case

`<match_assert>` has the following format.

```markdown
> * `/<pattern>/<flags> =~ "<string>"` (enc=<encoding>, string_enc=<string_encoding>) at <pos> => <match_result> (<onigmo_field>, ...)
```

Each part means the following.

- `/<pattern>/`: the pattern of the regular expression under test.
  It ends with `/`, so `/` itself must be escaped as `\/`.
  However, it needs no escape in a character class.
  To include characters such as whitespace, the form `<NAME>` can be used.
  As `<NAME>`, `<TAB>` (0x09), `<LF>` (0x0A), `<VT>` (0x0B), `<FF>` (0x0C), `<CR>` (0x0D) and `<xHH>` (`HH` is a two-digit hexadecimal number, and it becomes that value) can be used.
  These are placeholders, and they are replaced with their values in the actual string.
  Also, `<PARENS*N>` (`N` is a decimal number) is replaced with `N` copies of `()`.
  When it contains `<xHH>`, the string must not contain non-ASCII characters.
  The pattern must be a valid byte sequence in the pattern encoding.
- `<flags>`: the flags of the regular expression under test.
  `i`, `m`, `x` and the encoding flags `u`, `e`, `s`, `n` can be given.
  The encoding flags have the same meaning as in a regexp literal of Ruby.
  For details, see [Encodings](./encoding.md).
- `"<string>"`: the string to match.
  The escape sequences of an ordinary Ruby string can be used.
  The characters and the characters that the escapes stand for are made into the bytes of the string encoding (`<string_encoding>`).
  However, when the string encoding is `ASCII-8BIT`, they are made into the bytes of `<encoding>`.
  A byte escape (`\xHH` and octal) is that byte itself.
  The string must be a valid byte sequence in the string encoding.
- `enc=<encoding>` (optional): the pattern encoding.
  The default is `UTF-8`.
  If there is an encoding flag, the flag decides the pattern encoding.
  The characters of `<pattern>` are made into the bytes of the pattern encoding.
  However, when the pattern encoding is `ASCII-8BIT`, they are made into the bytes of `<encoding>`.
  The encoding used in a test is one of `UTF-8` (not written), `US-ASCII` and `ASCII-8BIT`.
  The other encodings (`UTF-16LE`, `EUC-JP`, `Windows-31J` and so on) are used only in the test cases of [Encodings](./encoding.md).
- `string_enc=<string_encoding>` (optional): the string encoding.
  The default is `<encoding>`.
  It is written when only the string is to be in another encoding.
  It can also be written as `(string_enc=Shift_JIS)`, without `enc=`.
- `at <pos>` (optional): the start position of the matching.
  The default is `0`.
  It is given in bytes.
  This value must also be valid as a start position in the string `<string>`.
- `<match_result>`: the value expected as the match result of Naraku.
  It takes one of the following values.
  * `` MATCH `[(<begin>, <end>), <capture>, ...]` ``:
    When it matches in the range from `<begin>` to `<end>` (both in bytes).
    When it also has captures, it contains the information of `<capture>`.
    `<capture>` is either of the form `(<begin>, <end>)` (captured, and its range is from `<begin>` to `<end>` in bytes) or `nil` (not captured).
  * `` NO MATCH ``:
    When it does not match.
  * `` MATCHES `[[(<begin>, <end>), <capture>, ...], ...]` ``:
    The result when all the successive matches (the matches that `String#gsub` and `String#scan` take) are checked.
    For the rules, see [successive matches](./matching.md#successive-matches).
    For each match, the range and the captures, of the same form as `MATCH`, are listed in the order of the matches.
    When nothing matches, it is `` MATCHES `[]` ``.
  * `` ERROR `<error>` ``:
    When an error occurs.
    `<error>` is the name of the error code of `include/naraku/error.h` without `NK_ERR_` (e.g., `` ERROR `COMPLEMENT_OF_STRINGS` ``).
    When the string cannot be matched in the pattern encoding, write `INCOMPATIBLE_ENCODING`.
- `(<onigmo_field>, ...)` (optional): the matching results of Ruby 4.0.10 (CRuby).
  The version of Ruby is fixed at 4.0.10, and the results are not rewritten into those of another version.
  Each `<onigmo_field>` has the form `<field>=<onigmo_result>`, and two or more are separated by `, ` (e.g., `` (onigmo=NO MATCH, onigmo/literal=MATCH `[(0, 2)]`) ``).
  `<field>` is one of the following.
  * `onigmo`: the result when the string of the pattern is passed to `Regexp.new`.
    The pattern is a string in the pattern encoding.
    The flags `i`, `m` and `x` are the options of the same meaning, `u`, `e` and `s` are that encoding and `Regexp::FIXEDENCODING`, and `n` is `Regexp::NOENCODING`.
  * `onigmo/literal`: the result when the pattern is written as a regexp literal of Ruby.
    It may differ from `Regexp.new`, because the Ruby parser preprocesses the escapes.
    Write it when the two parsers of Ruby 4.0.10 (parse.y and Prism) give the same result.
  * `onigmo/parse.y`, `onigmo/prism`: the result of each parser when the pattern is written as a regexp literal of Ruby.
    Write them when the two parsers give different results.
    Do not write them on the same line as `onigmo/literal`.

  The result of a regexp literal by the parser `P` (`parse.y` or `prism`) is the value of `onigmo/P` if it is written, else the value of `onigmo/literal` if it is written, else the value of `onigmo` if it is written, else `<match_result>`.
  The result of `Regexp.new` is the value of `onigmo` if it is written, else `<match_result>`.
  Write a field only when its value differs from the result without the field.
  An error code of `<match_result>` and an error message of Ruby are different things, so even when `<match_result>` is an error, the field is written where Ruby gives an error.
  Between the paths of Ruby, two errors are the same only when their messages are the same.

  The format of the value is the same as `<match_result>`, but an error is written with the error message of Ruby as `` ERROR `"<message>"` `` (e.g., `` ERROR `"invalid pattern in look-behind"` ``).
  Write the whole message, not a part of it.
  Do not write the location and the pattern that Ruby adds before and after the message.
  The error message of Ruby on each path is the following.
  * `Regexp.new`: the message of `RegexpError`.
  * parse.y: the message of the first error of `SyntaxError`.
  * Prism: the message of the first error in the report of `SyntaxError`.
  * `Encoding::CompatibilityError` and `Regexp::TimeoutError` at matching: their message.
  Write the control characters in the message (0x00 to 0x1F, 0x7F) with the escapes of `String#inspect` (`\t`, `\n`, `\x01` and so on).
  In a regexp literal, an error of the pattern is a `SyntaxError` at parse time, and the whole source cannot be read.
  When the string cannot be matched in the encoding of the pattern, write the message of `Encoding::CompatibilityError`.
  The result of `MATCHES` is the matches that `String#gsub` takes.

  A regexp literal is written as follows.
  * The source is written in `<encoding>` (the encoding of `enc=`, `UTF-8` by default), with the magic comment of that encoding.
    When `<encoding>` is `ASCII-8BIT`, the source is binary.
  * The contents of the literal are the pattern with its placeholders replaced, and with every unescaped `/` escaped as `\/`.
    This format does not require escaping `/` in a character class, but a regexp literal of Ruby does.
  * The flags of the literal are `<flags>`.

  When `<encoding>` is not ASCII-compatible (`UTF-16LE` and so on), or the pattern contains `#{`, `#@` or `#$` (interpolation), the pattern cannot be written as a regexp literal, so `onigmo/literal`, `onigmo/parse.y` and `onigmo/prism` are not written.

Near a test case whose results differ between Onigmo and Naraku, put a link to the entry of `onigmo_bugs/`, `onigmo_quirks/` or `naraku_extensions/` that describes the difference.

## Descriptions of the differences from Onigmo

Each entry of `onigmo_bugs/`, `onigmo_quirks/` and `naraku_extensions/` is written in its own file.
The file name (without the extension) is the ID of the entry.
The ID is an English name that tells the content, written in lowercase and `_` (e.g., `grapheme_cluster_from_inside`).

Each file has the following.

- Heading: what differs, in one line.
- Current Onigmo/Ruby behavior: examples and, if known, the cause.
- Naraku's behavior: links to the body of the specification and the names of the test cases.
- Rationale: why Naraku does so.
