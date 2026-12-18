---
translation: ../../../ja/spec/onigmo_quirks/escapes_in_posix_bracket_names.md
translation_sha256: 807615b29d5f6ec60301fe23f1c12f8d3e36bd52326c9e2a60d1f45c982392ed
---
# Escapes in the names of POSIX brackets

## Current Onigmo/Ruby behavior

Onigmo does not read the escapes in the name of a POSIX bracket as characters.
A `[:...:]` whose name contains `\` is an error, as an unknown name.

```ruby
Regexp.new('[[:\x61lpha:]]')    # => RegexpError (invalid POSIX bracket type)
Regexp.new('[[:\u0061lpha:]]')  # => RegexpError (invalid POSIX bracket type)
/[[:\x61lpha:]]/                # => SyntaxError (invalid POSIX bracket type)
```

## Naraku's behavior

An escape in the name stands for a character, as it does outside the name, and that character goes into the name.
`[:\x61lpha:]` is `[:alpha:]` ([Character classes](../classes.md#posix-brackets), test case `posix_bracket_escape_in_name`).

## Rationale

This is consistent with reading the escapes in the names of groups as characters ([`escapes_in_group_names`](../onigmo_bugs/escapes_in_group_names.md)).
There is no reason for the meaning of escapes to change only inside names.
