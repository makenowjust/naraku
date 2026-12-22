---
translation: ../../ja/spec/case-folding.md
translation_sha256: b319d42cc07437778a2872ec61d26ea3b127c06c8da8a310587234b8baca7e78
---
# Case-insensitive matching

This file describes the matches under the `i` flag.
The mapping between the uppercase and lowercase of characters (case folding) is that of the charset in effect at that position ([Encodings](./encoding.md)).

## Case folding

Under `i`, two strings are taken as equal when the concatenations of the results of case folding each of their characters are equal.
Case folding maps a character to a form without the distinction between uppercase and lowercase.
Both `A` and `a` map to `a`.

Case folding has a simple one (which maps one character to one character) and a full one (which sometimes maps one character to several characters).
`ß` maps to `ss` in full case folding, and stays `ß` in simple case folding.
The default is the full one, and the switch `(*case_fold=simple)` chooses the simple one, and `(*case_fold=full)` the full one ([Flags and switches](./flags-and-switches.md#switches)).

The locale of case folding is chosen by the switch `(*case_fold_locale=value)`.

| Value | Locale |
|---|---|
| `none` | No locale (the default) |
| `tr`, `az` | The Turkish and Azerbaijani mappings (`I` and `ı`, `İ` and `i`) |
| `lt` | The Lithuanian mapping (the same as `none`, because the case folding of Unicode has none for Lithuanian) |
| `ascii` | Maps only between `A-Z` and `a-z` |

> **Test case**: `fold_simple`
>
> * `/a/i =~ "A"` => MATCH `[(0, 1)]`
> * `/ss/i =~ "ß"` => MATCH `[(0, 2)]`
> * `/ß/i =~ "SS"` => MATCH `[(0, 2)]`
> * `/ß/i =~ "s"` => NO MATCH
> * `/st/i =~ "ﬆ"` => MATCH `[(0, 3)]`
> * `/ﬆ/i =~ "st"` => MATCH `[(0, 2)]`
> * `/k/i =~ "\u{212A}"` => MATCH `[(0, 3)]`

> **Test case**: `fold_switches`
>
> * `/(*case_fold=simple)ß/i =~ "ss"` => NO MATCH (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*case_fold=simple)ß/i =~ "ẞ"` => MATCH `[(0, 3)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*case_fold=full)ß/i =~ "ss"` => MATCH `[(0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*case_fold_locale=ascii)k/i =~ "\u{212A}"` => NO MATCH (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*case_fold_locale=ascii)ss/i =~ "ß"` => NO MATCH (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*case_fold_locale=ascii)σ/i =~ "Σ"` => NO MATCH (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*case_fold_locale=ascii)a/i =~ "A"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*case_fold_locale=tr)i/i =~ "İ"` => MATCH `[(0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*case_fold_locale=az)I/i =~ "ı"` => MATCH `[(0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*case_fold_locale=tr)I/i =~ "i"` => NO MATCH (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*case_fold_locale=lt)i/i =~ "I"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*case_fold_locale=tr)(?:(*case_fold_locale=ascii)i)/i =~ "İ"` => NO MATCH (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*case_fold)a/i =~ "a"` => ERROR `INVALID_SWITCH_VALUE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*case_fold_locale=turkic)a/i =~ "a"` => ERROR `INVALID_SWITCH_VALUE` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> The switch of an inner group replaces the outer one inside that group.
> The switches `case_fold` and `case_fold_locale` are an extension of Naraku ([`case_fold_switches`](./naraku_extensions/case_fold_switches.md)).

## Runs of characters

A run of characters written in a row in the pattern (a series of literals and escapes that stand for characters) reads, under `i`, a string equal to the result of case folding the whole run.
It does not depend on the character boundaries in the middle of the run.
`ss` reads `ß`, and `ß` reads `ss`.
The escapes that stand for characters include byte escapes, `\uHHHH`, `\u{...}`, `\x{...}` and so on, and every one of these syntaxes enters the run.
When one escape writes several characters, as `\u{73 73}` does, each of those characters enters the run.
This is the same under `(*string_escapes)`, if no quantifier is put on the escape ([Characters](./characters.md#unicode-escapes)).

Quantifiers, groups and inline flags cut a run.
`s{2}` and `(?:s)s` do not read `ß`.
This is because each part of the cut run must end at a character boundary of the string.

> **Test case**: `fold_literal_runs`
>
> * `/s(?:s)/i =~ "ß"` => NO MATCH
> * `/(s)s/i =~ "ß"` => NO MATCH
> * `/(?i:s)s/ =~ "ß"` => NO MATCH
> * `/s{2}/i =~ "ß"` => NO MATCH (onigmo=MATCH `[(0, 2)]`)
> * `/\x{73}s/i =~ "ß"` => MATCH `[(0, 2)]` (onigmo=ERROR `"invalid hex escape"`, onigmo/prism=ERROR `"invalid hex escape sequence"`)
> * `/\x73s/i =~ "ß"` => MATCH `[(0, 2)]` (onigmo=NO MATCH)
> * `/\u{73 73}/i =~ "ß"` => MATCH `[(0, 2)]` (onigmo=NO MATCH)
> * `/(?<=ß)/i =~ "ß"` => MATCH `[(2, 2)]` (onigmo=NO MATCH)
> * `/(?<=ß)x/i =~ "ßxx"` => MATCH `[(2, 3)]` (onigmo=MATCH `[(3, 3)]`)
> * `/(?<!ß)x/i =~ "ßx"` => NO MATCH (onigmo=MATCH `[(2, 3)]`)
>
> In Onigmo, `s{2}` was expanded into the run of characters `ss`, and read `ß` ([`fold_across_quantifier`](./onigmo_bugs/fold_across_quantifier.md)).
> Also, characters written with byte escapes or `\u{...}` could cut a run ([`escapes_break_fold_runs`](./onigmo_bugs/escapes_break_fold_runs.md)).
> A run in a lookbehind is also read by the same rules as outside a lookbehind.
> A lookbehind of Onigmo went back by the number of characters after case folding (the two characters of `ss` for `ß`) and then read forward, so it could not read `ß`, and the position of what follows was shifted too ([`lookbehind_not_atomic`](./onigmo_bugs/lookbehind_not_atomic.md)).
> `(?<=ß)x` matched empty without reading `x`, and `(?<!ß)x` missed `ß`.

> **Test case**: `string_escapes_fold_runs`
>
> * `/(*string_escapes)s\u{73 73}/i =~ "sß"` => MATCH `[(0, 3)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)\A\u{73 73}+\z/i =~ "ßSS"` => MATCH `[(0, 4)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> In the first, the characters of `s` and `\u{73 73}` become one run `sss`.
> In the second, the quantifier is put on the whole string `ss`, and the iterations of the repetition read `ß` and `SS`.

## Back references

A back reference under `i` reads a string equal to the result of case folding the value of the group.
As with runs of characters, under full case folding, a value `ß` reads `ss`, and a value `ss` reads `ß`.

> **Test case**: `fold_back_ref`
>
> * `/(a)\1/i =~ "aA"` => MATCH `[(0, 2), (0, 1)]`
> * `/(ß)\1/i =~ "ßss"` => MATCH `[(0, 4), (0, 2)]` (onigmo=NO MATCH)
> * `/(ss)\1/i =~ "ssß"` => MATCH `[(0, 4), (0, 2)]` (onigmo=NO MATCH)
>
> A back reference of Onigmo did not use the case folding that maps one character to several characters ([`back_ref_without_multichar_fold`](./onigmo_quirks/back_ref_without_multichar_fold.md)).

## Character classes

Under `i`, the rules of character classes, properties and POSIX brackets differ with or without `(*class_sets)`.
Character types (`\w`, `\d`, `\s`, `\h`) are not widened by case folding in either.

### Default

By default, the behavior of the current Ruby is kept.

- Set operations (`&&`, nesting) are done on the characters as written, and the set is widened by case folding only once, at the outermost class.
  The widened set contains the characters whose result of case folding equals the result of case folding some character of the set.
- For negation, the stage at which the complement is taken differs with the place where it is written.
  The negation of the outermost class (`[^...]`) and the negated properties written outside a class (`\P{...}`, `\p{^...}`) are complements after widening.
  The negation of a nested class (`[^...]`) and the negations written in a class (`\P{...}`, `\p{^...}`, `[:^alpha:]` and so on) are complements on the characters as written.
  This complement is widened at the outermost class, as the other items are.
- Items defined as ASCII (the default `\w`, `[:ascii:]`, `\p{ASCII}`, and POSIX brackets under the `a` flag) are not widened between ASCII characters and non-ASCII characters.
  When they are combined with set operations, only the characters that are also in the result of the same set operations with these items as the empty set are widened between ASCII characters and non-ASCII characters.
- When the full case folding of a character of the set is several characters (`ss` of `ß`), the set also reads the strings whose result of case folding is equal (`ss`, `SS` and so on).
  A negated set does not read strings.
  The same goes for the characters contained in ranges, properties and POSIX brackets.
- When the set contains a string of a string item ([Character classes](./classes.md#string-items-string_escapes)), the widened set also contains the characters and the strings whose result of case folding equals the result of case folding that string (`[\q{ss}]` reads `ß` and `SS`).
- A class of only one character also does not become a run of characters, and stays a class.
- One character is tried first, and then the strings from the shortest.

> **Test case**: `fold_class_default`
>
> * `/\A[À-ÿ]\z/i =~ "ss"` => MATCH `[(0, 2)]`
> * `/\A\p{Lu}\z/i =~ "ss"` => MATCH `[(0, 2)]`
> * `/[[a-zA-Z]&&[^A]]/i =~ "A"` => MATCH `[(0, 1)]`
> * `/[^[^a]]/i =~ "a"` => NO MATCH
> * `/[^[^a]]/i =~ "b"` => NO MATCH
> * `/\P{Lu}/i =~ "a"` => NO MATCH
> * `/\p{^Lu}/i =~ "a"` => NO MATCH
> * `/[\P{Lu}]/i =~ "a"` => MATCH `[(0, 1)]`
> * `/[[:^lower:]]/i =~ "a"` => MATCH `[(0, 1)]`
> * `/[^ß]/i =~ "s"` => MATCH `[(0, 1)]`
> * `/\A[^ß]\z/i =~ "ss"` => NO MATCH
> * `/[^a-z]/i =~ "\u{212A}"` => NO MATCH
> * `/[\w]/i =~ "\u{212A}"` => NO MATCH
> * `/\w/i =~ "\u{212A}"` => NO MATCH
> * `/[\p{L}]/i =~ "ss"` => MATCH `[(0, 1)]`
> * `/\A[[:alpha:]]+s\z/i =~ "class"` => MATCH `[(0, 5)]`
> * `/[kl&&\w]/i =~ "\u{212A}"` => NO MATCH
> * `/[kl&&[^\W]]/i =~ "\u{212A}"` => MATCH `[(0, 3)]`
> * `/[k&&\w]/i =~ "\u{212A}"` => NO MATCH (onigmo=MATCH `[(0, 3)]`)
> * `/[s]s/i =~ "ß"` => NO MATCH (onigmo=MATCH `[(0, 2)]`)
>
> `[[a-zA-Z]&&[^A]]` makes `a-zB-Z` on the characters as written and then widens it, so it reads `A`.
> In `[^[^a]]`, first, the nested `[^a]` becomes the complement on the characters as written (all the characters except `a`).
> Widening it adds `a` from `A`, and it becomes all the characters.
> The outer negation is its complement, so it reads nothing.
> Likewise, for `[[:^lower:]]`, the complement on the characters as written has `A`, so widening adds `a`.
> `[\p{L}]` tries the one character `s` first.
> `[kl&&\w]` does not widen `k` to U+212A, because the same set operations with `\w` as the empty set give the empty set.
> For `[kl&&[^\W]]`, with `\W` as the empty set, `[^\W]` is all the characters, and `k` and `l` stay, so it widens `k` to U+212A.
> `[k&&\w]` has only one character, but it stays a class, so it does not widen, as `[kl&&\w]` does not.
> In the last two, in Onigmo, a class of only one character became a character ([`single_char_class_becomes_string`](./onigmo_bugs/single_char_class_becomes_string.md)).
> `[k&&\w]` became the character `k` and read U+212A, and `[s]` became the character `s` and formed a run with the following `s`.

> **Test case**: `string_escapes_fold_class`
>
> * `/(*string_escapes)[\q{ss}]/i =~ "ß"` => MATCH `[(0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)[\u{73 73}]/i =~ "sS"` => MATCH `[(0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)(*class_sets)[\q{ss}]/i =~ "ẞ"` => MATCH `[(0, 3)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)[^\q{ss}]/i =~ "a"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> The `ss` of a string item also reads `ß` and `ẞ`, the single characters whose result of case folding is `ss`.
> In the last, the set as written contains a string, so it reads the complement of the characters with the strings ignored (all the characters), and a warning is returned ([Character classes](./classes.md#ranges-negation-and-set-operations)).

### Under `(*class_sets)`

Under `(*class_sets)`, each item is closed under case folding, and then the set operations are done ([Character classes](./classes.md#sets-containing-strings-class_sets)).

- A closed item contains all the characters and strings whose result of case folding equals the result of case folding some character or string of the item.
- Items defined as ASCII are also closed in the same way as the other items, without exception.
- A negation is the complement of the closed set.
  When the closed set contains strings, it is error `COMPLEMENT_OF_STRINGS`.
- Longer strings are tried first, and then one character ([Character classes](./classes.md#sets-containing-strings-class_sets)).

> **Test case**: `fold_class_sets`
>
> * `/(*class_sets)[[a-zA-Z]&&[^A]]/i =~ "A"` => NO MATCH (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*class_sets)[^[^a]]/i =~ "a"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*class_sets)[^a-z]/i =~ "1"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*class_sets)[\w]/i =~ "\u{212A}"` => MATCH `[(0, 3)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*class_sets)[\p{L}]/i =~ "ss"` => MATCH `[(0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*class_sets)\A[[:alpha:]]+s\z/i =~ "class"` => MATCH `[(0, 5)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*class_sets)[^ß]/i =~ "s"` => ERROR `COMPLEMENT_OF_STRINGS` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*class_sets)[\P{Lu}]/i =~ "a"` => ERROR `COMPLEMENT_OF_STRINGS` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> `[^a-z]` can take the complement, because the closed `a-z` contains no strings.
> For `\P{Lu}`, the closed `\p{Lu}` contains the `ss` of `ẞ`, so the complement is an error.
> `\A[[:alpha:]]+s\z` tries the string `ss` first, and goes back to one character when what follows fails.
