---
translation: ../../../ja/spec/onigmo_bugs/prism_class_starting_with_bracket.md
translation_sha256: 89196d59eff579a01ac649fbd5a60d645ee14aaf258d86e6ecf15ce42ae260ef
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

## Naraku's behavior

`]` right after `[` (right after `[^` when negated) is the character `]` ([Character classes](../classes.md), test cases `class_simple` and `class_leading_bracket`).
The same holds right after the `[` of a nested class.

## Rationale

The same regexp literal being an error or not depending on the parser of Ruby is a bug that no one wants.
It follows the way Onigmo and parse.y read it.
