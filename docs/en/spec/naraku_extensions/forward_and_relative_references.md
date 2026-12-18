---
translation: ../../../ja/spec/naraku_extensions/forward_and_relative_references.md
translation_sha256: 2e0e6f01f9dc5ed1e57adf811afddf83879355392064560eb53f55a4b4a5a327
---
# Back references that refer to a group to the right by a name and by a relative number, and conditionals with relative numbers

## Current Onigmo/Ruby behavior

A back reference can refer to a group to the right of the reference by a number, but by a name it is an error.
With relative numbers, `\k<-1>`, `\g<-1>` and `\g<+1>` can be written, but `\k<+1>` and the conditionals `(?(-1)...)` and `(?(+1)...)` are errors.

```ruby
/(?:\1b|(a))+/ =~ "aab"              # => 0
Regexp.new('(?:\k<n>b|(?<n>a))+')    # => RegexpError (undefined name <n> reference)
Regexp.new('(?:\k<+1>b|(a))+')       # => RegexpError (undefined name <+1> reference)
Regexp.new('(a)(?(-1)b|c)')          # => RegexpError (invalid conditional pattern)
```

## Naraku's behavior

A back reference can refer to a group to the right of the reference by any of a number, a relative number and a name.
The relative numbers `-n` and `+n` can be written in any of `\k`, `\g` and conditionals ([References](../references.md#referring-to-groups), test cases `back_ref_forward` and `conditional_relative`).

## Rationale

This syntax is an error now, so no pattern that works now changes.
Numbers, relative numbers and names become consistent in the groups that they can refer to and in the places where they can be written.
