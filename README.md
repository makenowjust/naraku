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

The tests load Naraku as a CRuby extension (`ext/naraku`, with `lib/naraku`),
and check the results against expected values and invariants:

```sh
bundle exec rake naraku:test_cruby
```

### Test with AddressSanitizer

Build `build/libnaraku.a` and the extension with ASan, and run the tests:

```sh
bundle exec rake naraku:test_cruby_asan
```

### Compat charsets

The compat charsets are made at build time from `tools/compat/NAME.extracted.txt`
(the tables extracted once from Ruby 4.0.10 by `tools/extract_compat_charset.rb`)
and `tools/compat/NAME.fixes.txt` (the fixes listed in
`docs/ja/design/encoding-design/behavior-changes.md`).

## Ruby prototype

- Prototype code is placed under `ruby-prototype/`.
  - Library code: `ruby-prototype/lib`
  - Tests: `ruby-prototype/test`

Bundler setup (project root):

```sh
bundle install
```

The prototype calls Naraku's C parser through the CRuby extension:

```sh
bundle exec rake ruby_prototype:test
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
