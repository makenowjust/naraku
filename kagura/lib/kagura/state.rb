# frozen_string_literal: true

module Kagura
  # The state of a matching, carried from a part of the pattern to the next.
  # It is a value: a part makes a new state, and the old one stays as it was,
  # so that going back to an earlier choice (backtracking) takes the state of
  # that time with it, captures included.
  #
  # What the matching reads:
  #
  # - `string`: the bytes of the string.
  # - `enc`: the encoding the string is read in.
  # - `chars_after`, `chars_before`: the characters of the string, by the
  #   positions where they begin and where they end (`[code, the other end]`).
  #   The characters are the units the encoding reads from the beginning of the
  #   string. An invalid sequence is one character whose code is `nil`, as long
  #   as the minimal unit the encoding reads.
  # - `begin_of_matching`: where `\G` matches: the beginning of a search, or
  #   where the previous match ended in the successive matches.
  #
  # Where the matching is:
  #
  # - `pos`: the current position (in bytes).
  # - `keep`: the beginning of the match, moved by `\K`.
  # - `captures`: the captures by the numbers of the groups; `captures[n]` is
  #   `[begin, end]`, or `nil` when the group is not set.
  # - `loops`: the iterations of the loops that enclose the current position,
  #   the innermost last (see `LoopIteration`).
  # - `depth`: the depth of the calls of subexpressions.
  # - `level_captures`: the captures made at each depth of the calls, for the
  #   back references with a level (`\k<name+n>`).
  State = Data.define(
    :string, :enc, :chars_after, :chars_before, :begin_of_matching,
    :pos, :keep, :captures, :loops, :depth, :level_captures
  ) do
    # The state before a matching of `string` in the encoding
    # `enc`, from `begin_of_matching`.
    def self.start(string, enc, num_captures, begin_of_matching)
      bytes = string.b.freeze
      chars_after, chars_before = read_chars(bytes, enc)
      new(
        string: bytes, enc:, chars_after:, chars_before:, begin_of_matching:,
        pos: begin_of_matching,
        keep: begin_of_matching,
        captures: Array.new(num_captures + 1).freeze,
        loops: [].freeze,
        depth: 0,
        level_captures: {}.freeze
      )
    end

    def self.read_chars(bytes, enc)
      chars_after = {}
      chars_before = {}
      pos = 0
      while pos < bytes.bytesize
        status, len, code, = enc.next_char(bytes.byteslice(pos, bytes.bytesize - pos))
        len = 1 if len.nil? || len < 1
        len = bytes.bytesize - pos if pos + len > bytes.bytesize
        code = nil unless status == :valid
        chars_after[pos] = [code, pos + len].freeze
        chars_before[pos + len] = [code, pos].freeze
        pos += len
      end
      [chars_after.freeze, chars_before.freeze]
    end
    private_class_method :read_chars

    # The state of a matching from `pos`.
    def from(pos) = with(pos:, keep: pos)

    # The length of the string in bytes.
    def size = string.bytesize

    # Whether `pos` is the boundary of two characters (or an end of the
    # string).
    def boundary?(pos) = pos == size || chars_after.key?(pos)

    # The positions of the boundaries, from the beginning to the end.
    def boundaries = chars_after.keys + [size]

    # The character that begins at `pos`: `[code, end_pos]`, or `nil` at the
    # end of the string.
    def char_after(pos) = chars_after[pos]

    # The character that ends at `pos`: `[code, begin_pos]`, or `nil` at the
    # beginning of the string.
    def char_before(pos) = chars_before[pos]

    # The codes of the characters from `from` to `to` (`nil` for an invalid
    # sequence).
    def char_codes(from, to)
      codes = []
      at = from
      while at < to
        code, at = chars_after.fetch(at)
        codes << code
      end
      codes
    end

    # The boundaries of the grapheme clusters, by the charset of `mode`,
    # found from the beginning of the whole string.
    def grapheme_boundaries(mode) = enc.grapheme_boundaries(string, mode:)

    def capture(num) = captures[num]

    # Sets the capture `num` to `value` (`nil` unsets it).
    def with_capture(num, value)
      new_captures = captures.dup
      new_captures[num] = value
      with(captures: new_captures.freeze)
    end

    # Records the capture `num` made at the current depth.
    def with_level_capture(num, value)
      at_depth = (level_captures[depth] || Array.new(captures.size)).dup
      at_depth[num] = value
      with(level_captures: level_captures.merge(depth => at_depth.freeze).freeze)
    end

    # The capture `num` made at the depth `target_depth`.
    def level_capture(target_depth, num)
      level_captures[target_depth]&.[](num)
    end
  end

  # An iteration of a loop, for the check of an empty iteration: the
  # position where it began, and the groups entered in it with their values
  # before the entries (`[num, previous value]`, in the order of the entries;
  # the first entry of a group has its value when the iteration began).
  LoopIteration = Data.define(:begin_pos, :entries) do
    def with_entry(num, previous)
      with(entries: (entries + [[num, previous].freeze]).freeze)
    end
  end
end
