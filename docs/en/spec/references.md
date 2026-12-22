---
translation: ../../ja/spec/references.md
translation_sha256: 22cc03f3a7bc6b980453aeed2a78a00ac39e10874f4427abef0340ddd3b04e66
---
# References

This file describes the constructs that refer to capture groups.
They are back references, subexpression calls and conditionals.

## Referring to groups

A reference refers to a group by one of the following.

- Number: `1`, `2` and so on.
- Relative number: `-1` is the group right before the reference, on its left, and `+1` is the group right after the reference, on its right.
  `-n` and `+n` are the `n`th group counted from there.
- Name: the name given by `(?<name>...)`.

The number written in a number or a relative number goes up to 65535, the same as the limit on the number of groups.
When it is larger, or when the number of the group that `+n` refers to exceeds 65535, it is error `TOO_LARGE_CAPTURE_NUMBER`.

> **Test case**: `reference_number_bound`
>
> * `/\k<65535>/ =~ ""` => ERROR `UNDEFINED_GROUP` (onigmo=ERROR `"invalid backref number/name"`)
> * `/\k<65536>/ =~ ""` => ERROR `TOO_LARGE_CAPTURE_NUMBER` (onigmo=ERROR `"invalid backref number/name"`)
> * `/\g<65536>/ =~ ""` => ERROR `TOO_LARGE_CAPTURE_NUMBER` (onigmo=ERROR `"undefined group <65536> reference"`)
> * `/\g<-65536>/ =~ ""` => ERROR `TOO_LARGE_CAPTURE_NUMBER` (onigmo=ERROR `"invalid backref number/name"`)
> * `/(?(65536)a)/ =~ ""` => ERROR `TOO_LARGE_CAPTURE_NUMBER` (onigmo=ERROR `"invalid backref number/name"`)
> * `/(a)\g<+65535>/ =~ "a"` => ERROR `TOO_LARGE_CAPTURE_NUMBER` (onigmo=ERROR `"undefined group <65535> reference"`)
>
> The 65535 of the first can be read as a number, but there is no such group.
> The `+65535` of the last is the 65535th group to the right of the reference, and its number is 65536.

