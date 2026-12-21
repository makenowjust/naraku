---
translation: ../../../ja/spec/onigmo_bugs/prism_class_starting_with_bracket.md
translation_sha256: a0c21c989205864ad7f0faa199f27e1d04c1e37b146986d7c5df09875da68fe5
---
# In a regexp literal, Prism makes a `]` at the head of a character class an error

## Current Onigmo/Ruby behavior

Prism reads a `]` right after `[` in a regexp literal as an empty character class, and makes it a `SyntaxError`.
The same holds right after the `[` of a nested class.
With parse.y and `Regexp.new`, Onigmo reads a `]` right after `[` as the character `]`.

```ruby
# Prism
/[]a]/                       # => SyntaxError (empty char-class)
/[a[]b]]/                    # => SyntaxError (empty char-class)
/[^]a]/ =~ "]b"              # => 1
# parse.y
/[]a]/ =~ "]"                # => 0
Regexp.new('[]a]') =~ "]"    # => 0
```

This is the behavior not of Onigmo but of the regular expression parser of Prism (`pm_regexp_parse_lbracket` of `prism/regexp.c`).
A `]` right after `[^` is not an error.
In the master of Ruby, it has been corrected to read it as Onigmo does.

## Naraku's behavior

`]` right after `[` (right after `[^` when negated) is the character `]` ([Character classes](../classes.md), test cases `class_simple` and `class_leading_bracket`).
The same holds right after the `[` of a nested class.

## Rationale

The same regexp literal being an error or not depending on the parser of Ruby is a bug that no one wants.
It follows the way Onigmo and parse.y read it.
