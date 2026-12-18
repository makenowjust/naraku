---
translation: ../../../ja/spec/onigmo_bugs/empty_loop_check.md
translation_sha256: 553cae2f6cb5874eacfe981d308aaf76f901ab2912ffd79081ceed798cd1a524
---
# With the check of empty iterations, a matching does not stop, and a rewriting that should give the same result changes the result

## Current Onigmo/Ruby behavior

When an iteration of a repetition is empty (it ends at the position where it started reading), Onigmo decides whether to continue the repetition by looking at the immediately preceding values of the captures in addition to the position.
This mechanism has the following defects.

When a group in a lookahead is set again to the same non-empty value in each iteration, Onigmo takes it as a progress, and the repetition does not stop.
Without `Regexp.timeout`, it uses up the memory.

```ruby
/(?:(?=(a))())*/.match("a")   # does not stop
/((?=(a)))*/.match("a")       # does not stop
```

When an empty iteration sets a group that was an empty string to an empty string at another position, the value of that iteration does not stay.
The value of an iteration that makes a non-empty value empty stays, so two similar patterns give results that do not agree.

```ruby
/(a?)*/.match("a").offset(1)      # => [1, 1]
/(?:()a?)*/.match("a").offset(1)  # => [0, 0]
```

Depending on the size of its body, a counted repetition is either expanded and matched without the check, or matched by instructions with the check.
Therefore, depending on the body and the string, a rewriting that should give the same result changes the result.

```ruby
/(?:(a|){1,3}b){2}/ =~ "bb"   # => nil
/(?:(a|)+b){2}/ =~ "bb"       # => 0
/(?:a|^){3}/.match("a")[0]    # => ""
/(?:a|^){2}/.match("a")[0]    # => "a"
```

The result also changes with or without the matching cache (memoization).

## Naraku's behavior

A single rule is defined for empty iterations, including that the iterations up to the lower bound are not checked and how the captures are compared ([Repetition](../quantifiers.md#empty-iterations), test cases `quant_empty_iterations`, `quant_empty_iterations_with_captures`, `quant_empty_iterations_in_lookaround` and `quant_empty_iterations_by_bounds`).

- If the captures at the end of an empty iteration are the same as at the start of any of the iterations that started at the same position, it is not a progress.
  Groups that are set to the same value in each iteration do not by themselves make a progress.
  There are finitely many ways to take the captures, so empty iterations that are progresses do not continue without end at the same position.
- An empty iteration that changes a group that was an empty string to an empty string at another position is also a progress, as are the other changes of the captures.
  `(a?)*` and `(?:()a?)*` both keep the value of the empty iteration.
- The iterations up to the lower bound are not checked.
  The expanded form and the unexpanded form give the same result.

The behavior of continuing the repetition when an empty iteration sets a group is kept, since ruby/spec requires it.

```ruby
/(a|\2b|())*/.match("aaabbb").to_a   # => ["aaabbb", "", ""]
```

## Rationale

Not stopping, answers changing with a rewriting of the same pattern and results changing with memoization all come from the same mechanism.
The defects alone cannot be separated out while the mechanism is kept, so the rule is defined anew.

In TruffleRuby 40.1.0, the two examples of groups in a lookahead stop and give the same results as Naraku, and `(?:(a|){1,3}b){2}` matches `"bb"`.
In JRuby 10.1.3.0, the examples with lookaheads do not stop, but the four examples of counted repetitions all give the same results as Naraku.
