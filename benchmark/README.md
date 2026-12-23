# Benchmarks

```console
$ rake benchmark         # measure the working tree
$ rake benchmark:compare # compare the working tree with another revision
```

The results are written to `build/benchmark.md` and `build/benchmark.json`.
Keep the machine idle during the measurement.

Options are given as environment variables:

- `BASE`: the revision that `benchmark:compare` compares with (default: `main`)
- `FILTER`: a string that the names of the cases to run contain (default: all the cases)
- `MAKEFLAGS`: the flags of make for building the runners, such as `-j4`

For example, to compare the local changes with HEAD only in the cases of parsing:

```console
$ rake benchmark:compare BASE=HEAD FILTER=parse/
```

With a clean tree, `BASE=HEAD` shows the noise.

The base is built from its own Naraku sources and `benchmark/src/`, with the `benchmark/Makefile` and the cases of the working tree.
If the base cannot be built, only the head is measured.
If the base fails in a case, that case is listed separately and excluded from the group summary.
The JSON has the reason in `base_error`.

## Cases

The cases are defined in [`cases.rb`](cases.rb), and all of them use UTF-8.

| Group | One operation |
|---|---|
| `parse/tree`, `parse/light` | Parse with or without building a tree. |
| `parse/fragments` | Check a literal split into two-byte fragments, each producing a warning. |
| `compile/single-walk` | Parse and produce a program in `nk_pattern_new`. |
| `compile/fallback` | Try single-walk in `nk_pattern_new`, then call `nk_program_new`. |
| `compile/fast` | Call `nk_program_new` on a parsed pattern, with single-walk allowed. |
| `compile/full` | Call `nk_program_new` on a parsed pattern, with single-walk disabled by `upgrade_len = 0`. |
| `match/first` | Create a pattern and a program, and match once for the whole span. |
| `match/exists` | Match for a boolean only. |
| `match/whole`, `match/groups` | Match for the whole span, or with the captures. |
| `match/backward` | Match backward from the end. |
| `match/iter` | Iterate over all the matches. |

An operation includes freeing the parse result, the pattern and the program that it creates, and destroying the iterator.
The pattern of `compile/fast` and `compile/full`, and the program of the match cases other than `match/first`, are created before the measurement and reused.
An upgrade of a reused program therefore persists.
The runner checks the results of matching, and whether single-walk was used in `compile/single-walk` and `compile/fallback`.

Some cases need an explanation:

- `match/first/date` has inputs on both sides of the 4096-byte threshold of the upgrade.
- `optional-chain`, `empty-ways`, `warnings` and `read-ahead` were once quadratic: doubling the input should only double the time.
- `usual` and `scanner` have patterns and lengths common in runs of Rails, Mail, RDoc, RuboCop and the standard library.
- `scanner` matches at the start of a long string, as `StringScanner` does.
- `irregular` has words and gaps of lengths that branch prediction cannot learn.
- `match/iter/run` has runs of the lengths around which the reading changes.
- `match/groups/memo` is named after the hits of the memo table, and none of its inputs match.

## Time

Each sample is a new process, which doubles the number of operations until they take at least 10 ms after a warmup.
Only the last batch is reported, without the startup and the setup.

A comparison takes 12 pairs of samples per case, alternating which build runs first.
The time ratio is the median of the paired `head / base`, so lower is faster.
It can differ from the ratio of the two median times in the report.
The ratio of a group is the geometric mean of its cases.

The ratio interval is from the 3rd to the 10th of the sorted ratios, which covers the median with about 96% for independent pairs.
It is not adjusted for the number of cases, so measure a suspicious case again with `FILTER`.

| Result | Time ratio | Ratio interval |
|---|---|---|
| `regression` | 1.100 or above | above 1 |
| `slower` | 1.050 or above | above 1 |
| `faster` | 0.950 or below | below 1 |
| `inconclusive` | 0.950 or below, or 1.050 or above | contains 1 |
| `small` | between 0.950 and 1.050 | any |

## Heap

The heap is measured by a separate executable with `NARAKU_XALLOCATOR`, which runs each case once without a warmup.
It therefore includes the lazy caches and the upgrade that the first operation causes.

- `peak_bytes` is the maximum of the live bytes during the operation, minus `baseline_bytes`.
- `baseline_bytes` is the live bytes after the setup, such as the encoding cache and a prebuilt program.
- `allocations` is the number of successful malloc and realloc calls during the operation.

Only the bytes requested by Naraku are counted, without the input, the capture buffers, the stack and the overhead of the allocator.
The peak ratio is `head / base`: `new` means that only the head allocates, and `—` that neither does.

## CI and history

The Benchmark workflow compares a PR or a commit of main with its first parent.
The job summary has the report, and the artifact has the JSON.
A change in time does not fail the job.

After a push to main, the workflow adds the results to the `benchmark` branch with `rake benchmark:history`.
The branch has only generated files.
Its README has the latest summary, with charts of the time and the peak heap over the last 30 runs.
A line in a chart starts with the base of its first run, followed by the heads.
It breaks where the commits are not consecutive or the base is missing.
Runs with a different environment (CPU, compiler or platform), runner, build rules or case definition are left out.
