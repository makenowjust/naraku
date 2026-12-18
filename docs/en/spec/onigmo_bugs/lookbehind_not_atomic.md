---
translation: ../../../ja/spec/onigmo_bugs/lookbehind_not_atomic.md
translation_sha256: 561481cf6599e54a32dfb773542394b6ed96d46a62619b9400b2270f86546e25
---
# Lookbehinds are not atomic, and fixed-length lookbehinds are read forward

## Current Onigmo/Ruby behavior

Lookaheads are atomic, but lookbehinds are not atomic.
When what follows fails after leaving a lookbehind, the other ways of reading in the lookbehind are tried.

Also, a fixed-length lookbehind goes back by its length and then reads its contents forward.
So the last iteration of a repetition in a lookbehind reads the characters on the side near the position of the lookbehind.

```ruby
/(?<=(?:(a)|(.))b)c\2/ =~ "abca"            # => 2 (the lookahead /(?=(?:(a)|(.))b)..c\2/ does not match)
/(?<=(.){2})x/.match("abx")[1]              # => "b"
/(?<=((.)(.)){2})x/.match("abcdx").captures # => ["cd", "c", "d"]
```

Under `i`, the length to go back is the number of characters after case folding (`ß` is the two characters `ss`).
So when a character whose number of characters changes by case folding (such as `ß`) is written in a lookbehind, the written character itself cannot be read.
A positive lookbehind continues from the position where it finished reading its contents, so the position of what follows shifts too.

```ruby
/(?<=ß)/i =~ "ß"                            # => nil
/(?<=ß)x/i.match("ßxx").byteoffset(0)       # => [3, 3] (matches without reading x)
/(?<!ß)x/i =~ "ßx"                          # => 1
```

## Naraku's behavior

Lookbehinds are atomic, as lookaheads are, and all of them, including the fixed-length ones, read their contents backward ([Assertions](../assertions.md#lookahead-and-lookbehind), test cases `lookaround_atomic` and `lookbehind_backward`).
Runs of characters in a lookbehind under `i` are also read by the same rules as outside a lookbehind ([Case-insensitive matching](../case-folding.md#runs-of-characters), test case `fold_literal_runs`).

## Rationale

A single rule is enough, and captures can be written in unrestricted lookbehinds too.
Making them atomic determines a single result regardless of the method of matching.
The lookbehinds of PCRE2, .NET and Java are atomic too.

Only the following three change.

- Patterns that refer to a capture in a positive lookbehind by a back reference outside it, and that fail with the first way of reading
- Captures of repetitions in fixed-length lookbehinds
- Patterns that have, in a lookbehind under `i`, a character or a run that is equal by case folding to a string with a different number of characters (such as `ß` and `ss`)

There were none of these in the 4,608 regular expressions surveyed.

In TruffleRuby 40.1.0, of the three examples of atomicity and direction, the first does not match, like Naraku.
The second and the third give the same results as the current Ruby.
The three examples under `i` all give the same results as Naraku.
