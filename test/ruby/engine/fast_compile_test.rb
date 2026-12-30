# frozen_string_literal: true

require_relative '../test_helper'

module EngineFastCompileTest
  include NarakuImplementations

  ENC = Naraku::Encoding::UTF_8

  PATTERNS = ['(a|b)*c', '\A(?:a|ab)*c', 'foo|bar|baz', '(?<=a|bc)d', '(a)\1', '(?=a|b)\w+', '\d{4}-\d\d'].freeze

  # Those that the lowering without the IR does not take.
  FULL_COMPILE_PATTERNS = ['(?~abc)', '(a)?(?(1)b|c)', '(?<=(?=a)b)c', '(?<g>(?=a)b){0}(?<=\g<g>)c'].freeze

  def test_parts_left_out
    PATTERNS.each do |source|
      args = lower_tree(source.b, Naraku.parse(source.b, ENC), ENC, fast_compile: true)
      assert_equal [[], [], false, false, nil], args[11], source
      assert_nil args[13], source
    end
  end

  def test_full_compile_without_the_optimization_or_the_lowering_without_the_ir
    [*PATTERNS.product([false]), *FULL_COMPILE_PATTERNS.product([true, false])].each do |source, optimize|
      result = Naraku.parse(source.b, ENC)
      message = [source, optimize].inspect
      full = lower_tree(source.b, result, ENC, optimize:)
      assert_equal full, lower_tree(source.b, result, ENC, optimize:, fast_compile: true), message
      refute compile_tree(source.b, result, ENC, optimize:, fast_compile: true).fast_compile?, message
    end
  end

  # The kind and the flags of the prefilter.
  FIRST_BYTES_PREFILTERS = {
    'abc' => [Naraku::Compiler::Runtime::PREFILTER_LITERAL, 0],
    'foo|bar|baz' => [Naraku::Compiler::Runtime::PREFILTER_NONE, Naraku::Compiler::Runtime::PREFILTER_HEAD],
    '\d{4}-\d\d' => [Naraku::Compiler::Runtime::PREFILTER_NONE, Naraku::Compiler::Runtime::PREFILTER_HEAD],
    'a*' => [Naraku::Compiler::Runtime::PREFILTER_NONE, 0],
  }.freeze

  def test_first_bytes_and_their_prefilter
    FIRST_BYTES_PREFILTERS.each do |source, expected|
      args = lower_tree(source.b, Naraku.parse(source.b, ENC), ENC, fast_compile: true)
      assert_equal [[], [], false, false, nil], args[11], source
      assert_equal expected, args[12].values_at(0, 6), source
      assert_nil args[13], source
    end
  end

  # The offsets of the rarest byte and of the next rarest one, and the length.
  STRING_PREFILTERS = [
    ['abc', ENC, [1, 2, 3]],
    ['é', ENC, [1, 0, 2]],
    ['テキスト', ENC, [1, 2, 12]],
    ['(?i)123', ENC, [0, 1, 3]],
    ['テキスト'.encode(Encoding::Shift_JIS), Naraku::Encoding::SHIFT_JIS, [3, 5, 8]],
    ['テキスト'.encode(Encoding::EUC_JP), Naraku::Encoding::EUC_JP, [0, 1, 8]],
    ['abc'.encode(Encoding::UTF_16LE), Naraku::Encoding::UTF_16LE, [1, 3, 6]],
  ].freeze

  # Indices of the kind, the offsets, the length and the reach in the prefilter.
  PREFILTER_FIELDS = [0, 2, 3, 8, 10].freeze

  def test_strings_by_the_prefilter_of_the_full_compile
    STRING_PREFILTERS.each do |source, enc, (offset, offset2, len)|
      source = source.b
      result = Naraku.parse(source, enc)
      full = lower_tree(source, result, enc)[12]
      assert_equal [Naraku::Compiler::Runtime::PREFILTER_LITERAL, offset, offset2, len, len], full.values_at(*PREFILTER_FIELDS), source
      assert_equal full, lower_tree(source, result, enc, fast_compile: true)[12], source
      assert_predicate compile_tree(source, result, enc, fast_compile: true), :stateless?, source
    end
  end

  def test_settings_that_need_the_full_compile
    source = '(a|b)*c'
    [{ no_backtrack: true }, { must_be_memoizable: true }].each do |options|
      program = compile_tree(source.b, Naraku.parse(source.b, ENC), ENC, fast_compile: true, **options)
      refute program.fast_compile?, options.inspect
      assert program.linear_time?, options.inspect
    end
    %w[no_backtrack must_be_memoizable].each do |setting|
      head = "(**#{setting})#{source}"
      program = compile_tree(head.b, Naraku.parse(head.b, ENC), ENC, fast_compile: true)
      refute program.fast_compile?, head
      assert program.linear_time?, head
    end
  end

  # 0 for either option upgrades at the start: the full compile from the start.
  def test_upgrade_options_at_zero
    source = '(a|b)*c'
    %i[upgrade_len upgrade_ticks].each do |name|
      head = "(**#{name}=0)#{source}"
      args = lower_tree(head.b, Naraku.parse(head.b, ENC), ENC, fast_compile: true)
      refute_nil args[13], head
      args = lower_tree(source.b, Naraku.parse(source.b, ENC), ENC, fast_compile: true, match_options: { name => 0 })
      refute_nil args[13], name
      head = "(**#{name}=1)#{source}"
      args = lower_tree(head.b, Naraku.parse(head.b, ENC), ENC, fast_compile: true, match_options: { name => 0 })
      assert_nil args[13], head
    end
  end
