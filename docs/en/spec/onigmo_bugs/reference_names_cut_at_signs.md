---
translation: ../../../ja/spec/onigmo_bugs/reference_names_cut_at_signs.md
translation_sha256: e695ab26ae97befd8664b3f4975bc89c2c9ac9d018785c01844038da7407a1c3
---
# Back references and conditionals cut names at the first `+` or `-`

## Current Onigmo/Ruby behavior

`+` and `-` can be written in group names (`(?<dec-octet>x)`, `(?<a+>x)`).
A subexpression call `\g<...>` can call by those names too.
However, a back reference `\k<...>` and a conditional `(?(<...>)...)` cut the name at the first `+` or `-` in it, and read the rest from there as a level.
So a name that can be defined and called is the error "invalid group name" in back references and conditionals.
Escapes in names are not interpreted ([`escapes_in_group_names`](./escapes_in_group_names.md)), so the name cannot be referred to even by escaping the sign.

```ruby
/(?<dec-octet>x)\g<dec-octet>/ =~ "xx"         # => 0
Regexp.new('(?<dec-octet>x)\k<dec-octet>')    # => RegexpError (invalid group name <dec-octet>>)
Regexp.new('(?<a+>x)(?(<a+>)y|z)')            # => RegexpError (invalid group name <a+>)y|z)>)
Regexp.new('(?<a-1>x)\k<a\-1>')               # => RegexpError (undefined name <a\> reference)
```

The cause is that there are two functions that read names.
The function that reads the names of definitions and calls reads `+` and `-` as characters of the name, but the function that reads the names of back references and conditionals (`fetch_name_with_level` of `regparse.c`) ends the name where a `+` or `-` appears.

## Naraku's behavior

Back references and conditionals read the end of a name as a level only when it is a `+` or `-` written without an escape, followed by digits.
Otherwise, they read the whole as the name, including `+` and `-`.
A name that ends with `+` or `-` and digits is referred to by escaping the sign ([References](../references.md#how-names-are-read), test case `ref_names_with_signs`).

## Rationale

That only back references and conditionals cannot refer to a name that can be defined and called is a discrepancy that comes from the separate functions that read names.
Naraku adds no restriction on names, and makes every name that can be defined possible to refer to by back references and conditionals.
This only gives a meaning to syntax that is an error now, so no pattern that works now changes.
The uri library of the standard library of Ruby uses the names of the rules of RFC 3986 (such as `dec-octet` and `IP-literal`) as group names, and calls them with `\g`.

The way of reading is decided by the characters as written alone, without looking at the names in the pattern.
This is because `(?<a>x)(?<a-1>y)\k<a-1>` is the level -1 of the name `a` in the current Ruby too, and changing the way of reading by the names in the pattern changes this meaning.
