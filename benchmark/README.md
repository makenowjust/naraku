# Benchmarks of the C API

Run from the root of the repository. Set `MAKEFLAGS=-j4` to build in parallel.

```console
$ bundle exec rake benchmark
$ bundle exec rake benchmark:compare BASE=main
$ bundle exec rake benchmark:compare BASE=HEAD FILTER=compile/single-walk
```

`FILTER` selects case names containing the given string. The last command
measures local changes against HEAD. With a clean tree it estimates noise.
Both tasks replace `build/benchmark.md` and `build/benchmark.json`. The JSON
includes individual times in ns/op, input lengths in bytes and commit IDs.
The head ID identifies the checked-out commit even with local changes.

The comparison extracts BASE (default main) with `git archive`. Each
revision builds its own `benchmark/main.c` and `benchmark/memory.c` against
its own Naraku headers and sources. Both use the working tree's build rules
and cases. Benchmark objects are compiled with `-falign-functions=64` to
reduce sensitivity to function placement. Use a trusted local revision and
keep the machine idle during measurement.

If BASE predates `benchmark/main.c` or its build fails, the job records
only the head times and heap usage. The JSON identifies the attempted
base and gives the reason in `base_error`.

If the base runner fails during time or heap measurement, only that case
loses its base data. The report lists its head time, peak and allocation
count separately. The JSON records `base_error` on the affected case.
Group summaries include only cases with complete pairs. An invalid revision
or a head build or measurement failure still fails the job.

## Cases

[Cases](cases.rb) use UTF-8. Patterns go through argv and cannot contain
NUL. The runner reads the subject from stdin before starting the clock.
Input and pattern lengths in the JSON are in bytes.

