---
translation: ../../../ja/spec/onigmo_bugs/unfixed_pattern_on_ascii_string.md
translation_sha256: 311abb1d534f0bda64a65926f9dd965cefe87fecdccc8f32e33432cfdc14dc35
---
# The result of a pattern whose encoding is not fixed changes with whether the string is ASCII-only

## Current Onigmo/Ruby behavior

A pattern whose encoding is not fixed (its encoding is US-ASCII) matches an ASCII-only string in US-ASCII, and other strings in the string encoding.
US-ASCII has no `ß` or `ﬁ`, so the strings `ss` and `fi` do not arise under `i`.
The match of the same part changes with an unrelated place in the string.

```ruby
/\A[[:lower:]]x/i =~ "ssx"        # => nil
/\A[[:lower:]]x/i =~ "ssx\u{E9}"  # => 0 (just adding é at the end makes the ss at the head match)
/\A[[:lower:]]x/iu =~ "ssx"       # => 0
```

## Naraku's behavior

A pattern whose encoding is not fixed matches a string of an ASCII-compatible encoding in the string encoding, regardless of the contents of the string ([Encodings](../encoding.md#automatic-fixing-of-the-encoding), test case `encoding_not_fixed`).

## Rationale

The result is made to depend on the encodings of the pattern and the string, and not on the contents of the string (whether it is ASCII-only).
The current behavior comes from Ruby's `re.c` using US-ASCII, the marker of an encoding that is not fixed, as the matching encoding as it is.
