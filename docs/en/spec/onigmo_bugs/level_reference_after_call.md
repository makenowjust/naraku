---
translation: ../../../ja/spec/onigmo_bugs/level_reference_after_call.md
translation_sha256: 340c8bdbadafd9e9571f719327fbe81733f52b463d02be54a8bbe3f350883b09
---
# After a subexpression call, a back reference with a level cannot read the value at the same depth

## Current Onigmo/Ruby behavior

After a group is called as a subexpression, reading the value of the group at the same depth with `\k<name+0>` from outside the call fails.

```ruby
/(?<x>.)\g<x>\k<x+0>/ =~ "aba"   # => nil
/(?<x>.)\g<x>\k<x+0>/ =~ "aaa"   # => nil
```

`\k<x+0>` is supposed to read the value of `x` set at depth 0.

For a back reference with a level, Onigmo walks the stack to look for the value of the group.
The result depends on what stays on the stack.

## Naraku's behavior

A group has a value for each call depth, and `\k<name+n>` reads the value at that depth ([References](../references.md#back-references-with-levels), test case `back_ref_level`).
`/(?<x>.)\g<x>\k<x+0>/` reads the value of `x` at depth 0, and matches `"aba"`.

## Rationale

A back reference with a level is a construct that reads a value by referring to a call depth, and not being able to read the value set at that depth is a bug.
An implementation that walks the stack also takes work proportional to the depth of the stack for each reference.
