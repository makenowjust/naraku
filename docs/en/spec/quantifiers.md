---
translation: ../../ja/spec/quantifiers.md
translation_sha256: 0ef62d158c6fab7f98c3fc59b88b0badb1adb742ba7d711cc7688b7b278cd458
---
# Repetition

This file describes the repetition by quantifiers (`*`, `+`, `?`, `{n,m}`).

## Quantifiers

A quantifier repeats the atom right before it (a character, a character class, a group and so on).

| Quantifier | Number of times |
|---|---|
| `*` | 0 or more |
| `+` | 1 or more |
| `?` | 0 or 1 |
| `{n}` | Exactly `n` |
| `{n,}` | `n` or more |
| `{,m}` | 0 to `m` |
| `{n,m}` | `n` to `m` |

A repetition reads its iterations one by one.
In each iteration, the candidates of the body are tried in the order of the priority of the body.
Up to the lower bound, it goes on to read the next iteration.
After the lower bound is reached, for each state in which an iteration has been read, it chooses whether to iterate once more or to stop there.
Quantifiers are of three kinds, by which of the two they try first.

- greedy (`*` and so on): tries the candidate that iterates once more first, and the candidate that stops there after it.
  Therefore, larger numbers of iterations are tried first, keeping the candidates of the body of each iteration.
