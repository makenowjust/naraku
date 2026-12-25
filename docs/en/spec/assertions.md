---
translation: ../../ja/spec/assertions.md
translation_sha256: 776923cba9bac248763ac821b65d864f975a51228bfa5074b4944534bc03c25a
---
# Assertions

This file describes the constructs that check something about the current position without reading characters.
They are the anchors, the word boundaries, the grapheme cluster boundaries and the lookarounds.

An assertion goes on to what follows without changing the position if the condition it checked holds, and fails if it does not hold.
An assertion can also take a quantifier ([Repetition](./quantifiers.md#repetition-of-assertions)).
This is an error under `(*strict_assertion_quantifiers)` ([Repetition](./quantifiers.md#what-cannot-be-repeated)).

## Anchors of lines and strings

| Anchor | Positions where it matches |
|---|---|
| `^` | Beginning of a line: the beginning of the string, and the position right after a newline (`\n`) (except the end of the string) |
| `$` | End of a line: the end of the string, and the position right before a newline (`\n`) |
| `\A` | Beginning of the string |
| `\z` | End of the string |
| `\Z` | The end of the string, and the position right before the last character of the string if it is a newline |
| `\G` | The end of the previous match. The start position of the search if there is no previous match ([Rules of matching](./matching.md#matching-input)) |

The only line separator is `\n`.
The position right before the `\r` of `\r\n` is not the end of a line.
When the last character of the string is a newline, there is no line after that newline, so the end of the string is not the beginning of a line (`^` matches only at position 0 in `"a\n"`).
The `m` flag does not affect `^` and `$` (the `m` flag of Ruby changes whether `.` matches a newline).

> **Test case**: `anchor_line`
>
> * `/^b/ =~ "a\nb"` => MATCH `[(2, 3)]`
> * `/a$/ =~ "a\nb"` => MATCH `[(0, 1)]`
> * `/a$/ =~ "a\r\nb"` => NO MATCH
> * `/$/ =~ "a\n"` => MATCH `[(1, 1)]`
> * `/^/ =~ "a\n"` => MATCH `[(0, 0)]`
> * `/^/ =~ "a\n"` at 2 => NO MATCH
> * `/\n^/ =~ "a\n"` => NO MATCH
> * `/^/ =~ ""` => MATCH `[(0, 0)]`
> * `/^/ =~ "a\nb\n"` => MATCHES `[[(0, 0)], [(2, 2)]]`
> * `/a$/m =~ "a\nb"` => MATCH `[(0, 1)]`

> **Test case**: `anchor_string`
>
> * `/\Ab/ =~ "ab"` => NO MATCH
> * `/a\z/ =~ "a\n"` => NO MATCH
> * `/a\Z/ =~ "a\n"` => MATCH `[(0, 1)]`
> * `/a\Z/ =~ "a\n\n"` => NO MATCH
> * `/a\Z/ =~ "a"` => MATCH `[(0, 1)]`
> * `/\Gab/ =~ "ab"` => MATCH `[(0, 2)]`
> * `/b\G/ =~ "ab"` => NO MATCH

## Word boundaries

`\b` matches at a position where exactly one of the characters before and after it is a word character.
`\B` matches at a position where `\b` does not match.
What precedes the beginning of the string and what follows its end are taken as not word characters.

The word characters are the set `word` ([Character classes](./classes.md#posix-brackets)).
By default and under the flag `u`, it contains non-ASCII characters too, and under the flag `a`, it contains only ASCII characters.
This differs from the default of the character type `\w` (only ASCII characters) ([Character classes](./classes.md#character-types)).

> **Test case**: `word_boundary`
>
> * `/\ba/ =~ "ba a"` => MATCH `[(3, 4)]`
> * `/a\b/ =~ "ab a"` => MATCH `[(3, 4)]`
> * `/\Ba/ =~ "ba"` => MATCH `[(1, 2)]`
> * `/\b/ =~ ""` => NO MATCH
> * `/\B/ =~ ""` => MATCH `[(0, 0)]`
> * `/\bあ/ =~ " あ"` => MATCH `[(1, 4)]`
> * `/\bあ/ =~ "xあ"` => NO MATCH
> * `/(?a)\bあ/ =~ " あ"` => NO MATCH
> * `/(?a)\bあ/ =~ "xあ"` => MATCH `[(1, 4)]`
> * `/x\b/ =~ "x²"` => MATCH `[(0, 1)]` (onigmo=NO MATCH)
> * `/x\B/ =~ "x²"` => NO MATCH (onigmo=MATCH `[(0, 1)]`)
>
> That the default `\b` takes non-ASCII characters as word characters is the same as Onigmo ([`word_boundary_not_ascii`](./onigmo_quirks/word_boundary_not_ascii.md)).
> In Onigmo, `\b` and `\B` took `²` as a word character ([`latin1_numbers_as_word`](./onigmo_bugs/latin1_numbers_as_word.md)).

## Grapheme cluster boundaries

Under `(*grapheme_cluster_boundaries)`, `\y` matches at a grapheme cluster boundary.
`\Y` matches at a position that is not a boundary.
The beginning and the end of the string are boundaries.
The string is split into grapheme clusters in the same way as `\X` ([Characters](./characters.md#grapheme-clusters)).

Without the switch, `\y` and `\Y` are [unknown escapes](./characters.md#unknown-escapes), and match the characters `y` and `Y`.
With the switch, they are not an error even under `(*strict_escapes)`.
`\y` and `\Y` in a character class are unknown escapes even under the switch.

> **Test case**: `grapheme_boundary`
>
> * `/(*grapheme_cluster_boundaries)\y/ =~ "a"` => MATCH `[(0, 0)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*grapheme_cluster_boundaries)\y/ =~ ""` => MATCH `[(0, 0)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*grapheme_cluster_boundaries)\Y/ =~ ""` => NO MATCH (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*grapheme_cluster_boundaries)a\yb/ =~ "ab"` => MATCH `[(0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*grapheme_cluster_boundaries)e\Y/ =~ "é"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*grapheme_cluster_boundaries)e\ý/ =~ "é"` => NO MATCH (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*grapheme_cluster_boundaries)\r\Y\n/ =~ "\r\n"` => MATCH `[(0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*grapheme_cluster_boundaries)(*strict_escapes)\y/ =~ "a"` => MATCH `[(0, 0)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*grapheme_cluster_boundaries)[\y]/ =~ "y"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/\y/ =~ "y"` => MATCH `[(0, 1)]`
> * `/\Y/ =~ "Y"` => MATCH `[(0, 1)]`
> * `/(*strict_escapes)\y/ =~ "y"` => ERROR `UNKNOWN_ESCAPE` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> The `\y` and `\Y` of grapheme cluster boundaries are an extension of Naraku ([`grapheme_boundary_escapes`](./naraku_extensions/grapheme_boundary_escapes.md)).

## Lookahead and lookbehind

| Construct | Positions where it matches |
|---|---|
| `(?=X)` | A position from which `X` can be read forward (positive lookahead) |
| `(?!X)` | A position from which `X` cannot be read forward (negative lookahead) |
| `(?<=X)` | A position from which `X` can be read backward (positive lookbehind) |
| `(?<!X)` | A position from which `X` cannot be read backward (negative lookbehind) |

A lookbehind reads `X` backward from the current position ([Rules of matching](./matching.md#direction-of-reading)).
The length of `X` has no limit.

Lookaheads and lookbehinds are atomic.
They settle on the first way of reading `X` that succeeds, and do not go back to the other ways of reading `X` even when what follows fails later.

After a positive lookaround, the position goes back to where it was, and the captures made in `X` stay.
A negative lookaround succeeds when it could not read `X`, so the captures do not change.

> **Test case**: `lookaround_simple`
>
> * `/a(?=b)/ =~ "acab"` => MATCH `[(2, 3)]`
> * `/a(?!b)/ =~ "abac"` => MATCH `[(2, 3)]`
> * `/(?<=a)b/ =~ "cbab"` => MATCH `[(3, 4)]`
> * `/(?<!a)b/ =~ "abcb"` => MATCH `[(3, 4)]`
> * `/(?=(a))a/ =~ "a"` => MATCH `[(0, 1), (0, 1)]`
> * `/(?!(a))b/ =~ "b"` => MATCH `[(0, 1), nil]`

> **Test case**: `lookaround_atomic`
>
> * `/(?=(a|ab))\1c/ =~ "abc"` => NO MATCH
> * `/(?<=(?:(a)|(.))b)c\2/ =~ "abca"` => NO MATCH (onigmo=MATCH `[(2, 4), nil, (0, 1)]`)
>
> In the first, the lookahead settles on the way of reading in which it read `a`, so `\1c` tries to read `ac` and fails.
> In the second, the lookbehind settles on the way of reading in which `(a)` read `a`, and group 2 is not set, so `\2` fails.
> In Onigmo, a lookbehind was not atomic, and tried `(.)` again ([`lookbehind_not_atomic`](./onigmo_bugs/lookbehind_not_atomic.md)).

> **Test case**: `lookbehind_backward`
>
> * `/(?<=(.){2})x/ =~ "abx"` => MATCH `[(2, 3), (0, 1)]` (onigmo=MATCH `[(2, 3), (1, 2)]`)
> * `/(?<=((.)(.)){2})x/ =~ "abcdx"` => MATCH `[(4, 5), (0, 2), (0, 1), (1, 2)]` (onigmo=MATCH `[(4, 5), (2, 4), (2, 3), (3, 4)]`)
> * `/(?<=fo+)x/ =~ "foox"` => MATCH `[(3, 4)]` (onigmo=ERROR `"invalid pattern in look-behind"`)
> * `/(?<=a(?=b))b/ =~ "ab"` => MATCH `[(1, 2)]` (onigmo=ERROR `"invalid pattern in look-behind"`)
> * `/(?<=a\z)/ =~ "a"` => MATCH `[(1, 1)]` (onigmo=ERROR `"invalid pattern in look-behind"`)
>
> A repetition in a lookbehind reads backward, so the last iteration reads the characters nearer the beginning of the string.
> In Onigmo, a fixed-length lookbehind went back by its length and then read forward ([`lookbehind_not_atomic`](./onigmo_bugs/lookbehind_not_atomic.md)).
> The unrestricted lookbehind, and lookaheads and `\z` in a lookbehind, are an extension of Naraku ([`unrestricted_lookbehind`](./naraku_extensions/unrestricted_lookbehind.md)).

`\K` in a lookaround is error `KEEP_IN_LOOKAROUND`.
So is a subexpression call that reaches `\K` from inside a lookaround.
This prevents the start of the match from moving after the end of the match or before the start position of the search.

> **Test case**: `lookaround_keep`
>
> * `/(?<=\Ka)b/ =~ "ab"` => ERROR `KEEP_IN_LOOKAROUND` (onigmo=MATCH `[(0, 2)]`)
> * `/(?=a\K)a/ =~ "a"` => ERROR `KEEP_IN_LOOKAROUND` (onigmo=MATCH `[(1, 1)]`)
> * `/(?<x>\K){0}(?=\g<x>)a/ =~ "a"` => ERROR `KEEP_IN_LOOKAROUND` (onigmo=MATCH `[(0, 1), (0, 0)]`)
>
> In Onigmo, `\K` in a lookaround moved the start of the match ([`keep_in_lookaround`](./onigmo_bugs/keep_in_lookaround.md)).
