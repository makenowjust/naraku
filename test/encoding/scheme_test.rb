# frozen_string_literal: true

require_relative '../test_helper'

# Tests of the scheme API (`include/naraku_scheme.h`).
#
# - Expected values written by hand: valid and invalid sequences of each
#   scheme, the boundaries of characters under the minimal-unit advance (an
#   invalid unit is one character), the maximal invalid subparts
#   (`String#scrub`), the head of the containing sequence (`char_head`), and
#   encoding.
# - Invariants checked exhaustively or randomly: `len` is in 1..n, `next`,
#   `count`, `offset_of` and `scan` agree, `char_head` agrees with the forward
#   scan on valid bytes and with the definition of the head of the containing
#   sequence on broken bytes, and `encode` and `next` are inverse.
# The scheme names (e.g. `:utf_8`) contain numbers.
# rubocop:disable Naming/VariableNumber
class SchemeTest < Minitest::Test
  ASCII_8BIT = Naraku::Encoding::ASCII_8BIT
  US_ASCII = Naraku::Encoding::US_ASCII
  UTF_8 = Naraku::Encoding::UTF_8
  ISO_8859_1 = Naraku::Encoding::ISO_8859_1
  SHIFT_JIS = Naraku::Encoding::SHIFT_JIS
  ENCODINGS = [ASCII_8BIT, US_ASCII, UTF_8, ISO_8859_1, SHIFT_JIS].freeze

  # ==========================================================================
  # Scheme information
  # ==========================================================================

  def test_scheme_info
    # [scheme, min_len, max_len, single_byte_below]
    [
      [:single_byte, 1, 1, 0x100], [:us_ascii, 1, 1, 0x80], [:utf_8, 1, 4, 0x80], [:wtf_8, 1, 4, 0x80],
      [:cesu_8, 1, 6, 0x80], [:utf_16le, 2, 4, 0], [:utf_16be, 2, 4, 0], [:wtf_16le, 2, 4, 0], [:wtf_16be, 2, 4, 0],
      [:utf_32le, 4, 4, 0], [:utf_32be, 4, 4, 0], [:shift_jis, 1, 2, 0x80], [:euc_jp, 1, 3, 0x80], [:euc_kr, 1, 2, 0x80],
      [:euc_tw, 1, 4, 0x80], [:big5, 1, 2, 0x80], [:big5_hkscs, 1, 2, 0x80], [:big5_uao, 1, 2, 0x80], [:gbk, 1, 2, 0x80],
      [:cp949, 1, 2, 0x80], [:gb18030, 1, 4, 0x80], [:emacs_mule, 1, 4, 0x80]
    ].each do |scheme, min_len, max_len, single_byte_below|
      assert_equal [min_len, max_len, single_byte_below], Naraku::Encoding.scheme_info(scheme)[0, 3], scheme
    end
    assert_equal Naraku::Encoding::SCHEME_COUNT, Naraku::Encoding::SCHEMES.size
  end

  def test_scheme_flags
    implemented = %i[single_byte us_ascii utf_8 shift_jis utf_16le utf_16be utf_32le utf_32be wtf_8 cesu_8 wtf_16le
                     wtf_16be euc_jp]
    Naraku::Encoding::SCHEMES.each do |scheme|
      flags = Naraku::Encoding.scheme_info(scheme)[3]
      assert_equal !implemented.include?(scheme), flags.anybits?(Naraku::Encoding::FLAG_UNIMPLEMENTED), scheme
    end

    assert UTF_8.unicode?
    assert UTF_8.self_sync?
    refute SHIFT_JIS.self_sync?
    assert SHIFT_JIS.back_linear?
    assert ASCII_8BIT.fixed_width?
    ENCODINGS.each { assert it.ascii_compatible?, it.name }
  end

  # ==========================================================================
  # Reading one character
  # ==========================================================================

  # [bytes, status, len, code, missing]
  NEXT_CHAR_CASES = {
    ASCII_8BIT => [
      ["\x00", :valid, 1, 0x00, 0], ['A', :valid, 1, 0x41, 0], ["\x80", :valid, 1, 0x80, 0],
      ["\xFF\xFF", :valid, 1, 0xFF, 0]
    ],
    US_ASCII => [
      ["\x7F", :valid, 1, 0x7F, 0], ["\x80", :invalid, 1, 0, 0], ["\xFF", :invalid, 1, 0, 0]
    ],
    ISO_8859_1 => [
      ["\xE9", :valid, 1, 0xE9, 0], ["\xFF", :valid, 1, 0xFF, 0]
    ],
    UTF_8 => [
      ['A', :valid, 1, 0x41, 0],
      ["\xC2\x80", :valid, 2, 0x80, 0], ["\xDF\xBF", :valid, 2, 0x7FF, 0],
      ["\xE0\xA0\x80", :valid, 3, 0x800, 0], ["\xE3\x81\x82", :valid, 3, 0x3042, 0], ["\xEF\xBF\xBF", :valid, 3, 0xFFFF, 0],
      ["\xF0\x90\x80\x80", :valid, 4, 0x10000, 0], ["\xF4\x8F\xBF\xBF", :valid, 4, 0x10FFFF, 0],
      ["\xE3\x81\x82\x41", :valid, 3, 0x3042, 0],
      # Invalid: a lone continuation byte, overlong forms, surrogates, above U+10FFFF, invalid first bytes.
      ["\x80", :invalid, 1, 0, 0], ["\xBF\x80", :invalid, 1, 0, 0],
      ["\xC0\x80", :invalid, 1, 0, 0], ["\xC1\xBF", :invalid, 1, 0, 0], ["\xE0\x80\x80", :invalid, 1, 0, 0],
      ["\xED\xA0\x80", :invalid, 1, 0, 0], ["\xF0\x80\x80\x80", :invalid, 1, 0, 0],
      ["\xF4\x90\x80\x80", :invalid, 1, 0, 0], ["\xF5\x80\x80\x80", :invalid, 1, 0, 0], ["\xFF", :invalid, 1, 0, 0],
      ["\xE3\x41", :invalid, 1, 0, 0], ["\xE3\x81\x41", :invalid, 1, 0, 0],
      # Incomplete: the bytes end in the middle of a character that is valid so far.
      ["\xC2", :incomplete, 1, 0, 1], ["\xE3", :incomplete, 1, 0, 2], ["\xE3\x81", :incomplete, 1, 0, 1],
      ["\xF0", :incomplete, 1, 0, 3], ["\xF0\x90", :incomplete, 1, 0, 2], ["\xF0\x90\x80", :incomplete, 1, 0, 1]
    ],
    SHIFT_JIS => [
      ['A', :valid, 1, 0x41, 0], ['\\', :valid, 1, 0x5C, 0],
      ["\xA1", :valid, 1, 0xA1, 0], ["\xB1", :valid, 1, 0xB1, 0], ["\xDF", :valid, 1, 0xDF, 0],
      ["\x81\x40", :valid, 2, 0x8140, 0], ["\x82\xA0", :valid, 2, 0x82A0, 0], ["\x9F\xFC", :valid, 2, 0x9FFC, 0],
      ["\xE0\x40", :valid, 2, 0xE040, 0], ["\xFC\xFC", :valid, 2, 0xFCFC, 0], ["\x81\x80", :valid, 2, 0x8180, 0],
      # Invalid first bytes, and invalid second bytes (0x00..0x3F, 0x7F, 0xFD..0xFF).
      ["\x80", :invalid, 1, 0, 0], ["\xA0", :invalid, 1, 0, 0], ["\xFD", :invalid, 1, 0, 0], ["\xFF", :invalid, 1, 0, 0],
      ["\x82\x3F", :invalid, 1, 0, 0], ["\x82\x7F", :invalid, 1, 0, 0], ["\x82\xFD", :invalid, 1, 0, 0],
      ["\x82\x20", :invalid, 1, 0, 0],
      ["\x82", :incomplete, 1, 0, 1], ["\xE0", :incomplete, 1, 0, 1]
    ],
  }.freeze

  def test_next_char
    NEXT_CHAR_CASES.each do |enc, cases|
      cases.each do |bytes, status, len, code, missing|
        bytes = bytes.b
        assert_equal [status, len, code, missing], enc.next_char(bytes), "#{enc.name}: #{bytes.unpack1('H*')}"
        assert_equal [code, len], enc.next_valid(bytes), "#{enc.name}: #{bytes.unpack1('H*')}" if status == :valid
      end
    end
  end

  # The maximal invalid subpart: the longest prefix that can still be the
  # start of a valid character (used by `String#scrub`).
  # [bytes, span]
  INVALID_SPAN_CASES = {
    UTF_8 => [
      ['A', 0], ["\xE3\x81\x82", 0],
      ["\x80\x80", 1], ["\xC0\x80", 1], ["\xFF", 1],
      ["\xE3\x41", 1], ["\xE3\x81\x41", 2], ["\xE3\x81", 2], ["\xF0\x90\x80", 3], ["\xF0\x90\x80\x41", 3],
      # 0xED 0xA0 is not a valid prefix (a surrogate), 0xE0 0x80 neither (overlong).
      ["\xED\xA0\x80", 1], ["\xE0\x80\x80", 1], ["\xF4\x90\x80\x80", 1]
    ],
    SHIFT_JIS => [
      ["\x82\xA0", 0], ["\x82\x41", 0], ["\x80", 1], ["\x82\x20", 1], ["\x82", 1], ["\xFD\x40", 1]
    ],
    US_ASCII => [
      ['A', 0], ["\x80\x80", 1]
    ],
    ASCII_8BIT => [
      ["\xFF", 0],
    ],
  }.freeze

  def test_invalid_span
    INVALID_SPAN_CASES.each do |enc, cases|
      cases.each do |bytes, span|
        assert_equal span, enc.invalid_span(bytes.b), "#{enc.name}: #{bytes.b.unpack1('H*')}"
      end
    end
  end

  # ==========================================================================
  # The minimal-unit advance: an invalid unit is one character
  # ==========================================================================

  # [bytes, the offsets of the heads of the characters]
  SEGMENTATION_CASES = {
    UTF_8 => [
      ['', []], ['abc', [0, 1, 2]], ['aあb', [0, 1, 4]],
      ["a\xE3\x81", [0, 1, 2]], ["\xE3\x81\x82\xE3", [0, 3]], ["\x80\x80A", [0, 1, 2]],
      ["\xF0\x9F\x98\x80!", [0, 4]], ["\xED\xA0\x80", [0, 1, 2]], ["\xC0\x80\xC2\x80", [0, 1, 2]]
    ],
    SHIFT_JIS => [
      ["\x82\xA0\x82\xA2", [0, 2]], ["A\x82\xA0B", [0, 1, 3]], ["\xB1\x82\xA0", [0, 1]],
      # A run of bytes that can all be first bytes: the parity from the start decides.
      ["\x81\x81\x81", [0, 2]], ["\x81\x81\x81\x81", [0, 2]], ["A\x81\x81\x81\x81\x81", [0, 1, 3, 5]],
      ["\x82\x20\x82\xA0", [0, 1, 2]], ["\x82\x41\x82\xA0", [0, 2]], ["\x80\x82\xA0", [0, 1]]
    ],
    US_ASCII => [["a\x80b", [0, 1, 2]]],
    ASCII_8BIT => [["a\x80\xFF", [0, 1, 2]]],
    ISO_8859_1 => [["\xE9t\xE9", [0, 1, 2]]],
  }.freeze

  def test_segmentation
    SEGMENTATION_CASES.each do |enc, cases|
      cases.each do |bytes, heads|
        bytes = bytes.b
        message = "#{enc.name}: #{bytes.unpack1('H*')}"
        assert_equal heads.size, enc.count(bytes), message
        (heads + [bytes.bytesize]).each_with_index do |offset, index|
          assert_equal offset, enc.offset_of(bytes, index), message
        end
        assert_equal bytes.bytesize, enc.offset_of(bytes, heads.size + 1), message

        # On valid bytes, the head of the containing sequence is the boundary of the forward scan.
        next unless enc.scan(bytes)[0] != :broken

        bytes.bytesize.times do |pos|
          assert_equal heads.select { it <= pos }.max, enc.char_head(bytes, pos), "#{message} at #{pos}"
        end
        assert_equal bytes.bytesize, enc.char_head(bytes, bytes.bytesize), message
      end
    end
  end

  # ==========================================================================
  # Single-byte characters and non-first bytes
  # ==========================================================================

  def test_single_byte_chars
    assert SHIFT_JIS.single_byte_char?(0x41)
    assert SHIFT_JIS.single_byte_char?(0xA1)
    assert SHIFT_JIS.single_byte_char?(0xDF)
    refute SHIFT_JIS.single_byte_char?(0x80)
    refute SHIFT_JIS.single_byte_char?(0x81)
    refute SHIFT_JIS.single_byte_char?(0xE0)
    refute UTF_8.single_byte_char?(0x80)
    refute US_ASCII.single_byte_char?(0x80)
    assert ASCII_8BIT.single_byte_char?(0xFF)

    # The set is exactly the bytes that are a valid character by themselves.
    ENCODINGS.each do |enc|
      (0x00..0xFF).each do |b|
        status, len, = enc.next_char([b].pack('C'))
        assert_equal status == :valid && len == 1, enc.single_byte_char?(b), "#{enc.name}: #{b.to_s(16)}"
      end
    end
  end

  def test_can_be_non_first_byte
    assert UTF_8.can_be_non_first_byte?(0x80)
    assert UTF_8.can_be_non_first_byte?(0xBF)
    refute UTF_8.can_be_non_first_byte?(0xC2)
    refute UTF_8.can_be_non_first_byte?(0x41)
    assert SHIFT_JIS.can_be_non_first_byte?(0x40)
    refute SHIFT_JIS.can_be_non_first_byte?(0x7F)
    assert SHIFT_JIS.can_be_non_first_byte?(0xFC)
    refute SHIFT_JIS.can_be_non_first_byte?(0xFD)
    refute ASCII_8BIT.can_be_non_first_byte?(0x80)

    # A byte can be a non-first byte iff it is one in some valid character.
    [UTF_8, SHIFT_JIS].each do |enc|
      non_first = (0x0000..0xFFFF).each_with_object(Set.new) do |code, set|
        status, bytes = enc.encode_with_status(code)
        next unless status == :ok

        bytes.bytes.drop(1).each { set << it }
      end
      (0x00..0xFF).each do |b|
        assert_equal non_first.include?(b), enc.can_be_non_first_byte?(b), "#{enc.name}: #{b.to_s(16)}"
      end
    end
  end

  # ==========================================================================
  # The head of the containing sequence (char_head)
  # ==========================================================================

  # [bytes, the head for each position]. On broken bytes, it is not the
  # boundary of the minimal-unit advance.
  CHAR_HEAD_CASES = {
    UTF_8 => [
      # The first byte of a sequence cut off by the end covers the rest (as Onigmo).
      ["\xF0\x9F", [0, 0]], ["a\xE3\x81", [0, 1, 1]], ["ab\xF0\x9F\x90", [0, 1, 2, 2, 2]],
      # Invalid sequences that the first byte declares.
      ["\xED\xA0\x80", [0, 0, 0]], ["\xE0\x80\x80", [0, 0, 0]],
      # A first byte that does not cover, or no first byte within 3 bytes back.
      ["\xC2\x80\x80", [0, 0, 2]], ["\xE3\x81\x81\x81", [0, 0, 0, 3]], ["\x80\x80A", [0, 1, 2]],
      ["\xC0\x80\xC2\x80", [0, 1, 2, 2]],
      # A stray continuation byte (not covered by a sequence) is its own head;
      # Onigmo goes back to the previous character (char-head-stops-at-stray-continuation).
      ["a\x80", [0, 1]], ["\xE3\x81\x82\x80", [0, 0, 0, 3]], ["\xC3\xA9\x80\x80", [0, 0, 2, 3]]
    ],
    SHIFT_JIS => [
      # A byte that can be a first byte declares 2 bytes when the next byte can
      # be a second byte, valid as a character or not.
      ["\x82\x20\x82\xA0", [0, 1, 2, 2]], ["\x81\x40", [0, 0]], ["\xFC\xFC", [0, 0]], ["\x80\x82\xA0", [0, 1, 1]], ["A\x82", [0, 1]],
      ["\x81\x81\x81", [0, 0, 2]], ["\xFD\x40", [0, 1]],
      # A stray byte that can be a second byte, not covered by a double-byte sequence.
      ["A\x40", [0, 1]], ["\x82\xA0\x40", [0, 0, 2]], ["\xA1\x80", [0, 1]], ["\xB1\xFC", [0, 1]],
      # A byte that cannot be a second byte is not covered by the first byte before it.
      ["\x81\x7F", [0, 1]], ["\x81\x20\x81\x40", [0, 1, 2, 2]], ["\x81\x81\x7F", [0, 0, 2]]
    ],
    US_ASCII => [["a\x80b", [0, 1, 2]]],
  }.freeze

  def test_char_head
    CHAR_HEAD_CASES.each do |enc, cases|
      cases.each do |bytes, heads|
        bytes = bytes.b
        heads.each_with_index do |head, pos|
          assert_equal head, enc.char_head(bytes, pos), "#{enc.name}: #{bytes.unpack1('H*')} at #{pos}"
        end
        assert_equal bytes.bytesize, enc.char_head(bytes, bytes.bytesize)
      end
    end
  end

  # The definition of the head of the containing sequence, for the invariants.
  def self.containing_head(enc, bytes, pos)
    return bytes.bytesize if pos == bytes.bytesize

    b = bytes.bytes
    case enc
    when UTF_8
      k = 0
      k += 1 while k < 3 && k < pos && (b[pos - k] & 0xC0) == 0x80
      q = pos - k
      return pos if q == pos || (b[q] & 0xC0) == 0x80

      declared =
        case b[q]
        when 0xC2..0xDF then 2
        when 0xE0..0xEF then 3
        when 0xF0..0xF4 then 4
        else 1
        end
      q + declared > pos ? q : pos
    when SHIFT_JIS
      first = ->(x) { (0x81..0x9F).cover?(x) || (0xE0..0xFC).cover?(x) }
      second = ->(x) { (0x40..0x7E).cover?(x) || (0x80..0xFC).cover?(x) }
      return pos unless second.call(b[pos])

      k = pos
      k -= 1 while k.positive? && first.call(b[k - 1])
      i = k
      while i < pos
        declared = first.call(b[i]) && (i + 1 >= b.size || second.call(b[i + 1])) ? 2 : 1
        return i if i + declared > pos

        i += declared
      end
      pos
    else
      pos
    end
  end

  # [bytes, kind, first_invalid]
  SCAN_CASES = {
    UTF_8 => [['', :seven_bit, 0], ['abc', :seven_bit, 3], ['aé', :valid, 3], ["a\xFFb", :broken, 1], ["ab\xE3\x81", :broken, 2]],
    US_ASCII => [['abc', :seven_bit, 3], ["a\x80", :broken, 1]],
    ASCII_8BIT => [['abc', :seven_bit, 3], ["a\x80", :valid, 2]],
    ISO_8859_1 => [["\xE9", :valid, 1]],
    SHIFT_JIS => [["\x82\xA0", :valid, 2], ["\xB1", :valid, 1], ["\x82\xA0\x82", :broken, 2], ["\x80", :broken, 0]],
  }.freeze

  def test_word_at_a_time_paths
    # 17 ASCII bytes, "あ" (3 bytes), 9 ASCII bytes, a broken "\xE3\x81", and "z".
    bytes = "#{'a' * 17}#{"\u3042".b}#{'b' * 9}#{"\xE3\x81".b}z"
    assert_equal 30, UTF_8.count(bytes)
    assert_equal [:broken, 29], UTF_8.scan(bytes)
    assert_equal 17, UTF_8.offset_of(bytes, 17)
    assert_equal 20, UTF_8.offset_of(bytes, 18)
    assert_equal 31, UTF_8.offset_of(bytes, 29)

    valid = ('a' * 17) + ("\u3042".b * 5) + ('b' * 9)
    assert_equal 31, UTF_8.count_valid(valid)
    assert_equal 17, UTF_8.offset_of_valid(valid, 17)
    assert_equal 26, UTF_8.offset_of_valid(valid, 20)
    assert_equal 32, UTF_8.offset_of_valid(valid, 22)
    assert_equal valid.bytesize, UTF_8.offset_of_valid(valid, 100)
  end

  def test_scan
    SCAN_CASES.each do |enc, cases|
      cases.each do |bytes, kind, first_invalid|
        assert_equal [kind, first_invalid], enc.scan(bytes.b), "#{enc.name}: #{bytes.b.unpack1('H*')}"
      end
    end
  end

  # ==========================================================================
  # Encoding
  # ==========================================================================

  # [code, status, bytes]
  ENCODE_CASES = {
    UTF_8 => [
      [0x41, :ok, 'A'], [0x7F, :ok, "\x7F"], [0x80, :ok, "\xC2\x80"], [0x7FF, :ok, "\xDF\xBF"],
      [0x800, :ok, "\xE0\xA0\x80"], [0x3042, :ok, "\xE3\x81\x82"], [0xFFFF, :ok, "\xEF\xBF\xBF"],
      [0x10000, :ok, "\xF0\x90\x80\x80"], [0x10FFFF, :ok, "\xF4\x8F\xBF\xBF"],
      [0xD800, :invalid_code, ''], [0xDFFF, :invalid_code, ''], [0x110000, :out_of_range, '']
    ],
    SHIFT_JIS => [
      [0x41, :ok, 'A'], [0xA1, :ok, "\xA1"], [0x82A0, :ok, "\x82\xA0"], [0xFCFC, :ok, "\xFC\xFC"],
      [0x80, :invalid_code, ''], [0xA0, :invalid_code, ''], [0x8100, :invalid_code, ''], [0x82FD, :invalid_code, ''],
      [0x10000, :out_of_range, '']
    ],
    US_ASCII => [[0x7F, :ok, "\x7F"], [0x80, :out_of_range, '']],
    ASCII_8BIT => [[0xFF, :ok, "\xFF"], [0x100, :out_of_range, '']],
    ISO_8859_1 => [[0xE9, :ok, "\xE9"], [0x100, :out_of_range, '']],
  }.freeze

  def test_encode
    ENCODE_CASES.each do |enc, cases|
      cases.each do |code, status, bytes|
        assert_equal [status, bytes.b], enc.encode_with_status(code), "#{enc.name}: #{code.to_s(16)}"
        assert_equal [status, bytes.bytesize], enc.encode_with_status(code, nil), "#{enc.name}: #{code.to_s(16)}"
      end
    end
  end

  def test_encode_no_room
    assert_equal [:no_room, ''], UTF_8.encode_with_status(0x3042, 2)
    assert_equal [:ok, "\xE3\x81\x82".b], UTF_8.encode_with_status(0x3042, 3)
    assert_equal [:no_room, ''], SHIFT_JIS.encode_with_status(0x82A0, 1)
    assert_equal [:no_room, ''], ASCII_8BIT.encode_with_status(0x41, 0)
  end

  # ==========================================================================
  # Invariants
  # ==========================================================================

  # All sequences of 1 and 2 bytes, and random sequences biased to the bytes
  # that matter for each scheme.
  def self.inputs(enc)
    inputs = (0x00..0xFF).map { [it].pack('C') } + (0x0000..0xFFFF).map { [it].pack('n') }
    random = Random.new(0x6e61)
    alphabet =
      case enc
      when UTF_8 then [0x41, 0x7F, 0x80, 0x9F, 0xA0, 0xBF, 0xC2, 0xDF, 0xE0, 0xE3, 0xED, 0xEF, 0xF0, 0xF4, 0xF5, 0xFF]
      when SHIFT_JIS then [0x41, 0x5C, 0x7F, 0x80, 0x81, 0x9F, 0xA0, 0xA1, 0xDF, 0xE0, 0xFC, 0xFD]
      else [0x00, 0x41, 0x7F, 0x80, 0xFF]
      end
    short = Array.new(3000) { Array.new(random.rand(1..16)) { alphabet.sample(random:) }.pack('C*') }
    # Longer sequences with long ASCII runs, for the word-at-a-time paths.
    long = Array.new(300) do
      Array.new(random.rand(8..80)) { random.rand < 0.85 ? random.rand(0x20..0x7E) : alphabet.sample(random:) }.pack('C*')
    end
    inputs + short + long
  end

  # The forward scan with `next_char`: `[[offset, status, len], ...]`.
  def forward(enc, bytes)
    chars = []
    offset = 0
    while offset < bytes.bytesize
      status, len, = enc.next_char(bytes.byteslice(offset..))
      chars << [offset, status, len]
      offset += len
    end
    chars
  end

  ENCODINGS.each do |enc|
    define_method(:"test_invariants_#{enc.name.downcase.tr('-', '_')}") do
      SchemeTest.inputs(enc).each do |bytes|
        message = "#{enc.name}: #{bytes.unpack1('H*')}"
        chars = forward(enc, bytes)

        chars.each do |offset, status, len|
          rest = bytes.bytesize - offset
          assert_includes 1..rest, len, message
          next unless status == :valid

          # `encode` and `next` are inverse.
          code = enc.next_char(bytes.byteslice(offset..))[2]
          assert_equal [:ok, bytes.byteslice(offset, len)], enc.encode_with_status(code), message
        end

        assert_equal chars.size, enc.count(bytes), message
        chars.each_with_index { |(offset, _, _), index| assert_equal offset, enc.offset_of(bytes, index), message }

        first_invalid = chars.find { it[1] != :valid }&.first || bytes.bytesize
        if first_invalid == bytes.bytesize
          # The valid-only variants agree with the general ones on valid bytes.
          assert_equal chars.size, enc.count_valid(bytes), message
          (0..(chars.size + 1)).each do |index|
            assert_equal enc.offset_of(bytes, index), enc.offset_of_valid(bytes, index), "#{message} at #{index}"
          end
        end
        assert_equal first_invalid, enc.scan(bytes)[1], message
        assert_equal first_invalid == bytes.bytesize, enc.scan(bytes)[0] != :broken, message

        heads =
          if first_invalid == bytes.bytesize
            # Valid: the boundaries of the forward scan.
            chars.flat_map { |offset, _, len| [offset] * len } + [bytes.bytesize]
          else
            (0..bytes.bytesize).map { SchemeTest.containing_head(enc, bytes, it) }
          end
        heads.each_with_index { |head, pos| assert_equal head, enc.char_head(bytes, pos), "#{message} at #{pos}" }

        span = enc.invalid_span(bytes)
        if chars.first[1] == :valid
          assert_equal 0, span, message
        else
          assert_includes 1..bytes.bytesize, span, message
        end
      end
    end
  end

  def test_char_head_cached
    [SHIFT_JIS, UTF_8].each do |enc|
      SchemeTest.inputs(enc).last(3000).each do |bytes|
        # With enough storage and with too little storage, from the end to the start.
        [8, 0].each do |words|
          cache = Naraku::Encoding::HeadCache.new(bytes, words)
          bytes.bytesize.downto(0) do |pos|
            assert_equal enc.char_head(bytes, pos), enc.char_head_cached(cache, pos), "#{enc.name} at #{pos}"
          end
        end
      end
    end
  end

  def test_encode_round_trip
    { UTF_8 => (0x0..0x110000), SHIFT_JIS => (0x0..0x10000), US_ASCII => (0x0..0x100), ASCII_8BIT => (0x0..0x100) }.each do |enc, codes|
      codes.each do |code|
        status, bytes = enc.encode_with_status(code)
        if status == :ok
          assert_equal [:valid, bytes.bytesize, code, 0], enc.next_char(bytes), "#{enc.name}: #{code.to_s(16)}"
          # Nothing is written when the capacity is too small.
          assert_equal [:no_room, ''], enc.encode_with_status(code, bytes.bytesize - 1), "#{enc.name}: #{code.to_s(16)}"
        else
          assert_equal '', bytes, "#{enc.name}: #{code.to_s(16)}"
        end
      end
    end
  end

  def test_head_cache_effectiveness
    n = 100_000
    bytes = ("\x81\x81" * n).b # "＝" * n in Shift_JIS; every byte can be the first byte
    cache = Naraku::Encoding::HeadCache.new(bytes, ((n * 2) / 64) + 1)
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    (n - 1).downto(0) do |i|
      assert_equal i * 2, SHIFT_JIS.char_head_cached(cache, (i * 2) + 1)
      assert_equal i * 2, SHIFT_JIS.char_head_cached(cache, i * 2)
    end
    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
    assert_operator elapsed, :<, 2.0
    assert_equal n * 2, cache.filled_to
  end
end
# rubocop:enable Naming/VariableNumber
