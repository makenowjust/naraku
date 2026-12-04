# frozen_string_literal: true

# Kagura, the reference implementation of the matching: a plain interpreter on
# the tree of a pattern (`Naraku::Parser#parse`), written for clarity, not for
# speed. It defines what a matching results in. It is not a part of Naraku
# (the C extension and `lib/`): it uses Naraku, and is not distributed with
# it.
#
# It reads the characters and their properties through `Naraku::Encoding`
# only, without `Regexp` and the methods of `String` that depend on the
# encodings.

require 'naraku'

require_relative 'kagura/pattern_error'
require_relative 'kagura/state'
require_relative 'kagura/char_sets'
require_relative 'kagura/names'
require_relative 'kagura/name_resolver'
require_relative 'kagura/char_class'
require_relative 'kagura/class_set'
require_relative 'kagura/compiled_pattern'
require_relative 'kagura/recursion_at_same_position'
require_relative 'kagura/matcher'

module Kagura
  # A match: the range of the whole match, and of each group (`nil` if the
  # group is not set), in bytes, and the position the matching was tried from
  # (`tried_at`). The match begins at `tried_at`, or after it when `\K`
  # moved its beginning. `names` has the numbers of the groups of each name
  # of the pattern (by the bytes of the name in the encoding of the pattern).
  Match = Data.define(:range, :captures, :tried_at, :names) do
    # The range of the whole match (`0`), or of a group by its number or its
    # name (`nil` if the group is not set).
    def [](group)
      num = number_of(group)
      num.zero? ? range : captures[num]
    end

    def begin(group = 0) = self[group]&.first
    def end(group = 0) = self[group]&.last

    # `[[begin, end], [begin, end] or nil, ...]`, the whole match first.
    def to_a = [range] + captures[1..]

    # The number of a group by its number or its name. Of the groups of a
    # name, the one of the largest number that is set (as the back
    # references take it), or the largest one when none is. A name that the
    # pattern does not have is an `IndexError`.
    def number_of(group)
      return group if group.is_a?(Integer)

      nums = names.fetch(group.to_s.b) { raise IndexError, "undefined group name reference: #{group}" }
      nums.rfind { captures[it] } || nums.last
    end
  end

  # A string cannot be matched to a pattern in its encoding.
  class IncompatibleEncoding < Naraku::Error; end

  # A pattern, parsed by the parser of Naraku and compiled for its encoding.
  #
  # The encoding of a pattern is fixed by who made it (`fixed_encoding`, as
  # the flags `u`, `e` and `s` of Ruby fix it), or by the pattern itself when
  # its encoding is not ASCII compatible, or it cannot be compiled for
  # US-ASCII: some character it reads as it is written is out of ASCII, or
  # some of its names (`\p{...}`, `\N{...}`) are not of the charset of
  # US-ASCII. The comments and the names of the groups do not count, as they
  # are not read. A pattern of an encoding without the codes of Unicode that
  # writes characters out of ASCII by Unicode escapes is one of UTF-8, its
  # encoding fixed (see `parse`).
  #
  # A pattern whose encoding is not fixed is of no encoding of its own: its
  # encoding (`enc`) is US-ASCII, as Ruby marks such a pattern, and it is
  # compiled for the encoding of each ASCII compatible string it is matched
  # to, errors of the pattern included. One whose encoding is fixed is
  # compiled for its own encoding when it is made.
  class Regexp
    # The error code of `\K` in a lookaround (`NK_ERR_KEEP_IN_LOOKBEHIND`,
    # which the parser gives for a lookbehind).
    ERR_KEEP_IN_LOOKAROUND = 410

    # The error code of a recursion at the same position
    # (`NK_ERR_RECURSION_AT_SAME_POSITION`).
    ERR_RECURSION_AT_SAME_POSITION = 383

    # The error code of a Unicode escape of a character out of ASCII in an
    # encoding without the codes of Unicode
    # (`NK_ERR_UNICODE_ESCAPE_IN_NON_UNICODE_ENCODING`).
    ERR_UNICODE_ESCAPE_IN_NON_UNICODE_ENCODING = 334

    # The error codes that an escape of bytes or of a code out of ASCII gives
    # in US-ASCII (`NK_ERR_INVALID_ESCAPED_BYTE_SEQUENCE`,
    # `NK_ERR_INCOMPLETE_ESCAPED_BYTE_SEQUENCE`, `NK_ERR_INVALID_CODE_POINT`,
    # `NK_ERR_CODE_POINT_OUT_OF_RANGE`).
    ERRS_OF_NON_ASCII_ESCAPES = [320, 321, 335, 336].freeze

    LOOKAROUNDS = %i[positive_lookahead negative_lookahead positive_lookbehind negative_lookbehind].freeze

    attr_reader :enc, :num_capture_groups

    # The numbers of the groups of each name (by the bytes of the name), in
    # the order of the numbers.
    attr_reader :names

    def initialize(pattern, enc, fixed_encoding: false, no_encoding: false, **parser_options)
      enc, fixed_encoding = parse(pattern.b, enc, fixed_encoding, no_encoding, parser_options)
      @num_capture_groups = @parser.num_capture_groups
      entries = @parser.capture_entries
      @names = @parser.capture_names_map.to_h { |name, index| [name.b.freeze, entries[index][:capture_nums].sort.freeze] }.freeze
      pattern_errors do
        check_keeps(@parsed)
        check_recursion_positions
      end
      @fixed_encoding = fixed_encoding || !enc.ascii_compatible? || !compiles_for_ascii?
      @enc = @fixed_encoding ? enc : Naraku::Encoding::US_ASCII
      @compiled = { @enc => compile(@enc) }
    end

    def fixed_encoding? = @fixed_encoding

    # The match of `string` in the encoding `enc` from `pos`
    # exactly, or `nil`. `\G` matches at `begin_of_matching`.
    def match_at(string, enc, pos, begin_of_matching: pos)
      pattern = compiled_for(string, enc)
      match_from(pattern, State.start(string, pattern.enc, @num_capture_groups, begin_of_matching), pos)
    end

    # Searches `string` in the encoding `enc` from `start`: the
    # match from the first position that matches, trying the boundaries of the
    # characters from `start` to the end of the string (`:forward`) or to its
    # beginning (`:backward`). Each one is a match from the position, read
    # forward. `\G` matches at `start`.
    def search(string, enc, start = 0, direction: :forward)
      pattern = compiled_for(string, enc)
      search_in(pattern, State.start(string, pattern.enc, @num_capture_groups, start), start, direction)
    end

    # The successive matches of `string` in the encoding `enc` from
    # `start` (an Enumerator without a block), as `gsub`, `scan` and `split`
    # take them. Each search begins where the previous match ended. After a
    # match that read nothing (it ends where its matching was tried from), the
    # next search begins one character after it, so that the matches do not
    # stop there; a match that `\K` made empty has read characters, and is not
    # one. A match of the same range as the previous one is not taken: it can
    # be only an empty range after a match that `\K` made empty there, and the
    # match read nothing. `\G` matches where the previous match ended (at
    # `start` for the first): after a match that read nothing, a pattern that
    # begins with `\G` matches no more.
    def matches(string, enc, start = 0)
      return enum_for(__method__, string, enc, start) unless block_given?

      pattern = compiled_for(string, enc)
      state = State.start(string, pattern.enc, @num_capture_groups, start)
      previous = nil
      while (match = search_in(pattern, state, start, :forward))
        yield match unless match.range == previous
        previous = match.range
        state = state.with(begin_of_matching: match.end)
        if match.end == match.tried_at
          break if match.end == state.size

          start = state.char_after(match.end)[1]
        else
          start = match.end
        end
      end
    end

    private

    # Parses the pattern in `enc`. In an encoding without the codes of Unicode,
    # a Unicode escape of a character out of ASCII makes the pattern one of
    # UTF-8, its encoding fixed, as Ruby makes a string or a regular expression
    # literal with such an escape one of UTF-8: unless its encoding is fixed
    # or of no encoding (`no_encoding`, `Regexp::NOENCODING`), or it writes
    # other characters out of ASCII (`non_ascii_only_by_unicode_escapes?`); then
    # the escape is an error. Returns the encoding and whether it is fixed.
    def parse(pattern, enc, fixed_encoding, no_encoding, parser_options)
      @parser = Naraku::Parser.new(enc, pattern, **parser_options)
      @parsed = @parser.parse
      [enc, fixed_encoding]
    rescue Naraku::ParseError => e
      raise unless e.error_code == ERR_UNICODE_ESCAPE_IN_NON_UNICODE_ENCODING && !fixed_encoding && !no_encoding &&
                   non_ascii_only_by_unicode_escapes?(pattern, parser_options)

      @parser = Naraku::Parser.new(Naraku::Encoding::UTF_8, pattern, **parser_options)
      @parsed = @parser.parse
      [Naraku::Encoding::UTF_8, true]
    end

    # Whether the Unicode escapes are the only characters out of ASCII that
    # the pattern writes: its bytes are ASCII, and, read as US-ASCII, its
    # escapes of bytes and of codes are of ASCII.
    def non_ascii_only_by_unicode_escapes?(pattern, parser_options)
      return false unless pattern.bytes.all? { it < 0x80 }

      parser = Naraku::Parser.new(Naraku::Encoding::US_ASCII, pattern, **parser_options)
      begin
        parser.parse_light(true)
      rescue Naraku::ParseError
        nil
      end
      parser.errors.none? { ERRS_OF_NON_ASCII_ESCAPES.include?(it[:error]) }
    end

    # Searches from `start`.
    def search_in(pattern, state, start, direction)
      positions = state.boundaries
      positions = direction == :forward ? positions.select { it >= start } : positions.select { it <= start }.reverse
      positions.each do |pos|
        match = match_from(pattern, state, pos)
        return match if match
      end
      nil
    end

    def match_from(pattern, state, pos)
      raise ArgumentError, "not a boundary of characters: #{pos}" unless state.boundary?(pos)

      matched = Matcher.new(pattern).match(state.from(pos))
      matched && Match.new(range: [matched.keep, matched.pos].freeze, captures: matched.captures, tried_at: pos, names: @names)
    end

    # The pattern compiled for the encoding the string is matched in (as
    # `re.c` decides it):
    #
    # - a string of the encoding of the pattern: the encoding of the pattern;
    # - a pattern whose encoding is not fixed, and a string of an ASCII
    #   compatible encoding: the encoding of the string;
    # - a pattern whose encoding is fixed, and a string of ASCII only of an
    #   ASCII compatible encoding: the encoding of the pattern, if it is ASCII
    #   compatible;
    # - otherwise, an error (`IncompatibleEncoding`).
    def compiled_for(string, enc)
      raise TypeError, "not a String: #{string.class}" unless string.is_a?(String)
      raise TypeError, "not a Naraku::Encoding: #{enc.class}" unless enc.is_a?(Naraku::Encoding)
      return @compiled[enc] ||= compile(enc) if enc == @enc || (!@fixed_encoding && enc.ascii_compatible?)
      return @compiled.fetch(@enc) if @enc.ascii_compatible? && enc.ascii_compatible? && string.b.bytes.all? { it < 0x80 }

      raise IncompatibleEncoding, "a pattern of #{@enc.name} and a string of #{enc.name}"
    end

    def compile(enc)
      pattern_errors { CompiledPattern.compile(@parsed, enc) }
    end

    # Whether the pattern can be compiled for US-ASCII, reading ASCII only.
    def compiles_for_ascii?
      CompiledPattern.compile(@parsed, Naraku::Encoding::US_ASCII).ascii_only?
    rescue PatternError
      false
    end

    # Runs the block, making an error of the pattern a `Naraku::ParseError`.
    def pattern_errors
      yield
    rescue PatternError => e
      raise Naraku::ParseError.new(@parser, e.error_code, e.offset, e.length)
    end

    # `\K` in a lookaround is an error of the pattern, also when a call in the
    # lookaround reaches it (the error is at the call).
    def check_keeps(node, in_lookaround: false)
      return if node.nil?

      case node[:type]
      when :keep
        raise_keep_error(node) if in_lookaround
      when :call
        raise_keep_error(node) if in_lookaround && keep_reachable?(call_target(node), {}.compare_by_identity)
      when :assertion
        in_lookaround ||= LOOKAROUNDS.include?(node[:assertion_type])
      end
      %i[child yes_child no_child].each { check_keeps(node[it], in_lookaround:) }
      node[:children]&.each { check_keeps(it, in_lookaround:) }
    end

    # A recursion at the same position is an error of the pattern, at its
    # first call (see `RecursionAtSamePosition`).
    def check_recursion_positions
      call = RecursionAtSamePosition.new(@parsed).find
      raise PatternError.new(ERR_RECURSION_AT_SAME_POSITION, call[:span_offset], call[:span_length]) if call
    end

    def raise_keep_error(node)
      raise PatternError.new(ERR_KEEP_IN_LOOKAROUND, node[:span_offset], node[:span_length])
    end

    # Whether `\K` is in `node`, or in a group that a call in it reaches.
    def keep_reachable?(node, visited)
      return false if node.nil? || visited.key?(node)

      visited[node] = true
      return true if node[:type] == :keep
      return true if node[:type] == :call && keep_reachable?(call_target(node), visited)

      %i[child yes_child no_child].any? { keep_reachable?(node[it], visited) } ||
        (node[:children] || []).any? { keep_reachable?(it, visited) }
    end

    def call_target(call)
      num = call[:resolved_capture_num]
      num.zero? ? @parsed : find_capture(@parsed, num)
    end

    def find_capture(node, num)
      return nil if node.nil?
      return node if node[:type] == :capture && node[:capture_num] == num

      %i[child yes_child no_child].each { found = find_capture(node[it], num) and return found }
      (node[:children] || []).each { found = find_capture(it, num) and return found }
      nil
    end
  end
end
