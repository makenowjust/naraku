---
translation: ../../../ja/spec/onigmo_quirks/group_names_like_numbers.md
translation_sha256: d0213d8d0b98bc82d44053ce86078e687325e6050f84722eb05ec954b562fd66
---
# Group names that begin with `+` and a digit can be written

## Current Onigmo/Ruby behavior

A group name that begins with a digit or `-` is an error, but a name that begins with `+` and a digit (such as `+1`) can be written.
That group cannot be called by its name.
This is because `\g<+1>` is read as a call by a relative number.

```ruby
Regexp.new('(?<-1>x)')         # => RegexpError (invalid group name <-1>)
/(?<+1>x)/.names               # => ["+1"]
/(?<+1>x)\k<+1>/ =~ "xx"       # => 0
Regexp.new('(?<+1>x)\g<+1>')   # => RegexpError (numbered backref/call is not allowed. (use name))
```

## Naraku's behavior

A name that begins with `+` and a digit is also error `INVALID_GROUP_NAME`, as a name that begins with a digit or `-` is ([Alternation and groups](../groups.md#captures), test case `capture_named`).

## Rationale

`+1` has the form of a relative number, as `-1` does.
`\k<+1>` and `\g<+1>` are ambiguous between a reference by a name and a relative number.
This treats them the same as the names that begin with `-`.
