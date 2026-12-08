# Proofs with CBMC

This directory contains the proofs of the scheme API (`include/naraku/scheme.h`, `src/encoding/scheme/*.c`) with [CBMC](https://www.cprover.org/cbmc/), the bounded model checker.
For every input within the assumptions and the bounds of each harness, not only for the inputs of a test, the proofs show that the functions satisfy the properties that the harness asserts and have no undefined behavior that CBMC detects.
They do not run on CI: run them after a change to a function that they prove.

## Usage

```console
$ brew install cbmc                  # the proofs are written for CBMC 6.11
$ bundle exec rake verify:cbmc       # run the proofs and the reachability check
$ bundle exec rake verify:cbmc SCHEMES="UTF_8 CESU_8" HARNESSES="next char_head" JOBS=4
```

`make -C verify/cbmc` runs the proofs only, `make -C verify/cbmc cover` the reachability check only, and `summary` and `cover-summary` show the last results.
The results are in `build/cbmc/<harness>-<scheme>.{log,result}`, and those of the reachability check in `<harness>-<scheme>.cover.{log,result}`.
All the proofs and the reachability check take about 25 minutes with 7 jobs on an 8-core arm64 Mac.

A proof checks the assertions of the harness and the undefined behavior and overflows that CBMC detects.
With `--unwinding-assertions`, a proof fails when a loop runs more times than the unwinding limit allows.
`intended_wraps.txt` lists the unsigned arithmetic that wraps around on purpose.

The reachability check (`--cover assertion`) checks that some execution reaches each assertion, so that no proof holds vacuously.
`unreachable_assertions.txt` lists the assertions that are known to be unreachable in some schemes.

When a proof fails, the log names the failed property, and the command line of `run_proof.sh` with `--property <name> --trace` gives the counterexample.
Check it with a plain C program before fixing the code, as CBMC has bugs of its own.

## Harnesses

Each harness in `proofs/` proves some functions, once for each scheme, on the bytes of the length in the table.

| Harness | Functions | Length of the bytes |
|---------|-----------|---------------------|
| `scheme_info` | `nk_scheme_info`, `nk_scheme_can_be_non_first_byte`, `nk_scheme_info_is_single_byte_char` | up to the maximum length of a character |
| `next` | `nk_scheme_next` | any |
| `next_inline` | `nk_scheme_next_inline`, `nk_scheme_utf_8_next_inline`, `nk_scheme_utf_8_length_inline` | any |
| `length_inline` | `nk_scheme_length_inline`, `nk_scheme_length` | any |
| `invalid_span` | `nk_scheme_invalid_span` | any |
| `encode` | `nk_scheme_encode` | every code, with capacity 0 to 7 or no buffer |
| `next_contract` | `nk_scheme_next` against its contract | any |
| `scan` | `nk_scheme_scan` | up to the bound |
| `count` | `nk_scheme_count` | up to the bound |
| `offset_of` | `nk_scheme_offset_of` | up to the bound |
| `char_head` | `nk_scheme_char_head` | up to the bound |
| `char_head_inline` | `nk_scheme_char_head_inline` | up to the bound |
| `char_head_local` | `nk_scheme_char_head` of UTF-8, WTF-8, CESU-8, Emacs-Mule, UTF-16, UTF-32 and WTF-16 | up to 2^40 |
| `char_head_cached` | `nk_head_cache_init`, `nk_scheme_char_head_cached` | up to the bound |
| `word_paths` | `ascii_prefix` of `src/encoding/scheme`, in UTF-8 only | up to 24 |

A harness of any length allocates only the bytes that a character can span, so it also proves that the function reads nothing beyond them.
The bounds are `BOUND_*` in the `Makefile`: 9 bytes, and 13 for CESU-8 except in `scan`, `count` and `offset_of`.

In `scan`, `count` and `offset_of`, the calls of `nk_scheme_next` are replaced with arbitrary results that satisfy its contract (`include/proof_next_contract.h`), and those of `ascii_prefix` with a loop over the bytes.
`next_contract` proves that `nk_scheme_next` satisfies the contract, and `word_paths` that `ascii_prefix` returns the same as the loop.
A change to these replacements needs these five harnesses.

`nk_scheme_next` is the reference of most harnesses, so a change to a decoder of a scheme needs all the harnesses of the scheme.
A new function of the scheme API needs a harness in `proofs/`, a row in this table, and an entry in `HARNESSES` of the `Makefile`.
