---
translation: ../../../ja/spec/onigmo_bugs/escapes_in_group_names.md
translation_sha256: e39a5803659072b84b951e5a7330d5da8ed55f58f90a5704cd62658ca7f1257f
---
# Escapes in group names give different names depending on the syntax

## Current Onigmo/Ruby behavior

Onigmo does not interpret escapes in group names, and takes the string as written as the name.
Ruby, on the other hand, preprocesses the escapes before passing a regular expression to Onigmo, and converts the escapes in names too.
The preprocessing turns the escapes of the characters `0x00` to `0x7F` back into the form `\xHH`, and the other characters into their byte sequences.
So whether an escape in a name is interpreted as a part of the name changes with the escaped character.

```ruby
/(?<\x61>x)\k<a>/                    # => SyntaxError (undefined name <a> reference)
/(?<\u3042>x)\k<あ>/ =~ "xx"          # => 0
/(?<\xe3\x81\x82>x)\k<あ>/ =~ "xx"    # => 0
```

## Naraku's behavior

An escape in a name stands for a character, as outside a name, and that character goes into the name ([Alternation and groups](../groups.md#captures), test case `capture_named`).
The same holds for escapes in the names of references.

## Rationale

The same escapes in names being interpreted or not depending on the escaped character is a bug that no one wants.
In the regular expressions of ECMAScript too, escapes in names are interpreted.
