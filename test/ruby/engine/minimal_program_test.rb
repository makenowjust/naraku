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

  # The kind and the flags of the prefilter.
  FIRST_BYTES_PREFILTERS = {
    'abc' => [Naraku::Internal::PREFILTER_LITERAL, 0],
    'foo|bar|baz' => [Naraku::Internal::PREFILTER_NONE, Naraku::Internal::PREFILTER_HEAD],
    '\d{4}-\d\d' => [Naraku::Internal::PREFILTER_NONE, Naraku::Internal::PREFILTER_HEAD],
    'a*' => [Naraku::Internal::PREFILTER_NONE, 0],
  }.freeze

  def test_first_bytes_and_their_prefilter
    FIRST_BYTES_PREFILTERS.each do |source, expected|
      args = lower_tree(source.b, Naraku.parse(source.b, ENC), ENC, minimal: true, minimal_first_bytes: true)
      assert_equal [[], [], false, false, nil], args[11], source
      assert_equal expected, args[12].values_at(0, 6), source
      assert_nil args[13], source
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
      optimize:, minimal: true, minimal_first_bytes: false, max_nfa_size: result.limits.max_nfa_size,
      max_linear_memo_keys_per_char: Naraku::Compiler::Lowering::DEFAULT_MAX_LINEAR_MEMO_KEYS_PER_CHAR,
      no_backtrack: false, must_be_memoizable: false, pattern_length: source.bytesize
    )
  end
end

# The programs of the C API, minimal unless the settings need the full program.
class EngineMinimalProgramSwitchTest < Minitest::Test
  ENC = Naraku::Encoding::UTF_8
  MAX_LEN = Naraku::Internal::MINIMAL_PROGRAM_MAX_LEN

  # Exponential without the memo table, before the alternative that matches.
  BLOWING_UP = '\A(?:(a|ab|b)*c|(?:ab)*d)'

  def new_regexp(source, **) = Naraku::Regexp.new(source.b, ENC, **)

  def search(regexp, string, direction: :forward) = regexp.search(string, ENC, direction == :forward ? 0 : string.bytesize, direction:)&.to_a

  def test_short_strings_by_the_minimal_program
    regexp = new_regexp('(a|b)*c')
    assert regexp.program.minimal?
    assert_equal [[0, 5], [3, 4]], search(regexp, 'ababc')
    assert_nil search(regexp, 'xyz')
    assert_equal [[2, 3], nil], search(regexp, 'xbcx', direction: :backward)
    refute regexp.program.full_compiled?
  end

  def test_settings_of_the_full_program
    ['(**no_backtrack)(a|b)*c', '(**must_be_memoizable)(a|b)*c'].each do |source|
      refute new_regexp(source).program.minimal?, source
    end
    [{ no_backtrack: true }, { must_be_memoizable: true }].each do |options|
      refute new_regexp('(a|b)*c', **options).program.minimal?, options.inspect
    end
  end

  def test_visits_past_the_memo_places
    regexp = new_regexp(BLOWING_UP)
    assert_nil search(regexp, 'ab' * 15)
    assert regexp.program.full_compiled?
    # From each position.
    regexp = new_regexp('(a|b)*c')
    assert_nil search(regexp, 'abab')
    assert regexp.program.full_compiled?
    %i[forward backward].each do |direction|
      regexp = new_regexp(BLOWING_UP)
      assert_equal [[0, 31], nil], search(regexp, "#{'ab' * 15}d", direction:), direction
      assert regexp.program.full_compiled?, direction
    end
  end

  def test_no_place_no_switch
    regexp = new_regexp('abc')
    assert_equal [[MAX_LEN - 3, MAX_LEN]], search(regexp, "#{'x' * (MAX_LEN - 3)}abc")
    refute regexp.program.full_compiled?
  end

  def test_long_strings_by_the_full_program
    regexp = new_regexp('abc')
    assert_equal [[MAX_LEN - 2, MAX_LEN + 1]], search(regexp, "#{'x' * (MAX_LEN - 2)}abc")
    assert regexp.program.full_compiled?
    regexp = new_regexp(BLOWING_UP)
    assert_nil search(regexp, 'ab' * ((MAX_LEN / 2) + 1))
    assert regexp.program.full_compiled?
  end

  def test_engines_and_memo_modes_of_the_full_program
    [%i[engine= pike], %i[engine= dfa], %i[memo_mode= always]].each do |setter, value|
      regexp = new_regexp('(a|b)*c')
      regexp.public_send(setter, value)
      assert_equal [[0, 3], [1, 2]], search(regexp, 'abc'), value
      assert regexp.program.full_compiled?, value
    end
  end

  # The matching that switches has the memo table from its start, as with the
  # memo mode always, and a later one counts the visits before it.
  def test_memo_from_the_start_after_the_switch
    regexp = new_regexp(BLOWING_UP)
    string = "#{'ab' * 15}d"
    search(regexp, string)
    assert regexp.program.full_compiled?
    assert_equal 92, regexp.program.memo_visits
    search(regexp, string)
    assert_equal 100, regexp.program.memo_visits
  end

  def test_linear_time_of_the_full_program
    assert new_regexp('(a|b)*c').linear_time?
    refute new_regexp('(a|b)*c\1').linear_time?
  end

  def test_full_program_after_the_pattern_is_freed
    regexp = new_regexp(BLOWING_UP)
    program = regexp.program
    Naraku::C.pattern_free(regexp.instance_variable_get(:@c_pattern))
    assert_equal [0, 31, nil, nil], program.search("#{'ab' * 15}d".b, 0).first
    assert program.full_compiled?
  end
end
