---
translation: ../../../ja/spec/naraku_extensions/switches.md
translation_sha256: 57acc0d6c1523aa36a13bc71930375754e0637d9832f578bdef8c603f9d31ba6
---
# Feature switches `(*name)`

## Current Onigmo/Ruby behavior

`(*` is the form of `(` followed by the quantifier `*`, and is an error.

```ruby
Regexp.new('(*class_sets)a')   # => RegexpError (target of repeat operator is not specified)
```

## Naraku's behavior

`(*name)` at the head of a pattern or a group changes a feature in the whole of that subexpression ([Flags and switches](../flags-and-switches.md)).
`(*name=off)` puts it back to the default.

- `(*class_sets)`: Treats character classes as sets of characters and strings ([Character classes](../classes.md)).
- `(*string_escapes)`: Makes escapes that write multiple characters strings, and allows string items in character classes ([`string_escapes`](./string_escapes.md)).
- `(*unicode_consistent)`: Uses the consistent charset in non-Unicode encodings ([Encodings](../encoding.md)).
- `(*strict_escapes)`: Makes alphanumeric unknown escapes errors ([Characters](../characters.md#unknown-escapes)).
- `(*grapheme_cluster_boundaries)`: Makes `\y` and `\Y` assertions of grapheme cluster boundaries ([`grapheme_boundary_escapes`](./grapheme_boundary_escapes.md)).
- `(*strict_assertion_quantifiers)`: Makes quantifiers attached to anchors and lookarounds errors ([`quantified_assertion`](../onigmo_quirks/quantified_assertion.md)).
- `(*character_names)`: Makes `\N{name}` character names ([`character_names`](./character_names.md)).
- `(*possessive_intervals)`: Makes `+` after an interval (of the form `{n,m}`) the possessive marker ([`possessive_interval`](../onigmo_quirks/possessive_interval.md)).
- `(*strict_class_ranges)`: Makes `-` right after a nested class of a character class an error ([`range_with_nested_class`](../onigmo_bugs/range_with_nested_class.md)).

A switch with a value is written `(*name=value)`.

- `(*case_fold=value)` and `(*case_fold_locale=value)`: Choose the kind of case folding and the locale ([`case_fold_switches`](./case_fold_switches.md)).

The switches that lower resource limits are also written `(*name=value)`.
The settings of each engine are written as implementation settings `(**name)`.
Both can be written only at the head of the whole pattern.

- `(*max_parse_depth=value)`, `(*timeout=value)` and so on: Lower resource limits ([`execution_settings`](./execution_settings.md)).
- `(**name)` and `(**name=value)`: This is an implementation setting.
  An engine ignores the names that it does not know, emitting a warning ([`execution_settings`](./execution_settings.md)).

## Rationale

This is to let the behaviors that differ from the current Ruby and cannot be changed by default be chosen feature by feature.
`(*` is a syntax that is an error now, so no pattern that works now changes.
