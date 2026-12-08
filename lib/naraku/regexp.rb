# frozen_string_literal: true

module Naraku
  # A match. The ranges are `[begin, end]` in bytes.
  Match = Data.define(:range, :captures, :tried_at, :regexp)

  class Match
    ##
    # :attr_reader: captures
    #
    # The range of each group by its number, `nil` for a group not set and at 0.

    ##
    # :attr_reader: tried_at
    #
    # In bytes.

    ##
    # :attr_reader: regexp
    #
    # The `Naraku::Regexp` that matched.

    # The range of the group `group` (a number or a name), or `nil` if the
    # group is not set.
    def [](group)
      num = number_of(group)
      num.zero? ? range : captures[num]
    end

    # The beginning of the range of the group `group`.
    def begin(group = 0) = self[group]&.first

    # The end of the range of the group `group`.
    def end(group = 0) = self[group]&.last

    # The ranges, the whole match first.
    def to_a = [range] + captures[1..]

    # The number of the group `group`: a number itself, and a name as
    # `Naraku::Regexp#group_number` finds it in this match.
    def number_of(group)
      return group if group.is_a?(Integer)

      regexp.group_number(group, self)
    end
  end

  # A pattern, parsed and compiled for its encoding, which the C API
  # (`nk_pattern_new`) fixes or not.
  class Regexp
    # `names` has the numbers of the groups of each name, by the bytes of the
    # names in the order of their first groups.
    attr_reader :enc, :num_capture_groups, :names

    # The pattern `pattern` in the encoding `enc`, parsed and compiled; raises
    # `Naraku::ParseError` for an error of the pattern. `implementation` is
    # that of the compiler (`:c` or `:ruby`); `no_backtrack` and
    # `must_be_memoizable` act as the settings at the head of the pattern, and
    # the other options are those of the parser. The programs of the compiler
    # of C with `optimize` are those of the C API (`nk_pattern_new` and
    # `nk_program_new`).
    def initialize(pattern, enc, encoding_cache: C.encoding_cache_new, # rubocop:disable Metrics/ParameterLists
                   fixed_encoding: false, no_encoding: false, optimize: true, implementation: :c,
                   match_limits: nil, match_options: nil, no_backtrack: false, must_be_memoizable: false,
                   **parser_options)
      @encoding_cache = encoding_cache
      @by_c = implementation == :c && optimize
      @optimize = optimize
      @compile_options = { implementation:, match_limits:, match_options:, no_backtrack:, must_be_memoizable: }
      @pattern = pattern.b
      @parser_options = parser_options
      c_program = C::Program.allocate if @by_c
      @c_pattern = c_pattern(enc, fixed_encoding, no_encoding, c_program)
      @fixed_encoding = C.pattern_fixed_encoding(@c_pattern)
      @enc = Encoding.from_c(C.pattern_encoding(@c_pattern))
      @source_enc = @fixed_encoding ? @enc : enc
      @names = C.pattern_group_names(@c_pattern).to_h { |name, nums| [name.freeze, nums.freeze] }.freeze
      @programs = { @enc => c_program ? configure(Program.new(@enc) { c_program }) : compile(@enc) }
      @num_capture_groups = @programs[@enc].num_captures
    end

    # Whether the encoding of the pattern is fixed.
    def fixed_encoding? = @fixed_encoding

    def memo_mode=(mode) # :nodoc:
      @memo_mode = mode
      @programs.each_value { it.memo_mode = mode }
    end

    def engine=(engine) # :nodoc:
      @engine = engine
      @programs.each_value { it.engine = engine }
    end

    def dfa_cache_size=(bytes) # :nodoc:
      @dfa_cache_size = bytes
      @programs.each_value { it.dfa_cache_size = bytes }
    end

    def program(enc = @enc) = @programs[enc] ||= compile(enc) # :nodoc:

    # Whether the compiler has memoized the whole pattern, or the pattern is
    # `(**no_backtrack)`. The time of a counted repetition may still grow with
    # its bounds.
    def linear_time? = program.linear_time?

    # The number of the group of the name `name` (`nk_pattern_group_number`):
    # of its groups, the one of the largest number that the `Naraku::Match`
    # `match` sets, or the largest one. Raises `IndexError` for a name of no
    # group.
    def group_number(name, match = nil)
      c_match = match && { captures: match.to_a.flat_map { it || [C::UNSET, C::UNSET] }, tried_at: match.tried_at }
      num = C.pattern_group_number(@c_pattern, name.to_s.b, c_match)
      raise IndexError, "undefined group name reference: #{name}" if num.zero?

      num
    end

    # The match of `string` in the encoding `enc` from `pos` exactly, or
    # `nil`. `\G` matches at `pos`.
    def match_at(string, enc, pos)
      to_match(program_for(string, enc).match_at(string.b, pos))
    end

    # Searches `string` in the encoding `enc` from `start`, toward its end or,
    # with `direction: :backward`, toward its head (`nk_search_backward`). `\G`
    # matches at `start`.
    def search(string, enc, start = 0, direction: :forward)
      prog = program_for(string, enc)
      case direction
      when :forward then to_match(prog.search(string.b, start))
      when :backward then to_match(prog.search_backward(string.b, start))
      else raise ArgumentError, "unknown direction: #{direction.inspect}"
      end
    end

    # Whether `search` finds a match toward the end (`nk_search_exists`), as
    # `Regexp#match?` does.
    def match?(string, enc, start = 0) = program_for(string, enc).search_exists?(string.b, start)

    # The successive matches of `string` in the encoding `enc` from `start`,
    # as `gsub`, `scan` and `split` take them. `\G` matches where the previous
    # match ended.
    def matches(string, enc, start = 0)
      return enum_for(__method__, string, enc, start) unless block_given?

      prog = program_for(string, enc)
      bytes = string.b
      result = prog.search(bytes, start)
      while result
        yield to_match(result)
        result = prog.search_next(bytes, result)
      end
    end

    private

    def c_pattern(enc, fixed_encoding, no_encoding, c_program)
      options = {
        parser_options: Parsing.options(enc, @parser_options),
        match_limits: Program.limits_of(Program::DEFAULT_MATCH_LIMITS, @compile_options[:match_limits]),
        match_options: Program.options_of({ memo_table: C::DEFAULT_MEMO_TABLE_STRATEGY }, @compile_options[:match_options]),
        **@compile_options.slice(:no_backtrack, :must_be_memoizable), fixed_encoding:, no_encoding:
      }
      error, pattern = Internal.pattern_new(@pattern, enc.c_encoding, options, @encoding_cache, c_program)
      return pattern if pattern

      raise ParseError.new(
        error[:error], error[:offset], error[:length],
        pattern: @pattern, enc:,
        warnings: Parsing.warnings(error[:warnings], @pattern, enc), execution_settings: Parsing.execution_settings(error[:execution_settings]),
        limits: PatternLimits.from_ext(error[:limits])
      )
    end

    def compile(enc)
      configure(@by_c ? compile_c(enc) : compile_ruby(enc))
    end

    def configure(prog)
      prog.memo_mode = @memo_mode if @memo_mode
      prog.engine = @engine if @engine
      prog.dfa_cache_size = @dfa_cache_size if @dfa_cache_size
      prog
    end

    def compile_c(enc)
      error, program = C.program_new(@c_pattern, enc.c_encoding, @encoding_cache)
      raise pattern_error(error, enc) unless program

      Program.new(enc) { program }
    end

    def compile_ruby(enc)
      @result ||= Naraku.parse(@pattern, @source_enc, **@parser_options)
      Compiler.compile(@pattern, @result, enc, @encoding_cache, optimize: @optimize, **@compile_options)
    end

    def pattern_error(error, enc)
      ParseError.new(error[:error], error[:offset], error[:length], pattern: @pattern, enc:,
                                                                    warnings: Parsing.warnings(C.pattern_warnings(@c_pattern), @pattern, @source_enc),
                                                                    execution_settings: Parsing.execution_settings(C.pattern_execution_settings(@c_pattern)))
    end

    # As `re.c` decides it (`nk_pattern_matching_encoding`).
    def program_for(string, enc)
      raise TypeError, "not a String: #{string.class}" unless string.is_a?(String)
      raise TypeError, "not a Naraku::Encoding: #{enc.class}" unless enc.is_a?(Encoding)

      program(Encoding.from_c(C.pattern_matching_encoding(@c_pattern, enc.c_encoding, string.b.ascii_only?)))
    end

    def to_match(result)
      return nil unless result

      ranges, tried_at = result
      pairs = ranges.each_slice(2).map { |b, e| b && [b, e].freeze }
      Match.new(range: pairs[0], captures: [nil, *pairs[1..]].freeze, tried_at:, regexp: self)
    end
  end
end
