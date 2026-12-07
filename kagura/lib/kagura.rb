# frozen_string_literal: true

# Kagura, the reference implementation of the matching: a plain interpreter on
# the tree of a pattern, written for clarity, not for speed. It reads the
# characters only through `Naraku::Encoding`, not `Regexp` or `String`.

require 'naraku'

require_relative 'kagura/pattern_error'
require_relative 'kagura/match_timeout'
require_relative 'kagura/deadline'
require_relative 'kagura/state'
require_relative 'kagura/char_sets'
require_relative 'kagura/resolved'
require_relative 'kagura/names'
require_relative 'kagura/name_resolver'
require_relative 'kagura/char_class'
require_relative 'kagura/class_set'
require_relative 'kagura/compiled_pattern'
require_relative 'kagura/recursion_at_same_position'
require_relative 'kagura/matcher'

module Kagura
  # A match, in bytes. It begins at `tried_at`, or after it when `\K` moved
  # its beginning.
  Match = Data.define(:range, :captures, :tried_at, :names) do
    def [](group)
      num = number_of(group)
      num.zero? ? range : captures[num]
    end

    def begin(group = 0) = self[group]&.first
    def end(group = 0) = self[group]&.last

    def to_a = [range] + captures[1..]

    # Of the groups of a name, the largest one that is set (as the back
    # references take it), or the largest one when none is.
    def number_of(group)
      return group if group.is_a?(Integer)

      nums = names.fetch(group.to_s.b) { raise IndexError, "undefined group name reference: #{group}" }
      nums.rfind { captures[it] } || nums.last
    end
  end

  class IncompatibleEncoding < Naraku::Error; end

  # A pattern, parsed by the parser of Naraku and compiled for its encoding.
  #
  # The encoding of a pattern is fixed by who made it (as the flags `u`, `e`
  # and `s` of Ruby fix it), or by the pattern itself when its encoding is not
  # ASCII compatible or it cannot be compiled for US-ASCII. A pattern whose
  # encoding is not fixed is marked US-ASCII, as Ruby marks it, and is
  # compiled for the encoding of each string it is matched to, errors of the
  # pattern included.
  #
  # The time limit of a search is the smaller of the host's limit and the one
  # the pattern writes (`(*timeout=...)`): the pattern does not loosen the
  # host's limit. The `timeout:` given to a search replaces it, even when it
  # is larger.
  class Regexp
    ERRS_OF_NON_ASCII_ESCAPES = [
      Naraku::ErrorCode::INVALID_ESCAPED_BYTE_SEQUENCE,
      Naraku::ErrorCode::INCOMPLETE_ESCAPED_BYTE_SEQUENCE,
      Naraku::ErrorCode::INVALID_CODE_POINT,
      Naraku::ErrorCode::CODE_POINT_OUT_OF_RANGE,
    ].freeze

    LOOKAROUNDS = %i[positive_lookahead negative_lookahead positive_lookbehind negative_lookbehind].freeze

    attr_reader :enc, :num_capture_groups

    # By the bytes of the names, in the order of the numbers.
    attr_reader :names

    # In nanoseconds (`nil` for none).
    attr_reader :match_timeout_ns

    def initialize(pattern, enc, fixed_encoding: false, no_encoding: false, timeout: nil, **parser_options)
      host_timeout_ns = nanoseconds(timeout)
      enc, fixed_encoding = parse(pattern.b, enc, fixed_encoding, no_encoding, parser_options)
      @match_timeout_ns = [host_timeout_ns, @result.execution_settings[:match_timeout_ns]].compact.min
      @num_capture_groups = @result.num_capture_groups
      entries = @result.capture_entries
      @names = @result.capture_names_map.to_h { |name, index| [name.b.freeze, entries[index].capture_nums.sort.freeze] }.freeze
      pattern_errors do
        check_keeps(@parsed)
        check_recursion_positions
      end
      @fixed_encoding = fixed_encoding || !enc.ascii_compatible? || !compiles_for_ascii?
      @enc = @fixed_encoding ? enc : Naraku::Encoding::US_ASCII
      @compiled = { @enc => compile(@enc) }
    end

    def fixed_encoding? = @fixed_encoding

    # The match from `pos` exactly, or `nil`.
    def match_at(string, enc, pos, begin_of_matching: pos, timeout: nil)
      timeout_ns = search_timeout_ns(timeout)
      pattern = compiled_for(string, enc)
      state = State.start(string, pattern.enc, @num_capture_groups, begin_of_matching)
      match_from(Matcher.new(pattern, Deadline.after(timeout_ns)), state, pos)
    end

    # Tries the boundaries of the characters from `start` to the end of the
    # string (`:forward`) or to its beginning (`:backward`); each one is a
    # match read forward.
    def search(string, enc, start = 0, direction: :forward, timeout: nil)
      timeout_ns = search_timeout_ns(timeout)
      pattern = compiled_for(string, enc)
      search_in(pattern, State.start(string, pattern.enc, @num_capture_groups, start), start, direction, Deadline.after(timeout_ns))
    end

    # The successive matches, as `gsub`, `scan` and `split` take them. After a
    # match that read nothing (one that `\K` made empty has read characters),
    # the next search begins one character after it. A match of the same range
    # as the previous one is not taken: it can be only an empty range after a
    # match that `\K` made empty there. Each search has the time limit of its
    # own.
    def matches(string, enc, start = 0, timeout: nil)
      return enum_for(__method__, string, enc, start, timeout:) unless block_given?

      timeout_ns = search_timeout_ns(timeout)
      pattern = compiled_for(string, enc)
      state = State.start(string, pattern.enc, @num_capture_groups, start)
      previous = nil
      while (match = search_in(pattern, state, start, :forward, Deadline.after(timeout_ns)))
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

    # In an encoding without the codes of Unicode, a Unicode escape out of
    # ASCII makes the pattern one of UTF-8, its encoding fixed, as Ruby makes
    # such a literal one of UTF-8: unless its encoding is fixed or of no
    # encoding, or it writes other characters out of ASCII.
    def parse(pattern, enc, fixed_encoding, no_encoding, parser_options)
      parse_in(enc, pattern, parser_options)
      [enc, fixed_encoding]
    rescue Naraku::ParseError => e
      raise unless e.code == Naraku::ErrorCode::UNICODE_ESCAPE_IN_NON_UNICODE_ENCODING && !fixed_encoding && !no_encoding &&
                   non_ascii_only_by_unicode_escapes?(pattern, parser_options)

      parse_in(Naraku::Encoding::UTF_8, pattern, parser_options)
      [Naraku::Encoding::UTF_8, true]
    end

    def parse_in(enc, pattern, parser_options)
      @pattern = pattern
      @pattern_enc = enc
      @result = Naraku.parse(pattern, enc, **parser_options)
      @parsed = @result.tree
    end

    # Whether the Unicode escapes are the only characters out of ASCII that
    # the pattern writes.
    def non_ascii_only_by_unicode_escapes?(pattern, parser_options)
      return false unless pattern.bytes.all? { it < 0x80 }

      Naraku.parse_light(pattern, Naraku::Encoding::US_ASCII, recovers_errors: true, **parser_options)
      true
    rescue Naraku::ParseError => e
      e.errors.none? { ERRS_OF_NON_ASCII_ESCAPES.include?(it.code) }
    end

    # Each position tried is a step of the deadline.
    def search_in(pattern, state, start, direction, deadline)
      matcher = Matcher.new(pattern, deadline)
      positions = state.boundaries
      positions = direction == :forward ? positions.select { it >= start } : positions.select { it <= start }.reverse
      positions.each do |pos|
        deadline&.step
        match = match_from(matcher, state, pos)
        return match if match
      end
      nil
    end

    def match_from(matcher, state, pos)
      raise ArgumentError, "not a boundary of characters: #{pos}" unless state.boundary?(pos)

      matched = matcher.match(state.from(pos))
      matched && Match.new(range: [matched.keep, matched.pos].freeze, captures: matched.captures, tried_at: pos, names: @names)
    end

    def search_timeout_ns(timeout) = timeout.nil? ? @match_timeout_ns : nanoseconds(timeout)

    def nanoseconds(seconds)
      return nil if seconds.nil?
      raise TypeError, "not a number of seconds: #{seconds.inspect}" unless seconds.is_a?(Numeric) && seconds.real?
      raise ArgumentError, "invalid timeout: #{seconds}" unless seconds.positive?
      return nil if seconds.infinite?

      (seconds * 1_000_000_000).round
    end

    # The encoding the string is matched in, as `re.c` decides it.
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

    def compiles_for_ascii?
      CompiledPattern.compile(@parsed, Naraku::Encoding::US_ASCII).ascii_only?
    rescue PatternError
      false
    end

    def pattern_errors
      yield
    rescue PatternError => e
      raise Naraku::ParseError.new(e.code, e.offset, e.length, pattern: @pattern, enc: @pattern_enc)
    end

    # `\K` in a lookaround is an error, also when a call in the lookaround
    # reaches it (the error is at the call). The parser finds the ones written
    # in a lookaround; this check also finds them, to state the whole rule.
    def check_keeps(node, in_lookaround: false)
      return if node.nil?

      case node.type
      when :keep
        raise_keep_error(node) if in_lookaround
      when :call
        raise_keep_error(node) if in_lookaround && keep_reachable?(call_target(node), {}.compare_by_identity)
      when :assertion
        in_lookaround ||= LOOKAROUNDS.include?(node.assertion_type)
      end
      node.child_nodes.each { check_keeps(it, in_lookaround:) }
    end

    def check_recursion_positions
      call = RecursionAtSamePosition.new(@parsed).find
      raise PatternError.new(Naraku::ErrorCode::RECURSION_AT_SAME_POSITION, call.span_offset, call.span_length) if call
    end

    def raise_keep_error(node)
      raise PatternError.new(Naraku::ErrorCode::KEEP_IN_LOOKAROUND, node.span_offset, node.span_length)
    end

    def keep_reachable?(node, visited)
      return false if node.nil? || visited.key?(node)

      visited[node] = true
      return true if node.type == :keep
      return true if node.type == :call && keep_reachable?(call_target(node), visited)

      node.child_nodes.any? { keep_reachable?(it, visited) }
    end

    def call_target(call)
      num = call.resolved_capture_num
      num.zero? ? @parsed : find_capture(@parsed, num)
    end

    def find_capture(node, num)
      return nil if node.nil?
      return node if node.type == :capture && node.capture_num == num

      node.child_nodes.each { found = find_capture(it, num) and return found }
      nil
    end
  end
end
