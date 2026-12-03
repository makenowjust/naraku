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

`rake verify:cbmc` proves the scheme API with CBMC (`verify/cbmc`).

## License

This project is licensed under the BSD License. See the [LICENSE](LICENSE) file for details.

Some code snippets are derived from Oniguruma, Onigmo and Ruby, which are also BSD-licensed. See the [COPYRIGHT](COPYRIGHT) file for details.
