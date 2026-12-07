# frozen_string_literal: true

module Naraku
  # A match: the range of the whole match, and of each group (`nil` if the
  # group is not set), in bytes, and the position the matching was tried
  # from (`tried_at`). `names` has the numbers of the groups of each name.
  Match = Data.define(:range, :captures, :tried_at, :names)

  class Match
    ##
    # :attr_reader: range
    #
    # The range of the whole match: `[begin, end]` in bytes.

    ##
    # :attr_reader: captures
    #
    # The range of each group by its number: `[begin, end]` in bytes, or
    # `nil` if the group is not set (`nil` at 0, the whole match).

    ##
    # :attr_reader: tried_at
    #
    # The position the matching was tried from, in bytes.

    ##
    # :attr_reader: names
    #
    # The numbers of the groups of each name (a String of the bytes of the
    # name), in order.

    # The range of the group `group` (a number, 0 for the whole match, or a
    # name, see `number_of`): `[begin, end]` in bytes, or `nil` if the group
    # is not set.
    def [](group)
      num = number_of(group)
      num.zero? ? range : captures[num]
    end

    # The beginning of the range of the group `group` (as `[]` takes it), or
    # `nil` if the group is not set.
    def begin(group = 0) = self[group]&.first

    # The end of the range of the group `group` (as `[]` takes it), or `nil`
    # if the group is not set.
    def end(group = 0) = self[group]&.last

    # `[[begin, end], [begin, end] or nil, ...]`, the whole match first.
    def to_a = [range] + captures[1..]

    # The number of a group by its number or its name: of the groups of a
    # name, the one of the largest number that is set, or the largest one.
    def number_of(group)
      return group if group.is_a?(Integer)

      nums = names.fetch(group.to_s.b) { raise IndexError, "undefined group name reference: #{group}" }
      nums.rfind { captures[it] } || nums.last
    end
  end

  # A string cannot be matched to a pattern in its encoding.
  class IncompatibleEncoding < Error; end

  # A pattern, parsed and compiled for its encoding, and searched in strings
  # by the virtual machine.
  #
  # The encoding of a pattern is fixed by who made it (`fixed_encoding`, as
  # the flags `u`, `e` and `s` of Ruby fix it), or by the pattern itself when
  # its encoding is not ASCII compatible, or it cannot be compiled for
  # US-ASCII (some character it reads as it is written is out of ASCII, or
  # some of its names are not of the charset of US-ASCII). A pattern of an
  # encoding without the codes of Unicode that writes characters out of ASCII
  # by Unicode escapes is one of UTF-8, its encoding fixed.
  #
  # A pattern whose encoding is not fixed is of no encoding of its own: its
  # encoding (`enc`) is US-ASCII, and it is compiled for the encoding of each
  # ASCII compatible string it is matched to.
  class Regexp
    # The error codes that an escape of bytes or of a code out of ASCII gives
    # in US-ASCII.
    ERRS_OF_NON_ASCII_ESCAPES = [ # :nodoc:
      ErrorCode::INVALID_ESCAPED_BYTE_SEQUENCE,
      ErrorCode::INCOMPLETE_ESCAPED_BYTE_SEQUENCE,
      ErrorCode::INVALID_CODE_POINT,
      ErrorCode::CODE_POINT_OUT_OF_RANGE,
    ].freeze

    # The encoding of the pattern (US-ASCII for a pattern whose encoding is
    # not fixed), the number of its capture groups, and the numbers of the
    # groups of each name (by the bytes of the name).
    attr_reader :enc, :num_capture_groups, :names

    # The pattern `pattern` (a String of its bytes) in the encoding `enc` (a
    # `Naraku::Encoding`), parsed and compiled. Raises `Naraku::ParseError`
    # for an error of the pattern. Its compilations, for its encoding and for
    # those of the strings it is matched to, read the encodings from
    # `encoding_cache` (a `Naraku::C::EncodingCache`, see
    # `Naraku::Compiler.compile`), which the pattern keeps.
    #
    # `optimize: false` compiles the programs without the optimizations (for
    # the tests that compare the matchings with and without them).
    # `implementation` is that of the compiler (`:c` by default, or `:ruby`),
    # and `match_limits` and `match_options` are the limits and the options of
    # the matchings that the host gives to the compiler (see
    # `Naraku::Compiler.compile`); the other options are those of the parser,
    # with the limits of reading the pattern, of parsing and of compiling
    # (e.g., `max_nfa_size_limit`), which the parser keeps for the compiler.
    def initialize(pattern, enc, encoding_cache, fixed_encoding: false, no_encoding: false, optimize: true,
                   implementation: :c, match_limits: nil, match_options: nil, **parser_options)
      @encoding_cache = encoding_cache
      @optimize = optimize
      @compile_options = { implementation:, match_limits:, match_options: }
      @pattern = pattern.b
      enc, fixed_encoding = parse(@pattern, enc, fixed_encoding, no_encoding, parser_options)
      @num_capture_groups = @result.num_capture_groups
      entries = @result.capture_entries
      @names = @result.capture_names_map.to_h { |name, index| [name.b.freeze, entries[index].capture_nums.sort.freeze] }
                                        .freeze
      @fixed_encoding = fixed_encoding || !enc.ascii_compatible? || !compiles_for_ascii?
      @enc = @fixed_encoding ? enc : Encoding::US_ASCII
      @programs = { @enc => compile(@enc) }
    end

    # Whether the encoding of the pattern is fixed (see the class).
    def fixed_encoding? = @fixed_encoding

    # When the matchings use the memo table (`Program#memo_mode=`): `:auto`
    # by default, `:always` for the tests.
    def memo_mode=(mode) # :nodoc:
      @memo_mode = mode
      @programs.each_value { it.memo_mode = mode }
    end

    # How the matchings run (`Program#engine=`): `:auto` by default, `:pike`
    # and `:dfa` for the tests.
    def engine=(engine) # :nodoc:
      @engine = engine
      @programs.each_value { it.engine = engine }
    end

    # The limit of the memory of each DFA (`Program#dfa_cache_size=`, for the
    # tests).
    def dfa_cache_size=(bytes) # :nodoc:
      @dfa_cache_size = bytes
      @programs.each_value { it.dfa_cache_size = bytes }
    end

    # The program for `enc` (for the tests).
    def program(enc = @enc) = @programs[enc] ||= compile(enc) # :nodoc:

    # `Regexp.linear_time?`: whether the compiler has memoized the whole pattern
    # (the memo table is used at every memo location, with the keys of all the
    # locations for each position within `max_linear_memo_keys_per_char`, no key
    # depends on the value of a group (as on that of a group set in a
    # lookaround, which the check of an empty iteration compares, e.g.,
    # `(?=(a))*`), and the pattern has no construction that the memoization does
    # not cover: a back reference, a call, an absence operator, a condition with
    # a level), or the pattern is `(**no_backtrack)`. It does not promise a time
    # linear in the length of the string: the time of a counted repetition at a
    # position may grow with its bounds (e.g., `\A(?:a|aa){2,10000}c` on a
    # string near the upper bound).
    def linear_time? = program.linear_time?

    # The match of `string` in the encoding `enc` from `pos` exactly, or
    # `nil`. `\G` matches at `begin_of_matching`.
    def match_at(string, enc, pos, begin_of_matching: pos)
      to_match(program_for(string, enc).match_at(string.b, pos, begin_of_matching))
    end

    # Searches `string` in the encoding `enc` from `start` to its end: the
    # match from the first position that matches. `\G` matches at `start`.
    def search(string, enc, start = 0, direction: :forward)
      raise NotImplementedError, 'the backward search' unless direction == :forward

      to_match(program_for(string, enc).search(string.b, start, start))
    end

    # The successive matches of `string` in the encoding `enc` from `start`,
    # as `gsub`, `scan` and `split` take them (an Enumerator without a
    # block). Each search begins where the previous match ended; after a match
    # that read nothing, one character after it. A match of the same range
    # as the previous one is not taken. `\G` matches where the previous match
    # ended. The searches after the first keep the records of the memo table
    # (`Naraku::Program#search_again`): they are on the same bytes.
    def matches(string, enc, start = 0)
      return enum_for(__method__, string, enc, start) unless block_given?

      prog = program_for(string, enc)
      bytes = string.b
      begin_of_matching = start
      previous = nil
      search = :search
      while (match = to_match(prog.public_send(search, bytes, start, begin_of_matching)))
        search = :search_again
        yield match unless match.range == previous
        previous = match.range
        begin_of_matching = match.end
        if match.end == match.tried_at
          break if match.end == bytes.bytesize

          start = match.end + char_length(enc, bytes, match.end)
        else
          start = match.end
        end
      end
    end

    private

    # Parses the pattern in `enc`. In an encoding without the codes of
    # Unicode, a Unicode escape of a character out of ASCII makes the pattern
    # one of UTF-8, its encoding fixed, unless its encoding is fixed or of no
    # encoding, or it writes other characters out of ASCII. Returns the
    # encoding and whether it is fixed.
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

    def compile(enc)
      prog = Compiler.compile(@pattern, @result, enc, @encoding_cache, optimize: @optimize, **@compile_options)
      prog.memo_mode = @memo_mode if @memo_mode
      prog.engine = @engine if @engine
      prog.dfa_cache_size = @dfa_cache_size if @dfa_cache_size
      prog
    end

    # Whether the pattern compiles for US-ASCII, reading ASCII only: the
    # characters, the ranges and the strings it writes, and the characters of
    # its names. It is compiled only if it reads ASCII only (a string of a
    # class out of ASCII does not encode in US-ASCII).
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

    # The codes of a name of `\N{...}` in US-ASCII (an error if it has none).
    def char_name_codes(written, node = written)
      ascii_names.char_name(written.name, written.name_offset, written.name_length, charset_mode_of(node),
                            node.string_escapes?)[1]
    end

    # The code of the end of a range of a class in US-ASCII.
    def range_end_code(range, node)
      return range.end_code unless range.end_name

      ascii_names.range_end(range.end_name, range.end_name_offset, range.end_name_length, charset_mode_of(node),
                            node.string_escapes?)
    end

    # The charset mode of `node` as the compiler takes it (`nk_charset_mode_t`).
    def charset_mode_of(node) = Compiler::Tree.c_value(:CHARSET, node.charset_mode)

    def ascii_names
      @ascii_names ||= Compiler::Names.new(Encoding::US_ASCII.c_encoding)
    end

    # The program for the encoding the string is matched in (as `re.c`
    # decides it).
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

    def char_length(enc, bytes, pos)
      enc.next_char(bytes.byteslice(pos, bytes.bytesize - pos)).len
    end
  end
end
