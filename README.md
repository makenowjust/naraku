# Naraku

*Naraku* (**奈落** in Japanese) is the **Ruby-dedicated** regular expression engine.
It is aimed to be a successor to Oniguruma (鬼車) and Onigmo (鬼雲).

> Q. *Why is the name Naraku?*\
> A. *Let's read **[Inuyasha](https://en.wikipedia.org/wiki/Inuyasha)***.
> <!-- spoiler: Naraku was Onigumo. -->

## Current status

**NOTE**: This project is under development, and its API is not stable.

Implemented:

- Encodings
  - Schemes
  - Charsets
- Parser
  - Full parser
  - Light parser for prism
- Compiler
  - Written in Ruby (`lib/naraku/compiler`)
  - Translated to C by Kikyo (`kikyo/`)
- Matching engine
  - Backtracking VM with memoization
  - Pike VM
  - Lazy DFA
  - Prefilters
- CRuby extension (`ext/naraku`)

Not yet:

- Public C API of the compiler and the matching
- Integration into Ruby in place of Onigmo

## Documents

- [Specification](docs/ja/spec/README.md) (in Japanese)
- [API](docs/api/README.md) of C and the Ruby extension

## Build

```sh
make build/libnaraku.a    # C99, no dependency on Ruby
```

- Headers: `include/naraku.h`, and `include/naraku_prism.h` for prism.
- Sources for a host's own build: `sources.mk`, and `prism_sources.mk` for prism.

The development uses Rake (`bundle install` first, `rake -T` for the tasks).

The generated files are in the repository:
the build needs neither Ruby nor the UCD.
After a change to a generator (`rakelib/generators/`, `tools/lib/`):

```sh
bundle exec rake data       # once: the UCD and the mapping tables
bundle exec rake generate
```

## Test

```sh
bundle exec rake data       # once
bundle exec rake test
```

- `test:c`: tests in C, without Ruby
- `test:ruby`: tests in Ruby, with the CRuby extension
- `test:kagura`: the specification's test cases on Kagura (`kagura/`)
  - Kagura: a plain matcher in Ruby that defines the results
- `test:kikyo`: Kikyo, and the translated compiler against its Ruby
- `test:tools`: the Rake tasks and the generators
- `test:builds`: the builds that a host may make

Options:

- `TESTOPTS`: options of the test runner
- `JOBS`: the number of processes
- `MEMORY_LIMIT`: the memory limit of each process (`8G` by default)

## Lint and verification

```sh
bundle exec rake lint          # RuboCop, clang-format 23, generated files
bundle exec rake format
bundle exec rake verify:cbmc   # prove the scheme API with CBMC
bundle exec rake verify:fuzz   # fuzz with libFuzzer
```

## License

BSD License. See [LICENSE](LICENSE).

- Some code is derived from Oniguruma, Onigmo and Ruby (also BSD).
- Third-party data are under their own terms:
  the mapping tables, and the files generated from them and the UCD.

See [COPYRIGHT](COPYRIGHT) for details.
