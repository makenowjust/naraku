# Naraku

*Naraku* (**奈落** in Japanese) is the **Ruby-dedicated** regular expression engine.
It is aimed to be a successor to Oniguruma (鬼車) and Onigmo (鬼雲).

> Q. *Why is the name Naraku?*\
> A. *Let's read **[Inuyasha](https://en.wikipedia.org/wiki/Inuyasha)***.
> <!-- spoiler: Naraku was Onigumo. -->

## Usage

To try the API in Ruby with the C extension:

```console
$ bundle install
$ rake build:ext
$ irb -Ibuild/ext -Ilib -rnaraku
```

Naraku provides the parser and the matching implementation of regular expressions:

```ruby
tree = Naraku.parse('a+|b', Naraku::Encoding::UTF_8).tree
tree.class                 # => Naraku::Node::Alt
tree.children.map(&:class) # => [Naraku::Node::Quantifier, Naraku::Node::Literal]

regexp = Naraku::Regexp.new('(?<user>\w+)@(?<host>\w+)', Naraku::Encoding::UTF_8)
match = regexp.search('mail: alice@example', Naraku::Encoding::UTF_8)
match.range   # => [6, 19]
match['host'] # => [12, 19]
```

## Documents

- [Specification](docs/en/spec/README.md) (translated from [the Japanese](docs/ja/spec/README.md), on which it is based)
- [API](docs/api/README.md) of C and the Ruby extension

## Development

The development uses Rake (`rake -T` for the tasks).

### Generate

```console
$ rake data
$ rake generate
```

The generators read the UCD and some mapping tables, which are not in the repository: `rake data` downloads the missing ones into `data/`, so it is needed only the first time.

[Kikyo](kikyo/README.md) translates the compiler using the [project settings](rakelib/kikyo/project.rb).
After changing translated Ruby, Kikyo or the C headers, run `rake generate` and `rake lint:generated`.
Use `rake kikyo:report` to inspect Ruby and C signatures in `build/kikyo.md`.
For debugging, `FORCE=1 LINE_DIRECTIVES=1 rake generate` emits C with `#line` directives pointing to the Ruby source.

### Test

```console
$ rake test                 # all the tests below
$ rake test:c               # tests in C, without Ruby
$ rake test:ruby            # tests in Ruby, with the C extension
$ rake test:kagura          # the spec's test cases on Kagura, a plain matcher in Ruby
$ rake test:kikyo           # tests of Kikyo, the translator of the compiler to C
$ rake test:kikyo:optcarrot # tests of the Optcarrot extension and standalone executable
$ rake test:tools           # tests of the Rake tasks and the generators
$ rake test:builds          # tests of building the sources as Ruby and Prism do
```

`ruby test/spec_onigmo/onigmo_results_test.rb` checks the results of Ruby written in the spec's test cases (`onigmo=` and the others) against Ruby 4.0.10, and fails on any other Ruby (`mise exec ruby@4.0.10 -- ruby test/spec_onigmo/onigmo_results_test.rb`). It uses only the standard library and the minitest bundled with Ruby, not Bundler, and is not a part of `rake test`.

Options:

- `TESTOPTS`: options of the test runner
- `RUBY_TESTOPTS`: options of the test runner of the tests in Ruby only, added to `TESTOPTS`
- `JOBS`: the number of processes
- `MEMORY_LIMIT`: the memory limit of each process (`8G` by default)

### Benchmarks

```console
$ bundle exec rake benchmark
$ bundle exec rake benchmark FILTER=compile/single-walk
$ bundle exec rake benchmark:compare BASE=main
```

The [benchmarks](benchmark/README.md) measure time, peak heap usage and
allocation counts for the C API. The comparison runs the same cases on
the working tree and the given revision. See the Benchmark workflow
summary for the results of a pull request.

### Lint and verification

```console
$ rake lint        # RuboCop, clang-format 23, generated files
$ rake format
$ rake verify:cbmc # prove the scheme API with CBMC
$ rake verify:fuzz # fuzz with libFuzzer
```

## License

BSD License.
See [LICENSE](LICENSE).

- Some code is derived from Oniguruma, Onigmo and Ruby (also BSD).
- Third-party data are under their own terms: the mapping tables, and the files generated from them and the UCD.

See [COPYRIGHT](COPYRIGHT) for details.
