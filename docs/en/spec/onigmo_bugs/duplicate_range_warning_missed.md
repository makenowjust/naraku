---
translation: ../../../ja/spec/onigmo_bugs/duplicate_range_warning_missed.md
translation_sha256: 53a51bd25c5b66e0089c00cea905312d8b6fee79d003768c789ce0a74a71751f
---
# The warning for overlapping items is not emitted, depending on the syntax

## Current Onigmo/Ruby behavior

When `$VERBOSE` is true, Onigmo emits the warning "character class has duplicated range" when items of a character class overlap.
However, only a part of the procedure that builds a character class looks at the overlaps, so depending on the order of writing, the encoding and the nesting, it emits no warning even when items overlap.

```ruby
$VERBOSE = true
Regexp.new("[c-ea-d]")      # warns
Regexp.new("[い-えあ-う]")  # does not warn (a non-ASCII range overlaps from the left)
Regexp.new("[あう-おい-え]")  # does not warn (い-え and う-お overlap)
/[\d\d]/                    # warns
/[\d\d]/u                   # does not warn
/[0-9\d]/u                  # does not warn
/[\d0-9]/u                  # warns
/[a[a]]/                    # warns
/[[a][a]]/                  # does not warn
/[[あ][あ]]/                # warns
```

For non-ASCII ranges, the condition that looks for overlaps is wrong, and it misses ranges that overlap from the left, among others.
Character types such as `\d` are added without looking at the characters already there, in Unicode encodings such as UTF-8.
Nested character classes are added without looking at the ASCII characters.

Also, the warning is emitted only once per pattern (once also for `[aa][bb]`).

## Naraku's behavior

A warning is returned for each overlapping item, regardless of the order of writing, the encoding and the nesting ([Character classes](../classes.md#warning-for-overlapping-items), test case `class_overlapping_items`).

## Rationale

Emitting no warning for overlapping items is an error and a side effect of the building procedure, and is not intended.
If warnings are returned by the same rule for every syntax, the positions of the items show where to correct.
