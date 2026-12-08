# Kagura

Kagura is the reference implementation of the matching of Naraku, in Ruby.

It gives the expected results of two kinds of tests:

- the test cases of the specification (`docs/ja/spec/*.md`);
- the differential test of the engines (`test/ruby/engine/kagura_diff_test.rb`), on fixed and random patterns.

## Usage

### Tests

```console
$ bundle exec rake test:kagura   # run the tests of Kagura
```

The differential test is one of the tests in Ruby. To run it only:

```console
$ bundle exec rake test:ruby TESTOPTS="-n /KaguraDiff/"
```

Options of the differential test:

- `NARAKU_DIFF_COUNT`: the number of random patterns of each test (300 by default)
- `NARAKU_DIFF_SEED`: the seed of the random patterns (`20261205` by default)
- `NARAKU_DIFF_KAGURA_SECONDS`: the seconds that Kagura may take on a pattern (5 by default)

### API

Kagura runs on the CRuby extension of Naraku.
To run a script that uses Kagura, build the extension and add it, `lib` and `kagura/lib` to the load path:

```console
$ bundle exec rake build:ext
$ ruby -Ibuild/ext -Ilib -Ikagura/lib example.rb
```

For example, `example.rb` searches a string with a pattern:

```ruby
require 'kagura'

regexp = Kagura::Regexp.new('(?<x>a+)b'.b, Naraku::Encoding::UTF_8)
match = regexp.search('xaab'.b, Naraku::Encoding::UTF_8)
match.to_a       # => [[1, 4], [1, 3]]
match.begin(:x)  # => 1
```

`Kagura::Regexp` takes the bytes of a pattern, its encoding and the options of the parser.
`match_at` matches at a position, `search` tries the positions forward or backward, and `matches` yields the matches as `gsub`, `scan` and `split` take them.
A match is a `Kagura::Match` of ranges in bytes.

## Implementation

Kagura interprets the tree that the parser of Naraku (`Naraku.parse`) gives, and reads the characters through `Naraku::Encoding`.
It shares only these with Naraku, and none of the compiler and the engines.

Kagura is written to be read and checked against the specification, not to be fast.
It backtracks on every way of the matching, with no memoization, so it may take an exponential time.
The differential test does not compare a pattern on which Kagura takes more than `NARAKU_DIFF_KAGURA_SECONDS`.
Leave out of Kagura the tests of large patterns or strings, and those of the memoization and the timeouts of the engines.
