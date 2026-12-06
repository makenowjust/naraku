# frozen_string_literal: true

module Naraku
  # The compiler of a pattern, from the tree of the parser
  # (`Naraku::Parser#parse`) to a program of the matching (`Naraku::Program`)
  # for an encoding: the tree of the compiler (`Tree`) is made of the tree of
  # the parser, and then compiled by the stages of `Pipeline` (the IR built
  # of it, and lowered to the instructions of the virtual machine).
  #
  # The compiler has two implementations of the same stages, which make the
  # same programs and raise the same errors: `:c`, the C translated from the
  # Ruby by Kikyo (kikyo/README.md), on the tree of the parser of C, through
  # the extension (`Naraku::Internal.program_of`); and `:ruby`, the Ruby of
  # lib/naraku/compiler, on the tree of the parser as Hashes. The merging of
  # the limits and the options of the matchings (`program_settings`) is in
  # Ruby for both.
  class Compiler
    # The largest code of the sets of all the characters.
    MAX_CODE = 0xFFFF_FFFF # :nodoc:

    NEWLINE = 0x0A # :nodoc:

    # The implementations of the compiler.
    IMPLEMENTATIONS = %i[c ruby].freeze

    # :call-seq:
    #   compile(parser, tree, enc, implementation: :c, optimize: true, **options) -> Naraku::Program
    #
    # Compiles the tree `tree` of `parser` for `enc` with the implementation
    # `implementation:` (`:c` by default, or `:ruby`). An error of the pattern
    # is a `Naraku::ParseError`. With `optimize: false`, the program is made
    # without the optimizations (for the tests that compare the matchings
    # with and without them). The limits of compiling are those that the
    # parser keeps (`Naraku::Parser#limits`: the host gives them to the
    # parser, as `max_nfa_size_limit`, and the head of the pattern lowers
    # them), and `max_linear_memo_keys_per_char:`, the most keys of the memo
    # locations for each position of a program memoized so that its
    # `linear_time?` is true. The host gives the limits and the options of the
    # matchings that the program keeps (`match_limits` and `match_options`,
    # Hashes by the names of the fields of `nk_match_limits_t` and of
    # `nk_match_options_t`), each `nil` for the defaults: the execution
    # settings written at the head of the pattern lower the limits and set
    # the options.
    def self.compile(parser, tree, enc, **) = new(parser, enc, **).compile(tree)

    # :nodoc:
    def initialize(parser, enc, implementation: :c, optimize: true, match_limits: nil, match_options: nil,
                   max_linear_memo_keys_per_char: Lowering::DEFAULT_MAX_LINEAR_MEMO_KEYS_PER_CHAR)
      raise ArgumentError, "unknown implementation: #{implementation.inspect}" unless IMPLEMENTATIONS.include?(implementation)

      @parser = parser
      @enc = enc
      @implementation = implementation
      @optimize = optimize
      @match_limits = match_limits || {}
      @match_options = match_options || {}
      @max_linear_memo_keys_per_char = max_linear_memo_keys_per_char
    end

    # The program of the tree `tree` of the parser: the C compiles the tree of
    # C that the parser keeps, of which `tree` was made, and the Ruby `tree`.
    def compile(tree) # :nodoc:
      settings = program_settings(@parser.execution_settings)
      if @implementation == :c
        options = c_options(Program.settings_of(settings))
        return Program.new(@enc) { Internal.program_of(@parser.c_root, @enc, options, it) }
      end

      lowering, memo = Pipeline.compile(Tree.of(tree).first, @enc, @parser.num_capture_groups, pipeline_settings)
      Program.new(@enc, *lowering.program_args(memo), settings)
    rescue PatternError => e
      raise_at(e.code, e.offset, e.length)
    end

    # The arguments of `Naraku::Program.new` after the encoding of the program
    # of the tree `tree` (as `compile` compiles it), without the checks of the
    # execution settings (for the tests).
    def lower(tree) # :nodoc:
      return Program.args_of(Internal.lower(@parser.c_root, @enc, c_options({}))) if @implementation == :c

      settings = pipeline_settings(checks: false)
      lowering, memo = Pipeline.compile(Tree.of(tree).first, @enc, @parser.num_capture_groups, settings)
      lowering.program_args(memo)
    rescue PatternError => e
      raise_at(e.code, e.offset, e.length)
    end

    # The IR of the tree of the parser `root`, by the Ruby (for the tests).
    def build(root) # :nodoc:
      Pipeline.build(Tree.of(root).first, @enc, @parser.num_capture_groups, @optimize)
    rescue PatternError => e
      raise_at(e.code, e.offset, e.length)
    end

    # Raises an error of the pattern at a span of it.
    def raise_at(error_code, offset, length) # :nodoc:
      raise ParseError.new(@parser, error_code, offset, length)
    end

    private

    # The options of a compilation in C (`ink_compile_options_t`), with the
    # limits and the options of the matchings of `settings` (as
    # `Naraku::Program.settings_of` gives them).
    def c_options(settings)
      {
        optimize: @optimize, max_linear_memo_keys_per_char: @max_linear_memo_keys_per_char,
        match_limits: settings[:match_limits], match_options: settings[:match_options]
      }
    end

    # The settings of the stages (`Pipeline::Settings`) of the pattern of the
    # parser, with the execution settings written at its head that the
    # compiler checks, unless `checks` is false.
    def pipeline_settings(checks: true)
      settings = @parser.execution_settings
      Pipeline::Settings.new(
        optimize: @optimize,
        max_nfa_size: @parser.limits.fetch(:max_nfa_size),
        max_linear_memo_keys_per_char: @max_linear_memo_keys_per_char,
        no_backtrack: checks && settings.fetch(:no_backtrack, false),
        must_be_memoizable: checks && settings.fetch(:must_be_memoizable, false),
        pattern_length: @parser.pattern.bytesize
      )
    end

    # The settings of the program (see `Naraku::Program.new`): the limits of
    # its matchings, those of the host (over `Program::DEFAULT_MATCH_LIMITS`)
    # with each one written at the head of the pattern in its place if it is
    # smaller (`match_timeout_ns` 0 is no timeout, larger than any); the
    # strategy of the memo table written there, or else the host's; and
    # whether the program does not backtrack (`(**no_backtrack)`).
    def program_settings(settings)
      limits = Program::DEFAULT_MATCH_LIMITS.merge(@match_limits)
      limits.each do |field, host|
        written = settings[field]
        next if written.nil?

        limits[field] = field == :match_timeout_ns && host.zero? ? written : [host, written].min
      end
      options = { memo_table: :auto }.merge(@match_options)
      options[:memo_table] = settings[:memo_table] if settings.key?(:memo_table)
      { match_limits: limits, match_options: options, no_backtrack: settings.fetch(:no_backtrack, false) }
    end

    # An error of the pattern that a part of the compiler raises (in C, the
    # error code returned with the span in the context of the compiler): the
    # code (`Naraku::ErrorCode`) and the span, which the caller in Ruby makes
    # a `ParseError` by `raise_at`.
    class PatternError < StandardError # :nodoc:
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

require_relative 'compiler/code_ranges'
require_relative 'compiler/names'
require_relative 'compiler/case_folds'
require_relative 'compiler/ir'
require_relative 'compiler/pass/ir/memo_locations'
require_relative 'compiler/tree'
require_relative 'compiler/pass/tree/nullable'
require_relative 'compiler/pass/tree/recursion_at_same_position'
require_relative 'compiler/pass/tree/inlined_calls'
require_relative 'compiler/char_sets'
require_relative 'compiler/class_set'
require_relative 'compiler/pass/ir/first_bytes'
require_relative 'compiler/pass/tree/tree_rewrites'
require_relative 'compiler/pass/ir/lengths'
require_relative 'compiler/pass/ir/prefilter'
require_relative 'compiler/pass/build'
require_relative 'compiler/pass/ir/alphabet'
require_relative 'compiler/pass/ir/automaton'
require_relative 'compiler/pass/lower'
require_relative 'compiler/pipeline'
