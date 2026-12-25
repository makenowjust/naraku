---
translation: ../../ja/spec/classes.md
translation_sha256: b9ea01233bef091bf779eb7cb5b8d99cccef1f9a1ecee5856ff2f742e50b640a
---
# Character classes

This file describes the constructs that read one character of a set of characters.
They are character classes (`[...]`), character types (`\w` and so on), POSIX brackets (`[:alpha:]` and so on) and properties (`\p{...}`).
The string items under `(*string_escapes)`, and the rules that treat a character class as a set containing strings under `(*class_sets)`, are also described here.

Which characters and strings a set matches under the `i` flag is described in [Case-insensitive matching](./case-folding.md).
The descriptions in this file are for when there is no `i` flag.

A part that reads a set of characters reads the one character at the current position if the set contains it.
When reading backward, it is the one character that ends at the current position.
Whether the set contains a character is decided by the charset in effect at that place ([Encodings](./encoding.md)).

## Character classes

`[...]` is the union of the items listed in it.
`[^...]` is its complement.

The following can be written as items.

- Characters: literals and the escapes that stand for characters ([Characters](./characters.md)).
  By default, in an escape that writes several characters, as `\u{61 62}`, each of those characters is one item ([Characters](./characters.md#unicode-escapes)).
- Strings: under `(*string_escapes)`, escapes that write several characters, named character sequences and `\q{...}` ([string items](#string-items-string_escapes) below).
- Ranges: two characters joined by `-`, as `a-z`.
  It is the range of codes including both ends.
- Character types, POSIX brackets and properties.
- Nested character classes: `[a[b-d]]` and so on.
- Intersections: the intersection of both sides of `&&`, as `[a-z&&[^aeiou]]`.
  `&&` binds more loosely than the other items.

Each side of `&&` needs one or more items.
When there is an empty operand (`[a&&]`, `[&&a]`, `[a&&&&b]`), it is error `EMPTY_CHAR_CLASS_OPERAND`.
`&&` written in a row, as `[a&&b&&c]`, is the intersection of all the operands.
The negation of `[^...]` is the complement of the whole, `&&` included (`[^a&&b]` is the complement of the intersection of `a` and `b`).

`]` right after `[` (right after `[^` when negated) is the character `]`.
`-` at a position where it does not form a range (at the head or at the end) is the character `-`.

> **Test case**: `class_simple`
>
> * `/[abc]/ =~ "xb"` => MATCH `[(1, 2)]`
> * `/[abc]/ =~ "x"` => NO MATCH
> * `/[^abc]/ =~ "ax"` => MATCH `[(1, 2)]`
> * `/[^abc]/ =~ "\n"` => MATCH `[(0, 1)]`
> * `/[a-c]/ =~ "xb"` => MATCH `[(1, 2)]`
> * `/[あ-う]/ =~ "い"` => MATCH `[(0, 3)]`
> * `/[]a]/ =~ "]"` => MATCH `[(0, 1)]` (onigmo/prism=ERROR `"empty char-class"`)
> * `/[^]a]/ =~ "]b"` => MATCH `[(1, 2)]`
> * `/[a-]/ =~ "-"` => MATCH `[(0, 1)]`
> * `/[-a]/ =~ "-"` => MATCH `[(0, 1)]`
>
> `[^...]` also matches newline.
> The seventh was an error by Prism in a regexp literal of Ruby ([`prism_class_starting_with_bracket`](./onigmo_bugs/prism_class_starting_with_bracket.md)).

> **Test case**: `class_leading_bracket`
>
> * `/[]]/ =~ "]"` => MATCH `[(0, 1)]` (onigmo/prism=ERROR `"empty char-class"`)
> * `/[]-a]/ =~ "^"` => MATCH `[(0, 1)]` (onigmo/prism=ERROR `"empty char-class"`)
> * `/[a[]b]]/ =~ "]"` => MATCH `[(0, 1)]` (onigmo/prism=ERROR `"empty char-class"`)
> * `/[^]]/ =~ "]"` => NO MATCH
>
> The second is the range from `]` to `a`.
> The third is the `]` right after the `[` of a nested class.
> In a regexp literal of Ruby, Prism read `[]` in the first three as an empty character class, and made them errors ([`prism_class_starting_with_bracket`](./onigmo_bugs/prism_class_starting_with_bracket.md)).

> **Test case**: `class_nested_and_intersection`
>
> * `/[a[b-d]]/ =~ "c"` => MATCH `[(0, 1)]`
> * `/[a-z&&[^aeiou]]/ =~ "ab"` => MATCH `[(1, 2)]`
> * `/[a-z&&[^aeiou]]/ =~ "a"` => NO MATCH
> * `/[a-z&&b-y&&c-x]/ =~ "bc"` => MATCH `[(1, 2)]`
> * `/[^a-z&&b]/ =~ "b"` => NO MATCH
> * `/[^a-z&&b]/ =~ "a"` => MATCH `[(0, 1)]`
> * `/[a&&]/ =~ "a"` => ERROR `EMPTY_CHAR_CLASS_OPERAND` (onigmo=NO MATCH)
> * `/[&&a]/ =~ "a"` => ERROR `EMPTY_CHAR_CLASS_OPERAND` (onigmo=NO MATCH)
>
> `[^a-z&&b]` is the complement of `[a-z&&b]` (that is, `b`).
> In Onigmo, an empty operand was read as the empty set, and `[a&&]` matched nothing ([`empty_class_operand`](./onigmo_quirks/empty_class_operand.md)).

Both ends of a range must be one character.
A range whose start is larger than its end is error `CHAR_CLASS_RANGE_OUT_OF_ORDER`.
A range with a character type or a nested class at an end is an error.

> **Test case**: `class_range_errors`
>
> * `/[z-a]/ =~ "a"` => ERROR `CHAR_CLASS_RANGE_OUT_OF_ORDER` (onigmo=ERROR `"empty range in char class"`)
> * `/[a-\w]/ =~ "a"` => ERROR `INVALID_CHAR_CLASS_RANGE` (onigmo=ERROR `"char-class value at end of range"`)
> * `/[a-[b]]/ =~ "a"` => ERROR `INVALID_CHAR_CLASS_RANGE` (onigmo=NO MATCH)
>
> `[a-[b]]` was not an error in Onigmo, and was a different set ([`range_with_nested_class`](./onigmo_bugs/range_with_nested_class.md)).

### Ranges and nested classes

A `-` right after a nested class does not form a range, and is the character `-`, when there is no one character before that nested class.
When nested classes are written in a row, it is decided by what precedes the run.
There is no one character before when the run is at the head of the character class (including right after `[^` and right after a set operator such as `&&`), and when what precedes the run is a range.
`[[ab]-c]` is the union of `a`, `b`, `-` and `c`, and `[x-y[ab]-c]` is the union of `x-y`, `a`, `b`, `-` and `c`.
What follows the character `-` is read as what follows any other item (`c-e` of `[[ab]-c-e]` is a range).

When what precedes the run is another item (a character, a string, a character type, a POSIX bracket or a property), the `-` forms a range whose start is a nested class, so it is error `INVALID_CHAR_CLASS_RANGE` (`[x[ab]-c]`, `[\w[ab]-c]`).
The form with a nested class on the right of `-` (`[a-[bc]]`) is also an error.

Under `(*strict_class_ranges)`, a `-` right after a nested class also forms a range, and is error `INVALID_CHAR_CLASS_RANGE` ([Flags and switches](./flags-and-switches.md#switches)).
When `-` is at a position where it does not form a range (at the end and so on), as in `[[ab]-]`, it is the character `-` even under the switch.

The same rules hold under `(*class_sets)`.
`--`, two `-` in a row, is the operator of difference, so it is not the `-` of these rules (`[[ab]--[b]]` is `a`).

> **Test case**: `class_range_after_nested_class`
>
> * `/[[ab]-c]/ =~ "-"` => MATCH `[(0, 1)]`
> * `/[[ab]-c]/ =~ "xb"` => MATCH `[(1, 2)]`
> * `/[[x][ab]-c]/ =~ "-"` => MATCH `[(0, 1)]`
> * `/[x-y[ab]-c]/ =~ "-"` => MATCH `[(0, 1)]`
> * `/[[ab]-c-e]/ =~ "d"` => MATCH `[(0, 1)]`
> * `/[[[:alnum:]]-_.]/ =~ "-"` => MATCH `[(0, 1)]`
> * `/[^[ab]-c]/ =~ "-"` => NO MATCH
> * `/[a-z&&[b]-c]/ =~ "c"` => MATCH `[(0, 1)]`
> * `/[a-z&&[b]-c]/ =~ "a"` => NO MATCH
> * `/(*class_sets)[[ab]-c]/ =~ "-"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*class_sets)[[ab]--[b]]/ =~ "b"` => NO MATCH (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> `c-e` of `[[ab]-c-e]` is a range.
> `[b]` of `[a-z&&[b]-c]` is at the head of the right operand of `&&`.
> Onigmo also read the `-` listed here as characters ([`range_with_nested_class`](./onigmo_bugs/range_with_nested_class.md)).

> **Test case**: `class_range_after_nested_class_errors`
>
> * `/[a[xyz]-c]/ =~ "b"` => ERROR `INVALID_CHAR_CLASS_RANGE` (onigmo=MATCH `[(0, 1)]`)
> * `/[x[ab]-c]/ =~ "x"` => ERROR `INVALID_CHAR_CLASS_RANGE` (onigmo=ERROR `"empty range in char class"`)
> * `/[-[ab]-c]/ =~ "-"` => ERROR `INVALID_CHAR_CLASS_RANGE` (onigmo=MATCH `[(0, 1)]`)
> * `/[\w[ab]-c]/ =~ "a"` => ERROR `INVALID_CHAR_CLASS_RANGE` (onigmo=ERROR `"unmatched range specifier in char-class"`)
> * `/[[:digit:][ab]-c]/ =~ "a"` => ERROR `INVALID_CHAR_CLASS_RANGE` (onigmo=ERROR `"unmatched range specifier in char-class"`)
> * `/[\w-_]/ =~ "a"` => ERROR `INVALID_CHAR_CLASS_RANGE` (onigmo=ERROR `"unmatched range specifier in char-class"`)
> * `/[[:alnum:]-_]/ =~ "a"` => ERROR `INVALID_CHAR_CLASS_RANGE` (onigmo=ERROR `"unmatched range specifier in char-class"`)
> * `/(*strict_class_ranges)[[ab]-c]/ =~ "-"` => ERROR `INVALID_CHAR_CLASS_RANGE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*strict_class_ranges)[[[:alnum:]]-_.]/ =~ "-"` => ERROR `INVALID_CHAR_CLASS_RANGE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*strict_class_ranges)[[ab]-]/ =~ "-"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(?:(*strict_class_ranges)a)[[ab]-c]/ =~ "a-"` => MATCH `[(0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> When what preceded a nested class was one character, Onigmo skipped the nested class and made a range of that character and the character on the right of `-` (`[a[xyz]-c]` is `a-c` and `x`, `y`, `z`, and `[-[ab]-c]` is from `-` to `c` and `a`, `b`).
> The character class of the last pattern is outside the group that has the switch.
> `(*strict_class_ranges)` is an extension of Naraku ([`switches`](./naraku_extensions/switches.md)).

### Warning for overlapping items

When an item of a character class contains a character that an item written before it in the same union contains, Naraku returns a warning.
There is one warning for each overlapping item, and its place is that item (`[aaa]` has two, at the second and the third `a`).
The matching result does not change.

What is compared is the characters that the items contain.

- A character is that character, and a range is the characters of the range including both ends.
- Character types, POSIX brackets and properties are their sets.
  The negated ones (`\W`, `[:^alpha:]`, `\P{...}`) are the complements.
- A nested character class is one item, and its set is compared.
  The items in a nested character class are compared with each other within it (in `[[a][a]]` the second `[a]`, and in `[[aa]]` the second `a`).
- Of the string items, a string of two or more characters and the empty string contain no characters.

It does not depend on the order of writing.
Both `[a-ca]` and `[ba-c]` return a warning at the second item.
Ranges return a warning even when only one character at their ends overlaps (`[a-bb-c]`), and do not when they are only next to each other (`[a-bc-d]`).

The operands of a set operation (`&&`, and `--` and `~~` under `(*class_sets)`) are not compared with each other, and the items are compared within each operand.
`[a-z&&a]` returns no warning, and `[aa&&b]` returns one at the second `a`.
The items in `[^...]` are also compared (`[^aa]`).

Even under the `i` flag, the comparison is on the characters as written, before they are widened by case folding.
`/[aA]/i` returns no warning, and `/[aa]/i` returns one at the second `a`.

The sets of character types and so on are those of the pattern encoding and its charset.
In a pattern whose encoding is not fixed, they are the sets of the US-ASCII charset ([Encodings](./encoding.md)).

When there is an error decided by the pattern alone ([Automatic fixing of the encoding](./encoding.md#automatic-fixing-of-the-encoding)), this warning is not returned.
An error decided for each matching encoding does not change the warnings (`/(*class_sets)[^[:alpha:]][aa]/i` is an error for a UTF-8 string, and returns the warning).

> **Test case**: `class_overlapping_items`
>
> * `/[aaa]/ =~ "a"` => MATCH `[(0, 1)]`
> * `/[a-cb-d]/ =~ "d"` => MATCH `[(0, 1)]`
> * `/[ba-c]/ =~ "c"` => MATCH `[(0, 1)]`
> * `/[a-bc-d]/ =~ "c"` => MATCH `[(0, 1)]`
> * `/[\wa]/ =~ "a"` => MATCH `[(0, 1)]`
> * `/[\d\d]/ =~ "1"` => MATCH `[(0, 1)]`
> * `/[[:alpha:][:alnum:]]/ =~ "1"` => MATCH `[(0, 1)]`
> * `/[\w\W]/ =~ "-"` => MATCH `[(0, 1)]`
> * `/[[a][a]]/ =~ "a"` => MATCH `[(0, 1)]`
> * `/[a-z&&a]/ =~ "a"` => MATCH `[(0, 1)]`
> * `/[aa&&b]/ =~ "a"` => NO MATCH
> * `/[aA]/i =~ "a"` => MATCH `[(0, 1)]`
> * `/[い-えあ-う]/ =~ "え"` => MATCH `[(0, 3)]`
>
> The warnings are returned at the second and the third `a` of `[aaa]`, `b-d` of `[a-cb-d]`, `a-c` of `[ba-c]`, `a` of `[\wa]`, the second `\d` of `[\d\d]`, `[:alnum:]` of `[[:alpha:][:alnum:]]`, the second `[a]` of `[[a][a]]`, the second `a` of `[aa&&b]` and `あ-う` of `[い-えあ-う]`.
> `[a-bc-d]`, `[\w\W]`, `[a-z&&a]` and `/[aA]/i` return no warning.
> Onigmo sometimes does not emit a warning for overlapping items, depending on the order of writing, the encoding and the nesting ([`duplicate_range_warning_missed`](./onigmo_bugs/duplicate_range_warning_missed.md)).

## Character types

| Character type | Set |
|---|---|
| `\w` | Word characters (`Word`) |
| `\d` | Decimal digits (`Digit`) |
| `\s` | Whitespace (`Space`) |
| `\h` | Hexadecimal digits (`0-9a-fA-F`) |

`\W`, `\D`, `\S` and `\H` are their complements.

`\w`, `\d` and `\s` contain only ASCII characters by default and under the flag `a`, and also contain non-ASCII characters under the flag `u`.
`\h` is always ASCII characters only.

> **Test case**: `char_type_simple`
>
> * `/\w/ =~ "-a"` => MATCH `[(1, 2)]`
> * `/\w/ =~ "_"` => MATCH `[(0, 1)]`
> * `/\d/ =~ "a1"` => MATCH `[(1, 2)]`
> * `/\s/ =~ "a\t"` => MATCH `[(1, 2)]`
> * `/\h/ =~ "xF"` => MATCH `[(1, 2)]`
> * `/\W/ =~ "a-"` => MATCH `[(1, 2)]`
> * `/\D/ =~ "1a"` => MATCH `[(1, 2)]`

> **Test case**: `char_type_ascii`
>
> * `/\w/ =~ "あ"` => NO MATCH
> * `/(?u)\w/ =~ "あ"` => MATCH `[(0, 3)]`
> * `/\d/ =~ "١"` => NO MATCH
> * `/(?u)\d/ =~ "١"` => MATCH `[(0, 2)]`
> * `/\W/ =~ "あ"` => MATCH `[(0, 3)]`
> * `/(?u)\h/ =~ "Ａ"` => NO MATCH
> * `/(?u)\w/ =~ "²"` => NO MATCH (onigmo=MATCH `[(0, 2)]`)
> * `/(?u)\W/ =~ "²"` => MATCH `[(0, 2)]` (onigmo=NO MATCH)
>
> In Onigmo, `(?u)\w` outside a character class matched `²`, and `(?u)\W` did not ([`latin1_numbers_as_word`](./onigmo_bugs/latin1_numbers_as_word.md)).

## POSIX brackets

`[:name:]` in a character class is a set of characters of POSIX.
`[:^name:]` is its complement.

| Name | Set |
|---|---|
| `alnum` | Letters and digits |
| `alpha` | Letters |
| `ascii` | ASCII characters |
| `blank` | Space and tab |
| `cntrl` | Control characters |
| `digit` | Decimal digits |
| `graph` | Printable characters other than whitespace |
| `lower` | Lowercase characters |
| `print` | Printable characters |
| `punct` | Punctuation |
| `space` | Whitespace |
| `upper` | Uppercase characters |
| `word` | Word characters |
| `xdigit` | Hexadecimal digits |

The name is from after `[:` (`[:^` when negated) to before the first `:]`.
A name that is not in this table is error `INVALID_POSIX_BRACKET_NAME`, whatever its length.
The name of `[[:a:b:]]` is `a:b`, and it is an error.

> **Test case**: `posix_bracket_unknown_name`
>
> * `/[[:foo:]]/ =~ "a"` => ERROR `INVALID_POSIX_BRACKET_NAME` (onigmo=ERROR `"invalid POSIX bracket type"`)
> * `/[[:^foo:]]/ =~ "a"` => ERROR `INVALID_POSIX_BRACKET_NAME` (onigmo=ERROR `"invalid POSIX bracket type"`)
> * `/[[:abcdefghijklmnopqrst:]]/ =~ "a]"` => ERROR `INVALID_POSIX_BRACKET_NAME` (onigmo=ERROR `"invalid POSIX bracket type"`)
> * `/[[:abcdefghijklmnopqrstu:]]/ =~ "a]"` => ERROR `INVALID_POSIX_BRACKET_NAME` (onigmo=MATCH `[(0, 2)]`)
> * `/[[:^abcdefghijklmnopqrstu:]]/ =~ "a]"` => ERROR `INVALID_POSIX_BRACKET_NAME` (onigmo=MATCH `[(0, 2)]`)
> * `/[[:a:b:]]/ =~ "a]"` => ERROR `INVALID_POSIX_BRACKET_NAME` (onigmo=MATCH `[(0, 2)]`)
> * `/[[:^a:b:]]/ =~ "a]"` => ERROR `INVALID_POSIX_BRACKET_NAME` (onigmo=MATCH `[(0, 2)]`)
> * `/[[:alpha:b:]]/ =~ "a]"` => ERROR `INVALID_POSIX_BRACKET_NAME` (onigmo=ERROR `"invalid POSIX bracket type"`)
>
> Onigmo read `[:...:]` with an unknown name of 21 or more characters, or with an unknown name containing `:`, as a run of characters ([`unknown_posix_bracket_names_as_characters`](./onigmo_quirks/unknown_posix_bracket_names_as_characters.md)).

`[::]` and `[:^:]`, whose names are empty, are error `EMPTY_POSIX_BRACKET_NAME`.

> **Test case**: `posix_bracket_empty_name`
>
> * `/[[::]]/ =~ "a"` => ERROR `EMPTY_POSIX_BRACKET_NAME` (onigmo=ERROR `"invalid POSIX bracket type"`)
> * `/[[:^:]]/ =~ "a"` => ERROR `EMPTY_POSIX_BRACKET_NAME` (onigmo=ERROR `"invalid POSIX bracket type"`)

An escape in a name stands for a character as it does outside a name, and that character goes into the name ([Characters](./characters.md#escape-sequences)).
`[:\x61lpha:]` is `[:alpha:]`.
This is the same as the escapes in the name of a group ([Alternation and groups](./groups.md#captures)).

> **Test case**: `posix_bracket_escape_in_name`
>
> * `/[[:\x61lpha:]]/ =~ "1a"` => MATCH `[(1, 2)]` (onigmo=ERROR `"invalid POSIX bracket type"`)
> * `/[[:^\x61lpha:]]/ =~ "a1"` => MATCH `[(1, 2)]` (onigmo=ERROR `"invalid POSIX bracket type"`)
> * `/[[:\u0061lpha:]]/ =~ "1a"` => MATCH `[(1, 2)]` (onigmo=ERROR `"invalid POSIX bracket type"`)
> * `/[[:\x66oo:]]/ =~ "a"` => ERROR `INVALID_POSIX_BRACKET_NAME` (onigmo=ERROR `"invalid POSIX bracket type"`)
>
> Onigmo did not read the escapes in a name as characters, and made them errors ([`escapes_in_posix_bracket_names`](./onigmo_quirks/escapes_in_posix_bracket_names.md)).

`[.char.]` and `[=char=]` in a character class (the collating elements and the equivalence classes of POSIX) are not supported, and are error `UNSUPPORTED_POSIX_BRACKET`.

> **Test case**: `posix_bracket_unsupported`
>
> * `/[[.a.]]/ =~ "a"` => ERROR `UNSUPPORTED_POSIX_BRACKET` (onigmo=MATCH `[(0, 1)]`)
> * `/[[=a=]]/ =~ "a"` => ERROR `UNSUPPORTED_POSIX_BRACKET` (onigmo=MATCH `[(0, 1)]`)
>
> Onigmo read `[.a.]` and `[=a=]` as nested character classes ([`collating_and_equivalence_brackets`](./onigmo_quirks/collating_and_equivalence_brackets.md)).

POSIX brackets also contain non-ASCII characters by default and under the flag `u`, and contain only ASCII characters under the flag `a`.
Their default is the opposite of that of the character types.

In UTF-8, the sets of the POSIX brackets and the character types are defined by the properties of the Unicode Character Database as follows.
When they contain only ASCII characters, and in US-ASCII and ASCII-8BIT, they are the intersection of this set and the ASCII characters.

| Name | Set |
|---|---|
| `alnum` | Union of `alpha` and `digit` |
| `alpha` | `Alphabetic` |
| `ascii` | U+0000 to U+007F |
| `blank` | General category `Zs` and U+0009 |
| `cntrl` | General category `Cc` |
| `digit` (`\d`) | General category `Nd` |
| `graph` | All characters other than general categories `Z`, `Cc`, `Cs` and `Cn` |
| `lower` | `Lowercase` |
| `print` | Union of `graph` and general category `Zs` |
| `punct` | General category `P`, and `$`, `+`, `<`, `=`, `>`, `^`, `` ` ``, `\|` and `~` |
| `space` (`\s`) | `White_Space` |
| `upper` | `Uppercase` |
| `word` (`\w`) | Union of `Alphabetic`, general category `M`, `Nd`, `Pc` and `Join_Control` |
| `xdigit` | `ASCII_Hex_Digit` |

`[:punct:]`, unlike the property `\p{Punct}` (general category `P`), also contains some ASCII symbols (`$`, `+` and so on).

> **Test case**: `posix_bracket`
>
> * `/[[:alpha:]]/ =~ "1a"` => MATCH `[(1, 2)]`
> * `/[[:alpha:]]/ =~ "あ"` => MATCH `[(0, 3)]`
> * `/(?a)[[:alpha:]]/ =~ "あ"` => NO MATCH
> * `/[[:^alpha:]]/ =~ "a1"` => MATCH `[(1, 2)]`
> * `/[[:digit:][:upper:]]/ =~ "aB"` => MATCH `[(1, 2)]`
> * `/[[:word:]]/ =~ "あ"` => MATCH `[(0, 3)]`
> * `/[[:xdigit:]]/ =~ "xf"` => MATCH `[(1, 2)]`
> * `/[[:punct:]]/ =~ "$"` => MATCH `[(0, 1)]`
> * `/\p{Punct}/ =~ "$"` => NO MATCH
> * `/(?u)\w/ =~ "\u{301}"` => MATCH `[(0, 2)]`

## Properties

`\p{name}` is the set of the characters that have the property of that name.
`\P{name}` and `\p{^name}` are its complement.
A name can be a general category (`Lu` and so on), a script (`Hiragana` and so on), a block (`In_Hiragana` and so on), a binary property (`Alphabetic` and so on) or a POSIX name (`Alpha` and so on).
The form `name=value` (`Script=Greek`, `gc=Lu`, `scx=Hira`, `Age=6.0` and so on) can also be written.
`Age=version` is the set of the characters assigned in that version or an earlier version (`\p{Age=6.0}` is the characters assigned up to Unicode 6.0).
`Age=Unassigned` (`Age=NA`) is the set of the code points that are not assigned in any version.
Unlike `gc=Cn`, it does not contain noncharacters (U+FDD0 and so on).
When the version of the Unicode Character Database goes up, this set shrinks.

Names are compared ignoring the difference between ASCII uppercase and lowercase, whitespace, `-` and `_`.
The whitespace that is ignored is the same as in UAX44-LM3 of [UAX #44](https://www.unicode.org/reports/tr44/).
A leading `is` is not treated specially (`IsL` is not the name of any property).

The `a` flag does not affect properties.

In UTF-8, all the Unicode names can be written.
In US-ASCII and ASCII-8BIT, only the POSIX names can be written.

A name that is not the name of any property is error `INVALID_CHAR_PROP_NAME_IN_PATTERN`.
A name that cannot be written in that encoding is error `UNSUPPORTED_CHAR_PROPERTY_IN_PATTERN`.

> **Test case**: `prop_simple`
>
> * `/\p{Lu}/ =~ "aB"` => MATCH `[(1, 2)]`
> * `/\P{Lu}/ =~ "Ba"` => MATCH `[(1, 2)]`
> * `/\p{^Lu}/ =~ "Ba"` => MATCH `[(1, 2)]`
> * `/\p{Hiragana}/ =~ "アあ"` => MATCH `[(3, 6)]`
> * `/\p{Script=Hiragana}/ =~ "アあ"` => MATCH `[(3, 6)]` (onigmo=ERROR `"invalid character property name {Script=Hiragana}"`)
> * `/\p{In_Hiragana}/ =~ "アあ"` => MATCH `[(3, 6)]`
> * `/\p{In_No_Block}/ =~ "a\u{2FE0}"` => MATCH `[(1, 4)]`
> * `/\p{InNoBlock}/ =~ "\u{2FE0}"` => MATCH `[(0, 3)]`
> * `/\p{No_Block}/ =~ "\u{2FE0}"` => ERROR `INVALID_CHAR_PROP_NAME_IN_PATTERN` (onigmo=ERROR `"invalid character property name {No_Block}"`)
> * `/\p{gc=Lu}/ =~ "aB"` => MATCH `[(1, 2)]` (onigmo=ERROR `"invalid character property name {gc=Lu}"`)
> * `/\p{Age=6.0}/ =~ "a"` => MATCH `[(0, 1)]`
> * `/\p{Age=2.1}/ =~ "\u{20AC}"` => MATCH `[(0, 3)]`
> * `/\p{Age=1.1}/ =~ "\u{20AC}"` => NO MATCH
> * `/\p{Age=Unassigned}/ =~ "a\u{378}"` => MATCH `[(1, 3)]` (onigmo=ERROR `"invalid character property name {Age=Unassigned}"`)
> * `/\p{Age=NA}/ =~ "a\u{FDD0}"` => NO MATCH (onigmo=ERROR `"invalid character property name {Age=NA}"`)
> * `/\p{GCB=Other}/ =~ "\u{9}a"` => MATCH `[(1, 2)]` (onigmo=ERROR `"invalid character property name {GCB=Other}"`)
> * `/\p{Grapheme_Cluster_Break=XX}/ =~ "\u{9}"` => NO MATCH (onigmo=ERROR `"invalid character property name {Grapheme_Cluster_Break=XX}"`)
> * `/\p{l u}/ =~ "aB"` => MATCH `[(1, 2)]`
> * `/\p{L<TAB>u}/ =~ "aB"` => MATCH `[(1, 2)]` (onigmo=ERROR `"invalid character property name {L\tu}"`)
> * `/(?a)\p{Alpha}/ =~ "あ"` => MATCH `[(0, 3)]`
> * `/[\p{Lu}\d]/ =~ "a1"` => MATCH `[(1, 2)]`
>
> The form `name=value`, except some such as `Age=`, and whitespace such as tabs are extensions of Naraku ([`property_names`](./naraku_extensions/property_names.md)).

> **Test case**: `prop_names_by_charset`
>
> * `/\p{Alpha}/ =~ "a"` (enc=US-ASCII) => MATCH `[(0, 1)]`
> * `/\p{Lu}/ =~ "A"` (enc=US-ASCII) => ERROR `UNSUPPORTED_CHAR_PROPERTY_IN_PATTERN` (onigmo=ERROR `"invalid character property name {Lu}"`)
> * `/\p{IsL}/ =~ "a"` => ERROR `INVALID_CHAR_PROP_NAME_IN_PATTERN` (onigmo=ERROR `"invalid character property name {IsL}"`)
> * `/\p{NoSuchName}/ =~ "a"` => ERROR `INVALID_CHAR_PROP_NAME_IN_PATTERN` (onigmo=ERROR `"invalid character property name {NoSuchName}"`)

## String items (`(*string_escapes)`)

Under `(*string_escapes)`, string items can be written in a character class ([Flags and switches](./flags-and-switches.md#switches)).
They can be written even without `(*class_sets)`.
The string items are the following.

- `\u{...}` and `\x{...}` that write several characters ([Characters](./characters.md#unicode-escapes)).
- Named character sequences ([Characters](./characters.md#character-names)).
- The strings written in `\q{...}` ([string disjunctions](#string-disjunctions-q) below).

A character class that contains string items reads, from the current position, one of the characters or the strings of the set.
Without `(*class_sets)`, one character is tried first, and then the strings from the shortest.
This is the same order as the default rules under the `i` flag ([Case-insensitive matching](./case-folding.md#default)).
Under `(*class_sets)`, the strings are tried from the longest ([Sets containing strings](#sets-containing-strings-class_sets)).
Neither is atomic, so when what follows fails, the matching goes back to the other lengths.

> **Test case**: `string_escapes_class`
>
> * `/(*string_escapes)[a\u{61 62}]/ =~ "ab"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)(*class_sets)[a\u{61 62}]/ =~ "ab"` => MATCH `[(0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)\A[a\u{61 62}]\z/ =~ "ab"` => MATCH `[(0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)(*class_sets)\A[a\u{61 62}]b\z/ =~ "ab"` => MATCH `[(0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)\A[\u{61 62}]\z/ =~ "a"` => NO MATCH (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)[\u{61 62}x]+/ =~ "abxab"` => MATCH `[(0, 5)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)[\x{61 62 63}\u{61 62}]/ =~ "abc"` => MATCH `[(0, 2)]` (onigmo=ERROR `"invalid hex escape"`, onigmo/prism=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)(*class_sets)[\x{61 62 63}\u{61 62}]/ =~ "abc"` => MATCH `[(0, 3)]` (onigmo=ERROR `"invalid hex escape"`, onigmo/prism=ERROR `"target of repeat operator is not specified"`)
>
> The third reads the one character `a` first, and `\z` fails, so it goes back to the string `ab`.
> The fourth reads the string `ab` first, and `b` fails, so it goes back to the one character `a`.
> The switches `(*string_escapes)` and `(*class_sets)` are extensions of Naraku ([`string_escapes`](./naraku_extensions/string_escapes.md), [`switches`](./naraku_extensions/switches.md)).

### String disjunctions (`\q`)

Under `(*string_escapes)`, `\q{...}` in a character class is a disjunction of the strings in the braces separated by `|` (`\q{ab|c}` is the string `ab` and the character `c`).
A string of only one character is a character.
The empty string can also be written (`\q{}`, `\q{a|}`).
The empty string is the shortest string.
Therefore, it is tried right after the one characters without `(*class_sets)`, and last, after the one characters, under `(*class_sets)`.

In the braces, the characters other than `\`, `|` and `}` are the characters themselves (`[`, `]`, `-` and whitespace too).
The escapes that stand for characters in a character class can also be written.
`\|`, `\}` and `\\` are those characters.
`\u{...}` and `\x{...}` that write several characters, and named character sequences, add those characters to the string.
An escape that stands for a set, such as a character type or a property, is error `SET_IN_STRING_DISJUNCTION`.
An unclosed `\q{` is error `UNTERMINATED_STRING_DISJUNCTION`.

`\q{...}` is a string disjunction only in a character class under `(*string_escapes)`.
Elsewhere, `\q`, like the other letters, is an [unknown escape](./characters.md#unknown-escapes), and `{...}` is the run of characters after it.
That is, the following `\q` are unknown escapes.

- `\q` outside a character class (with or without `(*string_escapes)`).
  `\q{ab}` under `(*string_escapes)` is also the run of characters `q{ab}`.
- `\q` in a character class without `(*string_escapes)` (`[\q{ab}]` is the union of `q`, `{`, `a`, `b` and `}`).
- `\q` not followed by `{` in a character class under `(*string_escapes)`.

> **Test case**: `string_escapes_disjunction`
>
> * `/(*string_escapes)[\q{ab|c}]+/ =~ "abcab"` => MATCH `[(0, 5)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)[\q{abc|ab}]/ =~ "abc"` => MATCH `[(0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)(*class_sets)[\q{abc|ab}]/ =~ "abc"` => MATCH `[(0, 3)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)[\q{|ab}]/ =~ "ab"` => MATCH `[(0, 0)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)(*class_sets)[\q{|ab}]/ =~ "ab"` => MATCH `[(0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)(*class_sets)[a\q{}]/ =~ "ab"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)(*class_sets)[a\q{}]/ =~ "b"` => MATCH `[(0, 0)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)[\q{a\|b|\}}]+/ =~ "a|b}"` => MATCH `[(0, 4)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)[\q{[a-]}]/ =~ "[a-]"` => MATCH `[(0, 4)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)[\q{\u{61 62}c|\x41}]/ =~ "abc"` => MATCH `[(0, 3)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)[^\q{a|b}]/ =~ "abc"` => MATCH `[(2, 3)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*strict_escapes)(*string_escapes)[\q{ab}]/ =~ "ab"` => MATCH `[(0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> Without `(*class_sets)`, `[\q{|ab}]` matches none of the one characters, so it matches the next shortest, the empty string.
> `[`, `]` and `-` of `[\q{[a-]}]` are characters.
> `[^\q{a|b}]` contains only strings of one character, so it is the same as `[^ab]`.

> **Test case**: `string_escapes_unknown_q`
>
> * `/(*string_escapes)\q{ab}/ =~ "q{ab}"` => MATCH `[(0, 5)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)\q{2}/ =~ "qq"` => MATCH `[(0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/\q{ab}/ =~ "q{ab}"` => MATCH `[(0, 5)]`
> * `/[\q{ab}]+/ =~ "q{ab}"` => MATCH `[(0, 5)]`
> * `/(*string_escapes)[\q]/ =~ "q"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)[\qa]+/ =~ "qa"` => MATCH `[(0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*strict_escapes)(*string_escapes)\q{ab}/ =~ "q{ab}"` => ERROR `UNKNOWN_ESCAPE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*strict_escapes)[\q{ab}]/ =~ "ab"` => ERROR `UNKNOWN_ESCAPE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*strict_escapes)(*string_escapes)[\q]/ =~ "q"` => ERROR `UNKNOWN_ESCAPE` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> In the second, `\q` outside a character class is an unknown escape, so `{2}` is a repetition of `q` twice.

### Ranges, negation and set operations

A string item is not an end of a range.
Written at an end of a range, it is error `INVALID_CHAR_CLASS_RANGE`, as `[a-\w]` is (`[\u{61 62}-z]`, `[a-\u{61 62}]`).
`\q{...}` is not an end of a range even when it writes only one character (`\q{a}`).

Without `(*class_sets)`, the negation is the complement of the characters, and the strings of the negated set are ignored (`[^\q{ab|c}]` is the same as `[^c]`, and `[^\u{61 62}]` is all characters).
When the negated set contains strings, a warning is returned (`[^\u{61 62}]`, `[^\q{ab|c}]`, the nested `[a[^\u{61 62}]]`).
The empty string is also a string (`[^\q{}]`).
It is decided by whether the set obtained by the set operations on the characters and strings as written contains strings.
The strings widened by case folding under the `i` flag ([Case-insensitive matching](./case-folding.md#default)) are not counted.
As with the warning for overlapping items, it is not returned when there is an error decided by the pattern alone ([Warning for overlapping items](#warning-for-overlapping-items)).
Under `(*class_sets)`, the negation of a set containing strings is error `COMPLEMENT_OF_STRINGS` ([Sets containing strings](#sets-containing-strings-class_sets)).

Set operations (`&&`, and `--` and `~~` under `(*class_sets)`) also treat strings as elements of the sets (`[\q{ab|c}&&\q{ab}]` is `ab`).
Under the `i` flag, string items are also widened by the same rules as the other strings ([Case-insensitive matching](./case-folding.md#character-classes)).

> **Test case**: `string_escapes_operators`
>
> * `/(*string_escapes)[\q{ab|c}&&\q{ab|d}]/ =~ "cab"` => MATCH `[(1, 3)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)(*class_sets)[\q{ab|cd|e}--\q{cd}]/ =~ "cde"` => MATCH `[(2, 3)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)[^\q{ab|c}&&c]/ =~ "ab"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)[^\u{61 62}]/ =~ "c"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)[^\q{ab|c}]/ =~ "abc"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)[a[^\u{61 62}]]/ =~ "c"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)[^\q{}]/ =~ "a"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> In the third, the intersection is only the character `c`, so no warning is returned.
> In the fourth to the seventh, the negated set contains strings, so they read the complement of the characters with the strings ignored, and return a warning.
> The fourth and the sixth read all characters.

> **Test case**: `string_escapes_errors`
>
> * `/(*string_escapes)[\u{61 62}-z]/ =~ "c"` => ERROR `INVALID_CHAR_CLASS_RANGE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)[a-\u{61 62}]/ =~ "a"` => ERROR `INVALID_CHAR_CLASS_RANGE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)[\q{ab}-z]/ =~ "c"` => ERROR `INVALID_CHAR_CLASS_RANGE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)[\q{a}-z]/ =~ "c"` => ERROR `INVALID_CHAR_CLASS_RANGE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)(*class_sets)[^\q{ab|c}]/ =~ "d"` => ERROR `COMPLEMENT_OF_STRINGS` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)[\q{ab]/ =~ "ab"` => ERROR `UNTERMINATED_STRING_DISJUNCTION` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)[\q{a\d}]/ =~ "a1"` => ERROR `SET_IN_STRING_DISJUNCTION` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> The `]` of `[\q{ab]` is a character in `\q{...}`, so `\q{` is not closed.

## Sets containing strings (`(*class_sets)`)

Under `(*class_sets)`, a character class is treated as a set of characters and strings ([Flags and switches](./flags-and-switches.md)).

- Under `(*string_escapes)`, properties of strings (`\p{RGI_Emoji}` and so on) can be written.
  They can also be written outside a character class.
- The difference `--` and the symmetric difference `~~` can be written.
  Like `&&`, they bind more loosely than the other items.
  In the same brackets, only one kind of operator can be used.
  Mixing different operators (`[a--b&&c]`) is error `MIXED_CHAR_CLASS_OPERATORS`, and nested character classes separate them (`[a&&[b--c]]`).
  The same operator written in a row is computed from the left (`[abc--b--c]` is `a`).
  An empty operand is error `EMPTY_CHAR_CLASS_OPERAND`.
- The complement of a set containing strings (`[^...]`, `\P{...}`) is error `COMPLEMENT_OF_STRINGS`.

A set containing strings reads one of the strings of the set from the current position.
Longer strings (in the number of characters) are tried first, and then one character.
The empty string ([String disjunctions](#string-disjunctions-q)) is tried last.
It is not atomic, so when what follows fails, the matching goes back to shorter strings.

A property of strings needs both `(*string_escapes)` and `(*class_sets)`, both in and outside a character class.
Without `(*string_escapes)`, it is error `STRING_ESCAPES_REQUIRED`.
Under `(*string_escapes)` and without `(*class_sets)`, it is error `CLASS_SETS_REQUIRED`.
A property of strings that cannot be written in that encoding is error `UNSUPPORTED_CHAR_PROPERTY_IN_PATTERN`, even without the switches.
By default, `--` and `~~` are read as a union of characters, as the current Ruby reads them.

> **Test case**: `class_sets_strings`
>
> * `/(*string_escapes)(*class_sets)\p{RGI_Emoji}/ =~ "👨‍👩‍👧"` => MATCH `[(0, 18)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)(*class_sets)[\p{RGI_Emoji}a]/ =~ "a"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)(*class_sets)\A[\p{RGI_Emoji}]\u{200D}/ =~ "👨‍👩‍👧"` => MATCH `[(0, 7)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/\p{RGI_Emoji}/ =~ "👨‍👩‍👧"` => ERROR `STRING_ESCAPES_REQUIRED` (onigmo=ERROR `"invalid character property name {RGI_Emoji}"`)
> * `/(*class_sets)\p{RGI_Emoji}/ =~ "👨‍👩‍👧"` => ERROR `STRING_ESCAPES_REQUIRED` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)\p{RGI_Emoji}/ =~ "👨‍👩‍👧"` => ERROR `CLASS_SETS_REQUIRED` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)[\p{RGI_Emoji}]/ =~ "👨‍👩‍👧"` => ERROR `CLASS_SETS_REQUIRED` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)(*class_sets)[^\p{RGI_Emoji}]/ =~ "a"` => ERROR `COMPLEMENT_OF_STRINGS` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)(*class_sets)\P{RGI_Emoji}/ =~ "a"` => ERROR `COMPLEMENT_OF_STRINGS` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> In the third, after reading the whole family emoji, `\u{200D}` cannot be read, so it goes back to a shorter string and reads the leading `👨`.
> `(*string_escapes)` and `(*class_sets)` are extensions of Naraku ([`string_escapes`](./naraku_extensions/string_escapes.md), [`switches`](./naraku_extensions/switches.md)).

> **Test case**: `class_sets_operators`
>
> * `/(*class_sets)[a-z--[aeiou]]/ =~ "ab"` => MATCH `[(1, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*class_sets)[a-c~~b-d]/ =~ "bcd"` => MATCH `[(2, 3)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/[a-c--b]/ =~ "b"` => MATCH `[(0, 1)]`
> * `/(*class_sets)[^a-c--b]/ =~ "b"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*class_sets)[abc--b--c]/ =~ "ca"` => MATCH `[(1, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*class_sets)[a&&[b--c]]/ =~ "a"` => NO MATCH (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*class_sets)[a--b&&c]/ =~ "a"` => ERROR `MIXED_CHAR_CLASS_OPERATORS` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*class_sets)[a--]/ =~ "a"` => ERROR `EMPTY_CHAR_CLASS_OPERAND` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> By default, `[a-c--b]` is the union of `a-c`, `-` and `b`.
