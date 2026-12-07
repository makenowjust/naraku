# frozen_string_literal: true

module Naraku
  # A match. The ranges are `[begin, end]` in bytes.
  Match = Data.define(:range, :captures, :tried_at, :names)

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
    # :attr_reader: names
    #
    # The numbers of the groups by the bytes of each name, in order.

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

    # Of the groups of a name, the one of the largest number that is set, or
    # the largest one.
    def number_of(group)
      return group if group.is_a?(Integer)

      nums = names.fetch(group.to_s.b) { raise IndexError, "undefined group name reference: #{group}" }
      nums.rfind { captures[it] } || nums.last
    end
  end

  # A string cannot be matched to a pattern in its encoding.
  class IncompatibleEncoding < Error; end

  # A pattern, parsed and compiled for its encoding.
  #
  # The encoding is fixed by `fixed_encoding`, or when it is not ASCII
  # compatible or the pattern cannot be compiled for US-ASCII. A pattern whose
  # encoding is not fixed is of US-ASCII, and is compiled for the encoding of
  # each ASCII compatible string it is matched to. A pattern in an encoding
  # without Unicode that writes characters out of ASCII by Unicode escapes is
  # one of UTF-8, its encoding fixed.
  class Regexp
    ERRS_OF_NON_ASCII_ESCAPES = [ # :nodoc:
      ErrorCode::INVALID_ESCAPED_BYTE_SEQUENCE,
      ErrorCode::INCOMPLETE_ESCAPED_BYTE_SEQUENCE,
      ErrorCode::INVALID_CODE_POINT,
      ErrorCode::CODE_POINT_OUT_OF_RANGE,
    ].freeze

    # `names` has the numbers of the groups of each name.
    attr_reader :enc, :num_capture_groups, :names

    # The pattern `pattern` in the encoding `enc`, parsed and compiled; raises
    # `Naraku::ParseError` for an error of the pattern. `implementation` is
    # that of the compiler (`:c` or `:ruby`); `no_backtrack` and
    # `must_be_memoizable` act as the settings at the head of the pattern, and
    # the other options are those of the parser. The programs of the compiler
    # of C with `optimize` are those of the C API (`nk_program_new`).
    def initialize(pattern, enc, encoding_cache, fixed_encoding: false, no_encoding: false, optimize: true, # rubocop:disable Metrics/ParameterLists
                   implementation: :c, match_limits: nil, match_options: nil, no_backtrack: false,
                   must_be_memoizable: false, **parser_options)
      @encoding_cache = encoding_cache
      @optimize = optimize
      @compile_options = { implementation:, match_limits:, match_options:, no_backtrack:, must_be_memoizable: }
      @pattern = pattern.b
      enc, fixed_encoding = parse(@pattern, enc, fixed_encoding, no_encoding, parser_options)
      @c_pattern = c_pattern(enc, parser_options) if implementation == :c && optimize
      @num_capture_groups = @result.num_capture_groups
      entries = @result.capture_entries
      @names = @result.capture_names_map.to_h { |name, index| [name.b.freeze, entries[index].capture_nums.sort.freeze] }
                                        .freeze
      @fixed_encoding = fixed_encoding || !enc.ascii_compatible? || !compiles_for_ascii?
      @enc = @fixed_encoding ? enc : Encoding::US_ASCII
      @programs = { @enc => compile(@enc) }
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

    # The match of `string` in the encoding `enc` from `pos` exactly, or
    # `nil`. `\G` matches at `pos`.
    def match_at(string, enc, pos)
      to_match(program_for(string, enc).match_at(string.b, pos))
    end

    # Searches `string` in the encoding `enc` from `start`. `\G` matches at
    # `start`.
    def search(string, enc, start = 0, direction: :forward)
      raise NotImplementedError, 'the backward search' unless direction == :forward

      to_match(program_for(string, enc).search(string.b, start))
    end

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

    def parse(pattern, enc, fixed_encoding, no_encoding, parser_options)
      @result = Naraku.parse(pattern, enc, **parser_options)
      [enc, fixed_encoding]
    rescue ParseError => e
      raise unless e.code == ErrorCode::UNICODE_ESCAPE_IN_NON_UNICODE_ENCODING && !fixed_encoding && !no_encoding &&
                   non_ascii_only_by_unicode_escapes?(pattern, parser_options)

      @result = Naraku.parse(pattern, Encoding::UTF_8, **parser_options)
      [Encoding::UTF_8, true]
    end

    def non_ascii_only_by_unicode_escapes?(pattern, parser_options)
      return false unless pattern.bytes.all? { it < 0x80 }

      Naraku.parse_light(pattern, Encoding::US_ASCII, recovers_errors: true, **parser_options)
      true
    rescue ParseError => e
      e.errors.none? { ERRS_OF_NON_ASCII_ESCAPES.include?(it.code) }
    end

    def c_pattern(enc, parser_options)
      options = {
        parser_options: Parsing.options(enc, parser_options),
        match_limits: Program.limits_of(Program::DEFAULT_MATCH_LIMITS, @compile_options[:match_limits]),
        match_options: Program.options_of({ memo_table: C::DEFAULT_MEMO_TABLE_STRATEGY }, @compile_options[:match_options]),
        **@compile_options.slice(:no_backtrack, :must_be_memoizable),
      }
      error, pattern = C.pattern_new(@pattern, enc.c_encoding, options)
      pattern || raise(pattern_error(error, enc))
    end

    def compile(enc)
      prog = @c_pattern ? compile_c(enc) : Compiler.compile(@pattern, @result, enc, @encoding_cache, optimize: @optimize, **@compile_options)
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

    def pattern_error(error, enc)
      ParseError.new(error[:error], error[:offset], error[:length], pattern: @pattern, enc:, warnings: @result.warnings,
                                                                    execution_settings: @result.execution_settings,
                                                                    limits: @result.limits)
    end

    # A class out of ASCII does not encode in US-ASCII.
    def compiles_for_ascii?
      return false unless ascii_only?(@result.tree)

      compile(Encoding::US_ASCII)
      true
    rescue ParseError, Compiler::PatternError
      false
    end

    def ascii_only?(node)
      return true if node.nil?

      case node
      when Node::Literal then return false unless node.buf.b.bytes.all? { it < 0x80 }
      when Node::CharName then return false unless node.name && char_name_codes(node).all? { it < 0x80 }
      when Node::CharClass then return false unless ascii_only_expr?(node.expr, node)
      end
      node.child_nodes.all? { ascii_only?(it) }
    end

    def ascii_only_expr?(expr, node)
      case expr
      when ClassExpr::Code then expr.code < 0x80
      when ClassExpr::Range then range_end_code(expr, node) < 0x80
      when ClassExpr::CharName then char_name_codes(expr, node).all? { it < 0x80 }
      when ClassExpr::Complement, ClassExpr::String, ClassExpr::Union, ClassExpr::Intersection, ClassExpr::Difference,
           ClassExpr::SymmetricDifference
        expr.child_exprs.all? { ascii_only_expr?(it, node) }
      else true
      end
    end

    def char_name_codes(written, node = written)
      ascii_names.char_name(written.name, written.name_offset, written.name_length, charset_mode_of(node),
                            node.string_escapes?)[1]
    end

    def range_end_code(range, node)
      return range.end_code unless range.end_name

      ascii_names.range_end(range.end_name, range.end_name_offset, range.end_name_length, charset_mode_of(node),
                            node.string_escapes?)
    end

    def charset_mode_of(node) = Compiler::Tree.c_value(:CHARSET, node.charset_mode)

    def ascii_names
      @ascii_names ||= Compiler::Names.new(Encoding::US_ASCII.c_encoding)
    end

    # As `re.c` decides it.
    def program_for(string, enc)
      raise TypeError, "not a String: #{string.class}" unless string.is_a?(String)
      raise TypeError, "not a Naraku::Encoding: #{enc.class}" unless enc.is_a?(Encoding)
      return @programs[enc] ||= compile(enc) if enc == @enc || (!@fixed_encoding && enc.ascii_compatible?)
      return @programs.fetch(@enc) if @enc.ascii_compatible? && enc.ascii_compatible? && string.b.bytes.all? { it < 0x80 }

      raise IncompatibleEncoding, "a pattern of #{@enc.name} and a string of #{enc.name}"
    end

    def to_match(result)
      return nil unless result

      ranges, tried_at = result
      pairs = ranges.each_slice(2).map { |b, e| b && [b, e].freeze }
      Match.new(range: pairs[0], captures: [nil, *pairs[1..]].freeze, tried_at:, names: @names)
    end
  end
end
