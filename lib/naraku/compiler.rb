# frozen_string_literal: true

module Naraku
  # The compiler of a pattern, from the tree of the parser to a
  # `Naraku::Program` for an encoding.
  # @defgroup compile Compiling
  # @group compile
  class Compiler
    # @nodoc
    MAX_CODE = 0xFFFF_FFFF

    # @nodoc
    NEWLINE = 0x0A

    # The implementations of the compiler, which make the same programs: `:c`,
    # the C translated by Kikyo, and `:ruby`.
    IMPLEMENTATIONS = %i[c ruby].freeze

    # Compiles the tree of `result`, the `Naraku::ParseResult` of `pattern`,
    # for `enc`, raising a `Naraku::ParseError` for an error of the pattern.
    # The caller reuses `encoding_cache` across compilations. `fast_compile`
    # leaves out the automata, the memoization and the prefilter but one of
    # the first bytes alone, with `optimize` and of a pattern that the lowering
    # without the IR takes; any other pattern has the full compile.
    # @rbs (String pattern, ParseResult result, Encoding enc, C::EncodingCache? encoding_cache, ?implementation: :c | :ruby,
    #       ?optimize: bool, ?fast_compile: bool, ?match_limits: MatchLimits,
    #       ?match_options: { ?memo_table: :auto | :keep_all | :evict | :none, ?upgrade_len: Integer, ?upgrade_ticks: Integer }?,
    #       ?no_backtrack: bool, ?must_be_memoizable: bool, ?max_linear_memo_keys_per_char: Integer) -> Program
    def self.compile(pattern, result, enc, encoding_cache, **) = new(pattern, result, enc, encoding_cache, **).compile

    # @nodoc
    def initialize(pattern, result, enc, encoding_cache, implementation: :c, optimize: true, fast_compile: false, # rubocop:disable Metrics/ParameterLists
                   match_limits: MatchLimits::DEFAULT, match_options: nil, no_backtrack: false, must_be_memoizable: false,
                   max_linear_memo_keys_per_char: Lowering::DEFAULT_MAX_LINEAR_MEMO_KEYS_PER_CHAR)
      raise ArgumentError, "unknown implementation: #{implementation.inspect}" unless IMPLEMENTATIONS.include?(implementation)

      @pattern = pattern
      @result = result
      @enc = enc
      @encoding_cache = encoding_cache
      @implementation = implementation
      @optimize = optimize
      @fast_compile = fast_compile
      @match_limits = match_limits
      @match_options = match_options || {}
      @no_backtrack = no_backtrack
      @must_be_memoizable = must_be_memoizable
      @max_linear_memo_keys_per_char = max_linear_memo_keys_per_char
    end

    # @nodoc
    def compile
      if @implementation == :c
        options = c_options(Program.settings_of(match_limits: @match_limits, match_options: @match_options))
        return Program.new(@enc, @encoding_cache) do
          C::Program.allocate.tap { Internal::Compiler.program_of(@result.c_result, @enc.c_encoding, @encoding_cache, options, it) }
        end
      end

      settings = pipeline_settings
      program = single_walk?(settings) && single_walk_program
      return program if program

      lowered_program(settings)
    rescue PatternError => e
      raise_at(e.code, e.offset, e.length)
    end

    # @nodoc
    def build
      nodes, exprs = checked_flat_nodes
      Pipeline.build(nodes, exprs, @enc.c_encoding, @encoding_cache, @result.num_capture_groups, @optimize, @pattern.bytesize)
    rescue PatternError => e
      raise_at(e.code, e.offset, e.length)
    end

    # @nodoc
    def raise_at(error_code, offset, length)
      raise ParseError.new(error_code, offset, length, pattern: @pattern, enc: @enc, warnings: @result.warnings,
                                                       execution_settings: @result.execution_settings, limits: @result.limits)
    end

    private

    # The program that the C of the program makes from the arrays that the
    # lowering writes and those of its IR.
    def lowered_program(settings)
      nodes, exprs = checked_flat_nodes
      enc = @enc.c_encoding
      num_captures = @result.num_capture_groups
      options = c_options(Program.settings_of(match_limits: @match_limits, match_options: @match_options))
      Program.new(@enc, @encoding_cache) do
        C::Program.allocate.tap do |program|
          if Pipeline.tree_lowering?(nodes, settings)
            lowering = Pipeline.lower_tree(nodes, exprs, enc, @encoding_cache, num_captures, settings)
            Internal::Compiler.program_of_tree_lowering(@result.c_result, enc, options, lowering, program)
          else
            ir = Pipeline.compile(nodes, exprs, enc, @encoding_cache, num_captures, settings)
            lowering = Pipeline.lower(ir, enc, @encoding_cache, settings)
            Internal::Compiler.program_of_lowering(@result.c_result, enc, options, settings.no_backtrack, lowering, program)
          end
        end
      end
    end

    # As `ink_single_walk_allowed` of the C.
    def single_walk?(settings)
      settings.fast_compile && settings.optimize && !settings.no_backtrack && !settings.must_be_memoizable &&
        [Scheme::UTF_8, Scheme::US_ASCII, Scheme::SINGLE_BYTE].include?(@enc.scheme)
    end

    # The program of the single-walk compile, made by the C of the program
    # from the arrays that the walk writes; nil if it does not take the
    # pattern.
    def single_walk_program
      nodes = Internal::Compiler.parse_result_flat_nodes(@result.c_result)
      exprs = Internal::Compiler.parse_result_flat_class_exprs(@result.c_result)
      bounds = SingleWalk.bounds(nodes, exprs)
      return nil unless bounds.kinds && [bounds.units, bounds.strs + 1, bounds.sets].all? { it <= IR::MAX_PARTS }

      parts = SingleWalk::Parts.new(
        Array.new(bounds.units) { { words: [0, 0] } }, Array.new(bounds.strs) { { offset: 0, len: 0 } }, Array.new(bounds.bytes, 0),
        Array.new(bounds.ranges, 0), Array.new(bounds.sets, 0), Array.new(bounds.peeks) { SingleWalk::Peek.new(0, 0, 0, 0) },
        Array.new(bounds.warnings) { SingleWalk::Warning.new(0, 0, 0) },
        Array.new(bounds.frames) { SingleWalk::Frame.new(0, 0, 0, 0, 0, false, 0, 0) },
        Array.new(bounds.class_frames) { SingleWalk::ClassFrame.new(0, 0) },
        Array.new(bounds.groups) { SingleWalk::Group.new(0, 0) }, Array.new(bounds.peeks) { SingleWalk::Waiting.new(0, 0) }
      )
      walked = SingleWalk.walk(nodes, exprs, parts)
      return nil if walked.nil?

      options = c_options(Program.settings_of(match_limits: @match_limits, match_options: @match_options))
      Program.new(@enc, @encoding_cache) do
        C::Program.allocate.tap { Internal::Compiler.single_walk_program(@result.c_result, @enc.c_encoding, options, parts, walked, it) }
      end
    end

    def checked_flat_nodes
      nodes = Internal::Compiler.parse_result_flat_nodes(@result.c_result)
      exprs = Internal::Compiler.parse_result_flat_class_exprs(@result.c_result)
      Pipeline.check(nodes, exprs, @enc.c_encoding, @encoding_cache, false)
      [nodes, exprs]
    end

    # The settings of the host, which the C tightens by those at the head of
    # the pattern.
    def c_options(settings)
      {
        optimize: @optimize, fast_compile: @fast_compile, max_linear_memo_keys_per_char: @max_linear_memo_keys_per_char,
        match_limits: settings[:match_limits], match_options: settings[:match_options], no_backtrack: @no_backtrack,
        must_be_memoizable: @must_be_memoizable
      }
    end

    def pipeline_settings(checks: true)
      settings = @result.execution_settings
      Pipeline::Settings.new(
        optimize: @optimize,
        fast_compile: @fast_compile && !upgrades_at_start?(settings),
        max_nfa_size: @result.limits.max_nfa_size,
        max_linear_memo_keys_per_char: @max_linear_memo_keys_per_char,
        no_backtrack: checks && (@no_backtrack || settings.fetch(:no_backtrack, false)),
        must_be_memoizable: checks && (@must_be_memoizable || settings.fetch(:must_be_memoizable, false)),
        pattern_length: @pattern.bytesize
      )
    end

    def upgrade_options(settings)
      options = { upgrade_len: C::DEFAULT_UPGRADE_LEN, upgrade_ticks: C::DEFAULT_UPGRADE_TICKS }.merge(@match_options.slice(:upgrade_len, :upgrade_ticks))
      options.merge(settings.slice(:upgrade_len, :upgrade_ticks))
    end

    # The matchings upgrade the fast compile from the start.
    def upgrades_at_start?(settings) = upgrade_options(settings).value?(0)

    # @nodoc
    class PatternError < StandardError
      attr_reader :code, :offset, :length

      def initialize(code, offset, length)
        super("the error #{code} of the pattern at #{offset}")
        @code = code
        @offset = offset
        @length = length
      end
    end
  end
end