- reluctant (`*?` and so on, `?` after a quantifier): tries the candidate that stops there first, and the candidate that iterates once more after it.
  It is "最小量指定子" in the [Ruby reference manual](https://docs.ruby-lang.org/ja/latest/doc/spec=2fregexp.html#quantifier).
- possessive (`*+` and so on, `+` after a quantifier): settles on the first candidate of the greedy repetition (the first way of reading that succeeds).
  Even when what follows fails later, neither the number of iterations nor the way of reading the body in each iteration goes back to another candidate.
  `a*+` is the same as the atomic group `(?>a*)` ([Groups](./groups.md)).

A `+` after an interval (the form `{n,m}`) is not the possessive marker, but a quantifier that repeats the repetition of the interval once or more (`a{1,2}+` is the same as `(?:a{1,2})+`).
Under `(*possessive_intervals)`, a `+` after an interval is also the possessive marker, as after the other quantifiers (`a{1,2}+` is the same as `(?>a{1,2})`).
The switch that applies is the one at the place where the interval is written ([Switches](./flags-and-switches.md#switches)).

`{n}?` is not reluctant, and means that the whole repetition `{n}` can be omitted (the same as `(?:a{n})?`).
This is because reluctant has no meaning for a repetition whose number of times is determined.

> **Test case**: `quant_simple`
>
> * `/a*/ =~ "aaa"` => MATCH `[(0, 3)]`
> * `/a+/ =~ "baa"` => MATCH `[(1, 3)]`
> * `/a?/ =~ "a"` => MATCH `[(0, 1)]`
> * `/a{2}/ =~ "aaa"` => MATCH `[(0, 2)]`
> * `/a{2,}/ =~ "aaaa"` => MATCH `[(0, 4)]`
> * `/a{,2}/ =~ "aaa"` => MATCH `[(0, 2)]`
> * `/a{1,2}/ =~ "aaa"` => MATCH `[(0, 2)]`
> * `/a{0}/ =~ "a"` => MATCH `[(0, 0)]`
> * `/(a){0}/ =~ "a"` => MATCH `[(0, 0), nil]`

> **Test case**: `quant_kinds`
>
> * `/a*?/ =~ "aaa"` => MATCH `[(0, 0)]`
> * `/a+?/ =~ "aaa"` => MATCH `[(0, 1)]`
> * `/a??/ =~ "a"` => MATCH `[(0, 0)]`
> * `/a{1,2}?/ =~ "aaa"` => MATCH `[(0, 1)]`
> * `/a*+/ =~ "aaa"` => MATCH `[(0, 3)]`
> * `/a*+a/ =~ "aaa"` => NO MATCH
> * `/\A(ab|a|b)+\z/ =~ "ab"` => MATCH `[(0, 2), (0, 2)]`
> * `/\A(?:ab|a){2}b\z/ =~ "aab"` => MATCH `[(0, 3)]`
> * `/a{2}?/ =~ "aaa"` => MATCH `[(0, 2)]`
> * `/a{2}?/ =~ "b"` => MATCH `[(0, 0)]`
>
> `(ab|a|b)+` reads the first candidate `ab` of the body in the first iteration.
> It cannot iterate once more, so it stops there and succeeds.
> It does not try the two iterations `a` and `b` first by giving priority to the number of iterations, so group 1 is `(0, 2)`.
> `{n}?` meaning an omission is the same as Onigmo ([`optional_exact_interval`](./onigmo_quirks/optional_exact_interval.md)).

> **Test case**: `quant_interval_plus`
>
> * `/a{1,2}+/ =~ "aaaa"` => MATCH `[(0, 4)]`
> * `/a{1,2}+a/ =~ "aa"` => MATCH `[(0, 2)]`
> * `/a{,2}+/ =~ "aaa"` => MATCH `[(0, 3)]`
> * `/\Aa{1}+\z/ =~ "aa"` => MATCH `[(0, 2)]`
> * `/\Aa{3,4}+\z/ =~ "aaaaa"` => NO MATCH
> * `/\A\h{2}+\z/ =~ "abcd"` => MATCH `[(0, 4)]`
> * `/a{1,2}+?/ =~ "aaaa"` => MATCH `[(0, 2)]`
> * `/a{2}++a/ =~ "aaaaa"` => MATCH `[(0, 5)]`
>
> `a{3,4}+` repeats the repetition of the interval again, so it is three or more times except five.
> `?` and `+` that follow the `+` after an interval are the markers of the kind of that `+` (`a{1,2}+?` is `(?:a{1,2})+?`).
> The way of reading the `+` after an interval is the same as Onigmo ([`possessive_interval`](./onigmo_quirks/possessive_interval.md)).

> **Test case**: `quant_interval_possessive`
>
> * `/(*possessive_intervals)a{1,2}+/ =~ "aaaa"` => MATCH `[(0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*possessive_intervals)a{1,2}+a/ =~ "aa"` => NO MATCH (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*possessive_intervals)a{,2}+/ =~ "aaa"` => MATCH `[(0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*possessive_intervals)\A(?:ab|a){2}+b\z/ =~ "aab"` => NO MATCH (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(?:(*possessive_intervals)x)a{1,2}+a/ =~ "xaa"` => MATCH `[(0, 3)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> Even with `{2}+`, whose number of times is determined, the result changes by whether it is possessive when the repeated body has branches.
> The interval of the fifth is outside the group where the switch applies.
> The switches `(*name)` are an extension of Naraku ([`switches`](./naraku_extensions/switches.md)).

Quantifiers written in a row are a repetition of a repetition (`a**` is the same as `(?:a*)*`).
`?` and `+` give the kind of the quantifier right before them, so they are not quantifiers in a row (`a*?` is reluctant, and `a*+` is possessive).
However, a `+` after an interval is a quantifier in a row, unless under `(*possessive_intervals)` ([Quantifiers](#quantifiers)).
A quantifier after the marker of the kind is a repetition of a repetition (`a*?+` is `(?:a*?)+`).

> **Test case**: `quant_nested`
>
> * `/a**/ =~ "aa"` => MATCH `[(0, 2)]`
> * `/a*?+/ =~ "aa"` => MATCH `[(0, 0)]`
> * `/a+?*/ =~ "aa"` => MATCH `[(0, 2)]`

### Warning for nested repetitions

When a repetition of a repetition can be written with one quantifier (`(?:a+)?` is the same as `a*`), Naraku returns the warning `REDUNDANT_NESTED_QUANTIFIER` at the place of the outer quantifier.
The matching result does not change.

The warning is returned when both the inner and the outer quantifiers are `?`, `*`, `+` or their reluctant forms (`??`, `*?`, `+?`).

- The intervals `{0,1}` and `{,1}` are treated as `?`, `{0,}` as `*`, and `{1,}` as `+`.
- When the inner one is possessive (`a?+`), it is not returned.
  When the outer one is possessive, it is treated as greedy.
- The following five combinations try in an order different from any single quantifier, so it is not returned: `(?:a?)+?`, `(?:a+)??`, `(?:a+?)?`, `(?:a+?)*`, `(?:a+?)+`.

The inner repetition is the repetition right before the quantifier (`a?*`), or one repetition wrapped in a non-capturing group `(?:X)` (`(?:a?)*`).
Nested groups are also looked into (`(?:(?:a?))*`).
Groups with flags `(?flags-flags:X)`, capture groups, atomic groups and lookaround are not looked into.
Interpolation of Ruby encloses the embedded regular expression in `(?-mix:...)`, so `/#{re}?/` returns no warning.

> **Test case**: `quant_nested_warning`
>
> * `/a?*/ =~ "a"` => MATCH `[(0, 1)]`
> * `/(?:a+)?/ =~ "aa"` => MATCH `[(0, 2)]`
> * `/(?:(?:a?))*/ =~ "aa"` => MATCH `[(0, 2)]`
> * `/(?:a+)??/ =~ "aa"` => MATCH `[(0, 0)]`
> * `/(?:a+?)*/ =~ "aa"` => MATCH `[(0, 2)]`
> * `/(?:a?+)*/ =~ "aa"` => MATCH `[(0, 2)]`
> * `/(?i:a+)?/ =~ "AA"` => MATCH `[(0, 2)]`
> * `/(?-mix:a+)?/ =~ "aa"` => MATCH `[(0, 2)]`
> * `/(?:(?i:a?))*/ =~ "AA"` => MATCH `[(0, 2)]`
> * `/(a+)?/ =~ "aa"` => MATCH `[(0, 2), (0, 2)]`
> * `/(?>a+)?/ =~ "aa"` => MATCH `[(0, 2)]`
>
> The warnings are returned for `a?*`, `(?:a+)?` and `(?:(?:a?))*`.
> The others return no warning.
> Onigmo also does not emit a warning for a repetition in a group with flags.

## Interval syntax

`n` and `m` of an interval are ASCII decimal digits.
What starts with `{` and does not have the form of an interval is not a quantifier but a run of characters (`a{x}`, `a{,}`, the unclosed `a{1,2`, `a{ 1}` containing whitespace and so on).
An interval whose `n` is larger than `m` is error `NUMBERS_OUT_OF_ORDER_IN_QUANTIFIER`.

The numbers of an interval have a limit, and a number beyond the limit is error `TOO_LARGE_NUMBER_IN_QUANTIFIER`.
The limit is one of the resource limits, and its default is 100000.
The switch `(*max_interval_bound=value)` at the head of the pattern can also lower the limit ([Flags and switches](./flags-and-switches.md#resource-limit-switches)).
This check is made when the digits are read, so it is also an error when the interval is not closed (`a{100001`).

> **Test case**: `quant_interval_syntax`
>
> * `/a{x}/ =~ "a{x}"` => MATCH `[(0, 4)]`
> * `/a{,}/ =~ "a{,}"` => MATCH `[(0, 4)]`
> * `/a{1,2/ =~ "a{1,2"` => MATCH `[(0, 5)]`
> * `/a{ 1}/ =~ "a{ 1}"` => MATCH `[(0, 5)]`
> * `/{/ =~ "{"` => MATCH `[(0, 1)]`
> * `/a{１}/ =~ "a{１}"` => MATCH `[(0, 6)]` (onigmo=NO MATCH)
> * `/a{2,1}/ =~ "a"` => ERROR `NUMBERS_OUT_OF_ORDER_IN_QUANTIFIER` (onigmo=ERROR `"upper is smaller than lower in repeat range"`)
> * `/a{100000}/ =~ "a"` => NO MATCH
> * `/a{100001}/ =~ "a"` => ERROR `TOO_LARGE_NUMBER_IN_QUANTIFIER` (onigmo=ERROR `"too big number for repeat range"`)
> * `/a{100001/ =~ "a"` => ERROR `TOO_LARGE_NUMBER_IN_QUANTIFIER` (onigmo=ERROR `"too big number for repeat range"`)
>
> Fullwidth digits are not the digits of an interval.
> In Onigmo, `a{１}` was a repetition of `a` 65249 times ([`fullwidth_digits_in_interval`](./onigmo_bugs/fullwidth_digits_in_interval.md)).

## What cannot be repeated

When there is no atom before a quantifier (at the head of the pattern or of an alternative, or right after `(`), it is error `NOTHING_TO_REPEAT`.
The same holds for the form of an interval that starts with `{`.

> **Test case**: `quant_nothing_to_repeat`
>
> * `/*a/ =~ "a"` => ERROR `NOTHING_TO_REPEAT` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/a|*/ =~ "a"` => ERROR `NOTHING_TO_REPEAT` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/{1}/ =~ "{1}"` => ERROR `NOTHING_TO_REPEAT` (onigmo=ERROR `"target of repeat operator is not specified"`)

Under `(*strict_assertion_quantifiers)`, a quantifier attached to an anchor (`^`, `$`, `\A`, `\b` and so on) or to a lookaround is error `QUANTIFIED_ASSERTION`.
The same holds for one wrapped in a non-capturing group (`(?:^)*`).
When the quantifier is outside the scope of the switch ([Switches](./flags-and-switches.md#switches)), it is not an error.

> **Test case**: `quant_assertion_strict`
>
> * `/(*strict_assertion_quantifiers)^*/ =~ "a"` => ERROR `QUANTIFIED_ASSERTION` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*strict_assertion_quantifiers)\b+/ =~ "a"` => ERROR `QUANTIFIED_ASSERTION` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*strict_assertion_quantifiers)(?=a)*/ =~ "a"` => ERROR `QUANTIFIED_ASSERTION` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*strict_assertion_quantifiers)(?:^)*/ =~ "a"` => ERROR `QUANTIFIED_ASSERTION` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(?:(*strict_assertion_quantifiers)^)*/ =~ "a"` => MATCH `[(0, 0)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> The `*` of the fifth is outside the group where the switch applies.
> The switches `(*name)` are an extension of Naraku ([`switches`](./naraku_extensions/switches.md)).

## Repetition of assertions

Without `(*strict_assertion_quantifiers)`, quantifiers can also be attached to anchors and lookarounds.
The meaning of the repetition is the same as for the other atoms.
An assertion reads no characters, so every iteration is an empty iteration.
Whether an optional iteration is a progress is decided by the captures ([Empty iterations](#empty-iterations)).

> **Test case**: `quant_assertion`
>
> * `/^*/ =~ "a"` => MATCH `[(0, 0)]`
> * `/a^?b/ =~ "ab"` => MATCH `[(0, 2)]`
> * `/a\b?b/ =~ "ab"` => MATCH `[(0, 2)]`
> * `/\b+/ =~ "a"` => MATCH `[(0, 0)]`
> * `/\A?a/ =~ "ba"` => MATCH `[(1, 2)]`
> * `/a(?=c)?b/ =~ "ab"` => MATCH `[(0, 2)]`
> * `/(?!a)*b/ =~ "b"` => MATCH `[(0, 1)]`
> * `/(?=(a))?/ =~ "a"` => MATCH `[(0, 0), (0, 1)]`
> * `/(?=(a))*/ =~ "a"` => MATCH `[(0, 0), (0, 1)]`
> * `/(?<=(a))?b/ =~ "ab"` => MATCH `[(1, 2), (0, 1)]`
>
> In the eighth, in the first iteration (an optional iteration), the lookahead sets group 1, which had no value, so it is a progress.
> `?` ends the repetition at its upper bound of one iteration.
> In the ninth, group 1 is set to the same value in the second iteration, and the captures are the same as when that iteration started, so it is not a progress, and the repetition ends there.
> The repetition of anchors and lookarounds is the same as Onigmo ([`quantified_assertion`](./onigmo_quirks/quantified_assertion.md)).

## Empty iterations

An iteration of a repetition sometimes ends at the position where it started reading (an empty iteration).
If empty iterations could be repeated any number of times, the matching would not stop.
Therefore, whether to continue the repetition after an empty iteration is decided by the following rules.

An iteration up to the lower bound (up to the second iteration of `{2,}`, the first iteration of `+`) goes on to the next iteration as it is, even when it is an empty iteration.
When an iteration beyond the lower bound (an optional iteration) is an empty iteration, the captures when the iteration ends are compared with the captures when each of the iterations of that repetition that started at the same position started.
The iterations that started at the same position are this iteration and the empty iterations that continued at the same position before it (iterations up to the lower bound included).

- If they are the same as any of them, the iteration is not a progress.
- If they differ from all of them, the iteration is a progress.

After an iteration that is a progress, the repetition can continue, as after an ordinary iteration.
An iteration that is not a progress is accepted, and the repetition ends there.
There are finitely many ways to take the captures, so empty iterations that are progresses do not continue without end at the same position.

The captures that are compared include the values of the groups set in a lookaround.

> **Test case**: `quant_empty_iterations`
>
> * `/(?:a?)*/ =~ "b"` => MATCH `[(0, 0)]`
> * `/(a?)*/ =~ "a"` => MATCH `[(0, 1), (1, 1)]`
> * `/(a*)+/ =~ "ab"` => MATCH `[(0, 1), (1, 1)]`
> * `/(?:a|())*/ =~ "aa"` => MATCH `[(0, 2), (2, 2)]`
> * `/(?:()a?)*/ =~ "a"` => MATCH `[(0, 1), (1, 1)]` (onigmo=MATCH `[(0, 1), (0, 0)]`)
> * `/(?:()a?){2,}/ =~ "a"` => MATCH `[(0, 1), (1, 1)]`
>
> In the second, after the iteration that read `a`, group 1 becomes empty in an empty iteration (a progress), and the repetition ends at the next empty iteration.
> In the fifth likewise, group 1 becomes the empty string at position 1 in the empty second iteration (a progress), and the repetition ends at the third iteration.
> In Onigmo, group 1 stayed at the value of the first iteration (the empty string at position 0) ([`empty_loop_check`](./onigmo_bugs/empty_loop_check.md)).
> In the sixth, the second iteration is an iteration up to the lower bound, so it is accepted without the check even though it is an empty iteration.

> **Test case**: `quant_empty_iterations_with_captures`
>
> * `/(a|\2b|())*/ =~ "aaabbb"` => MATCH `[(0, 6), (6, 6), (6, 6)]`
> * `/(?:()|())*\1\2/ =~ ""` => MATCH `[(0, 0), (0, 0), (0, 0)]`
>
> In the first, after `a` is read three times, group 2 is set in an empty iteration (a progress), and `\2b` reads `b` in the following iterations.

> **Test case**: `quant_empty_iterations_in_lookaround`
>
> * `/((?=(a)))*/ =~ "a"` => MATCH `[(0, 0), (0, 0), (0, 1)]` (onigmo=ERROR `"regexp match timeout"`)
> * `/(?:(?=(a))())*/ =~ "a"` => MATCH `[(0, 0), (0, 1), (0, 0)]` (onigmo=ERROR `"regexp match timeout"`)
> * `/(?:(?=(a))|())*/ =~ "a"` => MATCH `[(0, 0), (0, 1), nil]` (onigmo=ERROR `"regexp match timeout"`)
> * `/(?=(a?){2})*/ =~ "a"` => MATCH `[(0, 0), (1, 1)]`
> * `/(?:(?=(a?){2})|b)*/ =~ "a"` => MATCH `[(0, 0), (1, 1)]`
> * `/(?:(?=(a(?!\2)|))(?=(a(?=\1)|)))*/ =~ "a"` => MATCH `[(0, 0), (0, 1), (0, 0)]`
>
> In Onigmo, the groups in a lookahead were set in every iteration, so the repetitions of the first to the third did not stop.
> The fourth and the fifth set group 1 twice in one iteration.
> The captures when the second iteration ends are the same as when that iteration started, so the repetition ends there.
> In the sixth, the values of group 1 and group 2 swap in every iteration.
> In the third iteration, the captures go back to the same as when the second iteration started, so the repetition ends there.

> **Test case**: `quant_empty_iterations_by_bounds`
>
> * `/(?:(a|){1,3}b){2}/ =~ "bb"` => MATCH `[(0, 2), (1, 1)]` (onigmo=NO MATCH)
> * `/(?:(a|)+b){2}/ =~ "bb"` => MATCH `[(0, 2), (1, 1)]`
> * `/(?:a|^){3}/ =~ "a"` => MATCH `[(0, 1)]` (onigmo=MATCH `[(0, 0)]`)
> * `/(?:a|^){2}/ =~ "a"` => MATCH `[(0, 1)]`
>
> In Onigmo, the result changed by rewritings that should give the same result for this body and this string (`{1,3}` and `+`, `{3}` and `{2}`) ([`empty_loop_check`](./onigmo_bugs/empty_loop_check.md)).

> **Test case**: `quant_capture_of_fixed_count`
>
> * `/(1|^){3}/ =~ "1b"` => MATCH `[(0, 1), (0, 1)]` (onigmo=MATCH `[(0, 0), (1, 0)]`)
> * `/((?:1|(?<!\w))){2}/ =~ "1b"` => MATCH `[(0, 1), (0, 1)]` (onigmo=MATCH `[(0, 0), (1, 0)]`)
> * `/(1|^){1,3}/ =~ "1b"` => MATCH `[(0, 1), (0, 1)]`
>
> The start of a capture never comes after its end.
> The whole match differs because of the rules of empty iterations ([`empty_loop_check`](./onigmo_bugs/empty_loop_check.md)).
> In Onigmo, group 1 of the first and the second started at 1 and ended at 0 ([`capture_end_before_start`](./onigmo_bugs/capture_end_before_start.md)).
