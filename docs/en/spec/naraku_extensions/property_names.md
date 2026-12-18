---
translation: ../../../ja/spec/naraku_extensions/property_names.md
translation_sha256: d2e55055cf5f525ac27971b35ee0c2473656f8fb45d075a204a4ac70df28b41b
---
# The form `name=value` for any property, and whitespace other than space (0x20), can be written in property names

## Current Onigmo/Ruby behavior

The form `name=value` of `\p{...}` can be written only with the three `Age=`, `Grapheme_Cluster_Break=` and `InCB=`.
`Grapheme_Cluster_Break=` and `InCB=` are for the implementation of `\X` to look up names internally, and are merely visible from the outside.
General categories (`gc=`), scripts (`sc=`), script extensions (`scx=`) and so on cannot be written in this form.
Abbreviated names (`GCB=Extend`) cannot be written either.

In names, only space (0x20) is ignored as whitespace, and tabs and so on are errors.

```ruby
Regexp.new('\p{Age=6.0}')                     # passes
Regexp.new('\p{Grapheme_Cluster_Break=Extend}') # passes
Regexp.new('\p{GCB=Extend}')                  # => RegexpError (invalid character property name {GCB=Extend})
Regexp.new('\p{Script=Hiragana}')             # => RegexpError (invalid character property name {Script=Hiragana})
Regexp.new('\p{gc=Lu}')                       # => RegexpError
Regexp.new("\\p{L\tu}")                       # => RegexpError (invalid character property name {L\tu})
```

## Naraku's behavior

The form `name=value` can be written for properties such as `Script`, `Script_Extensions`, `General_Category` and `Block`, including with abbreviated names.
The whitespace that is ignored when names are compared is the same as UAX44-LM3 of [UAX #44](https://www.unicode.org/reports/tr44/) ([Character classes](../classes.md#properties), test case `prop_simple`).

## Rationale

Both are syntax that is an error now, so no pattern that works now changes.
The form `name=value` is the syntax that [UTS #18](https://www.unicode.org/reports/tr18/) requires.
Perl, PCRE2, JavaScript, Java, Rust and others support it, and JavaScript can write only this form, so patterns brought from other languages work as they are.
It can also distinguish the names of values of different properties when they collide, such as the names of scripts and the names of general categories.
