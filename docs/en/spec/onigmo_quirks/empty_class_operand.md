---
translation: ../../../ja/spec/onigmo_quirks/empty_class_operand.md
translation_sha256: eb0dc68fe06016912621ddce5846b1fcc36808ec0f85ad68b40ea4899855ab81
---
# The empty operand of `&&` of a character class

## Current Onigmo/Ruby behavior

When one operand of `&&` of a character class is empty (`[a&&]`, `[&&a]` and `[a&&&&b]`), that operand is read as the empty set.
Therefore, `[a&&]` matches nothing, and `[^a&&]` matches any character.

```ruby
/[a&&]/ =~ "a"    # => nil
/[&&a]/ =~ "a"    # => nil
/[^a&&]/ =~ "a"   # => 0
```

## Naraku's behavior

An empty operand is error `EMPTY_CHAR_CLASS_OPERAND` ([Character classes](../classes.md#character-classes), test case `class_nested_and_intersection`).

## Rationale

An intention to write a character class that matches nothing with an empty operand of `&&` is hard to imagine, and it is more natural to see it as a mistake.
No example of its use has been found either.
