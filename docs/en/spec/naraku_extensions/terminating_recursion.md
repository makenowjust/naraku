---
translation: ../../../ja/spec/naraku_extensions/terminating_recursion.md
translation_sha256: be1c9f32df46dd1154e22666cb4fdfbfa9e4772fd2e9cf995ede129bd8389b60
---
# Recursion with which the matching terminates

## Current Onigmo/Ruby behavior

Besides recursion that re-enters without reading a character, Onigmo also makes an error of recursion that recurses on every way and has no end.
In that check, it also counts the calls in the parts that the matching cannot enter (in `{0}`).

```ruby
Regexp.new('(a\g<1>)')            # => RegexpError (never ending recursion)
Regexp.new('(a|(?:\g<1>){0}b)')   # => RegexpError (never ending recursion)
Regexp.new('(?<a>\g<a>|b){0}')    # => RegexpError (never ending recursion)
```

## Naraku's behavior

Only recursion that, following the calls, may re-enter the same group at the same position in the same direction is an error.
Whether it may re-enter is decided conservatively on the pattern ([References](../references.md#recursion-at-the-same-position), test case `call_recursion_at_same_position`).

- A call that recurses after reading characters in only one direction is not an error, even if it recurses on every way and has no end.
  `(a\g<1>)` just does not match.
- Only the groups and directions that the matching may enter are counted.
  The matching does not enter the calls in `{0}`, so `(a|(?:\g<1>){0}b)` is not an error.
  `(?<a>\g<a>|b){0}`, which is called from nowhere, is not an error either.

## Rationale

Recursion that may return to the same position is an error in order to guarantee that the matching terminates.
If it recurses after reading characters in only one direction, the depth of the recursion is bounded by the length of the string, and the matching terminates.
The parts that the matching does not enter do not cause the matching not to terminate either.
Limiting the errors to the recursion for which it cannot be guaranteed on the pattern that the matching terminates makes the rules simple.

The check of Onigmo for never-ending recursion looks only at whether an alternation has a branch that does not contain recursion.
It does not look at whether that branch can match, so adding a branch that always fails avoids the error without changing the meaning.

```ruby
Regexp.new('(a\g<1>)')         # => RegexpError (never ending recursion)
Regexp.new('(a\g<1>|(?!))')    # => /(a\g<1>|(?!))/ (likewise, matches nothing)
```

This check is not reliable as a way to find patterns that cannot match.