end

NarakuImplementations.test_classes(EngineFastCompileTest)

class EngineCompleteTest < Minitest::Test
  ENC = Naraku::Encoding::UTF_8

  def test_complete_upgrades
    program = Naraku::Regexp.new('a(b|c)+d'.b, ENC, encoding_cache: NARAKU_ENCODING_CACHE).program(ENC)
    assert_predicate program, :fast_compile?
    refute_predicate program, :stateless?
    size = program.size
    assert program.complete
    assert_predicate program, :upgraded?
    assert_predicate program, :stateless?
    assert_operator program.size, :>, size
    size = program.size
    assert_equal [[2, 6, 4, 5], 2], program.search('xxabcd'.b, 0)
    assert program.search_exists?('xxacbd'.b, 0)
    assert_equal size, program.size
  end
end

class EngineFastCompilePlacesTest < Minitest::Test
  ENC = Naraku::Encoding::UTF_8

  PLACES = {
    'abc' => 0,
    'a*' => 1,
    'a{1000}' => 0,
    'a{2,5}b' => 1,
    '(?:ab|cd)*e' => 1,
    'foo|bar|baz' => 0,
    '(?:ab|cd)(?:ef|gh)i' => 2,
    '(a|b)*c\1' => 1,
  }.freeze

  def test_places_laid_out
    PLACES.each do |source, expected|
      result = Naraku.parse(source.b, ENC)
      nodes = Naraku::Internal::Compiler.parse_result_flat_nodes(result.c_result)
      exprs = Naraku::Internal::Compiler.parse_result_flat_class_exprs(result.c_result)
      pipeline = Naraku::Compiler::Pipeline
      pipeline.check(nodes, exprs, ENC.c_encoding, NARAKU_ENCODING_CACHE, false)
      settings = settings(source, result)
      assert pipeline.tree_lowering?(nodes, settings), source
      lowering = pipeline.lower_tree(nodes, exprs, ENC.c_encoding, NARAKU_ENCODING_CACHE, result.num_capture_groups, settings)
      assert_equal expected, lowering.num_places, source
    end
  end

  private

  def settings(source, result)
    Naraku::Compiler::Pipeline::Settings.new(
      optimize: true, fast_compile: true, max_nfa_size: result.limits.max_nfa_size,
      max_linear_memo_keys_per_char: Naraku::Compiler::Lowering::DEFAULT_MAX_LINEAR_MEMO_KEYS_PER_CHAR,
      no_backtrack: false, must_be_memoizable: false, pattern_length: source.bytesize
    )
  end
