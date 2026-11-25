# Naraku

*Naraku* (**奈落** in Japanese) is the **Ruby-dedicated** regular expression engine.
It is aimed to be a successor to Oniguruma (鬼車) and Onigmo (鬼雲).

> Q. *Why is the name Naraku?*\
> A. *Let's read **[Inuyasha](https://en.wikipedia.org/wiki/Inuyasha)***.
> <!-- spoiler: Naraku was Onigumo. -->

## Current status

**NOTE**: This project is in the early stages of development.

- Implemented: encoding API (schemes and charsets; see `docs/ja/design/encoding-design/`) and parser.
- In progress: regular expression VM/compiler design and prototyping (currently in Ruby).
- Not yet implemented: production VM/compiler in C.

## Build

Primary task runner:

```sh
bundle exec rake -T
```

Build the library (`build/libnaraku.a`; C99, no dependency on Ruby):

```sh
bundle exec rake naraku:build_lib
```

## Test

The tests load Naraku as a CRuby extension (`ext/naraku`, with `lib/naraku`)
and compare it with the **reference Ruby** (the latest release of Ruby, pinned
in `tools/reference_ruby.rb`) in the same process. Run them with the reference
Ruby given by `REFERENCE_RUBY`:

```sh
REFERENCE_RUBY="mise exec ruby@4.0.10 -- ruby" bundle exec rake naraku:test_cruby
```

The tests abort if the Ruby is not the reference one.

### Test with AddressSanitizer

Build `build/libnaraku.a` and the extension with ASan, and run the tests:

```sh
REFERENCE_RUBY="mise exec ruby@4.0.10 -- ruby" bundle exec rake naraku:test_cruby_asan
```

### Compat charsets

The compat charsets (`tools/compat/*.txt`) are extracted from the reference
Ruby, with the intended differences listed in
`docs/ja/design/encoding-design/behavior-changes.md`:

```sh
REFERENCE_RUBY="mise exec ruby@4.0.10 -- ruby" bundle exec rake naraku:extract_compat
REFERENCE_RUBY="mise exec ruby@4.0.10 -- ruby" bundle exec rake naraku:check_compat
```

## Ruby prototype

- Prototype code is placed under `ruby-prototype/`.
  - Library code: `ruby-prototype/lib`
  - Tests: `ruby-prototype/test`

Bundler setup (project root):

```sh
bundle install
```

The prototype calls Naraku's C parser through the CRuby extension, so it runs
on the reference Ruby, with the gems of the `Gemfile` installed under
`build/bundle-<version>` (done by the tasks):

```sh
REFERENCE_RUBY="mise exec ruby@4.0.10 -- ruby" bundle exec rake ruby_prototype:test
```

Run DFA profiling (outputs under `ruby-prototype/benchmark/results/profiles`):

```sh
bundle exec rake ruby_prototype:benchmark:profile
```

Compare two benchmark JSON files:

```sh
bundle exec ruby ruby-prototype/benchmark/compare_results.rb \
  ruby-prototype/benchmark/results/plain.before.json \
  ruby-prototype/benchmark/results/plain.json \
  --name-before=before --name-after=after
```

Lint:

```sh
bundle exec rake lint
```

Format (C + Ruby):

```sh
bundle exec rake format
```

## License

This project is licensed under the BSD License. See the [LICENSE](LICENSE) file for details.

Some code snippets are derived from Oniguruma, Onigmo and Ruby, which are also BSD-licensed. See the [COPYRIGHT](COPYRIGHT) file for details.
