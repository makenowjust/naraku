# Proofs of the scheme API with CBMC

The harnesses in `proofs/` prove the properties of the scheme API
(`include/naraku/scheme.h`, `src/encoding/scheme/*.c`) with [CBMC](https://www.cprover.org/cbmc/),
the bounded model checker: for all the bytes (and positions, codes, indexes)
that satisfy the assumptions of a harness, not only for the inputs of a test.
Each harness runs once for each scheme.

They are not run on CI: run them by hand, like the fuzzers, and run them again
when a function they prove changes (see "When a function changes").

## Running

```sh
rake verify:cbmc                      # all the proofs, then the reachability check
rake verify:cbmc SCHEMES="UTF_8 CESU_8" HARNESSES="next char_head" JOBS=4
make -C verify/cbmc -j8               # the proofs only
make -C verify/cbmc -j8 cover         # the reachability check only
make -C verify/cbmc summary           # the results of the last proofs
make -C verify/cbmc cover-summary     # the results of the last reachability check
```

`brew install cbmc` installs CBMC (the proofs are written for 6.11). The
results are in `build/cbmc/<harness>-<scheme>.{log,result}` (and
`.cover.{log,result}`). All the proofs and the reachability check take about
25 minutes with 7 jobs on an 8-core arm64 Mac; the longest ones are
`char_head` and `char_head_cached` of EUC-JP, EUC-TW, GB18030 and Emacs-Mule
(5 to 12 minutes each) and `offset_of_valid_words` (10 minutes).

### What a run checks

- **The proof** (`make`): the assertions of the harness, and the checks of
  CBMC for undefined behavior and the arithmetic: out-of-bounds reads and
  writes, invalid pointers, pointer overflow, signed and unsigned overflow,
  undefined shifts and division by zero. The loops are unwound with
  `--unwinding-assertions`, so a bound that is too small fails the proof.
  `intended_wraps.txt` lists the unsigned arithmetic that wraps around on
  purpose; a proof whose only failures are these holds.
- **The reachability check** (`make cover`): every assertion of the harness is
  reached by some execution (`--cover assertion`). An assertion that no
  execution reaches holds vacuously, for example after an assumption that
  contradicts the others. `unreachable_assertions.txt` lists the assertions
  that are unreachable on purpose for some schemes (for example, the
  assertions about invalid characters in the single-byte scheme), with the
  reasons. The counts in `cover-summary` (`REACHED m of n`) include the
  assertions of the library of CBMC (e.g. in `malloc`), which are not
  checked.

## The harnesses

"Any" length: the harness takes every length of the bytes `n` (a `size_t`).
The harnesses of one character allocate only the first `min(n, window)` bytes
(the window is the maximum length of a character, and 6 in WTF-8), so they
also prove that the function reads nothing beyond the window. The other
harnesses take the bytes up to a bound (`PROOF_BOUND`): 9 bytes, 13 for
CESU-8 (more than two characters of the maximum length, and more than the
8 bytes of the word-at-a-time paths), except where the table says otherwise.
`scan`, `count` and `offset_of` take 9 bytes in every scheme: they run with
the contract of `nk_scheme_next` (below), where the length of a character only
bounds a step. The bounds are in the `Makefile` (`BOUND_*`).

| Harness | Functions (src/encoding/scheme/*.c unless noted) | Length | Properties |
|---|---|---|---|
| `scheme_info` | `nk_scheme_info`, `nk_scheme_can_be_non_first_byte`, `nk_scheme_info_is_single_byte_char` (header) | up to the maximum length | `min_len <= max_len <= NK_SCHEME_MAX_CHAR_LEN`; the scheme is implemented; a byte is in the set of the single-byte characters iff it is a valid character by itself; every byte after the first byte of a valid character can be a non-first byte |
| `next` | `nk_scheme_next` (and the decoders it calls) | any | `1 <= len <= n` and `len <= max_len`; the result depends only on the window; a valid character: no missing bytes, at least `min_len` (the fixed width in a fixed-width scheme), the same without the bytes after it, its proper prefixes are incomplete (except in WTF-16), a Unicode code is at most U+10FFFF and not a surrogate (except in WTF), another code is the bytes packed big endian, and encoding the code gives back the bytes; an invalid or incomplete character: code 0 and the minimal unit; an incomplete character: `1 <= missing` and `n + missing <= max_len`, and its proper prefixes are incomplete; ASCII bytes (in an ASCII-compatible scheme), the single-byte characters and the bytes below `single_byte_below` are characters by themselves |
| `next_inline` | `nk_scheme_next_inline`, `nk_scheme_utf_8_next_inline`, `nk_scheme_utf_8_length_inline` (header) | any | the same result as `nk_scheme_next` |
| `length_inline` | `nk_scheme_length_inline` (header), `nk_scheme_length` | any | the length of a valid character, 0 for an invalid unit, minus the missing bytes for an incomplete character, as `nk_scheme_next` |
| `next_valid` | `nk_scheme_next_valid` | any | reads nothing beyond the window, also for invalid bytes; the code and the length of `nk_scheme_next` for a valid character |
| `invalid_span` | `nk_scheme_invalid_span` | any | 0 for a valid character; otherwise at least the minimal unit and at most `min(n, max_len)`, `n` for an incomplete character, the minimal unit or the start of a character, and no longer prefix is the start of a character |
| `encode` | `nk_scheme_encode` | every code, capacity 0..7 and no buffer | without a buffer, never `NK_ENCODE_NO_ROOM`; a success writes `min_len..max_len` bytes; in a Unicode scheme, a code can be encoded iff it is at most U+10FFFF and not a surrogate (allowed in WTF), and it is out of range iff it is above U+10FFFF; `NK_ENCODE_NO_ROOM` iff the length does not fit; the written bytes are one valid character of the code, and nothing after them is written; a failure writes nothing and has the length 0 |
| `next_contract` | `nk_scheme_next` | any | satisfies its contract (`proof_next_contract` in `include/proof_next_contract.h`), which `scan`, `count` and `offset_of` assume |
| `scan` | `nk_scheme_scan` | up to the bound, with the contract of `nk_scheme_next` | the first invalid offset and the kind of the forward scan with `nk_scheme_next` |
| `count` | `nk_scheme_count` (and `nk_scheme_count_valid` outside UTF-8) | up to the bound, with the contract of `nk_scheme_next` | the number of the characters of the forward scan |
| `offset_of` | `nk_scheme_offset_of` (and `nk_scheme_offset_of_valid` outside UTF-8) | up to the bound, any index, with the contract of `nk_scheme_next` | the offset of the character of the index in the forward scan, or `n` |
| `valid_variants` | `nk_scheme_count_valid`, `nk_scheme_offset_of_valid` of UTF-8 | up to the bound, any index | on valid bytes, the count and the offsets of the forward scan; on broken bytes, at most `n` |
| `char_head` | `nk_scheme_char_head` (and the `*_char_head` and `*_declared_len` functions) | up to the bound, every position | the end is a head; `head <= pos` and `pos - head < max_len`; every position from the head to `pos` has the same head; a byte that cannot be a non-first byte is its own head; on valid bytes, the start of the character of the forward scan; on broken bytes, the head of the containing sequence by the definition of the scheme (`expected_head` in the harness) |
| `char_head_inline` | `nk_scheme_char_head_inline` (header) | up to the bound, every position | the head of `nk_scheme_char_head` |
| `char_head_local` | `nk_scheme_char_head` of UTF-8, WTF-8, CESU-8, Emacs-Mule, UTF-16, UTF-32 and WTF-16 | up to 2^40 bytes, every position | the properties of `char_head` that do not need the forward scan, and the definition of the head in UTF-8 and WTF-8 |
| `char_head_cached` | `nk_head_cache_init`, `nk_scheme_char_head_cached` | up to the bound, two positions in any order | each answer is the head of `nk_scheme_char_head`, with one word of storage, no storage and no buffer; the cache starts empty |
| `word_paths` | `ascii_prefix`, `utf_8_lead_bytes` (static), `nk_scheme_count_valid` of UTF-8 | up to 24 bytes (3 words) | the length of the longest ASCII prefix; the number of the bytes that are not continuation bytes (for any bytes) |
| `offset_of_valid_words` | `nk_scheme_offset_of_valid` of UTF-8 | up to 24 bytes, any index | on bytes made of UTF-8 sequences by their first bytes, the offset of the first byte of the index, or `n` |

`word_paths` includes `sources/scheme.c` to call the static functions.

### The proofs with the contract of `nk_scheme_next`

`scan`, `count` and `offset_of` do not run `nk_scheme_next` nor
`ascii_prefix`: `run_proof.sh` replaces their calls
(`goto-instrument --replace-calls`, asked by the lines
`// proof: replace calls ... with ...` of the harness) with
`proof_next_by_contract` and `proof_ascii_prefix_by_contract`
(`include/proof_next_contract.h`). The first returns, for each position of
the bytes, an arbitrary result that satisfies the contract of
`nk_scheme_next`, the same for every call at the position; the second reads a
byte at a time. The proofs show that the walks are right for every such
`nk_scheme_next`, `next_contract` shows that `nk_scheme_next` satisfies the
contract for any length, and `word_paths` shows that `ascii_prefix` returns
the same as the replacement up to 24 bytes (more than the bound of these
proofs). A change of the contract needs `next_contract` and these three.

The harnesses that take the contract do not find a mistake of the function
they replace: that is the role of `next_contract`, for a result out of the
contract, and of `next`, for a result within it (e.g. a wrong length of a
valid character, or wrong missing bytes).

## When a function changes

1. Find the harnesses of the function in the table (a function of the header
   or of `src/encoding/scheme/*.c` may be in several rows: the decoders are under
   `next`, and `nk_scheme_next` is the reference of most harnesses, so a
   change of a decoder needs all the harnesses of its scheme).
2. Run them, and their reachability check, for the schemes the change can
   affect:
   `rake verify:cbmc HARNESSES="next length_inline" SCHEMES="GB18030"`.
   When in doubt, run everything (`rake verify:cbmc`).
3. If a proof fails, `build/cbmc/<harness>-<scheme>.log` names the failed
   property; `cbmc ... --property <name> --trace` (the command line is in
   `run_proof.sh`) gives the counterexample. Check it with a plain C program
   before deciding whether the code or the harness is wrong: CBMC itself has
   bugs (see below).
4. A new entry point gets a new harness in `proofs/`, a row in this table,
   and an entry in `HARNESSES` of the `Makefile`.

## Workarounds of CBMC 6.11

- An index into an array whose type was incomplete where the index was
  written stops CBMC with an invariant violation, and `naraku/scheme.h`
  declares the UTF-8 automaton as `[][256]`. `sources/scheme.c` declares it
  with its size first; `run_proof.sh` counts the rows of the table
  (`sources/utf_8_trans_rows.c`).
- A `memset` of a symbolic length may leave the memory unchanged in the model;
  `char_head_cached` calls `nk_head_cache_init` with constant arguments.
- `malloc` may return `NULL`: the harnesses assume it does not.
- A call of an undeclared function is accepted, with an arbitrary result:
  `run_proof.sh` checks each harness with the C compiler first.
- Reads from an object of a symbolic size are slow: the harnesses of the
  whole bytes put the bytes in an object of `PROOF_BOUND` bytes, at its start
  or at its end, so that a read before or after the bytes is still out of
  bounds (`proof_bounded_bytes`).
- `--conversion-check` (intended truncations to `uint8_t` in the encoders) and
  `--enum-range-check` (combinations of `nk_scheme_flag_t`) report defined
  behavior, and are not used.
