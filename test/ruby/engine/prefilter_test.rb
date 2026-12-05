# frozen_string_literal: true

require_relative '../test_helper'

# The prefilters of the programs (`Naraku::Compiler::Prefilter`): a search
# with them finds the matches that it finds without them (without the
# optimizations), from each byte of the string, also where the bytes that
# they look for are in the middle of a character or in an invalid one.
class EnginePrefilterTest < Minitest::Test
  UTF_8 = Naraku::Encoding::UTF_8

  # The patterns and the kinds of their prefilters in UTF-8.
  KINDS = {
    'needle' => :literal,
    '\bneedle\b' => :literal,
    '^needle$' => :literal,
    '(?<=foo)bar' => :literal,
    'need(?!le )le' => :literal,
    'foo\Kbar' => :literal,
    '(?:ab)+c' => :literal,
    '[ぁ-ん]+' => :literal,
    'apple|banana|cherry' => :bytes,
    '(?:a|.)b' => :bytes,
    '\Aab' => :begin_string,
    '(?=a)\Gab' => :begin_matching,
    '(?i)needle' => :sets,
    '[Nn]eedle' => :sets,
    'a[bc]d' => :sets,
    'need[lL]e' => :literal,
    '(?i)fork' => :sets,
    '(?i)straße' => :bytes,
  }.freeze

  # The encodings, the patterns and the strings (bytes).
  CASES = [
    [UTF_8, 'needle', ["\x80needle", "\xE3\x81needle", 'neeneedle needle', 'needl', '']],
    [UTF_8, '\bneedle\b', ['needles needle', 'aneedle needle']],
    [UTF_8, '^needle$', ["a needle\nneedle\n", 'needle']],
    [UTF_8, '(?<=foo)bar', ['bar foobar', "foo\x80bar"]],
    [UTF_8, 'need(?!le )le', ['needle needle', 'needle ']],
    [UTF_8, 'foo\Kbar', ['foo foobar']],
    [UTF_8, '(?:ab)+c', %w[abab ababc aabc]],
    [UTF_8, 'あい', ["\xE3あい", 'ああい', "\x81\x82あい"]],
    [UTF_8, '[ぁ-ん]+', ['aあ', "\xE3\x81", "\xE3\x81\x82", "a\xE3"]],
    [UTF_8, 'apple|banana|cherry', ['a banana', 'cherr cherry', 'appl']],
    [UTF_8, '(?:a|.)b', ["\xE3\x81b", 'あb', "\x80b", "\nb"]],
    [UTF_8, '\Aab', %w[ab aab]],
    [UTF_8, '(?=a)\Gab', %w[ab aab]],
    # Under `i`, the characters whose case foldings begin the case folding
    # of the string: `ſ` (to `s`), `ﬆ` (to `st`), `ß` and `ẞ` (to `ss`).
    [UTF_8, '(?i)needle', ['a NeEdLe', 'needl NEEDLE']],
    [UTF_8, '(?i)straße', ['STRASSE', 'ﬆrasse', 'ſtraße', 'a STRAẞE']],
    [UTF_8, '(?i)ss', %w[ß ẞ ſs aSſ]],
    # `K` (U+212A) folds to `k`, in three bytes.
    [UTF_8, '(?i)fork', ['FORK', "for\u212A", 'a forK']],
    [UTF_8, '[Nn]eedle', ['a Needle', 'nNeedle']],
    [UTF_8, 'a[bc]d', ['abd acd', 'aad']],
    [UTF_8, 'need[lL]e', %w[needLe needle]],
    # An invalid byte sequence is read as the code 0.
    [UTF_8, '[\0]a', ["\x80a", "\0a", 'a']],
    [Naraku::Encoding::SHIFT_JIS, '(?i)ab', ["\x82\x61b", "\x82AB", 'xAb']],
    # In Shift_JIS, the second byte of a character may be a letter or `\`.
    [Naraku::Encoding::SHIFT_JIS, 'a', ["\x82\x61", "\x82\x61a", "\x82"]],
    [Naraku::Encoding::SHIFT_JIS, 'ab', ["\x82ab", "\x82\x61b ab"]],
    [Naraku::Encoding::SHIFT_JIS, '\\\\', ["\x83\x5C", "\x83\x5C\\"]],
    # In EUC-JP, the second byte of a character may also begin one.
    [Naraku::Encoding::EUC_JP, "\xA2\xA3", ["\xA5\xA2\xA3\xC2", "\xA5\xA2\xA2\xA3"]],
    # In UTF-16, any byte may be in the middle of a code unit.
    [Naraku::Encoding::UTF_16LE, "b\x00", ["\x3D\xD8\x00\xDEb\x00", "b\x01b\x00", "\x00b\x00"]],
  ].freeze

  def test_kinds
    KINDS.each do |pattern, kind|
      assert_equal kind, prefilter_kind(pattern, UTF_8), "the prefilter of /#{pattern}/"
    end
    assert_equal :none, prefilter_kind('needle', UTF_8, optimize: false)
  end

  def test_searches
    CASES.each do |enc, pattern, strings|
      regexps = [true, false].map { Naraku::Regexp.new(pattern.b, enc, optimize: it) }
      strings.each do |string|
        bytes = string.b
        (0..bytes.bytesize).each do |start|
          expected, actual = regexps.map { it.search(bytes, enc, start)&.to_a }
          assert_equal [expected], [actual], "/#{pattern}/ =~ #{bytes.inspect} at #{start} (#{enc.name})"
        end
        expected, actual = regexps.map { it.matches(bytes, enc).map(&:to_a) }
        assert_equal expected, actual, "the matches of /#{pattern}/ in #{bytes.inspect} (#{enc.name})"
      end
    end
  end

  private

  def prefilter_kind(pattern, enc, optimize: true)
    parser = Naraku::Parser.new(enc, pattern.b)
    tree = parser.parse
    compiler = Naraku::Compiler.new(parser, enc, optimize:)
    kind, = Naraku::Compiler::Lowering.new(compiler.build(tree), optimize:).lower(enc).last
    name = Naraku::Program.constants.find { it.start_with?('PREFILTER_') && Naraku::Program.const_get(it) == kind }
    name.to_s.delete_prefix('PREFILTER_').downcase.to_sym
  end
end
