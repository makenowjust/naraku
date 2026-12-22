# frozen_string_literal: true

require_relative '../test_helper'
require_relative '../spec_case_inputs'
require_relative '../pattern_generator'

module EngineTreeLoweringTest
  include NarakuImplementations

  ENCODINGS = [Naraku::Encoding::UTF_8, Naraku::Encoding::US_ASCII, Naraku::Encoding::ASCII_8BIT,
               Naraku::Encoding::EUC_JP, Naraku::Encoding::SHIFT_JIS, Naraku::Encoding::UTF_16LE].freeze

  STRINGS = ['', 'a', 'ab', 'ba', 'aab', 'abab', 'abba', 'aaab', "a\nb", 'sß', 'aあb', '()', '(a(b))', 'ÉSs'].freeze

  NO_UPGRADE = { upgrade_len: 1 << 40, upgrade_ticks: 1 << 40 }.freeze

  def test_spec_cases
    counts = Hash.new(0)
    SpecCases.all.flat_map(&:asserts).each do |assert|
      pattern = SpecCases::Inputs.pattern_of(assert) { nil }
      next unless pattern

      counts[check(pattern.bytes, pattern.encoding, pattern.options)] += 1
    end
    assert_operator counts[:tree], :>, 500, counts.inspect
  end

  def test_random_patterns_in_encodings
    counts = random_pattern_counts(PatternGenerator.new(Random.new(5)))
    assert_operator counts[:tree], :>, 400, counts.inspect
  end

  def test_random_patterns_of_strings_in_encodings
    counts = random_pattern_counts(PatternGenerator.new(Random.new(6), strings: true))
    assert_operator counts[:tree], :>, 400, counts.inspect
  end

  def test_nested_repetitions_take_linear_instructions
    enc = Naraku::Encoding::UTF_8
    %w[{0,4} {1,4} {1,2} {2,3}].each do |quantifier|
      counts = [4, 8, 16, 32].map do |depth|
        bytes = (2..depth).reduce("a#{quantifier}") { |source, _| "(?:#{source})#{quantifier}" }.b
        assert_equal :tree, check(bytes, enc, {}), bytes
        num_insns(bytes, Naraku.parse(bytes, enc), enc)
      end
      counts.each_cons(2) { |shallow, deep| assert_operator deep, :<=, 2 * shallow, "#{quantifier}: #{counts}" }
    end
  end

  def test_repetitions_of_nested_calls_take_linear_instructions_in_a_full_compile
    enc = Naraku::Encoding::UTF_8
    ['(?:\\g<g%d>\\.){3}', '(?:\\g<g%d>){1,4}', '(?:\\g<g%d>){2}', 'x(?:\\g<g%d>y){0,2}'].each do |body|
      counts = []
      [4, 8, 16].each do |depth|
        groups = (1...depth).map { |k| "(?<g#{k}>#{format(body, k - 1)}){0}" }.join
        bytes = "(?<g0>\\d{1,4}){0}#{groups}\\g<g#{depth - 1}>".b
        counts << num_insns(bytes, Naraku.parse(bytes, enc), enc, fast_compile: false)
        assert_operator counts.last, :<=, 2 * counts[-2], "#{body}: #{counts}" if counts.size > 1
      end
    end
  end

  def test_repetitions_of_vacant_contents_take_no_instructions
    enc = Naraku::Encoding::UTF_8
    ['a{0}', '(?:)', '(?:a{0}|)', '(?:(?<x>a){0})', '(?>(?:){0,2}|\\b{0})'].each do |head|
      [true, false].each do |fast_compile|
        counts = ['b', "#{head}{10}b", "#{head}#{'{10}' * 8}b"].map do |source|
          num_insns(source.b, Naraku.parse(source.b, enc), enc, fast_compile:)
        end
        assert_equal [counts[0]] * 3, counts, "#{head} (fast_compile: #{fast_compile})"
      end
    end
  end

  def test_matches_of_vacant_repetitions
    enc = Naraku::Encoding::UTF_8
    {
      ["a{0}#{'{10}' * 8}b", 'ab'] => [[1, 2], [nil]],
      ['(?:a{0}|){3}b', 'b'] => [[0, 1], [nil]],
      ['(?>a{0}){2}+b', 'b'] => [[0, 1], [nil]],
      ['(?<x>a|b){0}{5}\\g<x>\\k<x>', 'abb'] => [[1, 3], [nil, [1, 2]]],
      ['(?<x>a){0}{2}\\k<x>', 'a'] => :none,
      ['(?<x>a){0}{2}(?(<x>)b|c)', 'c'] => [[0, 1], [nil, nil]],
      ['(?:(?<x>a){0}){2}(?<y>b)\\g<x>', 'ba'] => [[0, 2], [nil, [1, 2], [0, 1]]],
    }.each do |(source, string), expected|
      [true, false].each do |fast_compile|
        regexp = new_regexp(source.b, enc, fast_compile:)
        match = regexp.search(string.b, enc)
        assert_equal expected, match ? [match.range, match.captures] : :none, "#{source} (fast_compile: #{fast_compile})"
      end
    end
  end

  def test_groups_in_vacant_repetitions
    regexp = new_regexp('(?:(?<x>a){0}){2}(?<y>b)(?:(?<x>c){0})*'.b, Naraku::Encoding::UTF_8)
    assert_equal({ 'x' => [1, 3], 'y' => [2] }, regexp.names)
  end

  def test_sets_of_the_same_ranges_are_one_set
    enc = Naraku::Encoding::UTF_8
    {
      '[α-γ]x[α-δ]y[α-γ]' => [[0x3B1, 0x3B3], [0x3B1, 0x3B4]],
      '[αγε]x[αγη]y[αγε]' => [[0x3B1, 0x3B1, 0x3B3, 0x3B3, 0x3B5, 0x3B5], [0x3B1, 0x3B1, 0x3B3, 0x3B3, 0x3B7, 0x3B7]],
      # The ranges of the two sets have the same hash: 31 * 0x61 + 0x62 == 31 * 0x60 + 0x81.
      '[a-b]x[`-\\u0081]y[a-b]x[`-\\u0081]' => [[0x61, 0x62], [0x60, 0x81]],
    }.each do |source, sets|
      bytes = source.b
      assert_equal :tree, check(bytes, enc, {}), source
      assert_equal sets, lower_tree(bytes, Naraku.parse(bytes, enc), enc, fast_compile: true)[4], source
    end
  end

  private

  def random_pattern_counts(generator)
    counts = Hash.new(0)
    200.times do
      source = generator.pattern
      ENCODINGS.each do |enc|
        bytes = source.encode(enc.name).b
      rescue EncodingError
        next
      else
        counts[check(bytes, enc, {})] += 1
      end
    end
    counts
  end

  # `:tree` where the pattern is lowered without the IR, to a fast compile that
  # matches as the full compile; `:full` where the fast compile is the full one.
  def check(bytes, enc, options)
    result = Naraku.parse(bytes, enc, **options)
    message = [bytes, enc.name, options].inspect
    nodes = Naraku::Internal::Compiler.parse_result_flat_nodes(result.c_result)
    fast, full = [true, false].map do |fast_compile|
      Naraku::Compiler.compile(bytes, result, enc, NARAKU_ENCODING_CACHE, implementation:, fast_compile:,
                                                                          match_options: NO_UPGRADE)
    end
    refute_predicate full, :fast_compile?, message
    tree = Naraku::Compiler::TreeLowering.lowers?(nodes, Naraku::Compiler::FlatNodes.groups_of(nodes))
    # A program of the compiler in Ruby has no mark of a fast compile.
    if implementation == :c && tree
      # A fast compile that needs no full compile is stateless from the start.
      assert fast.fast_compile? || fast.stateless?, message
    elsif implementation == :c
      refute_predicate fast, :fast_compile?, message
    end
    assert_equal matches(full, enc), matches(fast, enc), message
    tree ? :tree : :full
  rescue Naraku::ParseError, Naraku::Compiler::PatternError
    :error
  end

  def matches(program, enc)
    STRINGS.filter_map do |source|
      string = source.encode(enc.name).b
    rescue EncodingError
      nil
    else
      [source, program.search(string, 0), program.search_backward(string, string.bytesize)]
    end
  end

  def num_insns(bytes, result, enc, fast_compile: true)
    compile_tree(bytes, result, enc, fast_compile:, match_options: NO_UPGRADE).args[0].size / 4
  end
end

NarakuImplementations.test_classes(EngineTreeLoweringTest)