| Group | One operation | Background |
|---|---|---|
| `parse/tree`, `parse/light` | Parse with or without building a tree. Free the tree when present. | [#241][241], [#296][296] |
| `parse/fragments` | Check a literal split into two-byte fragments, each producing a warning. | [#263][263] |
| `compile/single-walk` | Parse and produce a program in `nk_pattern_new`. | [#239][239] |
| `compile/fallback` | Try single-walk in `nk_pattern_new`, then call `nk_program_new` on the same pattern. | [#293][293] |
| `compile/fast` | Call `nk_program_new` on an already parsed pattern. This permits single-walk and fallback to full compilation. | [#260][260], [#286][286], [#290][290] |
| `compile/full` | Set `match_options.upgrade_len` to zero when creating the pattern, then measure `nk_program_new`. | [#259][259], [#295][295] |
| `match/first` | Create a pattern and program, perform one match for the whole span, then free both. The date cases straddle the 4096-byte upgrade threshold. | [#192][192], [#286][286] |
| `match/exists` | Request only a boolean with a NULL match pointer. | [#202][202], [#292][292], [#304][304] |
| `match/whole`, `match/groups` | Request the whole span alone or include captures. | [#277][277], [#285][285], [#297][297] |
| `match/backward` | Match from the last allowed position towards zero. | [#282][282] |
| `match/iter` | Initialize an iterator, consume all matches with whole spans and destroy it. | [#246][246], [#275][275], [#301][301], [#304][304] |

Compilation includes freeing the objects created by that operation.
The single-walk and fallback cases check which path was taken. Match cases
other than `first` reuse the program across batches, so an upgrade can persist.
The last allowed start defaults to the input length. Set `last_start: 0` to
try only offset zero. The driver checks the last result of each batch after
timing, using the boolean, whole byte range or iterator count as appropriate.

Cases use deterministic inputs derived from the linked reports. For example,
`match/exists/prefilter` uses the phrase in #304, cut to fit the indicated
byte length including the suffix. The iterator cases use generated text.
Compare sizes within a series as well as ratios across revisions. Doubling
the input in a linear case should roughly double the total time. The
`optional-chain`, `empty-ways`, `warnings` and `read-ahead` series cover
previously quadratic behavior.

The `usual` and `scanner` cases have patterns and lengths of strings that
were common in recorded runs of Rails, Mail, RDoc, RuboCop and the standard
library: about half of the strings are shorter than 16 bytes, and most
matches are shorter than 8. The `scanner` cases match at the start of a long
string, as `StringScanner` does. The `irregular` cases have words and gaps of
lengths that branch prediction cannot learn, unlike a repeated phrase.
`match/iter/run` has runs of the lengths around which the reading changes.

Use `FILTER=backreference` for the two compilation modes, short and long
matches, a miss, and creation plus the first match of a named reference.
Use `FILTER=match/groups/memo` for the three backreference cases from
[#273][273]. Their names describe memo table hits, not whether the pattern
matches. All three inputs fail to match.

Each sample starts a process, creates an encoding cache, and doubles the
batch size until a batch after warmup takes at least 10 ms on a monotonic
clock. Only that batch contributes to the sample. Process startup, input
construction and calibration are outside the reported time.

## Heap usage

Both tasks also build a separate executable with `NARAKU_XALLOCATOR`.
Each case runs once in a fresh process per revision. The memory run has
no warmup, so it includes any lazy caches or upgrade triggered by the
first operation. Timing runs use the ordinary allocator.

- `baseline_bytes` in the JSON counts bytes held by Naraku after setup.
  This includes the encoding cache and any prebuilt pattern or program.
- `peak_bytes` is the highest live byte count during the operation minus
  that baseline. For an iterator the operation includes all matches.
- `allocations` counts successful malloc and realloc calls during the
  operation. A resize replaces the previous size in the live count.

These are bytes requested by Naraku. They exclude the caller's input and
capture buffers, stack, allocator overhead and the rest of the process.
The runner checks that all tracked bytes are released after cleanup.

Peak ratio is head / base. A zero base displays `—` when both peaks are
zero and `new` when the head allocates additional memory. The report lists
increases first. Time regression thresholds apply only to time.

## Reading the comparison

The time ratio is `head / base`. The base is 1.000 and lower is faster.
For a base of 100 ns, 80 ns gives 0.800 and 120 ns gives 1.200.

Each case runs 12 pairs, alternating which build runs first. The two time
columns show median times per operation in a shared unit. The median of
the 12 paired ratios can differ from the quotient of those two medians.
Each group shows the geometric mean of its case ratios.

The sign test selects the narrowest symmetric interval of order statistics
with at least 95% coverage for independent pairs. With 12 pairs the third
and tenth sorted ratios give about 96% coverage. Treat it as a
diagnostic. Runner load can affect adjacent samples, and the interval is
per case, without adjustment for multiple comparisons.

Ratios strictly between 0.950 and 1.050 are small changes. Outside that
range a ratio interval containing 1.000 is inconclusive. Otherwise 0.950
or below is faster, 1.050 or above is slower, and 1.100 or above is a
regression. Repeat suspicious cases with FILTER before drawing conclusions.

The Benchmark workflow compares the PR merge commit to its first parent,
or the current commit to its first parent on main and manual runs.
The job summary shows all cases and the artifact contains the JSON.
Timing changes alone do not fail the job.

## History

After a push to main, a separate job publishes the comparison to the
`benchmark` branch. The job creates the branch on its first run. It needs
permission to push there. PRs and manual runs only produce the job summary
and artifact.

Open the branch README for the latest group summary. Click any group or
expand it below the table for time and peak heap charts. Each SVG row has a zero
baseline and its own scale. The first point of each line is the base
measurement, followed by the head measurements of consecutive runs.
When a case has no base result, its chart starts a new line at the head
measurement and shows a dash for the missing base and ratio.
The graphs use the last 30 published workflow runs by run number. A gap in
commits breaks a line. Runs with a different CPU, compiler version, platform,
C driver, build rules or case definition are omitted from the line.

The `results/` directory keeps a Markdown report and the original JSON per
workflow run. Re-running the same workflow updates that run. The branch
contains generated files only.

[192]: https://github.com/makenowjust/naraku/pull/192
[202]: https://github.com/makenowjust/naraku/pull/202
[239]: https://github.com/makenowjust/naraku/pull/239
[241]: https://github.com/makenowjust/naraku/pull/241
[246]: https://github.com/makenowjust/naraku/pull/246
[259]: https://github.com/makenowjust/naraku/pull/259
[260]: https://github.com/makenowjust/naraku/pull/260
[263]: https://github.com/makenowjust/naraku/pull/263
[273]: https://github.com/makenowjust/naraku/pull/273
[275]: https://github.com/makenowjust/naraku/pull/275
[277]: https://github.com/makenowjust/naraku/pull/277
[282]: https://github.com/makenowjust/naraku/pull/282
[285]: https://github.com/makenowjust/naraku/pull/285
[286]: https://github.com/makenowjust/naraku/pull/286
[290]: https://github.com/makenowjust/naraku/pull/290
[292]: https://github.com/makenowjust/naraku/pull/292
[293]: https://github.com/makenowjust/naraku/pull/293
[295]: https://github.com/makenowjust/naraku/pull/295
[296]: https://github.com/makenowjust/naraku/pull/296
[297]: https://github.com/makenowjust/naraku/pull/297
[301]: https://github.com/makenowjust/naraku/pull/301
[304]: https://github.com/makenowjust/naraku/pull/304
