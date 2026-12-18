---
translation: ../../ja/spec/matching.md
translation_sha256: 535924e3b5e0ad1c8e8c7aeb49385875d1ace399347c0dcc72e868f491c7b300
---
# Rules of matching

This file describes the overall procedure that decides the matching result.
How each construct is read is written in the other files, on top of this procedure.

A matching is a backtracking that tries candidates with priorities in order.
Each part of the pattern produces the candidates of the ways to match the string, in the order of the priority.
The matching tries what follows of the pattern with the first candidate, and goes back to the next candidate only when what follows fails.
The first candidate that reaches the end of the pattern is the matching result.

## Matching input

A matching takes the following as its input.

- Pattern: the parsed syntax tree.
  Each part of the syntax tree has the settings in effect at that place.
  The settings are the charset that decides the sets of characters, the `i` flag and the kind of case folding, the `m` flag, `d`, `a` and `u` of the character types, and the switches (`(*name)`).
  The settings are decided at parse time, and they do not change during the matching.
  The names of `\p{...}` and `\N{...}` are resolved in the charset of the matching encoding.
  Which encoding the matching is in is described in [Encodings](./encoding.md).
- String: a byte sequence and its encoding.
  A position is the number of bytes from the head of the string.
  When the string is `n` bytes long, the positions are from `0` to `n`.
