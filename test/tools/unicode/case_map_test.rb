# frozen_string_literal: true

require 'minitest/autorun'

require_relative '../../../tools/lib/unicode/case_map'
require_relative '../../../tools/lib/unicode/version'

module Unicode
  class CaseMapTest < Minitest::Test
    CASE_MAP_INSTANCE = Unicode::CaseMap.new(Unicode::VERSION)

    def setup
      @mapper = CASE_MAP_INSTANCE
    end

    def test_fold_basic
      assert_equal 'abc', @mapper.fold('ABC')
      assert_equal 'abc', @mapper.fold('abc')
    end

    def test_fold_full_vs_simple
      assert_equal 'ss', @mapper.fold("\u00DF", mode: :full)
      assert_equal "\u00DF", @mapper.fold("\u00DF", mode: :simple)
    end

    def test_fold_turkic
      assert_equal 'i', @mapper.fold('I')

      assert_equal "\u0131", @mapper.fold('I', language: :turkic)
      assert_equal 'i', @mapper.fold("\u0130", language: :turkic)
    end

    def test_fold_invalid_args
      assert_raises(ArgumentError) { @mapper.fold('A', mode: :invalid) }
      assert_raises(ArgumentError) { @mapper.fold('A', language: :lithuanian) }
    end

    def test_fold_array_input
      assert_equal [0x0061, 0x0062], @mapper.fold([0x0041, 0x0042])
    end

    def test_case_map_basic
      assert_equal 'abc', @mapper.case_map(:lower, 'ABC')
      assert_equal 'ABC', @mapper.case_map(:upper, 'abc')
      assert_equal 'Abc', @mapper.case_map(:title, 'aBC')
    end

    def test_case_map_swap
      assert_equal 'aBc', @mapper.case_map(:swap, 'AbC')

      assert_equal 'dZ', @mapper.case_map(:swap, "\u01F2")
      assert_equal "d\u017D", @mapper.case_map(:swap, "\u01C5")
    end

    def test_case_map_invalid_args
      assert_raises(ArgumentError) { @mapper.case_map(:invalid, 'A') }
      assert_raises(ArgumentError) { @mapper.case_map(:lower, 'A', language: :invalid) }
    end

    def test_case_map_final_sigma
      input = "\u039F\u03A3\u039F\u03A3"
      expected = "\u03BF\u03C3\u03BF\u03C2"
      assert_equal expected, @mapper.case_map(:lower, input, context: true)

      # Final sigma applies even before a Case_Ignorable character.
      input_with_quote = "\u039F\u03A3'"
      expected_with_quote = "\u03BF\u03C2'"
      assert_equal expected_with_quote, @mapper.case_map(:lower, input_with_quote, context: true)
    end

    def test_case_map_turkic_lower
      assert_equal "\u0131", @mapper.case_map(:lower, 'I', language: :turkic)

      assert_equal 'i', @mapper.case_map(:lower, "\u0130", language: :turkic)

      assert_equal 'i', @mapper.case_map(:lower, "I\u0307", language: :turkic)
    end

    def test_case_map_turkic_upper
      assert_equal "\u0130", @mapper.case_map(:upper, 'i', language: :turkic)

      assert_equal 'I', @mapper.case_map(:upper, "\u0131", language: :turkic)
    end

    def test_case_map_lithuanian_lower
      assert_equal "i\u0307\u0301", @mapper.case_map(:lower, "I\u0301", language: :lithuanian)

      assert_equal "i\u0307\u0300", @mapper.case_map(:lower, "\u00CC", language: :lithuanian)
    end

    def test_case_map_lithuanian_upper
      # Uppercasing for Lithuanian removes U+0307.
      assert_equal "I\u0301", @mapper.case_map(:upper, "i\u0307\u0301", language: :lithuanian)
    end

    def test_language_rule_codes
      ucd = File.expand_path("../../../data/unicode/#{Unicode::VERSION}/ucd", __dir__)
      codes = []
      File.foreach(File.join(ucd, 'SpecialCasing.txt')) do |line|
        fields = line.sub(/#.*/, '').split(';').map(&:strip)
        codes << fields[0].to_i(16) if fields.size > 4 && fields[4].split.intersect?(%w[lt tr az])
      end
      File.foreach(File.join(ucd, 'CaseFolding.txt')) do |line|
        fields = line.sub(/#.*/, '').split(';').map(&:strip)
        codes << fields[0].to_i(16) if fields[1] == 'T'
      end
      assert_equal codes.uniq.sort, CaseMap::LANGUAGE_RULE_CODES.sort
    end
  end
end
