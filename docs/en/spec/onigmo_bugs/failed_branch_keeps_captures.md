---
translation: ../../../ja/spec/onigmo_bugs/failed_branch_keeps_captures.md
translation_sha256: 5c8d8c1cc7f3f6c3bbe6561b6f4fac4a50504b3bb95317bc649ae22d990ef186
---
# Captures set in a failed branch stay

## Current Onigmo/Ruby behavior

Onigmo pushes onto the stack only the values of the groups that need to be restored on backtracking.
When it gets that decision wrong, the value of a group set in a failed branch stays even after backtracking.

```ruby
/(a(?:a|\1))b/.match("aaab")[0]        # => "aaab" ("aab" in Perl, PCRE2 and Oniguruma)
m = /(a|b|){2}aa/.match("aa")
[m.begin(1), m.end(1)]                 # => [1, 0]
m[1]                                   # => ArgumentError
```

In the first, the end of group 1, closed in the branch `a`, is not restored after the following `b` fails, and the `\1` of the next branch reads `aa`, the value of a group that should not be closed yet.
In the second, the beginning of the group comes after its end.

## Naraku's behavior

All the changes of the captures made in a failed branch, of both the beginnings and the ends, are restored ([References](../references.md#back-references), test case `back_ref_restored_captures`).

## Rationale

Returning different answers to the same question depending on whether an optimization applies is a bug.

TruffleRuby 40.1.0 gives the same results as Naraku for both examples (`"aab"` for the first, and `[0, 0]` for group 1 in the second).
JRuby 10.1.3.0 also gives the same result as Naraku for the second example.
