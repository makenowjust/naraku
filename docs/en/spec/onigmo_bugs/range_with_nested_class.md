---
translation: ../../../ja/spec/onigmo_bugs/range_with_nested_class.md
translation_sha256: 734b586c6d4ea788e2548cc02baabc25e242e9b5fd91a009547b10c821a37ae2
---
# A nested class at an end of a range silently gives a different set

## Current Onigmo/Ruby behavior

When a nested class is written at an end of a range of a character class, it is not an error but a different set that is not read as a range.

```ruby
/[a-[b]]/ =~ "a"     # => nil (does not match a)
/[a[xyz]-c]/ =~ "b"  # => 0 (the range a-c and xyz)
/[[ab]-c]/ =~ "-"    # => 0 (a, b, - and c)
/[x-y[ab]-c]/ =~ "-" # => 0 (x-y, a, b, - and c. Warning: character class has '-' without escape)
```

A `-` right after a nested class is read in the state before the nested class.
If what precedes is one character, the nested class is skipped, and it becomes the range of that character and the character to the right of `-` (`[a[xyz]-c]`).
If there is no single character before it (at the head of the character class, or after a range), it becomes the character `-` (`[[ab]-c]`).

## Naraku's behavior

A `-` right after a nested class is the character `-`, as in Onigmo, if there is no single character before that nested class ([Ranges and nested classes](../classes.md#ranges-and-nested-classes), test case `class_range_after_nested_class`).
Under `(*strict_class_ranges)`, this is also error `INVALID_CHAR_CLASS_RANGE`.

When there is one character before the nested class (`[a[xyz]-c]`) and when the nested class is to the right of `-` (`[a-[b]]`), it is error `INVALID_CHAR_CLASS_RANGE` either way ([Character classes](../classes.md#character-classes), test cases `class_range_errors` and `class_range_after_nested_class_errors`).

## Rationale

The current meanings of `[a-[b]]` and `[a[xyz]-c]` cannot be considered intended.
There was no use of them in the surveyed corpus (the regexp literals of the standard library and 206 gems).

A `-` without a single character before it can be interpreted as the character `-`, and kramdown 2.6.1 used it in the form `[[[:alnum:]]-_.]` (alphanumerics and `-`, `_` and `.`).
Even a bug of Onigmo, if it works in a form that can be interpreted, is accepted by default.
For when an error is wanted, `(*strict_class_ranges)` is provided.
