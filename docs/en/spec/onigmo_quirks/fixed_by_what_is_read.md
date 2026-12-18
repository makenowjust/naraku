---
translation: ../../../ja/spec/onigmo_quirks/fixed_by_what_is_read.md
translation_sha256: 3e0a05cfa763d17e4372a3516675313e229f28910aa91c5293eb810a4fd33e90
---
# The pattern encoding is fixed by the syntax

## Current Onigmo/Ruby behavior

Ruby decides whether to fix the encoding by the syntax of the pattern.
The pattern is fixed to the source encoding even when a comment that the matching does not read has a non-ASCII character, and even when the pattern has a `\p{...}`.
A fixed pattern is an error when it is matched against a string of another encoding that contains non-ASCII characters.

```ruby
/a(?#é)/.encoding         # => UTF-8
/\p{Alpha}/.encoding      # => UTF-8
/a(?#é)/ =~ "あa".encode("EUC-JP")   # => Encoding::CompatibilityError
```

## Naraku's behavior

The encoding is fixed automatically when the characters that the matching reads or a group name have a non-ASCII character, or when a `\p{...}` or a `\N{...}` under `(*character_names)` has a name that cannot be used in the US-ASCII charset ([Encodings](../encoding.md#automatic-fixing-of-the-encoding), test cases `encoding_not_fixed` and `group_names_fix_encoding`).
Comments, and a `\p{...}` with a name that can be used in the US-ASCII charset, are not reasons to fix it.

## Rationale

The decision is by whether something applies to the matching, not by the syntax.
However, the names of groups go out as strings of the pattern encoding, so a non-ASCII character in them fixes the encoding.
It is more convenient for a pattern whose encoding is not fixed to be usable for strings of various encodings.
The only change is that matches that are errors now stop being errors.
