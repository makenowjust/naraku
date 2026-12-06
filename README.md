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

A host that builds the encodings apart (e.g. each in a library loaded on
demand) takes the sources from `sources.mk`, a fragment of a Makefile generated
from `tools/lib/encodings.rb`: the common sources of the encodings, the sources
of each encoding besides them, and the sources of the parser and of the API for
prism. When they go into several shared libraries, the host defines
`NARAKU_SHARED_DATA` (`include/naraku/internal/charset.h`) so that the charsets
are visible between them. Where the address of the data of another library is
not a constant (DLLs with MSVC), it also defines `NARAKU_SHARED_DATA_IMPORTED`:
then the encodings of `NARAKU_INIT_ENCODINGS`, which point to the charsets of
the common sources, take those addresses through a function that the host
calls when it loads the library.

A build of prism takes the sources of Naraku that prism compiles from
`prism_sources.mk`, also generated: `NARAKU_PRISM_BUILD_SOURCES` with all the
encodings for prism, and `NARAKU_PRISM_MINIMAL_BUILD_SOURCES` with only those of
prism's minimal build.

The same through Rake, the task runner of the development (`bundle install` first):

```sh
bundle exec rake        # the default task is `build`
bundle exec rake -T     # the list of the tasks
```

The generated files (the tables in `generated/` directories, the generated
headers, `sources.mk` and `prism_sources.mk`, the documentation of the API in
`docs/api` and some cases of the tests) are in the repository, so the build needs neither Ruby nor
the Unicode Character Database. After a change to a generator
(`rakelib/generators/`, with the libraries of `tools/lib/`) or to its inputs,
generate them again (`rakelib/generate.rake`):

```sh
bundle exec rake data       # once: the UCD and the mapping tables that are not in the repository, into data/
bundle exec rake generate
```

`rake data` (`rakelib/data.rake`) downloads the UCD into `data/unicode` and the
mapping tables that the repository does not contain into
`data/mappings/downloaded` (`data/mappings/README.md`).

## Test

```sh
bundle exec rake data         # once, before the tests
bundle exec rake test         # test:c, test:ruby, test:kagura, test:kikyo, test:tools and test:builds
```

- `rake test:c`: the tests in C (`test/c`, with the expected values in
  `test/cases`), built with `cc` alone, without Ruby.
  - `rake test:c:asan`: with AddressSanitizer and UBSan.
  - `rake test:c:filc`: built with Fil-C (`FILC_CC`, Linux only).
- `rake test:ruby`: the tests in Ruby (`test/ruby`), which load Naraku
  as a CRuby extension (`ext/naraku`, with `lib/naraku`). Some of them make
  their expected values with the libraries of the generators (`tools/lib`), so
  they need the UCD in `data/unicode` (`rake data`). The tests that compile
  patterns run under both implementations of the compiler, in C and in Ruby
  (`implementation:` of `Naraku::Compiler.compile`), in a class for each
  (`EngineMemoTest::C` and `EngineMemoTest::Ruby`).
  - `rake test:ruby:asan`: with the library and the extension built with ASan.
- `rake test:kagura`: the tests of Kagura (`kagura/`), the reference
  implementation, with the CRuby extension. Kagura is not a part of Naraku: a
  plain implementation of the matching in Ruby on the tree of the parser,
  which defines the results of a matching. Its tests run the test cases
  written in the specification (`docs/ja/spec`).
- `rake test:kikyo`: the tests of Kikyo (`kikyo/`), which translates the
  compiler from Ruby to C (`kikyo/README.md`): the C of its constructions, and
  the translated compiler compared with its Ruby, with the CRuby extension.
- `rake test:tools`: the tests of the libraries of the Rake tasks (`rakelib`, as
  the watchdog of the memory below) and of the generators (`tools/lib`), in
  `test/tools`. They do not load Naraku; some read the UCD in `data/unicode`.
- `rake test:builds`: the tests of the builds that a host may make in its own
  way (`test/builds`). Each directory there has a Makefile, which only builds
  (`make -C test/builds/NAME`, into `build/builds/NAME`, with the objects of
  the library when they are compiled alike), and the tests check what it
  made:
  - `prism_sources`: the sources of Naraku for prism link alone, with all the
    encodings for prism and with only those of prism's minimal build
    (`NARAKU_PRISM_BUILD_SOURCES` and `NARAKU_PRISM_MINIMAL_BUILD_SOURCES` of
    `prism_sources.mk`), and the API for prism links on the common sources
    and the parser with its own (`NARAKU_PRISM_SOURCES` of `sources.mk`).
  - `encoding_sources`: `sources.mk` lists the sources of `src/`, each in one
    list, and each encoding links with the common sources and its own alone,
    without the data of the other encodings; the parser links on the common
    sources with its own.
  - `imported_data`: built with `NARAKU_SHARED_DATA_IMPORTED`, the data of the
    sources of the encodings of a base point only to the data of their
    library, and a few encodings answer the same after their functions run.
  - `xallocator`: the sources built with `-DNARAKU_XALLOCATOR` allocate and
    free only through the macros of the host, with the sizes of the blocks,
    and free every block, also when an allocation fails.
  - `public_headers`: the public headers compile without the internal ones,
    and `naraku.h` includes them (but those for prism).

`TESTOPTS` is passed to the runner of the tests, and `JOBS` is the number of the processes
(of the makes in `rake test:builds`).

The processes of the tests (and of `rake verify:fuzz:replay`) run under a
watchdog of their memory (`rakelib/memory_watchdog.rb`): when a process takes
more than `MEMORY_LIMIT` (by default `8G`; also `500M`, or a number in MB),
the watchdog kills the tests, and the task fails with the test that the
process was running. The memory of a process counts what the system has
compressed or swapped out, which `ps` does not show on macOS.

## Lint and format

```sh
bundle exec rake lint         # all the lints below
bundle exec rake format       # format:c (clang-format) and format:ruby (RuboCop)
```

- `rake lint:ruby`: RuboCop.
- `rake lint:c`: the C files are formatted (`rake format:c`). Both need clang-format 23: another major version
  formats some files in another way.
- `rake lint:downloaded_mappings`: the repository (with the staged files) has none of the mapping tables that
  `rake data:mappings` downloads, which must not be redistributed.
- `rake lint:generated`: the generated files in the repository are the output of the generators.
- `rake lint:mappings`: the mappings of the compat charsets against the converters of Ruby
  (`CONVERTER_RUBY` is the command of the Ruby to run).

`rake verify:cbmc` proves the scheme API with CBMC (`verify/cbmc`).

## License

This project is licensed under the BSD License. See the [LICENSE](LICENSE) file for details.

Some code snippets are derived from Oniguruma, Onigmo and Ruby, which are also BSD-licensed, and the repository
contains third-party data (the mapping tables and the files generated from them and from the Unicode Character
Database) under their own terms. See the [COPYRIGHT](COPYRIGHT) file for details.
