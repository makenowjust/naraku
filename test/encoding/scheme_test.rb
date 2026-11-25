# frozen_string_literal: true

require_relative '../test_helper'

# Compares the scheme API (`include/naraku_scheme.h`) with the reference Ruby
# in the same process: the segmentation of bytes into characters (rule (A)),
# validity, codes, `String#scrub`'s invalid parts (rule (B)) and `Integer#chr`.
class SchemeTest < Minitest::Test
  ENCODINGS = {
    Naraku::Encoding::ASCII_8BIT => Encoding::BINARY,
    Naraku::Encoding::US_ASCII => Encoding::US_ASCII,
    Naraku::Encoding::UTF_8 => Encoding::UTF_8,
    Naraku::Encoding::ISO_8859_1 => Encoding::ISO_8859_1,
    Naraku::Encoding::SHIFT_JIS => Encoding::Shift_JIS,
  }.freeze

  # Byte sequences to compare: all sequences of 1 and 2 bytes, and for UTF-8,
  # sequences of 3 and 4 bytes around the boundaries of the continuation bytes.
  def self.inputs(enc)
    inputs = (0x00..0xFF).map { [it].pack('C') }
    inputs += (0x0000..0xFFFF).map { [it].pack('n') }
    if enc == Naraku::Encoding::UTF_8
      edges = [0x00, 0x7F, 0x80, 0x8F, 0x90, 0x9F, 0xA0, 0xBF, 0xC0, 0xFF]
      (0xC0..0xFF).each do |b0|
        edges.each do |b1|
          edges.each do |b2|
            inputs << [b0, b1, b2].pack('C*')
            edges.each { |b3| inputs << [b0, b1, b2, b3].pack('C*') }
          end
        end
      end
    end
    inputs
  end

  # Random byte sequences, biased to bytes that matter for the scheme.
  def self.random_inputs(enc, count: 3000, seed: 0x6e61)
    random = Random.new(seed)
    alphabet =
      case enc
      when Naraku::Encoding::UTF_8 then [0x41, 0x7F, 0x80, 0x9F, 0xA0, 0xBF, 0xC2, 0xDF, 0xE0, 0xE3, 0xED, 0xEF, 0xF0, 0xF4, 0xF5, 0xFF]
      when Naraku::Encoding::SHIFT_JIS then [0x41, 0x5C, 0x7F, 0x80, 0x81, 0x9F, 0xA0, 0xA1, 0xDF, 0xE0, 0xFC, 0xFD]
      else [0x00, 0x41, 0x7F, 0x80, 0xFF]
      end
    Array.new(count) { Array.new(random.rand(1..16)) { alphabet.sample(random:) }.pack('C*') }
  end

  # The segmentation of `bytes` by the reference Ruby: `[[offset, bytes, valid], ...]`.
  def ruby_chars(bytes, renc)
    offset = 0
    bytes.dup.force_encoding(renc).each_char.map do |char|
      entry = [offset, char, char.valid_encoding?]
      offset += char.bytesize
      entry
    end
  end

  def ruby_invalid_span(bytes, renc)
    span = nil
    bytes.dup.force_encoding(renc).scrub do |bad|
      span ||= bad.bytesize
      ''
    end
    span
  end

  def check_bytes(enc, renc, bytes)
    chars = ruby_chars(bytes, renc)
    message = "#{enc.name}: #{bytes.unpack1('H*')}"

    # nk_scheme_next
    _, first, first_valid = chars.first
    status, len, code, missing = enc.next_char(bytes)
    assert_equal first.bytesize, len, message
    if first_valid
      assert_equal :valid, status, message
      assert_equal first.ord, code, message
      assert_equal [code, len], enc.next_valid(bytes), message
    else
      assert_includes %i[invalid incomplete], status, message
      assert_equal 0, code, message
    end
    assert_equal bytes.bytesize, ruby_invalid_span(bytes, renc), message if status == :incomplete
    assert_equal 0, missing, message unless status == :incomplete

    # nk_scheme_invalid_span
    assert_equal first_valid ? 0 : ruby_invalid_span(bytes, renc), enc.invalid_span(bytes), message

    check_segmentation(enc, renc, bytes, chars, message)
  end

  def check_segmentation(enc, renc, bytes, chars, message)
    str = bytes.dup.force_encoding(renc)

    # nk_scheme_count, nk_scheme_offset_of
    assert_equal str.length, enc.count(bytes), message
    offsets = chars.map(&:first) + [bytes.bytesize]
    offsets.each_with_index { |offset, index| assert_equal offset, enc.offset_of(bytes, index), message }

    # nk_scheme_scan
    first_invalid = chars.find { !it[2] }&.first || bytes.bytesize
    kind =
      if !str.valid_encoding? then :broken
      elsif enc.ascii_compatible? && str.ascii_only? then :seven_bit
      else :valid
      end
    assert_equal [kind, first_invalid], enc.scan(bytes), message

    # nk_scheme_char_head
    heads = chars.flat_map { |offset, char, _| [offset] * char.bytesize } + [bytes.bytesize]
    heads.each_with_index { |head, pos| assert_equal head, enc.char_head(bytes, pos), "#{message} at #{pos}" }
    heads
  end

  ENCODINGS.each do |enc, renc|
    name = enc.name.downcase.tr('-', '_')

    define_method(:"test_bytes_#{name}") do
      SchemeTest.inputs(enc).each { check_bytes(enc, renc, it) }
    end

    define_method(:"test_random_bytes_#{name}") do
      SchemeTest.random_inputs(enc).each do |bytes|
        message = "#{enc.name}: #{bytes.unpack1('H*')}"
        heads = check_segmentation(enc, renc, bytes, ruby_chars(bytes, renc), message)

        # nk_scheme_char_head_cached: from the end to the start, with enough
        # storage and with too little storage.
        [8, 0].each do |words|
          cache = Naraku::Encoding::HeadCache.new(bytes, words)
          (heads.size - 1).downto(0) do |pos|
            assert_equal heads[pos], enc.char_head_cached(cache, pos), "#{message} at #{pos} (cache #{words})"
          end
        end
      end
    end

    define_method(:"test_encode_#{name}") do
      codes =
        case enc
        when Naraku::Encoding::UTF_8 then (0x0..0x110000)
        when Naraku::Encoding::SHIFT_JIS then (0x0..0x10000)
        else (0x0..0x1FF)
        end
      codes.each do |code|
        expected = begin
          code.chr(renc).b
        rescue RangeError
          nil
        end
        status, bytes = enc.encode_with_status(code)
        if expected
          assert_equal [:ok, expected], [status, bytes], "#{enc.name}: #{code.to_s(16)}"
          assert_equal [:ok, bytes.bytesize], enc.encode_with_status(code, nil), "#{enc.name}: #{code.to_s(16)}"
        else
          refute_equal :ok, status, "#{enc.name}: #{code.to_s(16)}"
          assert_equal '', bytes, "#{enc.name}: #{code.to_s(16)}"
        end
      end
    end
  end

  def test_encode_no_room
    assert_equal [:no_room, ''], Naraku::Encoding::UTF_8.encode_with_status(0x3042, 2)
    assert_equal [:ok, "\xE3\x81\x82".b], Naraku::Encoding::UTF_8.encode_with_status(0x3042, 3)
    assert_equal [:no_room, ''], Naraku::Encoding::SHIFT_JIS.encode_with_status(0x82A0, 1)
    assert_equal [:no_room, ''], Naraku::Encoding::ASCII_8BIT.encode_with_status(0x41, 0)
  end

  def test_encode_status
    assert_equal :invalid_code, Naraku::Encoding::UTF_8.encode_with_status(0xD800).first
    assert_equal :out_of_range, Naraku::Encoding::UTF_8.encode_with_status(0x110000).first
    assert_equal :out_of_range, Naraku::Encoding::US_ASCII.encode_with_status(0x80).first
    assert_equal :invalid_code, Naraku::Encoding::SHIFT_JIS.encode_with_status(0x80).first
    assert_equal :invalid_code, Naraku::Encoding::SHIFT_JIS.encode_with_status(0x8100).first
    assert_equal :out_of_range, Naraku::Encoding::SHIFT_JIS.encode_with_status(0x10000).first
  end

  def test_incomplete
    assert_equal [:incomplete, 1, 0, 2], Naraku::Encoding::UTF_8.next_char("\xE3".b)
    assert_equal [:incomplete, 1, 0, 1], Naraku::Encoding::UTF_8.next_char("\xE3\x81".b)
    assert_equal [:incomplete, 1, 0, 3], Naraku::Encoding::UTF_8.next_char("\xF0".b)
    assert_equal [:invalid, 1, 0, 0], Naraku::Encoding::UTF_8.next_char("\xE3\x41".b)
    assert_equal [:incomplete, 1, 0, 1], Naraku::Encoding::SHIFT_JIS.next_char("\x82".b)
    assert_equal [:invalid, 1, 0, 0], Naraku::Encoding::SHIFT_JIS.next_char("\x82\x20".b)
  end

  def test_head_cache_effectiveness
    n = 100_000
    bytes = ("\x81\x81" * n).b # "＝" * n in Shift_JIS; every byte can be the first byte
    cache = Naraku::Encoding::HeadCache.new(bytes, ((n * 2) / 64) + 1)
    enc = Naraku::Encoding::SHIFT_JIS
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    (n - 1).downto(0) do |i|
      assert_equal i * 2, enc.char_head_cached(cache, (i * 2) + 1)
      assert_equal i * 2, enc.char_head_cached(cache, i * 2)
    end
    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
    assert_operator elapsed, :<, 2.0
    assert_equal n * 2, cache.filled_to
  end
end