- Start position: the position where the matching starts.
- End of the previous match: the position where `\G` matches.
  In a single search, when there is no previous match, the start position of the search is taken as the end of the previous match ([Search](#search)).
  In successive matches, it is the end of the match taken before ([Successive matches](#successive-matches)).

The string is always the whole string.
The part before the start position is also visible to lookbehind, word boundaries and so on.

> **Test case**: `match_string_before_start`
>
> * `/(?<=a)b/ =~ "ab"` at 1 => MATCH `[(1, 2)]`
> * `/\Ab/ =~ "ab"` at 1 => NO MATCH
> * `/\Gb/ =~ "ab"` at 1 => MATCH `[(1, 2)]`

## Characters and positions

The characters of a string are the units that the encoding reads from the head of the string.
A position is always at a character boundary (including both ends of the string).

"Read one character" in a matching means one character in the string encoding.
Reading forward reads the character that starts at the current position, and advances to the end of that character.
Reading backward reads the character that ends at the current position, and goes back to the start of that character.

The string is assumed to be a valid byte sequence in its encoding.
The result of a matching on a string with an invalid byte sequence is undefined ([`invalid_bytes`](./onigmo_quirks/invalid_bytes.md)).

## Matching state

During a matching, the following tuple of values is carried along.
This is called the matching state.

- Position: the current position in the string.
- Start of the match: the start of the range of the match.
  It is the start position when the matching starts, and `\K` changes it to the position at that time ([Assertions](./assertions.md)).
- Captures: the captured range for each group number.
  A group that has not captured is "unset".
- Call depth: the depth of subexpression calls, and the captures for each depth.
  Back references with levels (`\k<name+n>`) use them ([References](./references.md)).
- Iterations of repetitions: for each repetition that the matching is now in, the position where the current iteration started, and the groups entered in that iteration.
  The check of empty iterations uses them ([Repetition](./quantifiers.md)).

Each part of the pattern receives a state, and produces the states after reading that part.
A state is treated as a value, and an earlier state is not rewritten.
Therefore, when backtracking goes back to an earlier candidate, the state goes back to the state of that candidate, captures included.

## Backtracking

From the state it receives, each part of the pattern produces the ways that the part matches, in the order of the priority.
If there is no way to match, the part fails.

A matching proceeds as follows.

1. Read the first part of the pattern with the initial state.
2. Of the candidates that the part produced, read what follows of the pattern from the first one.
3. When what follows fails, read what follows from the next candidate (backtracking).
4. The first candidate from which the pattern is read to its end is the matching result.
   When it cannot be read from any candidate, the matching from that position fails.

The order of the candidates of each construct is described in its own file.
The overall shape is decided by the following.

- Concatenation (`XY`): for each candidate of `X`, `Y` is read from its state.
  `Y` is read with the first candidate of `X`, and when `Y` fails, the matching moves to the next candidate of `X`.
- Alternation (`X|Y`): all the candidates of `X` are produced, and then the candidates of `Y`.
- Repetition: in each iteration, the candidates of the body are produced in the order of the body.
  In each state after the lower bound is reached, a greedy repetition produces the candidate that iterates once more first, and the candidate that stops there after it.
  A reluctant repetition does the opposite ([Repetition](./quantifiers.md)).
- Atomic groups (`(?>X)`), possessive repetitions and lookaround: only the first candidate of the content is produced.
  Even when what follows fails, the matching does not go back to the next candidate of the content.

> **Test case**: `match_priority`
>
> * `/a|ab/ =~ "ab"` => MATCH `[(0, 1)]`
> * `/(a|ab)(c|bcd)/ =~ "abcd"` => MATCH `[(0, 4), (0, 1), (1, 4)]`
> * `/(?:a|ab)c/ =~ "abc"` => MATCH `[(0, 3)]`
> * `/(?>a|ab)c/ =~ "abc"` => NO MATCH
>
> The result is not the longest match but the first match in the order of the priority.
> In `(a|ab)(c|bcd)`, `c` cannot be read after `a`, so the candidate `bcd` is chosen.
> The atomic group does not go back to `ab`, even when what follows fails after reading `a`.

When backtracking goes back, the captures go back to the captures of the candidate it goes back to.
On the other hand, a capture that another part set stays as it is, unless the matching goes through the same group later.

> **Test case**: `match_captures_on_backtracking`
>
> * `/(?:(a)b|ac)/ =~ "ac"` => MATCH `[(0, 2), nil]`
> * `/(?:(a)|b)*/ =~ "ab"` => MATCH `[(0, 2), (0, 1)]`
>
> The first sets group 1 in the candidate `(a)b`, but `b` cannot be read and the matching goes back to the candidate `ac`, so group 1 is unset.
> In the second, group 1 captures `a` in the first iteration, and `b` in the second iteration does not go through group 1, so the capture stays.

## Direction of reading

A pattern is usually read forward.
The content of a lookbehind (`(?<=X)`, `(?<!X)`) is read backward from the position of the lookbehind ([Assertions](./assertions.md)).

When reading backward, each part reads a string that ends at the current position.
A concatenation reads its last part first.
The other rules are the same as forward.
In an alternation the left candidate comes first, and in a greedy repetition the candidate that iterates once more comes first.
Even when read backward, a capture is the range `(start, end)` in the string.

> **Test case**: `match_backward`
>
> * `/(?<=(.)(.))c/ =~ "abc"` => MATCH `[(2, 3), (0, 1), (1, 2)]`

## Matching result

When a matching succeeds, the result is the following.

- Range of the match: from the start of the match to the position, of the state in which the pattern is read to its end.
  Without `\K`, the start of the match is the start position of the matching.
- Captures: the captures for each group, of that state.

When a group is referred to by a name and there are several groups with the same name, it refers to the one with the largest number among those that are set.
If none of them is set, it is unset.
How back references and conditionals treat groups with the same name is described in [References](./references.md#referring-to-groups).

> **Test case**: `match_result_keep`
>
> * `/a\Kb/ =~ "ab"` => MATCH `[(1, 2)]`

## Search

A search tries the character boundaries in order from the start position to the end of the string, and returns the result at the first position where the matching succeeds.
Therefore, the result is the first in the order of the priority among the matches whose matching started at the leftmost position.
With `\K`, the range of the match may start to the right of the position where the matching started.
Which match is chosen is decided by the position where the matching started, not by the start of the range.

`\G` matches at the end of the previous match.
When there is no previous match, the start position of the search is taken as the end of the previous match.
While the character boundaries are tried in order, the end of the previous match does not change.

> **Test case**: `search_leftmost`
>
> * `/b|ab/ =~ "ab"` => MATCH `[(0, 2)]`
> * `/a\Kb|ab/ =~ "ab"` => MATCH `[(1, 2)]`
> * `/b\G/ =~ "ab"` => NO MATCH
> * `/(?:a.L..|b)L/ =~ "abLxxL"` => MATCH `[(0, 6)]`
>
> In the first, the candidate `ab` succeeds at position 0, so `b` at position 1 is not tried.
> In the second, the candidate `a\Kb` started from position 0 succeeds first, so the range is `(1, 2)`.
> The third does not match, because position 1 after reading `b` is not the start position of the search (position 0).
> In the fourth, `bL` from position 1 also succeeds, but the candidate from position 0 reads up to the second `L` and succeeds first.

A backward search (`String#rindex` and so on) tries the positions from the start position toward the head of the string.
The matching from each position reads forward, as in the forward search.

## Successive matches

`String#gsub`, `String#scan`, `String#split` and so on take all the matches in the string in order from the head.
To take successive matches, the search is repeated with the following rules.

- The first search starts from the start position.
- When it matches, the next search starts from the end of that match.
- However, when the match read nothing (the end of the match is the same as the position where its matching started), the next search starts one character after that position.
  When it read nothing at the end of the string, it ends there.
  A match that read characters is not regarded as having read nothing, even when `\K` makes its range empty.
- A match with the same range as the previous match is not taken.
  This match reads nothing, so the next search starts one character after that position.
  The range is the same only when a match that reads nothing at the same position follows a match that `\K` made empty.
- `\G` matches at the end of the previous match.
  In the first search there is no previous match, so the start position is taken as the end of the previous match.
- When it no longer matches, it ends.

> **Test case**: `matches_empty`
>
> * `/x*/ =~ "abc"` => MATCHES `[[(0, 0)], [(1, 1)], [(2, 2)], [(3, 3)]]`
> * `/(a)|/ =~ "bab"` => MATCHES `[[(0, 0), nil], [(1, 2), (1, 2)], [(2, 2), nil], [(3, 3), nil]]`
> * `/x/ =~ "abc"` => MATCHES `[]`
>
> In `/(a)|/`, the next search starts from the end (position 2) of the match that read `a` at position 1, so the empty match at position 2 is also taken.

> **Test case**: `matches_keep`
>
> * `/a\K/ =~ "aaa"` => MATCHES `[[(1, 1)], [(2, 2)], [(3, 3)]]` (onigmo=MATCHES `[[(1, 1)], [(3, 3)]]`)
> * `/(a)?\K/ =~ "aa"` => MATCHES `[[(1, 1), (0, 1)], [(2, 2), (1, 2)]]` (onigmo=MATCHES `[[(1, 1), (0, 1)], [(2, 2), nil]]`)
> * `/a\K|/ =~ "aa"` => MATCHES `[[(1, 1)], [(2, 2)]]`
>
> Every match has an empty range because of `\K`, but it reads `a`, so the next search starts from the end of the match.
> The current Ruby searches again one character ahead after a match with an empty range (the loop of `String#gsub` and `String#scan`), so in `/a\K/` it skips `a` at position 1 and tries from position 2.
> In `/(a)?\K/`, after the match that read `a` from position 1 (its range is `(2, 2)`), a match that reads nothing from position 2 is also found, but its range is the same `(2, 2)`, so it is not taken.
> The current Ruby does not try from position 1, so it does not take the match whose group 1 is `(1, 2)` ([`keep_skips_next_match`](./onigmo_bugs/keep_skips_next_match.md)).

> **Test case**: `matches_g_anchor`
>
> * `/\Ga/ =~ "aab"` => MATCHES `[[(0, 1)], [(1, 2)]]`
> * `/\G/ =~ "ab"` => MATCHES `[[(0, 0)]]` (onigmo=MATCHES `[[(0, 0)], [(1, 1)], [(2, 2)]]`)
>
> In `/\G/`, after the empty match at position 0, the next search starts from position 1, but `\G` matches only at the end of the previous match (position 0), so it ends.
> In the current Ruby, `\G` matches at the start position of each search (because `onig_search` of Onigmo makes `\G` match at the start position of the search, and Ruby passes the start position of each search to `onig_search`; [`g_anchor_in_successive_matches`](./onigmo_quirks/g_anchor_in_successive_matches.md)).
