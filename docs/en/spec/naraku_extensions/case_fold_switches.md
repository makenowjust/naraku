---
translation: ../../../ja/spec/naraku_extensions/case_fold_switches.md
translation_sha256: 32637c590501be5f3b90a42fd30f2f314af42a37c92c9bbc9b4fd4651852b843
---
# Switches `(*case_fold=value)` and `(*case_fold_locale=value)` that choose the kind of case folding and the locale

## Current Onigmo/Ruby behavior

Case folding under `i` is full case folding (`ß` maps to `ss`), and neither its kind nor its locale can be chosen.
`(*` is an error ([`switches`](./switches.md)).

```ruby
Regexp.new('(*case_fold=simple)ss')   # => RegexpError (target of repeat operator is not specified)
```

## Naraku's behavior

The switch `(*case_fold=value)` chooses the kind of case folding, and `(*case_fold_locale=value)` chooses the locale ([Case-insensitive matching](../case-folding.md#case-folding), test case `fold_switches`).

- `(*case_fold=value)`: `full` is full case folding (the default), and `simple` is simple case folding.
- `(*case_fold_locale=value)`: `none` is no locale (the default), `tr` and `az` are Turkish and Azerbaijani, `lt` is Lithuanian, and `ascii` is the one that maps only `A-Z` and `a-z` to each other.

As with the other switches, they are written at the head of a pattern or a group, and apply to the whole of it ([Flags and switches](../flags-and-switches.md#switches)).
No value, or a value that is not listed above, is error `INVALID_SWITCH_VALUE`.

## Rationale

This syntax is an error now, so no pattern that works now changes.
The Turkish `i` and case folding that maps only `A-Z` and `a-z` to each other are often asked for.

With an inline flag, a single character does not show what it chooses.
In Oniguruma, `(?S)`, `(?L)` and `(?D)` have other meanings, so using the same characters is also confusing.

The locales exclude one another, so one is chosen as the value of one switch.
Regarding the restriction to ASCII also as one of the locales makes the way of choosing consistent.
