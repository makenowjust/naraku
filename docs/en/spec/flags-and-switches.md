---
translation: ../../ja/spec/flags-and-switches.md
translation_sha256: fa106096899c50c458cf88bbbec0745e6e1eed7e8389796629bd197830fc9a0f
---
# Flags and switches

This file describes the constructs that change the settings of matching.
They are the flags, the inline flags, the switches `(*name)`, the resource limit switches, the implementation settings `(**name)` and the whitespace and comments of the `x` flag.

## Flags

| Flag | Meaning |
|---|---|
| `i` | Case-insensitive ([Case-insensitive matching](./case-folding.md)) |
| `m` | `.` also matches a newline ([Characters](./characters.md#dot)) |
| `x` | Ignores the whitespace and comments of the pattern ([Whitespace and comments](#whitespace-and-comments) below) |
| `a` | Limits the character types, the word boundaries and the POSIX brackets to ASCII characters ([Character classes](./classes.md)) |
| `u` | Includes non-ASCII characters in the character types, the word boundaries and the POSIX brackets |
| `d` | Puts the character types, the word boundaries and the POSIX brackets back to the default |

`i`, `m` and `x` can also be written as flags of a regexp literal of Ruby (`/.../i`).
The other flags can be written only as inline flags.
`/.../u` and so on of a regexp literal of Ruby are encoding flags, and are different from the inline flag `u` ([Encodings](./encoding.md#pattern-encoding)).
`a`, `u` and `d` choose one of them, and when they are put in a row at the same place, the last one applies.

> **Test case**: `flag_char_types`
>
> * `/(?a)\w/ =~ "é"` => NO MATCH
> * `/(?u)\w/ =~ "é"` => MATCH `[(0, 2)]`
> * `/(?d)\w/ =~ "é"` => NO MATCH
> * `/(?a)[[:alpha:]]/ =~ "é"` => NO MATCH
> * `/(?au)\w/ =~ "é"` => MATCH `[(0, 2)]`
> * `/(?ua)\w/ =~ "é"` => NO MATCH

## Inline flags

`(?flags-flags)` turns on the flags before `-` and turns off the flags after it, from there to the end of the group enclosing it (the pattern if there is none).
`(?flags-flags:X)` changes the flags only in `X`.

A change by `(?flags)` applies across the `|` of an alternation.
`a(?i)b|c` is the same as `a(?i:b|c)`.

Only `i`, `m` and `x` can be written after `-`.
Turning off another flag is error `NON_BOOLEAN_INLINE_FLAG`.
A character that is not a flag is error `UNDEFINED_INLINE_FLAG`.

> **Test case**: `flag_inline`
>
> * `/(?i)a/ =~ "A"` => MATCH `[(0, 1)]`
> * `/(?i:a)b/ =~ "Ab"` => MATCH `[(0, 2)]`
> * `/(?i:a)b/ =~ "AB"` => NO MATCH
> * `/a(?i)b/ =~ "aB"` => MATCH `[(0, 2)]`
> * `/(?i)a(?-i)b/ =~ "AB"` => NO MATCH
> * `/(?i)a(?-i:b)/ =~ "Ab"` => MATCH `[(0, 2)]`
> * `/(?:(?i)a)b/ =~ "AB"` => NO MATCH
> * `/a(?i)b|c/ =~ "aC"` => MATCH `[(0, 2)]`
> * `/a(?i)b|c/ =~ "C"` => NO MATCH
> * `/(?i-i)a/ =~ "A"` => NO MATCH
> * `/(?m)./ =~ "\n"` => MATCH `[(0, 1)]`
> * `/(?-a)a/ =~ "a"` => ERROR `NON_BOOLEAN_INLINE_FLAG` (onigmo=ERROR `"undefined group option"`)
> * `/(?z)a/ =~ "a"` => ERROR `UNDEFINED_INLINE_FLAG` (onigmo=ERROR `"undefined group option"`)

## Switches

`(*name)` is a switch that changes a feature.
`(*name=off)` puts it back to the default.
A switch with a value is written `(*name=value)`.

| Switch | Feature |
|---|---|
| `(*class_sets)` | Treats a character class as a set of characters and strings ([Character classes](./classes.md#sets-containing-strings-class_sets)) |
| `(*string_escapes)` | Reads an escape that writes several characters as a string, and allows string items in a character class ([Characters](./characters.md#unicode-escapes), [Character classes](./classes.md#string-items-string_escapes)) |
| `(*unicode_consistent)` | Uses, in a non-Unicode encoding, the charset made from the mapping to Unicode ([Encodings](./encoding.md)) |
| `(*strict_escapes)` | Makes the unknown escapes of alphanumerics an error ([Characters](./characters.md#unknown-escapes)) |
| `(*grapheme_cluster_boundaries)` | Makes `\y` match at grapheme cluster boundaries, and `\Y` at positions that are not boundaries ([Assertions](./assertions.md#grapheme-cluster-boundaries)) |
| `(*strict_assertion_quantifiers)` | Makes quantifiers on anchors and lookarounds an error ([Repetition](./quantifiers.md#what-cannot-be-repeated)) |
| `(*character_names)` | Reads `\N{name}` as standing for a character by its character name ([Characters](./characters.md#character-names)) |
| `(*possessive_intervals)` | Reads `+` after an interval (of the form `{n,m}`) as the possessive marker ([Repetition](./quantifiers.md#quantifiers)) |
| `(*strict_class_ranges)` | Reads `-` right after a nested class in a character class as the form of a range, and makes it an error ([Character classes](./classes.md#ranges-and-nested-classes)) |
| `(*case_fold=value)` | Chooses the kind of the case folding of `i`. `full` (full case folding; the default) or `simple` (simple case folding) ([Case-insensitive matching](./case-folding.md#case-folding)) |
| `(*case_fold_locale=value)` | Chooses the locale of the case folding of `i`. One of `none` (the default), `tr`, `az`, `lt` and `ascii` ([Case-insensitive matching](./case-folding.md#case-folding)) |

Switches can be written only at the head of the pattern and at the head of a group.
However, the resource limit switches and the implementation settings `(**name)` can be written only at the head of the whole pattern ([Resource limit switches](#resource-limit-switches), [Implementation settings](#implementation-settings)).
The scope of a switch is the whole of that pattern or group.
Switches can be put in a row (`(*class_sets)(*strict_escapes)`).
Writing one at the head of a branch of an alternation, in the middle of a group or after an inline flag `(?i)` is error `MISPLACED_SWITCH`.
Under the `x` flag, the position reached by skipping the whitespace and comments at the head is also the head.
`( *name)`, with whitespace between `(` and `*`, is not a switch even under the `x` flag, and the `*` right after `(` has nothing to repeat, so it is error `NOTHING_TO_REPEAT`.
A name that does not exist is error `UNDEFINED_SWITCH`.
When the value of a switch is invalid (`(*class_sets=on)`, `(*case_fold)` without a value and so on), it is error `INVALID_SWITCH_VALUE`.

The switches at the place where the group is written apply to a group that a subexpression call reads.

> **Test case**: `switch_position`
>
> * `/(*class_sets)(?i)a/ =~ "A"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/a(?:(*class_sets)b|c)/ =~ "ac"` => MATCH `[(0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*class_sets=off)a/ =~ "a"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/ (*class_sets)a/x =~ "a"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(?i)(*class_sets)a/ =~ "A"` => ERROR `MISPLACED_SWITCH` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/a(*class_sets)b/ =~ "ab"` => ERROR `MISPLACED_SWITCH` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/a(?:b|(*class_sets)c)/ =~ "ac"` => ERROR `MISPLACED_SWITCH` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*nope)a/ =~ "a"` => ERROR `UNDEFINED_SWITCH` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/( *class_sets)a/x =~ "a"` => ERROR `NOTHING_TO_REPEAT` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> The switches are an extension of Naraku ([`switches`](./naraku_extensions/switches.md)).

> **Test case**: `switch_scope`
>
> * `/(*string_escapes)(?:(*class_sets)[\p{RGI_Emoji}])|[a]/ =~ "a"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)(?:(*class_sets)a)|[\p{RGI_Emoji}]/ =~ "a"` => ERROR `CLASS_SETS_REQUIRED` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> In the second, `(*class_sets)` applies only inside the group, so the property of strings outside it is an error.
> The `(*string_escapes)` at the head applies to the whole pattern.

## Resource limit switches

There are also switches of the form `(*name=value)` that lower resource limits.
The name is the name of the limit.
Every engine follows these switches.

| Switch | Limit |
|---|---|
| `(*max_interval_bound=value)` | The limit on the numbers of intervals ([Repetition](./quantifiers.md#interval-syntax)) |
| `(*max_parse_depth=value)` | The limit on the depth of the nesting of groups and character classes |
| `(*timeout=value)` | The timeout of matching (seconds) |

A value is written only with ASCII decimal digits.
Signs, units and separators cannot be written.
Only the value of `(*timeout=value)` can also be written with a fraction, as with `Regexp.timeout`.
Up to nine digits can be written after the decimal point (`(*timeout=0.5)`, `(*timeout=0.000000001)`).
Digits are required both before and after the decimal point.

The limits of parsing and compiling start from the value at compile time, and become, in the order in which the switches are written, the smaller of the value so far and the value of the switch.
A value of a switch larger than the value so far is not an error, and the limit stays at the value so far.
A pattern never relaxes a limit.
Of the resource limit switches, only `(*timeout=value)` is used in matching.
If there is a timeout at match time, that value is used, even if it is larger than the value of the switch.
If there is none, the value decided at compile time is used.
A timeout applies to each single search ([Search](./matching.md#search)).
When successive matches ([Successive matches](./matching.md#successive-matches)) are taken, the same timeout applies to each of the repeated searches.
A search is aborted where it exceeds the timeout, and ends with error `MATCH_TIMEOUT`.
The result of an aborted search is not that there is no match.
Whether a search exceeds the timeout depends on the speed of the machine and of the engine.
For the switches other than `(*timeout=value)`, 0 is also a valid value (a pattern with `(*max_parse_depth=0)` cannot have groups).

The resource limit switches can be written only in the run of switches at the head of the whole pattern.
In that run, they can be mixed in any order with feature switches and implementation settings ([Implementation settings](#implementation-settings)).
Writing one outside the run of switches at the head of the whole pattern is error `MISPLACED_SWITCH`.
When a switch of the same limit is written twice or more, the smaller value applies.

When there is no value, when the value contains a character that is not a digit, or when the value is larger than the limit can take, it is error `INVALID_SWITCH_VALUE`.
The limits of numbers can take values up to 4294967295, and `(*timeout=value)` up to 18446744073.709551615 seconds.
For `(*timeout=value)`, ten or more digits after the decimal point and a value of 0 (`0`, `0.0` and so on) are errors too.

> **Test case**: `limit_switch_lowers`
>
> * `/(*max_interval_bound=10)a{10}/ =~ "aaaaaaaaaa"` => MATCH `[(0, 10)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*max_interval_bound=10)a{11}/ =~ "a"` => ERROR `TOO_LARGE_NUMBER_IN_QUANTIFIER` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*max_interval_bound=0)a{0}b/ =~ "b"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*max_interval_bound=0)a{1}/ =~ "a"` => ERROR `TOO_LARGE_NUMBER_IN_QUANTIFIER` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*max_parse_depth=1)a(b)/ =~ "ab"` => MATCH `[(0, 2), (1, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*max_parse_depth=1)a(b(c))/ =~ "abc"` => ERROR `PARSE_DEPTH_LIMIT_EXCEEDED` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*max_parse_depth=0)ab*/ =~ "abb"` => MATCH `[(0, 3)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*max_parse_depth=0)(a)/ =~ "a"` => ERROR `PARSE_DEPTH_LIMIT_EXCEEDED` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> The resource limit switches are an extension of Naraku ([`execution_settings`](./naraku_extensions/execution_settings.md)).

> **Test case**: `limit_switch_host_limit`
>
> * `/(*max_interval_bound=200000)a{100001}/ =~ "a"` => ERROR `TOO_LARGE_NUMBER_IN_QUANTIFIER` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*max_parse_depth=4294967295)a(b)/ =~ "ab"` => MATCH `[(0, 2), (1, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> A value larger than the value at compile time is not an error, and does not relax the limit either.
> The limit on the numbers of intervals stays at the default 100000.

> **Test case**: `limit_switch_timeout`
>
> * `/(*timeout=1)a/ =~ "a"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*timeout=0.5)a/ =~ "a"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*timeout=30.000000001)a/ =~ "a"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)

> **Test case**: `limit_switch_position`
>
> * `/(*class_sets)(*max_parse_depth=2)(?i)[a]/ =~ "A"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*max_parse_depth=1)(*class_sets)(*timeout=1)[a]/ =~ "a"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/a(*max_parse_depth=1)/ =~ "a"` => ERROR `MISPLACED_SWITCH` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(?:(*max_parse_depth=1)a)/ =~ "a"` => ERROR `MISPLACED_SWITCH` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(?i)(*max_parse_depth=1)a/ =~ "a"` => ERROR `MISPLACED_SWITCH` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/x(?-mix:(*max_parse_depth=1)a)/ =~ "xa"` => ERROR `MISPLACED_SWITCH` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*max_parse_depth=1)(*max_parse_depth=2)a(b(c))/ =~ "abc"` => ERROR `PARSE_DEPTH_LIMIT_EXCEEDED` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*max_parse_depth=2)(*max_parse_depth=1)a(b(c))/ =~ "abc"` => ERROR `PARSE_DEPTH_LIMIT_EXCEEDED` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*timeout=1)(*class_sets)(*timeout=2)a/ =~ "a"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> The sixth is the form of a pattern that Ruby embedded with `/x#{re}/`.
> A resource limit switch at the head of the embedded pattern is at the head of a group, so it is an error.

> **Test case**: `limit_switch_value`
>
> * `/(*max_parse_depth=4294967295)a/ =~ "a"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*max_parse_depth=4294967296)a/ =~ "a"` => ERROR `INVALID_SWITCH_VALUE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*max_parse_depth)a/ =~ "a"` => ERROR `INVALID_SWITCH_VALUE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*max_parse_depth=)a/ =~ "a"` => ERROR `INVALID_SWITCH_VALUE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*max_parse_depth=off)a/ =~ "a"` => ERROR `INVALID_SWITCH_VALUE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*max_parse_depth=-1)a/ =~ "a"` => ERROR `INVALID_SWITCH_VALUE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*max_parse_depth=1_000)a/ =~ "a"` => ERROR `INVALID_SWITCH_VALUE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*max_parse_depth=1.0)a/ =~ "a"` => ERROR `INVALID_SWITCH_VALUE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*max_parse_depth=１)a/ =~ "a"` => ERROR `INVALID_SWITCH_VALUE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*max_parse_depth= 1)a/x =~ "a"` => ERROR `INVALID_SWITCH_VALUE` (onigmo=ERROR `"target of repeat operator is not specified"`)

> **Test case**: `limit_switch_timeout_value`
>
> * `/(*timeout=0)a/ =~ "a"` => ERROR `INVALID_SWITCH_VALUE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*timeout=0.0)a/ =~ "a"` => ERROR `INVALID_SWITCH_VALUE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*timeout=0.000000000)a/ =~ "a"` => ERROR `INVALID_SWITCH_VALUE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*timeout=0.0000000001)a/ =~ "a"` => ERROR `INVALID_SWITCH_VALUE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*timeout=.5)a/ =~ "a"` => ERROR `INVALID_SWITCH_VALUE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*timeout=5.)a/ =~ "a"` => ERROR `INVALID_SWITCH_VALUE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*timeout=1.2.3)a/ =~ "a"` => ERROR `INVALID_SWITCH_VALUE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*timeout=1e3)a/ =~ "a"` => ERROR `INVALID_SWITCH_VALUE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*timeout=18446744073.709551616)a/ =~ "a"` => ERROR `INVALID_SWITCH_VALUE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*match_timeout_ns=1000000000)a/ =~ "a"` => ERROR `UNDEFINED_SWITCH` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> 0 cannot be written as a timeout.
> From the tenth digit after the decimal point, the value is finer than nanoseconds, so it cannot be written.

## Implementation settings

`(**name)` and `(**name=value)` are implementation settings.
They are settings of each engine, and the engine decides the meanings of the names and the values.
An engine emits a warning for an implementation setting with a name that it does not know, and ignores it.
The value of a name that it does not know can be any characters up to `)`.
A name is written with one or more ASCII letters, digits and `_`.
Those without a name (`(**)`, `(**=1)`) and those whose name contains other characters (`(***foo)`, `(**foo-bar)`) are error `UNDEFINED_SWITCH`, as is a name for which there is no `(*name)`.

The implementation settings can also be written only in the run of switches at the head of the whole pattern.
In that run, they can be mixed in any order with feature switches and resource limit switches.
Writing one outside the run of switches at the head of the whole pattern is error `MISPLACED_SWITCH`, even with a name that the engine does not know.
Writing the same implementation setting twice or more is not an error, and the engine decides which value applies.

Writing the name of a switch of the specification (a feature switch or a resource limit switch) as `(**name)` is error `WRONG_SWITCH_FORM`.
A switch of the specification is never ignored as an unknown implementation setting.
Writing a name that the engine knows as an implementation setting as `(*name)` is also error `WRONG_SWITCH_FORM`.
See [`execution_settings`](./naraku_extensions/execution_settings.md) for the implementation settings that Naraku knows.

> **Test case**: `implementation_setting`
>
> * `/(**foo)a/ =~ "a"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(**foo=bar baz)a/ =~ "a"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(**foo)(**foo)a/ =~ "a"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(**foo)(*class_sets)(*max_parse_depth=1)[a]/ =~ "a"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/a(**foo)/ =~ "a"` => ERROR `MISPLACED_SWITCH` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(?:(**foo)a)/ =~ "a"` => ERROR `MISPLACED_SWITCH` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(**foo/ =~ "a"` => ERROR `UNTERMINATED_SWITCH` (onigmo=ERROR `"target of repeat operator is not specified"`, onigmo/prism=ERROR `"end pattern with unmatched parenthesis"`)
>
> An implementation setting with a name that the engine does not know is only ignored, even when written twice.
> The implementation settings are an extension of Naraku ([`execution_settings`](./naraku_extensions/execution_settings.md)).

> **Test case**: `implementation_setting_name`
>
> * `/(**Foo_2)a/ =~ "a"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(**)a/ =~ "a"` => ERROR `UNDEFINED_SWITCH` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(**=1)a/ =~ "a"` => ERROR `UNDEFINED_SWITCH` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(***foo)a/ =~ "a"` => ERROR `UNDEFINED_SWITCH` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(**foo-bar)a/ =~ "a"` => ERROR `UNDEFINED_SWITCH` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(**foo bar=1)a/ =~ "a"` => ERROR `UNDEFINED_SWITCH` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> A name containing other characters is an error, and is not ignored as a name that the engine does not know.

> **Test case**: `implementation_setting_wrong_form`
>
> * `/(**max_parse_depth=1)a/ =~ "a"` => ERROR `WRONG_SWITCH_FORM` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(**timeout=1)a/ =~ "a"` => ERROR `WRONG_SWITCH_FORM` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(**class_sets)a/ =~ "a"` => ERROR `WRONG_SWITCH_FORM` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(**case_fold=simple)a/ =~ "a"` => ERROR `WRONG_SWITCH_FORM` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> The names of the switches of the specification cannot be written in the form of an implementation setting.

## Whitespace and comments

Under the `x` flag, the whitespace of the pattern (space, `\t`, `\n`, `\v`, `\f`, `\r`) is ignored, and the part from `#` to the end of the line is ignored as a comment.
Whitespace and `#` in a character class are not ignored.
A space (0x20) can be read by escaping it, as in `\ `.

`(?#...)` is a comment regardless of the `x` flag.
It ends at `)`, and does not nest.

In a comment, a `\` is skipped together with the next character.
It is not interpreted as an escape, so an invalid escape (`\x`, `\cあ` and so on) is not an error either.
`\)` in `(?#...)` does not close the comment.

> **Test case**: `flag_extended`
>
> * `/a b/x =~ "ab"` => MATCH `[(0, 2)]`
> * `/a\ b/x =~ "a b"` => MATCH `[(0, 3)]`
> * `/a#c/x =~ "a"` => MATCH `[(0, 1)]`
> * `/a[ b]/x =~ "a "` => MATCH `[(0, 2)]`
> * `/(?x:a b)c/ =~ "abc"` => MATCH `[(0, 3)]`
> * `/(?x)a b(?-x) c/ =~ "ab c"` => MATCH `[(0, 4)]`
> * `/(?:(?x))a#b/ =~ "a#b"` => MATCH `[(0, 3)]` (onigmo=MATCH `[(0, 1)]`)
> * `/a(?#x)b/ =~ "ab"` => MATCH `[(0, 2)]`
> * `/(?#a/ =~ "a"` => ERROR `UNTERMINATED_GROUP` (onigmo=ERROR `"end pattern in group"`)
> * `/a<VT>b/x =~ "ab"` => MATCH `[(0, 2)]` (onigmo=NO MATCH)
> * `/a<VT>b/x =~ "a\vb"` => NO MATCH (onigmo=MATCH `[(0, 3)]`)
> * `/a\vb/x =~ "a\vb"` => MATCH `[(0, 3)]`
>
> In the seventh, in Onigmo, `#b` was removed as a comment even after the group was closed ([`extend_flag_after_group`](./onigmo_bugs/extend_flag_after_group.md)).
> In the tenth and the eleventh, Onigmo did not ignore the vertical tab (0x0B), and read it as a character ([`vertical_tab_in_extended_mode`](./onigmo_bugs/vertical_tab_in_extended_mode.md)).

> **Test case**: `flag_comment_escapes`
>
> * `/a(?#\))b/ =~ "ab"` => MATCH `[(0, 2)]`
> * `/a(?#\x)b/ =~ "ab"` => MATCH `[(0, 2)]` (onigmo/parse.y=ERROR `"invalid hex escape"`, onigmo/prism=ERROR `"invalid hex escape sequence"`)
> * `/a(?#\c)b/ =~ "ab"` => MATCH `[(0, 2)]` (onigmo/literal=ERROR `"end pattern in group"`)
> * `/a(?#\u{110000})b/ =~ "ab"` => MATCH `[(0, 2)]` (onigmo/prism=ERROR `"invalid Unicode escape sequence"`)
> * `/a # \x<LF>b/x =~ "ab"` => MATCH `[(0, 2)]` (onigmo/parse.y=ERROR `"invalid hex escape"`, onigmo/prism=ERROR `"invalid hex escape sequence"`)
> * `/a # \cあ<LF>b/x =~ "ab"` => MATCH `[(0, 2)]` (onigmo/literal=ERROR `"Invalid escape character syntax"`)
> * `/a # \c<LF>b/x =~ "ab"` => MATCH `[(0, 2)]` (onigmo/literal=MATCH `[(0, 1)]`)
> * `/a # \u{110000}<LF>b/x =~ "ab"` => MATCH `[(0, 2)]` (onigmo/prism=ERROR `"invalid Unicode escape sequence"`)
>
> From the second to the last, the results differed in a regexp literal of Ruby.
> This is because the Ruby parser also interpreted the escapes in a comment ([`literal_escapes_in_comments`](./onigmo_bugs/literal_escapes_in_comments.md)).