end

# The programs of the C API, fast compiles unless the settings need the full compile.
class EngineUpgradeTest < Minitest::Test
  ENC = Naraku::Encoding::UTF_8
  UPGRADE_LEN = 4096

  # Exponential without the memo table, before the alternative that matches.
  BLOWING_UP = '\A(?:(a|ab|b)*c|(?:ab)*d)'

  def new_regexp(source, **) = Naraku::Regexp.new(source.b, ENC, **)

  def search(regexp, string, direction: :forward) = regexp.search(string, ENC, direction == :forward ? 0 : string.bytesize, direction:)&.to_a

  def test_short_strings_by_the_fast_compile
    regexp = new_regexp('(a|b)*c')
    assert regexp.program.fast_compile?
    assert_equal [[0, 5], [3, 4]], search(regexp, 'ababc')
    assert_nil search(regexp, 'xyz')
    assert_equal [[2, 3], nil], search(regexp, 'xbcx', direction: :backward)
    refute regexp.program.upgraded?
  end

  def test_repeated_optional_child
    regexp = new_regexp('(?:a?)*b')
    assert_equal [[1, 4]], search(regexp, 'xaab')
    assert_equal [[0, 1]], search(regexp, 'b')
    assert_nil search(regexp, 'aaa')
  end

  def test_settings_of_the_full_compile
    ['(**no_backtrack)(a|b)*c', '(**must_be_memoizable)(a|b)*c'].each do |source|
      refute new_regexp(source).program.fast_compile?, source
    end
    [{ no_backtrack: true }, { must_be_memoizable: true }].each do |options|
      refute new_regexp('(a|b)*c', **options).program.fast_compile?, options.inspect
    end
  end

  def test_upgrade_by_the_visits_past_the_memo_places
    regexp = new_regexp(BLOWING_UP, match_options: { upgrade_ticks: 1 << 40 })
    assert_nil search(regexp, 'ab' * 15)
    assert regexp.program.upgraded?
    regexp = new_regexp('(a|b)*c', match_options: { upgrade_ticks: 1 << 40 })
    assert_nil search(regexp, 'abab')
    assert regexp.program.upgraded?
    %i[forward backward].each do |direction|
      regexp = new_regexp(BLOWING_UP)
      assert_equal [[0, 31], nil], search(regexp, "#{'ab' * 15}d", direction:), direction
      assert regexp.program.upgraded?, direction
    end
  end

  def test_no_upgrade_at_the_upgrade_len
    regexp = new_regexp('a+b')
    assert_equal [[UPGRADE_LEN - 2, UPGRADE_LEN]], search(regexp, "#{'x' * (UPGRADE_LEN - 2)}ab")
    refute regexp.program.upgraded?
  end

  def test_upgrade_on_long_strings
    regexp = new_regexp('a+b')
    assert_equal [[UPGRADE_LEN - 1, UPGRADE_LEN + 1]], search(regexp, "#{'x' * (UPGRADE_LEN - 1)}ab")
    assert regexp.program.upgraded?
    regexp = new_regexp(BLOWING_UP)
    assert_nil search(regexp, 'ab' * ((UPGRADE_LEN / 2) + 1))
    assert regexp.program.upgraded?
  end

  def test_upgrade_by_engines_and_memo_modes
    [%i[engine= pike], %i[engine= dfa], %i[memo_mode= always]].each do |setter, value|
      regexp = new_regexp('(a|b)*c')
      regexp.public_send(setter, value)
      assert_equal [[0, 3], [1, 2]], search(regexp, 'abc'), value
      assert regexp.program.upgraded?, value
    end
  end

  # The matching that upgrades has the memo table from its start, as with the
  # memo mode always, and a later one counts the visits before it.
  def test_memo_from_the_start_after_the_upgrade
    regexp = new_regexp(BLOWING_UP)
    string = "#{'ab' * 15}d"
    search(regexp, string)
    assert regexp.program.upgraded?
    assert_equal 92, regexp.program.memo_visits
    search(regexp, string)
    assert_equal 100, regexp.program.memo_visits
  end

  def test_linear_time_of_the_full_compile
    assert new_regexp('(a|b)*c').linear_time?
    refute new_regexp('(a|b)*c\1').linear_time?
  end

  def test_upgrade_after_the_pattern_is_freed
    regexp = new_regexp(BLOWING_UP)
    program = regexp.program
    Naraku::C.pattern_free(regexp.instance_variable_get(:@c_pattern))
    assert_equal [0, 31, nil, nil], program.search("#{'ab' * 15}d".b, 0).first
    assert program.upgraded?
  end

  def test_upgraded_after_the_release_of_the_fast_compile
    regexp = new_regexp(BLOWING_UP)
    assert_nil search(regexp, 'ab' * 15)
    Naraku::C.program_release_fast_compile(regexp.program.instance_variable_get(:@program))
    assert regexp.program.fast_compile?
    assert regexp.program.upgraded?
    assert_equal [[0, 31], nil], search(regexp, "#{'ab' * 15}d")
  end

  def test_upgrade_len
    regexp = new_regexp('a+b', match_options: { upgrade_len: 5 })
    assert_equal [[3, 5]], search(regexp, 'xxxab')
    refute regexp.program.upgraded?
    assert_equal [[4, 6]], search(regexp, 'xxxxab')
    assert regexp.program.upgraded?
    regexp = new_regexp('a+b')
    regexp.program.match_options = { upgrade_len: 2 }
    assert_equal [[0, 2]], search(regexp, 'ab')
    refute regexp.program.upgraded?
    assert_equal [[1, 3]], search(regexp, 'xab')
    assert regexp.program.upgraded?
  end

  # The first search of `a+b` takes some ticks.
  def test_upgrade_ticks
    regexp = new_regexp('a+b', match_options: { upgrade_ticks: 1 })
    assert_nil search(regexp, 'xxxxaa')
    refute regexp.program.upgraded?
    assert_nil search(regexp, 'xxxxaa')
    assert regexp.program.upgraded?
    regexp = new_regexp('a+b')
    2.times { assert_nil search(regexp, 'xxxxaa') }
    refute regexp.program.upgraded?
    regexp.program.match_options = { upgrade_ticks: 1 }
    assert_nil search(regexp, 'xxxxaa')
    assert regexp.program.upgraded?
  end

  def test_upgrade_options_at_zero
    %i[upgrade_len upgrade_ticks].each do |name|
      [new_regexp("(**#{name}=0)a+b"), new_regexp('a+b', match_options: { name => 0 })].each do |regexp|
        refute regexp.program.fast_compile?, name
        assert_equal [[0, 2]], search(regexp, 'ab'), name
        refute regexp.program.upgraded?, name
      end
      regexp = new_regexp("(**#{name}=1)a+b", match_options: { name => 0 })
      assert regexp.program.fast_compile?, name
      assert_equal({ upgrade_len: 4096, upgrade_ticks: 10_000, name => 1 }, regexp.program.match_options.slice(:upgrade_len, :upgrade_ticks))
      regexp = new_regexp('a+b')
      regexp.program.match_options = { name => 0 }
      assert_equal [[0, 2]], search(regexp, 'ab'), name
      assert regexp.program.upgraded?, name
    end
  end

  def test_invalid_upgrade_options
    [-1, 1.0, '1', nil].each do |value|
      assert_raises(ArgumentError) { new_regexp('abc', match_options: { upgrade_len: value }) }
      assert_raises(ArgumentError) { new_regexp('abc').program.match_options = { upgrade_ticks: value } }
    end
  end
end
