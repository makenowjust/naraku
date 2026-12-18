---
translation: ../../../ja/spec/onigmo_bugs/level_ignored_in_conditions.md
translation_sha256: 940fcbad3c91e633a8a55ef251ef0821495feb85fdf07c15bf11ec4ceb46e4c7
---
# The levels of conditionals are read and discarded

## Current Onigmo/Ruby behavior

A level can be written in the conditions of a conditional that are enclosed in `<...>` or `'...'` (`(?(<name+n>)...)`, `(?(<1+n>)...)`), but the level is read and discarded.
The condition looks only at whether the group has a value, regardless of the level.
A level cannot be written in a condition of a number that is not enclosed (`(?(1+0)...)`), and it is an error.

```ruby
/(?<n>a)(?(<n-1>)b|c)/ =~ "ab"                     # => 0 (holds although there is no depth -1)
/(?<x>(?<n>a)|c){0}\g<x>(?(<n+0>)b|d)/ =~ "ad"     # => nil (holds although depth 0 has no value)
Regexp.new('(a)(?(1+0)b|c)')                       # => RegexpError (invalid char in group name <1+0>)
```

## Naraku's behavior

A condition with a level looks at the value of the group at the same depth as a back reference with a level does.
A level can be written in any condition: of a number, of a relative number or of a name ([References](../references.md#conditionals), test case `conditional_level`).

## Rationale

A written level being read and discarded and having no meaning is a bug that no one wants.
The meaning of the level is made to agree with that of the back reference `\k<name+n>`.
