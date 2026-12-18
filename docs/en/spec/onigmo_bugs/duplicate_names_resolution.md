---
translation: ../../../ja/spec/onigmo_bugs/duplicate_names_resolution.md
translation_sha256: aeca7d4c5e7e9607ee47eb096b365ab936746196739db88e84a51ed3c4bf8d63
---
# A conditional looks only at the leftmost of the groups with the same name

## Current Onigmo/Ruby behavior

When there are several groups with the same name, the conditional `(?(<name>)...)` looks only at the leftmost group.
Even if another group has a value, the condition does not hold if the leftmost group has no value.

```ruby
/(?<n>a)?(?<n>b)?(?(<n>)yes|no)/ =~ "byes"    # => nil
```

Elsewhere, a name looks at the groups that have a value.

- The matching result (`MatchData#[]`): the group with the largest number among the groups that have a value.
- The back reference `\k<name>`: it tries to read the groups that have a value, from the largest number down, and settles on the first group that it can read.
  Even if what follows fails later, it does not go back to the other groups.

A back reference by name does not look at the groups with the same name to the right of the reference.

## Naraku's behavior

A conditional holds if any one of the groups has a value ([References](../references.md#conditionals), test case `conditional_duplicate_names`).
A back reference, as in Onigmo, tries to read the groups that have a value, from the largest number down (test case `back_ref_duplicate_names`).
It can also refer to the groups with the same name to the right of the reference.

## Rationale

That only the conditional looks at the leftmost group and does not hold although another group has a value is behavior that no one wants.
In the surveyed corpus (the regexp literals of the standard library and 206 gems), there was no pattern that refers to groups with the same name by a back reference or a conditional.
