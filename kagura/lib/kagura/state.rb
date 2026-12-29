# frozen_string_literal: true

module Kagura
  # A value, so that backtracking takes the state of that time with it. An
  # invalid sequence is one character of the code `nil`, as long as the
  # minimal unit the encoding reads.
  State = Data.define(
    :string, :enc, :chars_after, :chars_before, :end_of_previous_match,
    :pos, :keep, :captures, :depth, :level_captures
  ) do
    def self.start(string, enc, num_captures, end_of_previous_match)
      bytes = string.b.freeze
      chars_after, chars_before = read_chars(bytes, enc)
      new(
        string: bytes, enc:, chars_after:, chars_before:, end_of_previous_match:,
        pos: end_of_previous_match,
        keep: end_of_previous_match,
        captures: Array.new(num_captures + 1).freeze,
        depth: 0,
        level_captures: {}.freeze
      )
    end

    def self.read_chars(bytes, enc)
      chars_after = {}
      chars_before = {}
      pos = 0
      while pos < bytes.bytesize
        char = enc.scheme.next(bytes.byteslice(pos, bytes.bytesize - pos))
        len = char.len
        len = 1 if len < 1
        len = bytes.bytesize - pos if pos + len > bytes.bytesize
        code = char.status == :valid ? char.code : nil
        chars_after[pos] = [code, pos + len].freeze
        chars_before[pos + len] = [code, pos].freeze
        pos += len
      end
      [chars_after.freeze, chars_before.freeze]
    end
    private_class_method :read_chars

    def from(pos) = with(pos:, keep: pos)

    def size = string.bytesize

    def boundary?(pos) = pos == size || chars_after.key?(pos)

    def each_boundary(start, direction)
      return enum_for(__method__, start, direction) unless block_given?

      case direction
      when :forward
        pos = [start, 0].max
        pos += 1 while pos < size && !boundary?(pos)
        return if pos > size

        chars = chars_after
      when :backward
        pos = [start, size].min
        pos -= 1 while pos.positive? && !boundary?(pos)
        return if pos.negative?

        chars = chars_before
      else
        raise ArgumentError, "unknown direction: #{direction.inspect}"
      end
      loop do
        yield pos
        char = chars[pos]
        break unless char

        pos = char[1]
      end
    end

    def char_after(pos) = chars_after[pos]

    def char_before(pos) = chars_before[pos]

    def char_codes(from, to)
      codes = []
      at = from
      while at < to
        code, at = chars_after.fetch(at)
        codes << code
      end
      codes
    end

    def grapheme_boundaries(mode) = enc.grapheme_boundaries(string, mode:)

    def capture(num) = captures[num]

    def with_capture(num, value)
      new_captures = captures.dup
      new_captures[num] = value
      with(captures: new_captures.freeze)
    end

    def with_level_capture(num, value)
      at_depth = (level_captures[depth] || Array.new(captures.size)).dup
      at_depth[num] = value
      with(level_captures: level_captures.merge(depth => at_depth.freeze).freeze)
    end

    def level_capture(target_depth, num)
      level_captures[target_depth]&.[](num)
    end
  end
end
