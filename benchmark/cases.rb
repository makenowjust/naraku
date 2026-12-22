# frozen_string_literal: true

module NarakuBenchmark
  Case = Data.define(:mode, :pattern, :input, :expected, :last_start) do
    def arguments
      first, last = case expected
                    when Range then [expected.begin, expected.end]
                    when Integer then [expected, expected]
                    when true then [0, 0]
                    when nil then %w[- -]
                    end
      [mode, pattern, input.bytesize, first, last, last_start].map(&:to_s)
    end
  end

  class Suite
    def initialize
      @cases = {}
    end

    def add(name, mode, pattern, input = '', expected = nil, last_start: input.bytesize)
      raise "Duplicate case #{name}" if @cases.key?(name)

      expected = true if mode == 'exists' && expected
      @cases[name] = Case.new(mode, pattern, input, expected, last_start)
    end

    def parsing
      { 'literal' => 'needle', 'named' => '(?<year>\d{4})-(?<month>\d\d)', 'long-literal' => "#{'abcdef' * 512}x+" }.each do |name, pattern|
        add("parse/tree/#{name}", 'parse', pattern)
        add("parse/light/#{name}", 'light', pattern)
      end
      [10_000, 40_000].each { |n| add("parse/fragments/warnings/#{n}", 'fragments', '\y' * n) }
    end

    def compilation
      simple = {
        'literal' => 'needle',
        'alternation' => 'foo|bar|baz|quux',
        'capture' => '(\w+)@(\w+)',
        'class' => '[a-zA-Z0-9_]+',
        'anchored' => '\A(?:[a-z]+|\d)*x?\z',
      }
      refused = {
        'counted' => '\d{4}-\d\d-\d\d',
        'lookahead' => 'foo(?=bar)',
        'unicode' => '\p{Han}+',
        'nullable-loop' => '(?:a?)*b',
      }
      simple.each { |name, pattern| add("compile/single-walk/#{name}", 'single-walk', pattern) }
      add('compile/single-walk/optional', 'single-walk', 'ab?c')
      refused.each { |name, pattern| add("compile/fallback/#{name}", 'fallback', pattern) }
      add('compile/fallback/late-assertion', 'fallback', "#{'[ab]c' * 128}\\b")

      patterns = simple.merge(refused).merge(
        'ignore-case' => '(?i:hello)',
        'backreference' => '(\w+)\s+\1',
        'grapheme' => '\X+',
        'boundaries' => '\bword\b' * 64,
        'shared-ends' => Array.new(512) { format('x%04dy', it) }.join('|')
      )
      patterns.each do |name, pattern|
        %w[fast full].each { |kind| add("compile/#{kind}/#{name}", kind, pattern) }
      end
      [1000, 4000, 16_000].each { |n| add("compile/fast/optional-chain/#{n}", 'fast', 'a?' * n) }
      [1000, 2000, 4000].each { |n| add("compile/full/empty-ways/#{n}", 'full', '(?:|a)' * n) }
    end

    def short_matches
      [4096, 4097].each do |n|
        add("match/first/date/#{n}", 'first', '\d{4}-\d\d-\d\d', '2026-12-19'.ljust(n), 0...10)
      end
      add('match/first/single-walk', 'first', '(\w+)@(\w+)', 'alice@example', 0...13)
      date = '(\d{4})-(\d\d)-(\d\d)'
      %w[exists whole groups].each do |mode|
        add("match/#{mode}/date/hit", mode, date, 'released on 2026-12-19 at noon', 12...22)
        add("match/#{mode}/date/miss", mode, date, 'released on 2026-xx-19 at noon')
      end
      add('match/groups/date/empty', 'groups', date)
      add('match/exists/year', 'exists', '\d{4}', 'released on 2026-12-19 at noon', 12...16)
      add('match/groups/capture', 'groups', '(\w+)@(\w+)', 'alice@example', 0...13)
      add('match/groups/at-zero', 'groups', '[a-zA-Z0-9_]+', 'aB1_' * 64, 0...256, last_start: 0)
      add('match/backward/digits', 'backward', '\d+', 'abc 123 def 456!', 14...15)
      add('match/groups/non-one-pass', 'groups', '(a+)*[b-z]', 'a' * 128)
      add('match/groups/failed-first', 'groups', '([a-z]+):(\d+)', 'bad:x good:12', 6...13)
      add('match/groups/grapheme', 'groups', '\X+', "e\u0301" * 64, 0...192)
    end

    def backreferences
      add('match/groups/backreference/minimal', 'groups', '(a)\1', 'aa', 0...2)
      repeated_word = '(\w+)\s+\1'
      add('match/groups/backreference/hit', 'groups', repeated_word, 'hello hello', 0...11)
      add('match/groups/backreference/miss', 'groups', repeated_word, 'hello world')
      add('match/first/backreference/named', 'first', '(?<word>\w+)\s+\k<word>', 'hello hello', 0...11)
      run = 'a' * 4000
      add('match/groups/backreference/long', 'groups', '(a+)b\1', "#{run}b#{run}", 0...8001)
      add('match/groups/memo/hits', 'groups', '(a|b)*\1', "#{'ab' * 2000}c")
      add('match/groups/memo/no-hits', 'groups', '(a+)b\1', "#{run}b")
      add('match/groups/memo/late-hits', 'groups', '(\w+)\s+\1(?:x|xx)*$', "#{'a' * 1000} b b#{'x' * 40}z")
    end

    def long_matches
      text = 'hello world foo bar baz qux '
      [100, 1000, 5000].each do |n|
        input = "#{(text * ((n / text.size) + 1)).byteslice(0, n - 3)}  1"
        add("match/exists/prefilter/#{n}", 'exists', '\s+\d', input, true)
      end
      add('match/exists/prefilter/miss', 'exists', '\s+\d', text * 1024)
      add('match/exists/prefilter/control', 'exists', '\d+', text * 1024)
      [15, 16, 17, 32, 33].each { |n| add("match/exists/date/bytes-#{n}", 'exists', '\d{4}-\d\d-\d\d', '-' * n) }
      megabyte = 1024 * 1024
      add('match/exists/date/long-miss', 'exists', '\d{4}-\d\d-\d\d', 'ab12-3: ' * (megabyte / 8))
      add('match/exists/loop/early', 'exists', '\w+', 'a' * megabyte, 0...megabyte)
      add('match/exists/loop/miss', 'exists', '\d+x', '1' * megabyte)
      prefix = 'abcd' * 4096
      add('match/whole/literal/start', 'whole', 'needle', "needle#{prefix}", 0...6)
      add('match/whole/literal/end', 'whole', 'needle', "#{prefix}needle", 16_384...16_390)
      add('match/whole/literal/miss', 'whole', 'needle', prefix)
      add('match/whole/alternation', 'whole', 'foo|bar|baz', "#{prefix}bar", 16_384...16_387)
      add('match/whole/ignore-case', 'whole', '(?i:hello)', "#{prefix}HELLO", 16_384...16_389)
      add('match/whole/unicode', 'whole', '\p{Han}+', "#{'あ' * 4096}奈落", 12_288...12_294)
    end

    def series
      [5000, 40_000].each { |n| add("match/iter/read-ahead/#{n}", 'iter', 'a*b|a', 'a' * n, n) }
      add('match/iter/words/ascii', 'iter', '\w+', 'hello world ' * 4096, 8192)
      add('match/iter/words/russian', 'iter', '\p{L}+', 'привет мир ' * 4096, 8192)
      add('match/iter/words/japanese', 'iter', '\p{L}+', 'こんにちは 世界 ' * 4096, 8192)
      add('match/iter/spaces', 'iter', '\s+', 'hello world ' * 4096, 8192)
      text = 'hello world foo bar baz qux   1 ' * 8192
      add('match/iter/prefilter/space-digit', 'iter', '\s+\d', text, 8192)
      add('match/iter/prefilter/space-word', 'iter', '\s+(?:foo|bar)', text, 16_384)
      add('match/iter/prefilter/space-capital', 'iter', '\s+[A-Z]', text, 0)
      [32, 1024].each do |gap|
        blocks = (256 * 1024) / gap
        add("match/iter/prefilter/digit-space/hit/#{gap}", 'iter', '\d+\s', '1 '.rjust(gap, 'a') * blocks, blocks)
        add("match/iter/prefilter/digit-space/miss/#{gap}", 'iter', '\d+\s', '1x'.rjust(gap, 'a') * blocks, 0)
      end
      add('match/iter/prefilter/separator-digit', 'iter', '[\s,]+\d', text, 8192)
    end

    def cases
      parsing
      compilation
      short_matches
      backreferences
      long_matches
      series
      @cases
    end
  end

  def self.cases
    Suite.new.cases
  end
end
