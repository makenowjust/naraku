# frozen_string_literal: true

require_relative '../test_helper'

module EngineMinimalProgramTest
  include NarakuImplementations

  ENC = Naraku::Encoding::UTF_8

  PATTERNS = ['(a|b)*c', '\A(?:a|ab)*c', 'foo|bar|baz', '(?~abc)', '(?<=a|bc)d', '(a)\1', '(?=a|b)\w+', '\d{4}-\d\d'].freeze

  def test_parts_left_out
    PATTERNS.each do |source|
      [true, false].each do |optimize|
        args = lower_tree(source.b, Naraku.parse(source.b, ENC), ENC, optimize:, minimal: true)
        assert_equal [[], [], false, false, nil], args[11], source
        assert_equal Naraku::Compiler::Prefilter.none, args[12], source
        assert_nil args[13], source
      end
    end
  end

  def test_settings_that_need_the_full_program
    source = '(a|b)*c'
    [{ no_backtrack: true }, { must_be_memoizable: true }].each do |options|
      program = compile_tree(source.b, Naraku.parse(source.b, ENC), ENC, minimal: true, **options)
      assert program.nfa?, options.inspect
      assert program.linear_time?, options.inspect
    end
    %w[no_backtrack must_be_memoizable].each do |setting|
      head = "(**#{setting})#{source}"
      program = compile_tree(head.b, Naraku.parse(head.b, ENC), ENC, minimal: true)
      assert program.nfa?, head
      assert program.linear_time?, head
    end
  end
end

NarakuImplementations.test_classes(EngineMinimalProgramTest)

class EngineMinimalProgramPlacesTest < Minitest::Test
  ENC = Naraku::Encoding::UTF_8

  PLACES = {
    'abc' => [0, 0],
    'a*' => [1, 1],
    'a{1000}' => [0, 0],
    'a{2,5}b' => [1, 2],
    '(?:ab|cd)*e' => [1, 2],
    'foo|bar|baz' => [0, 0],
    '(?:ab|cd)(?:ef|gh)i' => [2, 2],
    '(a|b)*c\1' => [1, 2],
    '(?~abc)' => [2, 2],
  }.freeze

  def test_places_laid_out
    PLACES.each do |source, expected|
      places = [true, false].map do |optimize|
        result = Naraku.parse(source.b, ENC)
        ir = Naraku::Compiler.new(source.b, result, ENC, NARAKU_ENCODING_CACHE, implementation: :ruby, optimize:).build
        lowered = Naraku::Compiler::Pipeline.lower(ir, ENC.c_encoding, NARAKU_ENCODING_CACHE, settings(source, result, optimize))
        assert lowered.minimal, source
        lowered.num_places
      end
      assert_equal expected, places, source
    end
  end

  private

  def settings(source, result, optimize)
    Naraku::Compiler::Pipeline::Settings.new(
      optimize:, minimal: true, max_nfa_size: result.limits.max_nfa_size,
      max_linear_memo_keys_per_char: Naraku::Compiler::Lowering::DEFAULT_MAX_LINEAR_MEMO_KEYS_PER_CHAR,
      no_backtrack: false, must_be_memoizable: false, pattern_length: source.bytesize
    )
  end
end
