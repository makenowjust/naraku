---
translation: ../../ja/spec/groups.md
translation_sha256: ae3435992c0fe6da297060dfee0657a03e7cd3352b455b5d7a0dc03769c2bafc
---
# Alternation and groups

This file describes alternation (`|`) and groups (captures, non-capturing groups, atomic groups and the absence operator).
Lookaround is described in [Assertions](./assertions.md), back references, subexpression calls and conditionals in [References](./references.md), and groups with flags (`(?i:...)` and so on) and comments (`(?#...)`) in [Flags and switches](./flags-and-switches.md).

## Alternation

`X|Y` reads `X` or `Y`.
The left alternative is tried first, and when what follows fails, the right alternative is tried ([Rules of matching](./matching.md#backtracking)).
An empty alternative reads the empty string.

`|` separates the whole pattern or the whole group.
`ab|cd` is `(?:ab)|(?:cd)`.

> **Test case**: `alt_simple`
>
> * `/a|ab/ =~ "ab"` => MATCH `[(0, 1)]`
> * `/ab|a/ =~ "ab"` => MATCH `[(0, 2)]`
> * `/ab|cd/ =~ "xcd"` => MATCH `[(1, 3)]`
> * `/a|/ =~ "b"` => MATCH `[(0, 0)]`
> * `/x(?:a|b|c)y/ =~ "xcy"` => MATCH `[(0, 3)]`

## Captures

`(X)` reads `X` and captures the range it read.
Capture groups are numbered from 1 in the order in which their `(` appear.
Up to 65535 capture groups can be written.
More than that is error `TOO_MANY_CAPTURE_GROUPS`.

`(?<name>X)` and `(?'name'X)` are named captures.
Named groups are also numbered, in one series with the other captures.
Several groups with the same name can be written.

When the pattern has a named group, an unnamed `(X)` does not capture, and is the same as `(?:X)`.
In that pattern, back references and subexpression calls by number (`\1`, `\g<1>` and so on) are error `NUMBERED_REF_WITH_NAMED_GROUPS` ([References](./references.md)).

A name ends with `>` (with `'` when it is enclosed in `'`).
Any sequence of characters can be written as a name, except the following.

- The empty name: it is error `EMPTY_GROUP_NAME`.
- A name that starts with a digit or `-`, and a name that starts with `+` and a digit: they would be confused with numbers and relative numbers (`\g<-1>`, `\g<+1>` and so on), so they are error `INVALID_GROUP_NAME`.
  The digits here are the ASCII digits (`0` to `9`) that a reference reads as a number.
  A name that starts with a fullwidth digit or the like is not confused with a number in a reference, so it can be written (`(?<１>x)\k<１>`).
- A name that contains an unescaped `)`: `)` closes the group, so the name is not closed, and it is error `UNTERMINATED_GROUP_NAME` (`(?<a)b>x)`).

`+`, `-`, whitespace, symbols and non-ASCII characters can also be written in a name (`(?<dec-octet>x)`, `(?<a+>x)`, `(?<a b>x)`).
A name that ends with `+` or `-` and digits (`a-1` and so on) can also be defined.
However, in back references and conditionals, such a name written as it is is read as a name and a level, so it is referred to with the sign escaped (`(?<a-1>x)\k<a\-1>`; [References](./references.md#how-names-are-read)).

An escape in a name stands for a character as it does outside a name, and that character goes into the name ([Characters](./characters.md#escape-sequences)).
The name of `(?<\x61>x)` is `a`, and the name of `(?<a\)b>x)` is `a)b`.
The same holds for the escapes in the names of references (`\k<name>`, `\g<name>` and so on).

> **Test case**: `capture_simple`
>
> * `/(a)(b)/ =~ "ab"` => MATCH `[(0, 2), (0, 1), (1, 2)]`
> * `/(a(b))/ =~ "ab"` => MATCH `[(0, 2), (0, 2), (1, 2)]`
> * `/(a)|(b)/ =~ "b"` => MATCH `[(0, 1), nil, (0, 1)]`
> * `/()/ =~ ""` => MATCH `[(0, 0), (0, 0)]`
> * `/(?:a)(b)/ =~ "ab"` => MATCH `[(0, 2), (1, 2)]`

> **Test case**: `capture_group_count`
>
> * `/<PARENS*65536>/ =~ ""` => ERROR `TOO_MANY_CAPTURE_GROUPS` (onigmo=ERROR `"too many capture groups are specified"`)
>
> In Ruby, 32768 or more groups are also an error.

> **Test case**: `capture_named`
>
> * `/(?<x>a)/ =~ "a"` => MATCH `[(0, 1), (0, 1)]`
> * `/(?'x'a)/ =~ "a"` => MATCH `[(0, 1), (0, 1)]`
> * `/(?<x>a)(?<x>b)/ =~ "ab"` => MATCH `[(0, 2), (0, 1), (1, 2)]`
> * `/(?<a-b>x)/ =~ "x"` => MATCH `[(0, 1), (0, 1)]`
> * `/(?<x>a)(b)/ =~ "ab"` => MATCH `[(0, 2), (0, 1)]`
> * `/(?<x>a)(b)\1/ =~ "aba"` => ERROR `NUMBERED_REF_WITH_NAMED_GROUPS` (onigmo=ERROR `"numbered backref/call is not allowed. (use name)"`)
> * `/(?<>a)/ =~ "a"` => ERROR `EMPTY_GROUP_NAME` (onigmo=ERROR `"group name is empty"`)
> * `/(?<1a>x)/ =~ "x"` => ERROR `INVALID_GROUP_NAME` (onigmo=ERROR `"invalid group name <1a>"`)
> * `/(?<-a>x)/ =~ "x"` => ERROR `INVALID_GROUP_NAME` (onigmo=ERROR `"invalid group name <-a>"`)
> * `/(?<+1>x)/ =~ "x"` => ERROR `INVALID_GROUP_NAME` (onigmo=MATCH `[(0, 1), (0, 1)]`)
> * `/(?'+1'x)/ =~ "x"` => ERROR `INVALID_GROUP_NAME` (onigmo=MATCH `[(0, 1), (0, 1)]`)
> * `/(?<１>x)\k<１>/ =~ "xx"` => MATCH `[(0, 2), (0, 1)]` (onigmo=ERROR `"invalid group name <１>"`)
> * `/(?<１>x)\g<１>/ =~ "xx"` => MATCH `[(0, 2), (1, 2)]` (onigmo=ERROR `"invalid group name <１>"`)
> * `/(?<\x61>x)\k<a>/ =~ "xx"` => MATCH `[(0, 2), (0, 1)]` (onigmo=ERROR `"undefined name <a> reference"`)
> * `/(?<a\)b>x)\k<a\x29b>/ =~ "xx"` => MATCH `[(0, 2), (0, 1)]` (onigmo=ERROR `"invalid group name <a\)b>x)\k<a\x29b>>"`)
> * `/(?<+a>x)/ =~ "x"` => MATCH `[(0, 1), (0, 1)]`
> * `/(?<a b>x)/ =~ "x"` => MATCH `[(0, 1), (0, 1)]`
> * `/(?<a)b>x)/ =~ "x"` => ERROR `UNTERMINATED_GROUP_NAME` (onigmo=ERROR `"invalid group name <a)b>x)>"`)
>
> Names that start with `+` and a digit could be written in Onigmo ([`group_names_like_numbers`](./onigmo_quirks/group_names_like_numbers.md)).
> Names that start with a fullwidth digit were an error in Onigmo ([`non_ascii_digit_group_names`](./onigmo_quirks/non_ascii_digit_group_names.md)).
> In Onigmo, the escapes in a name were sometimes not interpreted, depending on the escaped character ([`escapes_in_group_names`](./onigmo_bugs/escapes_in_group_names.md)).

The value of a group becomes the range it read when the matching leaves the group.
When the matching enters a group, its value is cleared.
A back reference to a group from inside that group fails ([References](./references.md)).
A group in a repetition has the range read in the last iteration.
When what follows fails after the matching left the group and the matching backtracks, the value also goes back ([Rules of matching](./matching.md#backtracking)).

> **Test case**: `capture_values`
>
> * `/(a|b)*/ =~ "ab"` => MATCH `[(0, 2), (1, 2)]`
> * `/(?:(a)|b)*/ =~ "ab"` => MATCH `[(0, 2), (0, 1)]`
> * `/(a|ab)(c|bcd)(d*)/ =~ "abcd"` => MATCH `[(0, 4), (0, 1), (1, 4), (4, 4)]`
> * `/(a)|b/ =~ "b"` => MATCH `[(0, 1), nil]`
>
> In the second, the second iteration does not enter group 1, so the value of the first iteration stays.

## Non-capturing groups

`(?:X)` reads `X`.
It does not capture, and is used only to delimit the range of an alternation or of a quantifier.

## Atomic groups

`(?>X)` settles the way of reading `X` on the first way of reading that succeeds.
Even when what follows fails later, it does not go back to another way of reading `X`.
The captures made in `X` stay.

> **Test case**: `atomic_simple`
>
> * `/(?>a*)b/ =~ "aab"` => MATCH `[(0, 3)]`
> * `/(?>a*)a/ =~ "aa"` => NO MATCH
> * `/(?>a|ab)c/ =~ "abc"` => NO MATCH
> * `/(?>(a)|b)c/ =~ "ac"` => MATCH `[(0, 2), (0, 1)]`
>
> In the second, `a*` is settled on the way of reading that read two characters, so the following `a` cannot be read.
> In the third, it is settled on the way of reading that read `a`, so `ab` is not tried.

## Absence operator

`(?~X)` reads, of the ranges that start at the current position, one that does not contain a match of `X`.
A range contains a match of `X` when `X` can start reading at a position in the range (including both ends of the range) and finish reading at or before the end of the range.
Any way of reading `X` counts, and it does not depend on the order of the alternatives or on whether a quantifier is greedy or reluctant.
An empty range also contains a match of `X` if `X` matches the empty string at that position.
The longest range is tried first, and when what follows fails, the ranges shorter by one character at a time are tried.

`X` is read on the whole string, without splitting off the range.
The anchors and the lookaheads in `X` also see the string outside the range.
`X` only checks whether the range contains a match, so the captures made in `X` do not stay.

When `X` matches the empty string at every position (`(?~)`, `(?~a*)` and so on), every range contains a match of `X`, so `(?~X)` matches nowhere.
An `X` that matches the empty string only at certain positions, as `\z` and `\b`, excludes only the ranges that contain those positions.

In a lookbehind, `(?~X)` reads backward a range that ends at the current position.
`X` is also read backward.

> **Test case**: `absence_simple`
>
> * `/(?~ab)/ =~ "aab"` => MATCH `[(0, 2)]`
> * `/(?~ab)/ =~ "abc"` => MATCH `[(0, 1)]`
> * `/(?~ab)b/ =~ "aab"` => MATCH `[(0, 3)]`
> * `/(?~ab)c/ =~ "aabc"` => MATCH `[(2, 4)]`
> * `/\A(?~abc)\z/ =~ "abab"` => MATCH `[(0, 4)]`
> * `/(?~a|b)/ =~ "cab"` => MATCH `[(0, 1)]`
>
> The third can read `b` after the longest `aa`, so it succeeds as it is.
> The fourth fails from positions 0 and 1, because the ranges up to before `c` contain `ab`, and reads `b` from position 2.

> **Test case**: `absence_any_reading`
>
> * `/\A(?~ab|a)/ =~ "ab"` => MATCH `[(0, 0)]` (onigmo=MATCH `[(0, 1)]`)
> * `/\A(?~a|ab)/ =~ "ab"` => MATCH `[(0, 0)]`
> * `/\A(?~a+)/ =~ "aab"` => MATCH `[(0, 0)]` (onigmo=MATCH `[(0, 1)]`)
> * `/\A(?~a+?)/ =~ "aab"` => MATCH `[(0, 0)]`
> * `/(?~abc|ab)/ =~ "abc"` => MATCH `[(0, 1)]` (onigmo=MATCH `[(0, 2)]`)
>
> In the first, the range `a` also contains `a`, which the second alternative of `X` can read, so it reads the empty range.
> The second, with the order of the alternatives swapped, and the fourth, with the quantifier made reluctant, also read the same range.
> In Onigmo, depending on the order of the alternatives and on the quantifiers, it read ranges that contain a match of `X` ([`absence_range_contains_x`](./onigmo_bugs/absence_range_contains_x.md)).

> **Test case**: `absence_empty`
>
> * `/(?~)/ =~ "abc"` => NO MATCH (onigmo=MATCH `[(3, 3)]`)
> * `/(?~)/ =~ ""` => NO MATCH (onigmo=MATCH `[(0, 0)]`)
> * `/a(?~)/ =~ "a"` => NO MATCH (onigmo=MATCH `[(0, 1)]`)
> * `/a(?~)b/ =~ "ab"` => NO MATCH
> * `/(?~a*)/ =~ "bb"` => NO MATCH (onigmo=MATCH `[(2, 2)]`)
> * `/(?~.*)/ =~ "abcdef"` => NO MATCH (onigmo=MATCH `[(0, 3)]`)
>
> In Onigmo, it matched only at the end of the string, without checking `X` ([`empty_absence_matches_at_end`](./onigmo_bugs/empty_absence_matches_at_end.md)).
> `(?~.*)` read a range that contains a match of `X` even before the end of the string ([`absence_range_contains_x`](./onigmo_bugs/absence_range_contains_x.md)).

> **Test case**: `absence_anchors`
>
> * `/(?~\z)/ =~ "ab"` => MATCH `[(0, 1)]` (onigmo=MATCH `[(0, 2)]`)
> * `/(?~$)/ =~ "ab"` => MATCH `[(0, 1)]` (onigmo=MATCH `[(0, 2)]`)
> * `/(?~\b)/ =~ "ab"` => MATCH `[(1, 1)]` (onigmo=MATCH `[(1, 2)]`)
>
> In the first, the whole `ab` contains the match of `\z` at position 2, so it reads only `a`.
> In the third, every range that starts at position 0 contains the match of `\b` at position 0, so it tries from position 1.
> At position 1, the range that reads up to `b` contains the match of `\b` at position 2, and the empty range does not, so it reads the empty range.
> In Onigmo, the anchors in `X` saw the end of the range as the end of the string ([`absence_sees_shortened_end`](./onigmo_quirks/absence_sees_shortened_end.md)).

> **Test case**: `absence_captures`
>
> * `/(?~(a))/ =~ "bba"` => MATCH `[(0, 2), nil]` (onigmo=MATCH `[(0, 2), (2, 3)]`)
> * `/(?~(a))/ =~ "ba"` => MATCH `[(0, 1), nil]` (onigmo=MATCH `[(0, 1), (1, 2)]`)
>
> In Onigmo, the captures in `X` stayed, pointing outside the range of the match ([`absence_capture_leaks`](./onigmo_bugs/absence_capture_leaks.md)).

> **Test case**: `absence_backward`
>
> * `/(?<=\A(?~ab))c/ =~ "xac"` => MATCH `[(2, 3)]` (onigmo=ERROR `"invalid pattern in look-behind"`)
> * `/(?<=\A(?~ab))c/ =~ "abc"` => NO MATCH (onigmo=ERROR `"invalid pattern in look-behind"`)
>
> Writing the absence operator in a lookbehind is an extension of Naraku ([`unrestricted_lookbehind`](./naraku_extensions/unrestricted_lookbehind.md)).
