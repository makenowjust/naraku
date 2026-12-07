# Fuzzing with libFuzzer

The targets in `targets/` check Naraku on inputs that
[libFuzzer](https://llvm.org/docs/LibFuzzer.html) makes and grows by their
coverage, built with AddressSanitizer and UBSan. Each target checks one area
with oracles (the agreement of functions that answer the same question in
different ways, and invariants), not only that nothing crashes; the oracles
are mostly those of the tests in C (`test/c`), which report with `CHECK`.

The corpus of each target (`corpus/<target>/`) is in the repository,
minimized: `rake verify:fuzz:replay` runs every target on it without
libFuzzer, as a check of regressions, with any C compiler, under the watchdog
of the memory of the tests (`MEMORY_LIMIT`, in the README of the
repository). It is not a part of `rake test`: it builds Naraku and the tests
in C once more, and takes some seconds (most of it in the tables of the valid
codes of the schemes that the oracles make), where the tests in C already
check the same functions.

Like the proofs with CBMC (`verify/cbmc`), the fuzzing is not run on CI: run
it by hand, and again after a change of the code a target checks.

## Running

```sh
rake verify:fuzz                                 # every target for 30 seconds, in one process per processor
rake verify:fuzz TARGETS="scheme grapheme" TIME=600 JOBS=6
rake verify:fuzz:merge                           # minimize the corpus into verify/fuzz/corpus
rake verify:fuzz:replay                          # every target on its corpus, without libFuzzer
rake verify:fuzz:replay CC=clang                 # with another compiler (e.g. the clang of Fil-C)
rake verify:fuzz:seed                            # the seeds (from test/cases; for the parser, the test cases of docs/ja/spec and random patterns), into build/fuzz/seeds
```

The clang of libFuzzer is `CLANG`, by default Homebrew's LLVM
(`/opt/homebrew/opt/llvm/bin/clang`; `brew install llvm`): Apple's clang has
no libFuzzer. `make -C verify/fuzz` builds the targets alone (`make replay`,
`make seeds`; `TARGETS=` for some of them).

`rake verify:fuzz` runs each target in `JOBS` processes (libFuzzer's
`-fork`) for `TIME` seconds, from its corpus and its seeds (when
`build/fuzz/seeds` has them), and writes the new inputs to
`build/fuzz/corpus/<target>/`. An input that fails a check, crashes or leaks
is written to `build/fuzz/artifacts/<target>/`, and the task fails. To see
the failure again:

```sh
build/fuzz/libfuzzer/bin/<target> build/fuzz/artifacts/<target>/crash-...
build/fuzz/libfuzzer/bin/<target> -minimize_crash=1 -runs=100000 build/fuzz/artifacts/<target>/crash-...
```

To grow the corpus: `rake verify:fuzz:seed` (once), `rake verify:fuzz` for
some minutes per target, then `rake verify:fuzz:merge`, which keeps the
smallest inputs that reach all the coverage of the corpus and of the runs,
and commit the corpus. The seeds of the parser take the test cases of the
specification as they are when the seeds are written: when they grow, write
the seeds again, and grow the corpus of the parser from them.

A failure found by fuzzing is fixed with a test of its own (a claim in
`test/cases`, or a test in `test/c`) that does not depend on the corpus; the
input of the failure may also be added to the corpus.

## The targets

The first bytes of an input choose what a target checks (the encoding, the
mode, the options); the rest is the data. The layout is in the comment at the
top of each target, and is part of its corpus: after a change of the layout,
grow and minimize the corpus again.

| Target | Functions | Oracles |
|---|---|---|
| `scheme` | `nk_scheme_*` of `naraku/scheme.h` | on up to 1024 bytes (copies of the data, for long runs): the steps of `nk_scheme_next` against `count`, `offset_of`, `scan` (the paths of 8 bytes at a time) and the inline variants; `invalid_span` at each step; the encoding of the code of each valid character back to its bytes; `char_head` (cached with enough, little and no storage, and inline) against the head by the definition of the scheme; the encoding of any code against the valid codes of the scheme |
| `charset` | the properties, the case folding, the case mapping of one code, the constant names | on codes of the data (valid characters, or indexes into the valid codes): `nk_encoding_has` against the ranges of the property (static or derived); with every set of the fold flags, the folded codes fold to themselves, `unfold` of them has the code and each of its items folds to them; the case mapping of the code by every operation and locale is the mapping of the text of the code alone; the constant names by the rule |
| `case_map` | `nk_encoding_case_map` | read up to the first invalid character, as the text before it; within the bound; `modified` iff the output differs; continued over calls into outputs of random sizes (down to none: `no_room`) as at once; without a locale, the mappings of the codes; in an encoding of Unicode codes, the mapping in UTF-32 |
| `normalize` | `nk_encoding_normalize`, `nk_encoding_is_normalized` | the result is normalized and within the bound; the check, `modified`, the paths without the quick check and as a stream agree; continued over calls with small outputs as at once; with every character of Unicode, the normalization in UTF-32, and the forms of each other (NFC(NFD(x)) is NFC(x), NFC(NFKD(x)) is NFKC(x), ...) |
| `grapheme` | `nk_encoding_grapheme_*` | the scan forward against `is_boundary`, `next_boundary` and `prev_boundary` at every position, without a cache and with caches of enough, little and no storage in order and in a random order; the inline and simple variants; the count; the boundaries of the characters of Unicode in UTF-32; the walk backward from the end |
| `names` | `nk_prop_lookup`, `nk_prop_name_lookup`, `nk_encoding_char_name_lookup` | against the sorted names by the loose matching written in the tests; a property found is answered by the encoding (static, derived, or built into a cache as its kind says), a character found has the codes of the same characters in the encoding, or none exactly when one of them has no code |
| `parser` | `nk_parser_parse`, `nk_parser_postprocess`, `nk_prism_parse_regexp` | on a pattern of up to 1024 bytes with the options of the tests (small limits too): an error is of the pattern or a limit, within the pattern, and so are the warnings; in an encoding for prism, the light parser gives the same error at the same place, the same warnings and the same table of the captures, and, reading on after the errors, the same first error and the others within the pattern |
| `engine` | `ink_program_new`, `ink_match_at` (naraku/internal/engine.h), `nk_search` (naraku/engine.h) | on a program of up to 64 random instructions that the verifier accepts, and a string of up to 64 bytes, under a timeout by a fake clock (a matching stops at its second check point): the match is within the string (the whole match from where it was tried, each group set with both of its ends), and the search is the first match from the boundaries of the characters that the prefilter of the program (if any) lets through (after a try that fails, from after the next newline, or from none, by its flags), as `ink_match_at` finds it from each |

The properties of strings (`nk_encoding_string_prop_strings` and
`nk_encoding_string_prop_strings_cached`) take no input but the encoding, the
mode and the property: the tests in C check all of them.

## Adding a target

1. Write `targets/<name>.c` with `LLVMFuzzerTestOneInput`, reading its values
   with the functions of `fuzz_support.h` (`fuzz_encoding`, `fuzz_byte`,
   `fuzz_rest`, ...), with the layout of the input in the comment at the top.
   Check with the oracles of `test/c` (between `fuzz_begin` and `fuzz_end`)
   or call `fuzz_fail`. The Makefile builds every file of `targets/` with
   the sources of Naraku and of `test/c` (but the runner of the tests).
2. Add a row to the table above.
3. Optionally, write its seeds in `seeds.c` (or seed the corpus by hand).
4. `rake verify:fuzz TARGETS=<name> TIME=...`, `rake verify:fuzz:merge
   TARGETS=<name>`, and commit `corpus/<name>/`.