When the pattern has named groups, numbers and relative numbers cannot refer to groups (error `NUMBERED_REF_WITH_NAMED_GROUPS`; [Alternation and groups](./groups.md#captures)).
However, `\g<0>`, which calls the whole pattern, can be used even when there are named groups.
Referring to a group that does not exist is error `UNDEFINED_GROUP`.

A reference can also refer to a group to the right of the reference.
That group may have a value in places such as the next iteration of a repetition.

When there are several groups with the same name, each construct handles them as follows.

- A back reference tries to read the groups that have a value, in order from the larger number ([Back references](#back-references)).
- A subexpression call cannot refer to them ([Subexpression calls](#subexpression-calls)).
- A conditional holds if any one of them has a value ([Conditionals](#conditionals)).

When the matching result is looked up by a name, it gives the group with the largest number among the groups that have a value ([Rules of matching](./matching.md#matching-result)).

### How names are read

Back references (`\k<...>`, `\k'...'`) and conditionals (`(?(<...>)...)`, `(?('...')...)`) read up to the closing symbol (`>` or `'`), and then see whether there is a level ([Back references with levels](#back-references-with-levels)) at the end.
If the end is a `+` or `-` written without an escape followed by digits, that is the level, and what is before it is the name.
Otherwise, the whole is the name, including `+` and `-`.
`\k<a-1>` is the level -1 of the name `a`, and `\k<dec-octet>`, `\k<a+>` and `\k<a+1b>` are the names `dec-octet`, `a+` and `a+1b`.
The way of reading is decided only by the characters as written, not by the names in the pattern.

A name that ends with `+` or `-` and digits (e.g., `a-1`) is referred to by escaping the sign or a digit (`\k<a\-1>`).
This is because an escape in a name stands for a character ([Alternation and groups](./groups.md#captures)), and a character written with an escape is not read as a level.
`\k<a\-1+0>` is the level +0 of the name `a-1`.

Subexpression calls (`\g<...>`, `\g'...'`) have no levels, so the whole is the name whatever the end is (`\g<a-1>` calls the group with the name `a-1`).

> **Test case**: `ref_names_with_signs`
>
> * `/(?<dec-octet>x)\k<dec-octet>/ =~ "xx"` => MATCH `[(0, 2), (0, 1)]` (onigmo=ERROR `"invalid group name <dec-octet>>"`)
> * `/(?<a+>x)\k<a+>/ =~ "xx"` => MATCH `[(0, 2), (0, 1)]` (onigmo=ERROR `"invalid group name <a+>>"`)
> * `/(?<a+1b>x)\k<a+1b>/ =~ "xx"` => MATCH `[(0, 2), (0, 1)]` (onigmo=ERROR `"invalid group name <a+1b>>"`)
> * `/(?<a-b>x)?(?('a-b')y|z)/ =~ "z"` => MATCH `[(0, 1), nil]` (onigmo=ERROR `"invalid group name <a-b')y|z)>"`)
> * `/(?<a-1>x)\k<a-1>/ =~ "xx"` => ERROR `UNDEFINED_GROUP` (onigmo=ERROR `"undefined name <a> reference"`)
> * `/(?<a-1>x)\k<a\-1>/ =~ "xx"` => MATCH `[(0, 2), (0, 1)]` (onigmo=ERROR `"undefined name <a\> reference"`)
> * `/(?<a+1>x)\k<a+\x31>/ =~ "xx"` => MATCH `[(0, 2), (0, 1)]` (onigmo=ERROR `"invalid group name <a+\x31>>"`)
> * `/(?<a-1>x)\k<a\-1+0>/ =~ "xx"` => MATCH `[(0, 2), (0, 1)]` (onigmo=ERROR `"invalid group name <a\-1+0>>"`)
> * `/(?<a>x)(?<a-1>y)\k<a-1>/ =~ "xyy"` => NO MATCH
> * `/(?<a>x)(?<a-1>y)\k<a\-1>/ =~ "xyy"` => MATCH `[(0, 3), (0, 1), (1, 2)]` (onigmo=ERROR `"undefined name <a\> reference"`)
> * `/(?<a-1>x)\g<a-1>/ =~ "xx"` => MATCH `[(0, 2), (1, 2)]`
>
> The fifth is an error because there is no group with the name `a`.
> The ninth is the level -1 of the name `a`, and there is no depth shallower than depth 0, so it does not match.
> In Onigmo, the part from the first `+` or `-` in a name was read as a level, so back references and conditionals could not refer to names containing `+` or `-` ([`reference_names_cut_at_signs`](./onigmo_bugs/reference_names_cut_at_signs.md)).

## Back references

A back reference reads the string of the value of the group that it refers to.

| Construct | Group that it refers to |
|---|---|
| `\1` to `\9` | That number |
| Two or more digits, such as `\10` | That number, if the number is 1000 or less and the group with that number exists. Otherwise, not a back reference (see below) |
| `\k<n>`, `\k'n'` | The number `n` |
| `\k<-n>`, `\k<+n>` | Relative number |
| `\k<name>`, `\k'name'` | Name |

For two or more digits after `\`, all the digits that follow are read as one number.
If the number is 1000 or less and the group with that number exists, it is a back reference.
If the number exceeds 1000 or the group with that number does not exist, it is read as follows.

- If the first digit is `1` to `7`, up to three octal digits are read as an escape of one byte ([Characters](./characters.md#byte-escapes)), and the remaining digits are the characters as they are.
  For example, `\18` is 0x01 and `8`, and `\1234` is 0x53 and `4`.
- If the first digit is `8` or `9`, `\8` and `\9` are the characters of those digits, and the remaining digits are the characters as they are too (`\81` is `81`).

For example, if there are 1000 groups, `\1000` is a back reference to group 1000.
Even if there are 1001 groups, `\1001` is not a back reference but 0x40 (`@`) and `1`.

The one-digit `\1` to `\9` are always back references, and are an error if the group does not exist.

When the group that it refers to has no value, the back reference fails.
The value of a group is cleared on entering the group, so a back reference to a group from inside that group fails.

When the name refers to several groups with the same name, the back reference tries to read the groups that have a value, in order from the larger number, and settles on the first group that it could read.
Even if what follows fails after it settles, it does not go back to the other groups to read again.
If no group has a value, or none of them can be read, the back reference fails.
Written with unnamed groups and back references by numbers, it is the same as an alternation enclosed in an atomic group (`(?<n>a)(?<n>b)\k<n>` is the same as `(a)(b)(?>\2|\1)`).

Under `i`, it reads case-insensitively ([Case-insensitive matching](./case-folding.md)).
In a lookbehind, it reads backward.

> **Test case**: `back_ref_simple`
>
> * `/(a)\1/ =~ "aa"` => MATCH `[(0, 2), (0, 1)]`
> * `/(a)\1/ =~ "ab"` => NO MATCH
> * `/(a)\k<1>/ =~ "aa"` => MATCH `[(0, 2), (0, 1)]`
> * `/(a)(b)\k<-1>/ =~ "abb"` => MATCH `[(0, 3), (0, 1), (1, 2)]`
> * `/(?<n>a)\k<n>/ =~ "aa"` => MATCH `[(0, 2), (0, 1)]`
> * `/(a)?\1b/ =~ "b"` => NO MATCH
> * `/(a\1)/ =~ "aa"` => NO MATCH
> * `/(a\1?){4}/ =~ "aaaaaa"` => MATCH `[(0, 4), (3, 4)]`
> * `/(a)\2/ =~ "a"` => ERROR `UNDEFINED_GROUP` (onigmo=ERROR `"invalid backref number/name"`)
> * `/\8/ =~ "8"` => ERROR `UNDEFINED_GROUP` (onigmo=ERROR `"invalid backref number/name"`)
>
> In `(a\1?){4}`, the value is cleared when each iteration enters group 1, so `\1?` reads nothing.

> **Test case**: `back_ref_numbers`
>
> * `/\10/ =~ "\x08"` => MATCH `[(0, 1)]`
> * `/(a)\10/ =~ "a\x08"` => MATCH `[(0, 2), (0, 1)]`
> * `/\18/ =~ "\x018"` => MATCH `[(0, 2)]`
> * `/\1234/ =~ "S4"` => MATCH `[(0, 2)]`
> * `/\81/ =~ "81"` => MATCH `[(0, 2)]`
> * `/(a)(b)(c)(d)(e)(f)(g)(h)(i)(j)\10/ =~ "abcdefghijj"` => MATCH `[(0, 11), (0, 1), (1, 2), (2, 3), (3, 4), (4, 5), (5, 6), (6, 7), (7, 8), (8, 9), (9, 10)]`
> * `/\A<PARENS*1000>\1000\z/ =~ "@0"` => NO MATCH
> * `/\A<PARENS*1001>\1001\z/ =~ ""` => NO MATCH
>
> `<PARENS*1000>` is 1000 `()` in a row.
> `\1000` is a back reference to the empty group 1000, so it does not match `"@0"`.
> Even if there are 1001 groups, `\1001` is 0x40 (`@`) and `1`, so it does not match the empty string.

> **Test case**: `back_ref_forward`
>
> * `/\1(a)/ =~ "aa"` => NO MATCH
> * `/(?:\1b|(a))+/ =~ "aab"` => MATCH `[(0, 3), (0, 1)]`
> * `/(?:\k<+1>b|(a))+/ =~ "aab"` => MATCH `[(0, 3), (0, 1)]` (onigmo=ERROR `"undefined name <+1> reference"`)
> * `/(?:\k<n>b|(?<n>a))+/ =~ "aab"` => MATCH `[(0, 3), (0, 1)]` (onigmo=ERROR `"undefined name <n> reference"`)
>
> Referring to a group on the right by a relative number and by a name is an extension of Naraku ([`forward_and_relative_references`](./naraku_extensions/forward_and_relative_references.md)).

> **Test case**: `back_ref_duplicate_names`
>
> * `/(?<n>a)(?<n>b)\k<n>/ =~ "aba"` => MATCH `[(0, 3), (0, 1), (1, 2)]`
> * `/(?<n>a)(?<n>b)\k<n>/ =~ "abb"` => MATCH `[(0, 3), (0, 1), (1, 2)]`
> * `/(?<n>a)(?<n>b)?\k<n>/ =~ "aa"` => MATCH `[(0, 2), (0, 1), nil]`
> * `/(?<n>a)|(?<n>b)\k<n>/ =~ "bb"` => MATCH `[(0, 2), nil, (0, 1)]`
> * `/(?<n>a)(?<n>aa)\k<n>/ =~ "aaaa"` => MATCH `[(0, 4), (0, 1), (1, 3)]`
> * `/(?<n>a)(?<n>aa)\k<n>ab/ =~ "aaaaab"` => NO MATCH
> * `/(a)(aa)(?>\2|\1)ab/ =~ "aaaaab"` => NO MATCH
>
> In the first, `\k<n>` cannot read group 2 (`b`), which has the larger number, so it reads group 1 (`a`).
> In the sixth, `\k<n>` can read group 2 (`aa`) at position 3, so it settles on group 2.
> Even if the following `ab` fails, it does not go back to group 1.
> The seventh is the `\k<n>` of the sixth written with numbers and an atomic group, and the result is the same.

The value of a group is restored when a branch containing that group fails and the matching backtracks.
Both the beginning and the end of the value are restored.

> **Test case**: `back_ref_restored_captures`
>
> * `/(a(?:a|\1))b/ =~ "aaab"` => MATCH `[(1, 4), (1, 3)]` (onigmo=MATCH `[(0, 4), (0, 3)]`)
> * `/(a|b|){2}aa/ =~ "aa"` => MATCH `[(0, 2), (0, 0)]` (onigmo=MATCH `[(0, 2), (1, 0)]`)
>
> In the first, from position 0, `\1` refers to group 1, which has no value yet, so it fails, and `aab` is read from position 1.
> In Onigmo, the end of the group set in the failed branch stayed, and `\1` read `aa`.
> In the second, in Onigmo, the beginning of the group was after its end ([`failed_branch_keeps_captures`](./onigmo_bugs/failed_branch_keeps_captures.md)).

## Subexpression calls

A subexpression call reads the group that it refers to at its position.

| Construct | What it calls |
|---|---|
| `\g<0>`, `\g'0'` | The whole pattern |
| `\g<n>`, `\g'n'` | The group with the number `n` |
| `\g<-n>`, `\g<+n>` | The group with the relative number |
| `\g<name>`, `\g'name'` | The group with the name |

The group to call must be determined as one, so calling a name that several groups have is error `AMBIGUOUS_SUBEXP_CALL`.

The captures of the called group stay after the call (they are not restored to the values before the call).
A group can be only defined with `(?<name>...){0}`, and the value read by a call can be taken.
The flags such as `i` in the called group are those of the place where the group is written.

Calls can recurse.
The call depth is 0 at the beginning of the pattern, and gets deeper by one each time a call is entered.

> **Test case**: `call_simple`
>
> * `/(a|b)\g<1>/ =~ "ab"` => MATCH `[(0, 2), (1, 2)]`
> * `/(a)\g<-1>/ =~ "aa"` => MATCH `[(0, 2), (1, 2)]`
> * `/(a)\g<+1>(b)/ =~ "abb"` => MATCH `[(0, 3), (0, 1), (2, 3)]`
> * `/(?<d>\d+){0}\g<d>-\g<d>/ =~ "12-34"` => MATCH `[(0, 5), (3, 5)]`
> * `/(?<a>x)(?i:\g<a>)/ =~ "xX"` => NO MATCH
> * `/\A(?<p>a\g<p>?b)\z/ =~ "aabb"` => MATCH `[(0, 4), (0, 4)]`
> * `/\A(?:a|b\g<0>c)\z/ =~ "bbacc"` => NO MATCH
> * `/(?<n>a)(?<n>b)\g<n>/ =~ "aba"` => ERROR `AMBIGUOUS_SUBEXP_CALL` (onigmo=ERROR `"multiplex definition name <n> call"`)
> * `/(?:(?<n>a)|b\g<0>c)/ =~ "bac"` => MATCH `[(0, 3), (1, 2)]`
>
> `\A(?:a|b\g<0>c)\z` does not match, because the `\A` and `\z` of the called whole pattern do not hold in the middle of the string.
> The last checks that `\g<0>` can be used in a pattern that has a named group.

### Recursion at the same position

When the matching may follow calls and enter the same group (the whole pattern for `\g<0>`) again at the same position in the same direction, it is error `RECURSION_AT_SAME_POSITION`.
The position of the error is that of the first call in the pattern among the calls that make that recursion.

Whether it may enter again is decided conservatively on the pattern, independently of the string, by the following rules.
A pattern that is not an error by these rules has no recursion at the same position, so its matching ends.
Conversely, some patterns that these rules take as possibly entering again do not enter again in the actual matching, and they are errors too.
For example, in `((?!)\g<1>|b)`, `(?!)` always fails, so the matching never actually goes on to `\g<1>`, but this is an error because an assertion is taken as possibly holding.

- Every branch of an alternation and a conditional is taken as possibly passed, and every assertion is taken as possibly holding.
- The inside of a quantifier is taken as possibly read if the upper bound is not 0.
- What may match the empty string can be passed without reading a character.
  These are assertions, `\K`, the absence operator `(?~X)`, quantifiers with a lower bound of 0, back references and calls to groups that may match the empty string, and character classes containing the empty string ([String items](./classes.md#string-items-string_escapes)).
- The inside of a lookahead is read forward, and the inside of a lookbehind backward, from the current position.
  After a lookaround, the position goes back to where it was.
  The `X` of `(?~X)` is read in the same direction from the current position or beyond it.
- When reading backward, a run is read from its last element.

A way that follows calls back to the same group and direction is taken as possibly returning to the same position in either of the following cases.

- It can be passed without reading any character.
- It may read characters both forward and backward.
  How many characters it reads is not estimated, so what it read forward is taken as possibly read backward to go back.

A way that reads characters in only one direction advances the position each time it is followed, so the depth of the recursion is bounded by the length of the string, and the matching ends.
A pattern in which every way recurses without end, such as `(a\g<1>)`, is not an error either, and only does not match.

Only the groups and directions that the matching may enter are counted.
`(?<a>x\g<a>|y)` does not return to the same position forward, but it does when called from a lookbehind, because it then reads backward.
The matching does not enter a call inside `{0}`.

> **Test case**: `call_recursion_at_same_position`
>
> * `/\g<0>/ =~ "a"` => ERROR `RECURSION_AT_SAME_POSITION` (onigmo=ERROR `"never ending recursion"`)
> * `/(a|\g<1>)/ =~ "a"` => ERROR `RECURSION_AT_SAME_POSITION` (onigmo=ERROR `"never ending recursion"`)
> * `/(a?\g<1>|b)/ =~ "b"` => ERROR `RECURSION_AT_SAME_POSITION` (onigmo=ERROR `"never ending recursion"`)
> * `/((?=x)\g<1>|b)/ =~ "b"` => ERROR `RECURSION_AT_SAME_POSITION` (onigmo=ERROR `"never ending recursion"`)
> * `/((?!)\g<1>|b)/ =~ "b"` => ERROR `RECURSION_AT_SAME_POSITION` (onigmo=ERROR `"never ending recursion"`)
> * `/(?<a>(?=\g<a>)x)/ =~ "x"` => ERROR `RECURSION_AT_SAME_POSITION` (onigmo=ERROR `"never ending recursion"`)
> * `/(?<a>\g<b>|x)(?<b>\g<a>y)/ =~ "xy"` => ERROR `RECURSION_AT_SAME_POSITION` (onigmo=ERROR `"never ending recursion"`)
> * `/(a?)(\1\g<2>|b)/ =~ "b"` => ERROR `RECURSION_AT_SAME_POSITION` (onigmo=ERROR `"never ending recursion"`)
> * `/(?<a>x\g<a>|y)(?<=\g<a>)/ =~ "xy"` => ERROR `RECURSION_AT_SAME_POSITION` (onigmo=ERROR `"invalid pattern in look-behind"`)
> * `/(?<a>x(?<=(?=\g<a>)x))/ =~ "x"` => ERROR `RECURSION_AT_SAME_POSITION` (onigmo=ERROR `"never ending recursion"`)
> * `/(*string_escapes)([a\q{}]\g<1>|b)/ =~ "b"` => ERROR `RECURSION_AT_SAME_POSITION` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/\A(a\g<1>|b)\z/ =~ "aab"` => MATCH `[(0, 3), (0, 3)]`
> * `/(a)(\1\g<2>|b)/ =~ "aaab"` => MATCH `[(0, 4), (0, 1), (1, 4)]`
> * `/(?<=\g<1>)(a)/ =~ "aa"` => MATCH `[(1, 2), (1, 2)]`
> * `/(?<a>(?<=x)y\g<a>|z)/ =~ "xyz"` => MATCH `[(1, 3), (1, 3)]`
> * `/(*string_escapes)([a\q{bc}]\g<1>|d)/ =~ "ad"` => MATCH `[(0, 2), (0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(a|(?:\g<1>){0}b)/ =~ "b"` => MATCH `[(0, 1), (0, 1)]` (onigmo=ERROR `"never ending recursion"`)
> * `/\A(a\g<1>)/ =~ "aaa"` => NO MATCH (onigmo=ERROR `"never ending recursion"`)
>
> `(a?)(\1\g<2>|b)` is an error because `\1` may be the empty string.
> `(a)(\1\g<2>|b)` is not an error because `\1` always reads one character.
> `[a\q{}]` contains the empty string, so it can be passed without reading a character, and this is an error.
> `[a\q{bc}]` does not contain the empty string, so it always reads one or more characters.
> `(?<a>x(?<=(?=\g<a>)x))` reads `x` forward, then reads `x` backward in the lookbehind to go back, and calls `a` from the same position in the lookahead.
> The lookbehind of `(?<a>(?<=x)y\g<a>|z)` ends before the call and the position goes back, so the way reads only forward.
> The last two were errors in Onigmo.
> Onigmo also counted the calls that the matching does not enter, and made the recursions without end an error too ([`terminating_recursion`](./naraku_extensions/terminating_recursion.md)).

### Back references with levels

`\k<name+n>` and `\k<name-n>` (they can also be written with numbers) read the value of the group at the place where the call depth differs by `n` from that at the position of the reference.
`\k<name+0>` is the value at the same depth as the reference.
If the group has no value at that depth, the back reference fails.
A level can be written in the range that fits in a 32-bit signed integer.
The `n` of `+n` can be written up to 2147483647, and the `n` of `-n` up to 2147483648.
If it is larger, it is error `TOO_LARGE_CAPTURE_DEPTH`.
The same goes for the levels of conditionals ([Conditionals](#conditionals)).
When there are several groups with the same name, the back reference tries to read the groups that have a value at that depth, in order from the larger number, as a back reference by a name does.

A group holds a value for each call depth.
The value is updated by the captures made at that depth, and restored by backtracking as the other values are.
The captures made by an earlier call at the same depth also stay as the value at that depth.

> **Test case**: `back_ref_level`
>
> * `/\A(?<a>|.|(?:(?<b>.)\g<a>\k<b+0>))\z/ =~ "abcba"` => MATCH `[(0, 5), (0, 5), (1, 2)]`
> * `/(?<x>(?<b>a)|c){0}\g<x>\g<x>\k<b+1>/ =~ "aca"` => MATCH `[(0, 3), (1, 2), (0, 1)]`
> * `/(?<x>(?<b>a)|c){0}\g<x>\g<x>\k<b+1>/ =~ "acc"` => NO MATCH
> * `/(?<x>.)\g<x>\k<x+0>/ =~ "aba"` => MATCH `[(0, 3), (1, 2)]` (onigmo=NO MATCH)
> * `/(?<x>a)\k<x+1>/ =~ "aa"` => NO MATCH
> * `/(?<x>(?<a>a)|(?<a>b)){0}(?<a>c)\g<x>\k<a+0>/ =~ "cac"` => MATCH `[(0, 3), (1, 2), (1, 2), nil, (0, 1)]`
> * `/(?<x>(?<a>a)|(?<a>b)){0}(?<a>c)\g<x>\k<a+1>/ =~ "caa"` => MATCH `[(0, 3), (1, 2), (1, 2), nil, (0, 1)]`
> * `/(?<x>(?<a>a)(?<a>b)){0}\g<x>\k<a+1>/ =~ "aba"` => MATCH `[(0, 3), (0, 2), (0, 1), (1, 2)]` (onigmo=NO MATCH)
>
> The first reads `b` at each depth of the recursion with `\k<b+0>` at the same depth, and matches a palindrome.
> In the second, the second call does not set `b`, but the `a` of the first call stays as the value at depth 1.
> The fourth reads the value of the group `x` at depth 0 (`a`).
> The value of the group `x` is `b`, with which the call overwrote it.
> This did not match in Onigmo ([`level_reference_after_call`](./onigmo_bugs/level_reference_after_call.md)).
> In the sixth and the seventh, there are three groups with the name `a`.
> The group with a value at depth 0 is group 4 (`c`), and the group with a value at depth 1 is group 2 (`a`) in the call, so `\k<a+0>` reads `c` and `\k<a+1>` reads `a`.
> In the eighth, group 3 (`b`), which has a value at depth 1, cannot be read, so it reads group 2 (`a`).
> Onigmo read only the value set most recently at that depth, and did not try the other groups ([`level_reference_after_call`](./onigmo_bugs/level_reference_after_call.md)).

> **Test case**: `back_ref_level_bound`
>
> * `/(?<x>a)\k<x+1001>/ =~ "aa"` => NO MATCH
> * `/(?<x>a)\k<x+2147483647>/ =~ "aa"` => NO MATCH
> * `/(?<x>a)\k<x+2147483648>/ =~ "aa"` => ERROR `TOO_LARGE_CAPTURE_DEPTH` (onigmo=ERROR `"too big number"`)
> * `/(?<x>a)\k<x-2147483648>/ =~ "aa"` => NO MATCH (onigmo=ERROR `"too big number"`)
> * `/(?<x>a)\k<x-2147483649>/ =~ "aa"` => ERROR `TOO_LARGE_CAPTURE_DEPTH` (onigmo=ERROR `"too big number"`)
> * `/(?<x>a)(?(<x+2147483648>)b)/ =~ "ab"` => ERROR `TOO_LARGE_CAPTURE_DEPTH` (onigmo=ERROR `"too big number"`)
>
> A large level can be written too, but there is no value at that depth, so it does not match.

## Conditionals

`(?(cond)X|Y)` reads `X` if the group of the condition has a value, and `Y` if it does not.
`(?(cond)X)` is the one whose `Y` is empty.
A `|` in a group in a branch is not a separator of the conditional, so an alternation wrapped in a group (`(?:a|b)`) is one branch.
Three or more branches are error `TOO_MANY_CONDITIONAL_BRANCHES`.

| Condition | Group that it refers to |
|---|---|
| `(1)` | Number |
| `(-1)`, `(+1)` | Relative number |
| `(<name>)`, `('name')` | Name |
| `(1+0)`, `(<name-1>)` and so on | With a level (a level can be put on any of a number, a relative number and a name) |

When there are several groups with the same name, the condition holds if any one of them has a value.
A condition with a level looks at the value of the group at the same depth as a back reference with a level does, and holds if there is a value at that depth ([Back references with levels](#back-references-with-levels)).

> **Test case**: `conditional_simple`
>
> * `/(a)?(?(1)b|c)/ =~ "ab"` => MATCH `[(0, 2), (0, 1)]`
> * `/(a)?(?(1)b|c)/ =~ "c"` => MATCH `[(0, 1), nil]`
> * `/(a)?(?(1)b)/ =~ "x"` => MATCH `[(0, 0), nil]`
> * `/(?<n>a)?(?(<n>)b|c)/ =~ "c"` => MATCH `[(0, 1), nil]`
> * `/(?<n>a)?(?('n')b|c)/ =~ "ab"` => MATCH `[(0, 2), (0, 1)]`
> * `/(?(1)b|c)(a)/ =~ "ca"` => MATCH `[(0, 2), (1, 2)]`
> * `/(a)?(?(1)b|c|d)/ =~ "c"` => ERROR `TOO_MANY_CONDITIONAL_BRANCHES` (onigmo=ERROR `"invalid conditional pattern"`)

> **Test case**: `conditional_level`
>
> * `/(a)(?(1+0)b|c)/ =~ "ab"` => MATCH `[(0, 2), (0, 1)]` (onigmo=ERROR `"invalid char in group name <1+0>"`)
> * `/(?<n>a)(?(<n-1>)b|c)/ =~ "ac"` => MATCH `[(0, 2), (0, 1)]` (onigmo=NO MATCH)
> * `/(?<x>(?<n>a)|c){0}\g<x>(?(<n+1>)b|d)/ =~ "ab"` => MATCH `[(0, 2), (0, 1), (0, 1)]`
> * `/(?<x>(?<n>a)|c){0}\g<x>(?(<n+0>)b|d)/ =~ "ad"` => MATCH `[(0, 2), (0, 1), (0, 1)]` (onigmo=NO MATCH)
>
> In the second, there is no depth one shallower than depth 0, so the group `n` has no value at that depth, and `c` is read.
> In the fourth, the value of the group `n` was set in the call at depth 1, and there is no value at depth 0, so `d` is read.
> Onigmo read and discarded the level of a condition enclosed in `<...>`, and looked only at whether the group had a value.
> A condition of a number that is not enclosed could not have a level ([`level_ignored_in_conditions`](./onigmo_bugs/level_ignored_in_conditions.md)).

> **Test case**: `conditional_relative`
>
> * `/(a)(?(-1)b|c)/ =~ "ab"` => MATCH `[(0, 2), (0, 1)]` (onigmo=ERROR `"invalid conditional pattern"`)
> * `/(?(+1)b|c)(a)/ =~ "ca"` => MATCH `[(0, 2), (1, 2)]` (onigmo=ERROR `"invalid conditional pattern"`)
>
> Conditions by relative numbers are an extension of Naraku ([`forward_and_relative_references`](./naraku_extensions/forward_and_relative_references.md)).

> **Test case**: `conditional_duplicate_names`
>
> * `/(?<n>a)?(?<n>b)?(?(<n>)yes|no)/ =~ "byes"` => MATCH `[(0, 4), nil, (0, 1)]` (onigmo=NO MATCH)
> * `/(?<n>a)?(?<n>b)?(?(<n>)yes|no)/ =~ "ayes"` => MATCH `[(0, 4), (0, 1), nil]`
> * `/(?<n>a)?(?<n>b)?(?(<n>)yes|no)/ =~ "no"` => MATCH `[(0, 2), nil, nil]`
>
> In Onigmo, only the leftmost group was looked at ([`duplicate_names_resolution`](./onigmo_bugs/duplicate_names_resolution.md)).

> **Test case**: `conditional_group_branch`
>
> * `/(a)(?(1)(?:b|c))/ =~ "ac"` => MATCH `[(0, 2), (0, 1)]` (onigmo=NO MATCH)
>
> In Onigmo, `(?(1)(?:b|c))` was read as `(?(1)b|c)` ([`conditional_branch_misparse`](./onigmo_bugs/conditional_branch_misparse.md)).
