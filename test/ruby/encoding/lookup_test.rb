# frozen_string_literal: true

require_relative '../test_helper'

class EncodingLookupTest < Minitest::Test
  UTF_8 = Naraku::Encoding::UTF_8
  SHIFT_JIS = Naraku::Encoding::SHIFT_JIS
  ALPHA = Naraku::Encoding.prop_name_lookup('Alpha').char_prop

  def test_prop_name_lookup_finds_both_kinds
    lu = Naraku::Encoding.prop_name_lookup('Lu')
    assert_equal Naraku::Encoding::PropName.new(kind: :char, char_prop: Naraku::C.prop_name_lookup('Lu')[:char_prop], string_prop: nil), lu
    emoji = Naraku::Encoding.prop_name_lookup('RGI_Emoji')
    assert_pattern { emoji => Naraku::Encoding::PropName[kind: :string, char_prop: nil, string_prop: Integer] }
    assert_equal emoji, Naraku::Encoding.prop_name_lookup('rgi emoji')
  end

  def test_prop_name_lookup_unknown
    error = assert_raises(Naraku::Error) { Naraku::Encoding.prop_name_lookup('Foo') }
    assert_equal 'invalid character property name', error.message
  end

  def test_prop_name_lookup_by_charset
    lu = Naraku::Encoding.prop_name_lookup('Lu')
    assert_equal lu, UTF_8.prop_name_lookup('Lu')
    assert_equal lu, Naraku::Encoding::UTF_16LE.prop_name_lookup('Lu'.encode('UTF-16LE').b)
    assert_equal lu, SHIFT_JIS.prop_name_lookup('Lu', mode: :consistent)
    error = assert_raises(Naraku::Error) { SHIFT_JIS.prop_name_lookup('Lu') }
    assert_equal Naraku::ErrorCode::UNSUPPORTED_CHAR_PROPERTY, error.code
    assert_equal Naraku::Encoding.prop_name_lookup('Hiragana'), SHIFT_JIS.prop_name_lookup('Hiragana')
    assert_raises(Naraku::Error) { UTF_8.prop_name_lookup("L\u3042") }
  end

  def char_name(kind, codes) = Naraku::Encoding::CharName.new(kind:, codes:)

  def test_char_name_lookup_in_ascii
    assert_equal char_name(:char, [0x3042]), Naraku::Encoding.char_name_lookup('HIRAGANA LETTER A')
    assert_equal char_name(:sequence, [0x31, 0xFE0F, 0x20E3]), Naraku::Encoding.char_name_lookup('KEYCAP DIGIT ONE')
    error = assert_raises(Naraku::Error) { Naraku::Encoding.char_name_lookup('NO SUCH NAME') }
    assert_equal Naraku::ErrorCode::INVALID_CHAR_NAME, error.code
  end

  def test_char_name_lookup
    assert_equal char_name(:char, [0x61]), UTF_8.char_name_lookup('LATIN SMALL LETTER A')
    assert_equal char_name(:char, [0x61]), UTF_8.char_name_lookup('latin small letter a')
    assert_equal char_name(:sequence, [0x31, 0xFE0F, 0x20E3]), UTF_8.char_name_lookup('KEYCAP DIGIT ONE')
  end

  def test_char_name_lookup_unknown
    error = assert_raises(Naraku::Error) { UTF_8.char_name_lookup('NO SUCH NAME') }
    assert_equal 'invalid character name', error.message
  end

  def test_char_name_lookup_by_charset
    assert_equal char_name(:char, [0x82A0]), SHIFT_JIS.char_name_lookup('HIRAGANA LETTER A', mode: :consistent)
    assert_raises(Naraku::Error) { SHIFT_JIS.char_name_lookup('HIRAGANA LETTER A') }
    assert_raises(Naraku::Error) { SHIFT_JIS.char_name_lookup('LATIN SMALL LETTER SHARP S', mode: :consistent) }
    name = 'HIRAGANA LETTER A'.encode('UTF-16BE').b
    assert_equal char_name(:char, [0x3042]), Naraku::Encoding::UTF_16BE.char_name_lookup(name)
  end

  def test_jis_script_names_flag
    assert_predicate SHIFT_JIS.scheme, :compat_jis_script_names?
    assert_predicate Naraku::Encoding::EUC_JP.scheme, :compat_jis_script_names?
    refute_predicate UTF_8.scheme, :compat_jis_script_names?
  end

  def test_case_fold_of_folds
    simple = Naraku::CaseFold.new(kind: :simple)
    turkic = Naraku::CaseFold.new(locale: :turkic)
    assert_equal [0x73, 0x73], UTF_8.fold(0xDF)
    assert_equal [0x73, 0x73], UTF_8.fold(0xDF, case_fold: Naraku::CaseFold::DEFAULT)
    assert_equal [0xDF], UTF_8.fold(0xDF, case_fold: simple)
    assert_equal [0x131], UTF_8.fold(0x49, case_fold: turkic)

    unfold_prefix = Naraku::Encoding::UnfoldPrefix
    assert_includes UTF_8.unfold_prefixes([0x73, 0x73]), unfold_prefix.new(folded_len: 2, code: 0xDF)
    refute_includes UTF_8.unfold_prefixes([0x73, 0x73], case_fold: simple), unfold_prefix.new(folded_len: 2, code: 0xDF)
    assert_equal [0xDF, 0x1E9E], UTF_8.unfold([0x73, 0x73]).first(2)
    assert_empty UTF_8.unfold([0x73, 0x73], case_fold: simple)

    fold_class = Naraku::Encoding::FoldClass
    ascii = Naraku::Encoding::US_ASCII
    assert_equal fold_class.new(folded: [0x61], codes: [0x41]), ascii.fold_classes.first
    assert_equal ascii.fold_classes, ascii.fold_classes(case_fold: simple)
    assert_includes UTF_8.fold_classes.map(&:folded), [0x73, 0x73]
    refute_includes UTF_8.fold_classes(case_fold: simple).map(&:folded), [0x73, 0x73]

    assert_raises(ArgumentError) { UTF_8.fold(0xDF, simple) }
    assert_raises(ArgumentError) { UTF_8.unfold([0x73], simple) }
    assert_raises(ArgumentError) { UTF_8.unfold_prefixes([0x73], simple) }
    assert_raises(ArgumentError) { UTF_8.fold_classes(simple) }
  end

  def test_starts_constant
    assert UTF_8.starts_constant?(0x41)
    refute UTF_8.starts_constant?(0x61)
    # CYRILLIC CAPITAL LETTER TJE was added in Unicode 16.0.
    assert UTF_8.starts_constant?(0x1C89)
    assert SHIFT_JIS.starts_constant?(0x8260)
    assert SHIFT_JIS.starts_constant?(0x8260, mode: :consistent)
  end

  def test_prop_ranges
    hiragana = Naraku::Encoding.prop_name_lookup('Hiragana').char_prop
    assert_equal [0x41..0x5A, 0x61..0x7A], Naraku::Encoding::US_ASCII.prop_ranges(ALPHA)
    assert_equal 0x3041..0x3096, UTF_8.prop_ranges(hiragana).first
    ranges = SHIFT_JIS.prop_ranges(hiragana, mode: :consistent)
    assert_equal 0x8154..0x8155, ranges.first
    [UTF_8.prop_ranges(hiragana), ranges].each do |result|
      assert_predicate result, :frozen?
      assert(result.all? { it.frozen? && !it.exclude_end? })
    end
  end

  def test_string_prop_kind
    string_prop = Naraku::Encoding.prop_name_lookup('RGI_Emoji').string_prop
    assert_equal :static, UTF_8.string_prop_kind(string_prop)
    assert_equal :derived, Naraku::Encoding::UTF8_KDDI.string_prop_kind(string_prop, mode: :consistent)
    assert_equal :unsupported, SHIFT_JIS.string_prop_kind(string_prop)
    assert_equal :static, SHIFT_JIS.string_prop_kind(string_prop, mode: :consistent)
    assert_equal :unsupported, UTF_8.string_prop_kind(Naraku::Encoding.prop_name_lookup('Lu').char_prop)
  end

  def test_string_prop_strings
    string_prop = Naraku::Encoding.prop_name_lookup('RGI_Emoji').string_prop
    strings = UTF_8.string_prop_strings(string_prop)
    assert_includes strings, [0x1F1EF, 0x1F1F5]
    assert(strings.all? { !it.empty? })
    assert_equal strings.uniq.size, strings.size
  end

  def test_string_prop_strings_built
    string_prop = Naraku::Encoding.prop_name_lookup('RGI_Emoji_ZWJ_Sequence').string_prop
    kddi = Naraku::Encoding::UTF8_KDDI
    strings = kddi.string_prop_strings(string_prop, mode: :consistent)
    assert_equal 5206, strings.size
    assert_includes strings, [0xE4FA, 0x200D, 0xE4D1]
    assert_equal strings.sort, strings
    assert_equal UTF_8.string_prop_strings(string_prop), kddi.string_prop_strings(string_prop)
  end

  def test_cache
    cache = Naraku::C.encoding_cache_new
    string_prop = Naraku::Encoding.prop_name_lookup('RGI_Emoji_ZWJ_Sequence').string_prop
    kddi = Naraku::Encoding::UTF8_KDDI
    hiragana = Naraku::Encoding.prop_name_lookup('Hiragana').char_prop
    assert_equal kddi.string_prop_strings(string_prop, mode: :consistent),
                 kddi.string_prop_strings(string_prop, mode: :consistent, cache:)
    assert_equal SHIFT_JIS.prop_ranges(hiragana, mode: :consistent), SHIFT_JIS.prop_ranges(hiragana, mode: :consistent, cache:)
    assert_equal UTF_8.fold_classes, UTF_8.fold_classes(cache:)
    Naraku::C.encoding_cache_free(cache)
    assert_raises(ArgumentError) { UTF_8.fold_classes(cache:) }
    assert_equal kddi.string_prop_strings(string_prop, mode: :consistent),
                 kddi.string_prop_strings(string_prop, mode: :consistent, cache: nil)
    assert_equal SHIFT_JIS.prop_ranges(hiragana, mode: :consistent), SHIFT_JIS.prop_ranges(hiragana, mode: :consistent, cache: nil)
    assert_equal SHIFT_JIS.fold_classes(mode: :consistent), SHIFT_JIS.fold_classes(mode: :consistent, cache: nil)
  end

  def test_grapheme_boundaries
    assert_equal [0], UTF_8.grapheme_boundaries(''.b)
    assert_equal [0, 6, 7], UTF_8.grapheme_boundaries("か\u{309A}a".b)
    assert_equal [0, 8, 16], UTF_8.grapheme_boundaries("\u{1F1EF}\u{1F1F5}\u{1F1EF}\u{1F1F5}".b)
    assert_equal [0, 2, 3], UTF_8.grapheme_boundaries("\r\na".b)
  end

  def test_grapheme_count
    assert_equal 0, UTF_8.grapheme_count(''.b)
    assert_equal 2, UTF_8.grapheme_count("か\u{309A}a".b)
    assert_equal 2, SHIFT_JIS.grapheme_count("\xB6\xDE".b)
    assert_equal 1, SHIFT_JIS.grapheme_count("\xB6\xDE".b, mode: :consistent)
  end

  def test_grapheme_boundary_questions
    text = "か\u{309A}a".b
    assert_equal([true, false, false, true, true], [0, 3, 5, 6, 7].map { UTF_8.grapheme_boundary?(text, it) })
    assert_equal([6, 6, 7, 7, 7], [0, 3, 6, 7, 8].map { UTF_8.grapheme_next_boundary(text, it) })
    assert_equal([0, 0, 0, 6], [0, 3, 6, 7].map { UTF_8.grapheme_prev_boundary(text, it) })
    assert SHIFT_JIS.grapheme_boundary?("\xB6\xDE".b, 1)
    refute SHIFT_JIS.grapheme_boundary?("\xB6\xDE".b, 1, mode: :consistent)
  end

  def test_grapheme_boundary_questions_out_of_text
    text = "か\u{309A}a".b
    assert_raises(ArgumentError) { UTF_8.grapheme_boundary?(text, 8) }
    assert_raises(ArgumentError) { UTF_8.grapheme_boundary?(text, -1) }
    assert_raises(ArgumentError) { UTF_8.grapheme_prev_boundary(text, 8) }
  end

  MODE_CALLS = {
    prop_kind: [ALPHA], has?: [0x61, ALPHA], starts_constant?: [0x41], prop_ranges: [ALPHA],
    prop_name_lookup: ['Alpha'], char_name_lookup: ['DIGIT ZERO'], string_prop_kind: [0], string_prop_strings: [0], grapheme_boundaries: ['a'],
    grapheme_count: ['a'], grapheme_boundary?: ['a', 0], grapheme_next_boundary: ['a', 0], grapheme_prev_boundary: ['a', 0],
    fold: [0x41], unfold: [[0x61]], unfold_prefixes: [[0x61]], fold_classes: [], case_map: [:upcase, 'a'],
    case_map_code: [:upcase, 0x61], normalize: [:nfc, 'a'], normalized?: [:nfc, 'a'], normalized_span: [:nfc, 'a']
  }.freeze

  def test_unknown_mode
    takes_mode = Naraku::Encoding.public_instance_methods(false).select do |name|
      Naraku::Encoding.instance_method(name).parameters.include?(%i[key mode])
    end
    assert_equal MODE_CALLS.keys.sort, takes_mode.sort
    MODE_CALLS.each do |name, arguments|
      error = assert_raises(ArgumentError, name) { UTF_8.public_send(name, *arguments, mode: :unicode) }
      assert_equal 'invalid mode of the charset: :unicode', error.message, name
      assert_raises(ArgumentError, name) { UTF_8.public_send(name, *arguments, mode: 'compat') }
    end
  end

  def test_has_prism_encoding
    assert UTF_8.has_prism_encoding?
    assert SHIFT_JIS.has_prism_encoding?
    refute Naraku::Encoding::UTF_16LE.has_prism_encoding?
    refute Naraku::Encoding::UTF_32BE.has_prism_encoding?
  end

  def test_prism_encodings_are_the_declared_ones
    header = File.read(File.expand_path('../../../include/naraku/prism_encodings.h', __dir__))
    declared = header.scan(/\bnk_prism_encoding_(\w+);/).flatten
    names = Naraku::Encoding.constants.select do |name|
      encoding = Naraku::Encoding.const_get(name)
      encoding.is_a?(Naraku::Encoding) && encoding.has_prism_encoding?
    end
    assert_equal declared.sort, names.map { it.to_s.downcase }.sort
  end
end
