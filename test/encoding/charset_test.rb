# frozen_string_literal: true

require_relative '../test_helper'

# Compares the compat charsets (D-7) with the reference Ruby in the same
# process: which `\p{...}` names are accepted, which characters they match,
# the POSIX brackets, and the case folding of `/i`.
#
# The intended differences are listed in INTENDED_DIFFS, with the ids of
# `docs/ja/design/encoding-design/behavior-changes.md`. They are differences
# from REFERENCE_RUBY_VERSION (tools/reference_ruby.rb).
class CharsetTest < Minitest::Test
  ENCODINGS = {
    Naraku::Encoding::ASCII_8BIT => Encoding::BINARY,
    Naraku::Encoding::US_ASCII => Encoding::US_ASCII,
    Naraku::Encoding::UTF_8 => Encoding::UTF_8,
    Naraku::Encoding::ISO_8859_1 => Encoding::ISO_8859_1,
    Naraku::Encoding::SHIFT_JIS => Encoding::Shift_JIS,
  }.freeze

  # Property names to compare: the POSIX ones, the JIS ones (Shift_JIS), and
  # some Unicode ones (UTF-8). Every name is checked on every encoding, also
  # whether `\p{...}` accepts it.
  PROP_NAMES = %w[
    Alnum Alpha Blank Cntrl Digit Graph Lower Print Punct Space Upper XDigit Word ASCII
    Hiragana Katakana Han Latin Greek Cyrillic
    Any Assigned XPosixPunct Newline
    L Lu Ll Lt M Nd P S Z Cn Co
    Emoji Hira Hani Common Inherited White_Space Alphabetic
  ].freeze

  # The POSIX brackets and the properties they use.
  POSIX_BRACKETS = {
    'alnum' => 'Alnum', 'alpha' => 'Alpha', 'blank' => 'Blank', 'cntrl' => 'Cntrl', 'digit' => 'Digit',
    'graph' => 'Graph', 'lower' => 'Lower', 'print' => 'Print', 'punct' => 'XPosixPunct', 'space' => 'Space',
    'upper' => 'Upper', 'xdigit' => 'XDigit', 'word' => 'Word', 'ascii' => 'ASCII'
  }.freeze

  # Intended differences from the reference Ruby: [encoding name, property name] => codes
  # that Naraku has but the reference Ruby does not match.
  INTENDED_DIFFS = {
    # C-6: Shift_JIS's `\p{Katakana}` does not match half-width katakana in
    # Ruby 4.0.10, although Onigmo's table contains them.
    %w[Shift_JIS Katakana] => [*0xA6..0xAF, *0xB1..0xDD].to_set,
  }.freeze

  def self.chr(code, renc)
    code.chr(renc)
  rescue RangeError
    nil
  end

  # The codes of the valid characters to compare.
  def self.codes(enc, renc)
    @codes ||= {}
    @codes[enc.name] ||=
      case enc
      when Naraku::Encoding::UTF_8
        # All of the BMP, and every 7th code point above it.
        [*0x0..0xD7FF, *0xE000..0xFFFF, *(0x10000..0x10FFFF).step(7)]
      when Naraku::Encoding::SHIFT_JIS
        [*0x00..0xFF, *0x8100..0xFFFF].select { chr(it, renc) }
      else
        (0x00..0xFF).select { chr(it, renc) }
      end
  end

  def ruby_regexp(source, renc)
    Regexp.new(source.encode(renc))
  rescue RegexpError, EncodingError
    nil
  end

  def check_set(enc, renc, prop_name, cprop, regexp, mode: :compat)
    intended = INTENDED_DIFFS.fetch([enc.name, prop_name], Set.new)
    mismatches = CharsetTest.codes(enc, renc).reject do |code|
      expected = regexp.match?(code.chr(renc))
      expected = !expected if intended.include?(code)
      enc.has?(code, cprop, mode:) == expected
    end
    assert_empty mismatches.first(20).map { format('%X', it) }, "#{enc.name}: #{prop_name}"
  end

  ENCODINGS.each do |enc, renc|
    name = enc.name.downcase.tr('-', '_')

    # The names are compared per property: Naraku resolves a name to a
    # property independently of the encoding (aliases such as `Hira`, and the
    # `name=value` forms), and the charset decides whether `\\p{...}` may name
    # the property. So a name that the reference Ruby rejects is accepted only
    # when the reference Ruby accepts another name of the same property.
    define_method(:"test_prop_names_#{name}") do
      accepted = PROP_NAMES.select { ruby_regexp("\\A\\p{#{it}}\\z", renc) }
      accepted_cprops = accepted.to_set { Naraku::Encoding.prop_lookup(it) }
      PROP_NAMES.each do |prop_name|
        cprop = begin
          Naraku::Encoding.prop_lookup(prop_name)
        rescue Naraku::Error
          nil
        end
        expected = accepted.include?(prop_name) || accepted_cprops.include?(cprop)
        assert_equal expected, !cprop.nil? && enc.prop_named?(cprop), "#{enc.name}: \\p{#{prop_name}}"
      end
    end

    define_method(:"test_props_#{name}") do
      PROP_NAMES.each do |prop_name|
        regexp = ruby_regexp("\\A\\p{#{prop_name}}\\z", renc)
        next unless regexp

        cprop = Naraku::Encoding.prop_lookup(prop_name)
        assert_equal :static, enc.prop_kind(cprop)
        check_set(enc, renc, prop_name, cprop, regexp)
      end
    end

    define_method(:"test_posix_brackets_#{name}") do
      POSIX_BRACKETS.each do |bracket, prop_name|
        regexp = ruby_regexp("\\A[[:#{bracket}:]]\\z", renc)
        cprop = Naraku::Encoding.prop_lookup(prop_name)
        assert_equal :static, enc.prop_kind(cprop), "#{enc.name}: [[:#{bracket}:]]"
        check_set(enc, renc, prop_name, cprop, regexp)
      end
    end

    define_method(:"test_prop_ranges_#{name}") do
      PROP_NAMES.each do |prop_name|
        cprop = Naraku::Encoding.prop_lookup(prop_name)
        next unless enc.prop_kind(cprop) == :static

        ranges = enc.prop_ranges(cprop)
        ranges.each_cons(2) { |a, b| assert_operator a.end + 1, :<, b.begin, "#{enc.name}: #{prop_name}" }
        CharsetTest.codes(enc, renc).first(3000).each do |code|
          assert_equal ranges.any? { it.cover?(code) }, enc.has?(code, cprop), "#{enc.name}: #{prop_name} #{code}"
        end
      end
    end

    define_method(:"test_fold_#{name}") do
      codes =
        if enc == Naraku::Encoding::UTF_8
          # The codes with case folding, their foldings, and ASCII.
          entries = []
          enc.each_fold { |code, folded| entries << code << folded[0] if folded.size == 1 }
          (entries + [*0x00..0x7F]).uniq.sort
        else
          CharsetTest.codes(enc, renc)
        end
      check_fold_classes(enc, renc, codes)
    end
  end

  # Checks that "Naraku folds two codes to the same code" is the same as
  # "Ruby's /c/i matches d", for the given codes.
  def check_fold_classes(enc, renc, codes)
    chars = codes.map { it.chr(renc) }
    # One character per line, so that a pattern cannot match across characters.
    text = chars.join("\n".encode(renc))
    code_at = {}
    pos = 0
    codes.each_with_index do |code, i|
      code_at[pos] = code
      pos += chars[i].bytesize + 1
    end

    folded = codes.to_h { [it, enc.fold(it)] }
    by_folded = codes.group_by { folded[it] }

    codes.each_with_index do |code, i|
      regexp = Regexp.new(Regexp.escape(chars[i]), Regexp::IGNORECASE)
      ruby_partners = []
      text.scan(regexp) { ruby_partners << code_at[Regexp.last_match.byteoffset(0)[0]] }
      ruby_partners = ruby_partners.compact.uniq.sort
      assert_equal ruby_partners, by_folded[folded[code]].sort, "#{enc.name}: /#{format('%X', code)}/i"
    end
  end

  def test_full_fold
    iso = Naraku::Encoding::ISO_8859_1
    assert_equal [0xDF], iso.fold(0xDF)
    assert_equal [0x73, 0x73], iso.fold(0xDF, :full)
    assert_match Regexp.new("\xDF".b.force_encoding(Encoding::ISO_8859_1), Regexp::IGNORECASE), 'ss'.encode(Encoding::ISO_8859_1)
    # `S` folds to a prefix (`s`) of `ss`.
    assert_equal [[1, 0x53], [2, 0xDF]], iso.unfold([0x73, 0x73], :full)
    assert_equal [[1, 0x53]], iso.unfold([0x73], :full)

    utf8 = Naraku::Encoding::UTF_8
    assert_equal [0x73, 0x73], utf8.fold(0xDF, :full)
    assert_match(/ß/i, 'ss')
  end

  def test_unfold_is_reverse_of_fold
    ENCODINGS.each_key do |enc|
      [[], [:full]].each do |options|
        enc.each_fold(*options) do |code, folded|
          assert_includes enc.unfold(folded, *options).map(&:last), code, "#{enc.name}: #{code} #{options}"
          assert_equal folded, enc.fold(code, *options), "#{enc.name}: #{code} #{options}"
        end
      end
    end
  end

  def test_ascii_only_fold
    ENCODINGS.each_key do |enc|
      assert_equal [0x61], enc.fold(0x41, :ascii_only)
      assert_equal [[1, 0x41]], enc.unfold([0x61], :ascii_only)
    end
    assert_equal [0x212A], Naraku::Encoding::UTF_8.fold(0x212A, :ascii_only)
    assert_equal [0x6B], Naraku::Encoding::UTF_8.fold(0x212A)
  end

  def test_consistent_charset
    assert Naraku::Encoding::UTF_8.charset?(:consistent)
    assert Naraku::Encoding::US_ASCII.charset?(:consistent)
    assert Naraku::Encoding::ASCII_8BIT.charset?(:consistent)
    # Not implemented in M1.
    refute Naraku::Encoding::ISO_8859_1.charset?(:consistent)
    refute Naraku::Encoding::SHIFT_JIS.charset?(:consistent)

    lu = Naraku::Encoding.prop_lookup('Lu')
    assert_equal :unsupported, Naraku::Encoding::SHIFT_JIS.prop_kind(lu, mode: :consistent)
    error = assert_raises(Naraku::Error) { Naraku::Encoding::SHIFT_JIS.prop_ranges(lu, mode: :consistent) }
    assert_equal 'charset is not available for this encoding', error.message
  end
end
