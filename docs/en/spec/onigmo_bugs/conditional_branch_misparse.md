---
translation: ../../../ja/spec/onigmo_bugs/conditional_branch_misparse.md
translation_sha256: e813e58bc359716c45f62fd223b82f0b0be6668b6c8b570da63af04e2be4975c
---
# A `|` in a group in a branch of a conditional is read as the separator of the conditional

## Current Onigmo/Ruby behavior

When a branch of a conditional is only a single group with an alternation, the `|` in that group is read as the separator of the conditional.
`(?(1)(?:b|c))` becomes the same as `(?(1)b|c)`.

```ruby
/(a)(?(1)(?:b|c))/ =~ "ac"   # => nil
/(a)(?(1)(?:b|c))/ =~ "ab"   # => 0
```

## Naraku's behavior

Only a `|` directly in a conditional is a separator of the conditional.
`(?(1)(?:b|c))` reads `b` or `c` if the condition holds, and reads nothing if it does not ([References](../references.md#conditionals), test case `conditional_group_branch`).

## Rationale

A `|` enclosed in a group becoming a separator of the construct outside is behavior that no one wants.

TruffleRuby 40.1.0, like Naraku, matches `(a)(?(1)(?:b|c))` against `"ac"`.
