# Naraku

*Naraku* (**奈落** in Japanese) is the **Ruby-dedicated** regular expression engine.
It is aimed to be a successor to Oniguruma (鬼車) and Onigmo (鬼雲).

> Q. *Why is the name Naraku?*\
> A. *Let's read **[Inuyasha](https://en.wikipedia.org/wiki/Inuyasha)***.
> <!-- spoiler: Naraku was Onigumo. -->

## Current status

**NOTE**: This project is in the early stages of development.

- Implemented: encoding API (schemes and charsets) and parser.
- Not yet implemented: regular expression compiler and VM.

## Build

Build the library (`build/libnaraku.a`; C99, no dependency on Ruby):

```sh
make build/libnaraku.a
```

The headers are in `include/` (compile with `-Iinclude`): `naraku.h` includes
the public headers of `include/naraku/`, and `naraku_prism.h` is the header for
prism. The headers of `include/naraku/internal/` are not a part of the API.

The same through Rake, the task runner of the development (`bundle install` first):

```sh
bundle exec rake        # the default task is `build`
bundle exec rake -T     # the list of the tasks
```

The generated headers are in the repository, so the build needs neither Ruby
nor the Unicode Character Database. After a change to a generator (`tools/`)
or to its inputs, generate them again:

```sh
ruby tools/download_ucd.rb 18.0.0 17.0.0 16.0.0 15.1.0 15.0.0   # once: the UCD into data/unicode
bundle exec rake generate
```

### The allocator

Naraku allocates its memory with `malloc`, `realloc` and `free` of the C library.
A host replaces them when it compiles Naraku: with `-DNARAKU_XALLOCATOR`, the
sources include `naraku_xallocator.h` (from the paths of the includes), which the
host writes to define these macros:

| Macro | Required | Behaves as |
|---|---|---|
| `NARAKU_XMALLOC(size)` | yes | `malloc` |
| `NARAKU_XREALLOC(ptr, size)` | yes | `realloc` (with NULL, it allocates) |
| `NARAKU_XFREE(ptr)` | yes | `free` (with NULL, it does nothing) |
| `NARAKU_XREALLOC_SIZED(ptr, new_size, old_size)` | no | `NARAKU_XREALLOC`, also given the size of the block |
| `NARAKU_XFREE_SIZED(ptr, size)` | no | `NARAKU_XFREE`, also given the size of the block |

Naraku frees and reallocates by the sized macros, with the size the block was
allocated or last reallocated with; without them, the size is ignored. An
allocation that fails returns NULL, and the function of Naraku returns
`NK_ERR_MEMORY_ALLOCATION_FAILED`. An allocator may also not return on failure
(e.g. raise by `longjmp`), but then the blocks that the call holds only in its
local variables are left unfreed (those of a parser stay with it until
`nk_parser_free`).

```c
#ifndef NARAKU_XALLOCATOR_H
#define NARAKU_XALLOCATOR_H
#define NARAKU_XMALLOC(size) my_malloc(size)
#define NARAKU_XREALLOC(ptr, size) my_realloc(ptr, size)
#define NARAKU_XFREE(ptr) my_free(ptr)
#define NARAKU_XREALLOC_SIZED(ptr, new_size, old_size) my_realloc_sized(ptr, new_size, old_size)
#define NARAKU_XFREE_SIZED(ptr, size) my_free_sized(ptr, size)
#endif
```

## Test

```sh
bundle exec rake test         # test:c and test:ruby
```

- `rake test:c`: the tests in C (`test/c`, with the expected values in
  `test/cases`), built with `cc` alone, without Ruby.
  - `rake test:c:asan`: with AddressSanitizer and UBSan.
  - `rake test:c:filc`: built with Fil-C (`FILC_CC`, Linux only).
- `rake test:ruby`: the tests in Ruby (`test/**/*_test.rb`), which load Naraku
  as a CRuby extension (`ext/naraku`, with `lib/naraku`). Some of them make
  their expected values with the generators, so they need the UCD in
  `data/unicode` (`ruby tools/download_ucd.rb 18.0.0 17.0.0 16.0.0 15.1.0 15.0.0`).
  - `rake test:ruby:asan`: with the library and the extension built with ASan.

`TESTOPTS` is passed to the runner of the tests, and `JOBS` is the number of the processes.

## Lint and format

```sh
bundle exec rake lint         # all the lints below
bundle exec rake format       # format:c (clang-format) and format:ruby (RuboCop)
```

- `rake lint:ruby`: RuboCop.
- `rake lint:generated`: the generated headers in the repository are the output of the generators.
- `rake lint:mappings`: the mappings of the compat charsets against the converters of Ruby
  (`CONVERTER_RUBY` is the command of the Ruby to run).
- `rake lint:prism_sources`: the sources of Naraku for prism build and link alone, with all the encodings for prism
  and with only those of prism's minimal build (`ruby tools/prism_encodings.rb --sources` and `--minimal-sources`).
- `rake lint:headers`: the public headers compile without the internal ones.
- `rake lint:xallocator`: the sources built with `-DNARAKU_XALLOCATOR` allocate and free only through the macros
  of the host, with the sizes of the blocks, and free every block, also when an allocation fails (`test/xallocator`).

`rake verify:cbmc` proves the scheme API with CBMC (`verify/cbmc`).

## License

This project is licensed under the BSD License. See the [LICENSE](LICENSE) file for details.

Some code snippets are derived from Oniguruma, Onigmo and Ruby, which are also BSD-licensed. See the [COPYRIGHT](COPYRIGHT) file for details.

The mapping tables in `tools/compat/mappings/` and the files generated from them and from the Unicode Character
Database (`src/encoding/**/generated/` and others) are third-party data under their own terms: the Unicode License
v3, the WHATWG Encoding Standard's CC BY 4.0 (BSD 3-Clause for its portions in source code), and the terms of the
other sources. The [COPYRIGHT](COPYRIGHT) file lists each source, its copyright notice and its terms, and the files
it covers.
