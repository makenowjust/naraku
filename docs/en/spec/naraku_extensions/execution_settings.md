---
translation: ../../../ja/spec/naraku_extensions/execution_settings.md
translation_sha256: c604c7fbf891c18cb1c8035acbc158924a9fe928cc0157f426b94c0f3643ac71
---
# Resource limit switches `(*name=value)` and implementation settings `(**name)`

## Current Onigmo/Ruby behavior

There is no syntax for changing the resource limits in a pattern.
In Ruby, the timeout of the matching is decided outside the pattern (`Regexp.timeout` and `timeout:` of `Regexp.new`).
Both `(*` and `(**` are errors ([`switches`](./switches.md)).

```ruby
Regexp.new('(*timeout=1)a')   # => RegexpError (target of repeat operator is not specified)
Regexp.new('(**foo)a')        # => RegexpError (target of repeat operator is not specified)
```

## Naraku's behavior

Two forms of settings can be written at the head of the whole pattern ([Flags and switches](../flags-and-switches.md#resource-limit-switches)).

- `(*name=value)`: This is a resource limit switch.
  It is a switch of the specification, so every engine follows it.
- `(**name)` and `(**name=value)`: This is an implementation setting.
  It is a setting of each engine, and an engine ignores the names that it does not know.

### Common rules

Both forms can be written only in the run of switches at the head of the whole pattern.
In that run, they can be mixed with feature switches in any order.
Writing one outside the run of switches at the head of the whole pattern is error `MISPLACED_SWITCH`.
When a pattern is embedded in Ruby (`/x#{re}/`), the embedded pattern goes inside a group `(?-mix:...)`.
Therefore, settings at the head of the embedded pattern are also an error.

A name is written with one or more ASCII letters, digits and `_`.
An engine ignores an implementation setting with an unknown name, emitting a warning (test cases `implementation_setting`, `implementation_setting_name` and `implementation_setting_wrong_form`).
The value of a name that it does not know can be any characters up to `)`.
`(**)`, which has no name, and `(***foo)`, whose name contains another character, are error `UNDEFINED_SWITCH`, as is a name for which there is no `(*name)`.
Writing the name of a switch of the specification as `(**name)` is error `WRONG_SWITCH_FORM`.
Writing a name that the engine knows as an implementation setting as `(*name)` is also the same error.

A value is written in the syntax set for each setting (the column "Value" of the tables below).
Integers and byte counts are written only with ASCII decimal digits.
No value, a value that does not fit the syntax of the value, and a value larger than the values that can be taken are error `INVALID_SWITCH_VALUE`.
Writing `=value` for a setting without a value is also the same error.

The value of a setting is what results from taking the value at compile time as the first value and combining the settings onto it in the order in which they are written in the pattern (test cases `limit_switch_lowers`, `limit_switch_host_limit`, `limit_switch_timeout`, `limit_switch_position`, `limit_switch_value` and `limit_switch_timeout_value`).
When there is a value at match time, the matching limits and the matching options use that value, regardless of the pattern.

### List of settings

The settings that Naraku knows are put in a table for each kind.
"How it combines" is the value when the setting of the pattern is combined onto the value so far.
"Default" is the first value when there is no value at compile time, written as the name of a constant of the public headers.

#### Resource limit switches

| Syntax | Value | Meaning | How it combines | Default |
|---|---|---|---|---|
| `(*max_interval_bound=value)` | Integer (up to 4294967295) | Limit on the numbers of intervals ([Repetition](../quantifiers.md#interval-syntax)) | The smaller | `NK_DEFAULT_MAX_INTERVAL_BOUND` |
| `(*max_parse_depth=value)` | Integer (up to 4294967295) | Limit on the depth of the nesting of groups and character classes (exceeding it is error `PARSE_DEPTH_LIMIT_EXCEEDED`) | The smaller | `NK_DEFAULT_MAX_PARSE_DEPTH` |
| `(*timeout=value)` | Seconds | Timeout of the matching (exceeding it is error `MATCH_TIMEOUT`) | The smaller. Every value is smaller than no limit | `NK_DEFAULT_MATCH_TIMEOUT_NS` (no limit) |

The value of `(*timeout=value)` can also be written as a decimal, as with `Regexp.timeout` (e.g., `(*timeout=0.5)`).
Up to 9 digits can be written after the decimal point, and digits are required both before and after the decimal point.
`(*timeout=0)` is error `INVALID_SWITCH_VALUE`.
For the other limits, 0 is also a valid value (e.g., no group can be written in a pattern with `(*max_parse_depth=0)`).

#### Limits of parsing and compiling

| Syntax | Value | Meaning | How it combines | Default |
|---|---|---|---|---|
| `(**max_parse_arena_size=value)` | Byte count (up to `SIZE_MAX`) | Limit on the size of the arena used in parsing and in compiling the pattern (exceeding it is error `ARENA_SIZE_LIMIT_EXCEEDED`) | The smaller | `NK_DEFAULT_MAX_PARSE_ARENA_SIZE` |
| `(**max_parse_stack_size=value)` | Byte count (up to `SIZE_MAX`) | Limit on the size of the stack in parsing, counted from the base of the stack given to the parsing (exceeding it is error `STACK_LIMIT_EXCEEDED`) | The smaller | `NK_DEFAULT_MAX_PARSE_STACK_SIZE` (not checked) |
| `(**max_nfa_size=value)` | Byte count (up to `SIZE_MAX`) | Limit on the size of the NFA. A pattern that exceeds it is matched by backtracking | The smaller | `NK_DEFAULT_MAX_NFA_SIZE` |

In a pattern with `(**no_backtrack)`, an NFA that exceeds the limit is compile error `NFA_SIZE_LIMIT_EXCEEDED`.

#### Matching limits

| Syntax | Value | Meaning | How it combines | Default |
|---|---|---|---|---|
| `(**max_match_stack_size=value)` | Byte count (up to `SIZE_MAX`) | Limit on the size of the stack of the matching (exceeding it is error `MATCH_STACK_LIMIT_EXCEEDED`) | The smaller | `NK_DEFAULT_MAX_MATCH_STACK_SIZE` |
| `(**max_memo_table_size=value)` | Byte count (up to `SIZE_MAX`) | Limit on the size of the memo table, including the tables of the absence operator | The smaller | `NK_DEFAULT_MAX_MEMO_TABLE_SIZE` |

What happens when the memo table exceeds the limit is decided by `(**memo_table=value)` ([Matching options](#matching-options)).

#### Cache limits

| Syntax | Value | Meaning | How it combines | Default |
|---|---|---|---|---|
| `(**max_dfa_cache_size=value)` | Byte count (up to `SIZE_MAX`) | Limit on the size of the cache of the states of each DFA | The smaller | `NK_DEFAULT_MAX_DFA_CACHE_SIZE` |
| `(**max_pike_cache_size=value)` | Byte count (up to `SIZE_MAX`) | Limit on the size of the tables of the character classes of the Pike VM | The smaller | `NK_DEFAULT_MAX_PIKE_CACHE_SIZE` |

When a cache exceeds its limit, it is not an error, and the engine discards the contents of the cache and continues the matching.

#### Settings of the conditions of compiling

| Syntax | Value | Meaning | How it combines | Default |
|---|---|---|---|---|
| `(**no_backtrack)` | None | Matches without backtracking. A pattern that needs backtracking is compile error `BACKTRACKING_REQUIRED` | Enabled if any of them specifies it | Disabled |
| `(**must_be_memoizable)` | None | A pattern for which `Regexp.linear_time?` is not true is compile error `NOT_MEMOIZABLE` | Enabled if any of them specifies it | Disabled |

Writing both `(**no_backtrack)` and `(**must_be_memoizable)` is error `CONFLICTING_EXECUTION_SETTINGS`.
Memoization works on backtracking, so the two settings cannot coexist.

#### Matching options

| Syntax | Value | Meaning | How it combines | Default |
|---|---|---|---|---|
| `(**memo_table=value)` | One of `auto`, `keep_all`, `evict` and `none` | How the memo table is used | The value written later | `NK_DEFAULT_MEMO_TABLE_STRATEGY` |
| `(**upgrade_len=value)` | Byte count (up to `SIZE_MAX`) | Limit on the length of a string that is matched with the fast compile | The value written later | `NK_DEFAULT_UPGRADE_LEN` |
| `(**upgrade_ticks=value)` | Integer (up to `SIZE_MAX`) | Limit on the total of the ticks of the matchings with the fast compile | The value written later | `NK_DEFAULT_UPGRADE_TICKS` |

The memo table is used after the matching has backtracked enough times.
The values of `(**memo_table=value)` mean the following.

- `keep_all`: When the memo table exceeds `max_memo_table_size`, it is error `MATCH_MEMO_LIMIT_EXCEEDED`.
- `evict`: When the memo table exceeds `max_memo_table_size`, the records of the oldest position are discarded, and the matching continues.
- `auto`: `keep_all` for a pattern for which `Regexp.linear_time?` is true, and `evict` for the other patterns.
  However, for the other patterns, the memo table stops being used for a while when its hit rate is very low, or when its records no longer fit in `max_memo_table_size`.
  After it stops, it is used again, empty, once the matching has backtracked enough times. This number doubles each time it stops.
- `none`: The memo table is not used.

`(**upgrade_len=value)` and `(**upgrade_ticks=value)` decide when to upgrade from the fast compile to the full compile.
The engine first compiles the pattern with the fast compile, and can upgrade to the full compile when a matching is of a long string or has many ticks.
However, a pattern such as `abc` or `\d+`, which the fast compile matches in linear time and the full compile would match no faster, does not upgrade.
If either is 0, the engine compiles with the full compile from the start.
Neither setting changes the match result.

## Rationale

A pattern may come from untrusted input (e.g., `Regexp.new(params[:q])`).
If a pattern can relax a limit, the pattern can remove the protection that the application has put in.
Therefore, a pattern can only tighten limits, and cannot relax them.
`(*timeout=0)` is an error because a timeout of 0 has no meaning, and is easily mistaken for no limit.
Likewise, for the settings of the conditions of compiling, a pattern can only add conditions, and cannot remove the conditions given at compile time.

Implementation settings are separated into the form `(**` so that the other engines can ignore the settings of each engine.
Writing the name of a switch of the specification in the form `(**` is an error, so a limit of the specification is never ignored unnoticed.

Allowing settings only at the head of the whole pattern makes the rules simple.
Reading the head of the pattern decides the settings, and the same settings apply to the whole rest of the pattern.
