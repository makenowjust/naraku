---
translation: ../../../ja/spec/onigmo_quirks/non_ascii_digit_group_names.md
translation_sha256: 59b1dac9947779141a2fdc0fad6e09e886aee2c34ffda18aa4aa39f88a08b687
---
# Group names that begin with a non-ASCII digit cannot be written

## Current Onigmo/Ruby behavior

A group name that begins with a digit is an error.
These digits include not only the ASCII digits but also non-ASCII digits, such as fullwidth digits (`１`) and Arabic-Indic digits (`٣`).

```ruby
Regexp.new('(?<１>x)')   # => RegexpError (invalid group name <１>)
Regexp.new('(?<٣>x)')    # => RegexpError (invalid group name <٣>)
```

## Naraku's behavior

The digits that are forbidden at the head of a name are only the ASCII digits (`0` to `9`).
A name that begins with a non-ASCII digit can be written ([Alternation and groups](../groups.md#captures), test case `capture_named`).

## Rationale

The names that begin with a digit are forbidden because they are ambiguous with the numbers of `\k<1>` and `\g<1>`.
A reference reads only the ASCII digits as a number, so a name that begins with a non-ASCII digit is not ambiguous with a number.
This syntax is an error now, so no pattern that works now changes.
