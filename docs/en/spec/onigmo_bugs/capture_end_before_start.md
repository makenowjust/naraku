---
translation: ../../../ja/spec/onigmo_bugs/capture_end_before_start.md
translation_sha256: 89044dc264c7bbc789630841359d4ad135cc5a55dbe054315c1e0c139df16a4c
---
# In a repetition with an exact number of times, the end of a capture comes before its start

## Current Onigmo/Ruby behavior

In a group in a repetition with an exact number of times (`{3}`, `{3,3}`), the start of the group sometimes does not go back when a later iteration fails and the matching goes back to an earlier iteration.
The end stays the value of the earlier iteration, so the start of the capture comes after its end.
An operation that takes the string of that capture raises `ArgumentError`.

```ruby
m = "1b".match(/(1|^){3}/)
m.begin(1)                # => 1
m.end(1)                  # => 0
m.to_a                    # => ArgumentError (negative string size (or size too big))
"1b".scan(/(1|^){3}/)     # => ArgumentError
```

It happens when the body may match the empty string (`^`, `\b`, `\B`, `(?<!\w)` and so on).
It does not happen in a repetition with a variable number of times (`{1,3}`) or in a pattern with a back reference to the group (`/(1|^){3}(?:\1)?/`).

```ruby
"1b".scan(/(1|^){1,3}/)   # => [["1"]]
```

`MatchData#to_a`, `captures` and `[]`, and `scan` and `split` raise this `ArgumentError`. `begin` and `end` return inconsistent values.

## Naraku's behavior

The start of a capture never comes after its end ([Repetition](../quantifiers.md#empty-iterations), test case `quant_capture_of_fixed_count`).

## Rationale

A capture whose start comes after its end cannot be taken as a string.
That the same pattern raises an exception or not, depending on whether the number of times is exact or whether there is a back reference, is behavior that no one wants.
