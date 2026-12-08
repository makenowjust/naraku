# Fuzzing

This directory contains the resources for fuzzing Naraku with [libFuzzer](https://llvm.org/docs/LibFuzzer.html).
The fuzz targets run Naraku under AddressSanitizer and UBSan on generated inputs, and check not only that nothing crashes but also the invariants and the oracles of the tests in C (`test/c`).
CI only replays the corpus: run the fuzzing after a change to the code that a target checks.

## Usage

```console
$ bundle exec rake verify:fuzz          # run each target for 30 seconds
$ bundle exec rake verify:fuzz:replay   # run each target on its corpus, without libFuzzer
$ bundle exec rake verify:fuzz:seed     # write the seeds into build/fuzz/seeds
$ bundle exec rake verify:fuzz:merge    # minimize the corpus into verify/fuzz/corpus
```

Options:

- `TARGETS`: the targets (all by default)
- `TIME`: the seconds to fuzz each target (30 by default)
- `JOBS`: the number of libFuzzer processes of each target
- `MAX_LEN`: the maximum length of an input (4096 by default)
- `CLANG`: the clang with libFuzzer (Homebrew's LLVM by default, as Apple's clang has no libFuzzer)
- `CC`: the compiler of the replay and the seeds

libFuzzer writes an input that fails a check to `build/fuzz/artifacts/<target>/`. To replay it:

```console
$ build/fuzz/libfuzzer/bin/<target> build/fuzz/artifacts/<target>/crash-...
```

Fix the cause, and add a test of the failure in `test/cases` or `test/c`.

## Corpus

The corpus of each target, minimized in `corpus/<target>/`, is the starting point of the fuzzing, and `verify:fuzz:replay` runs it as a check of regressions.
To grow it, write the seeds, run `verify:fuzz` for some minutes per target, merge, and commit the corpus.

The first bytes of an input choose the encoding and the options, as the comment at the top of each target describes.
After a change to this layout, or to the test cases of the specification from which the seeds of `parser` are written, grow the corpus again.

## Targets

Each target in `targets/` fuzzes some functions of Naraku.

| Target | Functions |
|--------|-----------|
| `scheme` | `nk_scheme_*` |
| `charset` | the properties, the case folding and the case mapping of characters |
| `case_map` | `nk_encoding_case_map` |
| `normalize` | `nk_encoding_normalize`, `nk_encoding_is_normalized` |
| `grapheme` | `nk_encoding_grapheme_*` |
| `names` | `nk_prop_lookup`, `nk_prop_name_lookup`, `nk_encoding_char_name_lookup` |
| `parser` | `nk_parser_parse`, `nk_parser_postprocess`, `nk_prism_parse_regexp` |
| `engine` | `ink_program_new`, `ink_match_at`, `ink_search_again`, `nk_search` |

To add a target, write `targets/<name>.c` with `LLVMFuzzerTestOneInput`, reading the input with `include/fuzz_support.h` and checking between `fuzz_begin` and `fuzz_end`, add its seeds to `src/seeds.c` if any, and commit its corpus.
