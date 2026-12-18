---
translation: ../../../ja/spec/onigmo_quirks/back_ref_without_multichar_fold.md
translation_sha256: 61020004c95b8ade238562055f437af3099805ebd1b9fa83fb2e2eb08cdc3c94
---
# A back reference under `i` does not use the case folding that maps one character to multiple characters

## Current Onigmo/Ruby behavior

Under `i`, a run of characters regards `ß` and `ss` as equal, but a back reference does not.

```ruby
/ß/i =~ "ss"        # => 0
/(ß)\1/i =~ "ßss"   # => nil
/(ss)\1/i =~ "ssß"  # => nil
/(ß)\1/i =~ "ßẞ"    # => 0
```

## Naraku's behavior

A back reference, like a run of characters, reads a string that is equal to the result of the case folding of the value of the group ([Case-insensitive matching](../case-folding.md#back-references), test case `fold_back_ref`).

## Rationale

Under the same `i`, it is counterintuitive that a string written in the pattern and the value of a group have different rules for what is equal.
