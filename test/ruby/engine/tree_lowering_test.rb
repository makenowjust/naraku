# frozen_string_literal: true

require_relative '../test_helper'
require_relative '../spec_cases'
require_relative '../pattern_generator'

module EngineTreeLoweringTest
  include NarakuImplementations

  ENCODINGS = [Naraku::Encoding::UTF_8, Naraku::Encoding::US_ASCII, Naraku::Encoding::ASCII_8BIT,
               Naraku::Encoding::EUC_JP, Naraku::Encoding::SHIFT_JIS, Naraku::Encoding::UTF_16LE].freeze

  OPS = Naraku::Compiler::OPCODES.invert.freeze

  STRINGS = ['', 'a', 'ab', 'ba', 'aab', 'abab', 'abba', 'aaab', "a\nb", 'sß', 'aあb', '()', '(a(b))', 'ÉSs'].freeze

  NO_UPGRADE = { upgrade_len: 1 << 40, upgrade_ticks: 1 << 40 }.freeze

  # A lowering, with its parts in the order of `Pipeline::Lowered`.
  Lowered = Data.define(:insns, :strs, :fold_strs, :folds, :sets, :group_lists, :repeats, :num_atomics, :num_looks,
                        :num_shortest_matches, :num_captures, :prefilter, :num_places)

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
        lowered(bytes, Naraku.parse(bytes, enc), enc).insns.size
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
        counts << lowered(bytes, Naraku.parse(bytes, enc), enc, fast_compile: false).insns.size
        assert_operator counts.last, :<=, 2 * counts[-2], "#{body}: #{counts}" if counts.size > 1
      end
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
    nodes = Naraku::Internal.parse_result_flat_nodes(result.c_result)
    fast, full = [true, false].map do |fast_compile|
      Naraku::Compiler.compile(bytes, result, enc, NARAKU_ENCODING_CACHE, implementation:, fast_compile:,
                                                                          match_options: NO_UPGRADE)
    end
    refute_predicate full, :fast_compile?, message
    tree = Naraku::Compiler::TreeLowering.lowers?(nodes, Naraku::Compiler::FlatNodes.groups_of(nodes))
    # A program of the compiler in Ruby has no mark of a fast compile.
    assert_equal tree, fast.fast_compile?, message if implementation == :c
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

  def lowered(bytes, result, enc, fast_compile: true)
    if implementation == :c
      options = { optimize: true, fast_compile:, max_linear_memo_keys_per_char: 512, match_limits: nil,
                  match_options: nil, no_backtrack: false, must_be_memoizable: false }
      return lowered_of_desc(Naraku::Internal.lower(result.c_result, enc.c_encoding, NARAKU_ENCODING_CACHE, options))
    end

    pipeline = Naraku::Compiler::Pipeline
    nodes = Naraku::Internal.parse_result_flat_nodes(result.c_result)
    exprs = Naraku::Internal.parse_result_flat_class_exprs(result.c_result)
    pipeline.check(nodes, exprs, enc.c_encoding, NARAKU_ENCODING_CACHE, false)
    settings = pipeline::Settings.new(optimize: true, fast_compile:, max_nfa_size: result.limits.max_nfa_size,
                                      max_linear_memo_keys_per_char: 512, no_backtrack: false, must_be_memoizable: false,
                                      pattern_length: bytes.bytesize)
    args = [nodes, exprs, enc.c_encoding, NARAKU_ENCODING_CACHE, result.num_capture_groups, settings]
    lowered = pipeline.tree_lowering?(nodes, settings) ? pipeline.compile_tree(*args) : pipeline.compile(*args)
    Lowered.new(insns: lowered.insns, strs: lowered.strs, fold_strs: lowered.fold_strs, folds: lowered.folds,
                sets: lowered.sets.map { |ranges| ranges.flat_map { [it.first, it.last] } },
                group_lists: lowered.group_lists,
                repeats: lowered.repeats.zip(lowered.repeat_exits).map { |repeat, exit| [*repeat, exit] },
                num_atomics: lowered.num_atomics, num_looks: lowered.num_looks,
                num_shortest_matches: lowered.num_shortest_matches, num_captures: lowered.num_captures,
                prefilter: lowered.prefilter, num_places: lowered.num_places)
  end

  def lowered_of_desc(desc)
    insns, strs, fold_strs, folds, sets, group_lists, repeats, num_atomics, num_looks, num_shortest_matches,
      num_captures, _, prefilter = Naraku::Program.args_of(desc)
    Lowered.new(insns: insns.each_slice(4).map { |op, a, b, c| [OPS.fetch(op), a, b, c] }, strs:, fold_strs:, folds:,
                sets:, group_lists:, repeats: repeats.each_slice(4).to_a, num_atomics:, num_looks:,
                num_shortest_matches:, num_captures:, prefilter:, num_places: desc[:num_places])
  end
end

NarakuImplementations.test_classes(EngineTreeLoweringTest)
