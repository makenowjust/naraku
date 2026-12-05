# frozen_string_literal: true

module Naraku
  # The compiler of a pattern, from the tree of the parser
  # (`Naraku::Parser#parse`) to a program of the matching (`Naraku::Program`)
  # for an encoding: the tree is made the IR (`Builder`), then the IR is
  # lowered to the instructions of the virtual machine (`Lowering`).
  #
  # It is written in Ruby for now, to be moved to C: it keeps its parts in
  # arrays referred to by indices, and takes the computations of the
  # encodings from `Naraku::Encoding`.
  class Compiler
    # The largest code of the sets of all the characters.
    MAX_CODE = 0xFFFF_FFFF # :nodoc:

    NEWLINE = 0x0A # :nodoc:

    # The limits of compiling (of `nk_pattern_limits_t`; the others are the
    # limits of parsing, which the parser takes).
    COMPILE_LIMITS = %i[max_nfa_size].freeze

    # Compiles the tree `tree` of `parser` for `enc`. An error of the pattern
    # is a `Naraku::ParseError`; a construction that the compiler does not
    # have yet is a `NotImplementedError`. With `optimize: false`, the
    # program is made without the optimizations (for the tests that compare
    # the matchings with and without them). The host gives the limits of
    # compiling (`pattern_limits`, a Hash by the names of the fields of
    # `nk_pattern_limits_t` in `COMPILE_LIMITS`), and the limits and the
    # options of the matchings that the program keeps (`match_limits` and
    # `match_options`, Hashes by the names of the fields of
    # `nk_match_limits_t` and of `nk_match_options_t`), each `nil` for the
    # defaults: the execution settings written at the head of the pattern
    # lower the limits and set the options (see `program_settings`). The
    # other options are those of `Lowering.new`.
    def self.compile(parser, tree, enc, **) = new(parser, enc, **).compile(tree)

    def initialize(parser, enc, optimize: true, pattern_limits: nil, match_limits: nil, match_options: nil, **options)
      unknown = (pattern_limits || {}).keys - COMPILE_LIMITS
      raise ArgumentError, "unknown limits of compiling: #{unknown.join(', ')}" unless unknown.empty?

      @parser = parser
      @enc = enc
      @optimize = optimize
      @pattern_limits = pattern_limits || {}
      @match_limits = match_limits || {}
      @match_options = match_options || {}
      @options = options
    end

    def compile(tree) # :nodoc:
      settings = @parser.execution_settings
      lowering = Lowering.new(build(tree), optimize: @optimize, max_nfa_size: max_nfa_size(settings), **@options)
      args = lowering.lower(@enc)
      check_execution_settings(settings, lowering, args.last, args[-3][2])
      Program.new(*args, program_settings(settings))
    end

    # The IR of the tree (for the tests).
    def build(tree)
      Builder.new(@enc, self, optimize: @optimize).build_pattern(tree, @parser.num_capture_groups)
    end

    # Raises an error of the pattern at a span of it.
    def raise_at(error_code, offset, length) # :nodoc:
      raise ParseError.new(@parser, error_code, offset, length)
    end

    private

    # The limit of the size of the NFA: the host's, or the one written at the
    # head of the pattern if it is smaller.
    def max_nfa_size(settings)
      host = @pattern_limits.fetch(:max_nfa_size, Program::DEFAULT_MAX_NFA_SIZE)
      settings[:max_nfa_size] ? [host, settings[:max_nfa_size]].min : host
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

    # Raises an error of the pattern for an execution setting at its head
    # that the program does not meet: `(**no_backtrack)` without an NFA (for
    # a construction that needs backtracking, or an NFA larger than its
    # limit), and `(**must_be_memoizable)` on a pattern that the compiler
    # cannot memoize so that `linear_time?` is true. The span is the whole
    # pattern.
    def check_execution_settings(settings, lowering, nfa, memo_linear)
      span = [0, @parser.pattern.bytesize]
      if settings[:no_backtrack] && nfa.nil?
        raise_at(lowering.nfa_too_large? ? ErrorCode::NFA_SIZE_LIMIT_EXCEEDED : ErrorCode::BACKTRACKING_REQUIRED, *span)
      end
      raise_at(ErrorCode::NOT_MEMOIZABLE, *span) if settings[:must_be_memoizable] && !memo_linear
    end

    # An error of the pattern that a part of the compiler translated to C
    # raises (in C, the error code returned with the span in the context of
    # the compiler): the code (`Naraku::ErrorCode`) and the span, which the
    # caller in Ruby makes a `ParseError` by `raise_at`.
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
require_relative 'compiler/memo_locations'
require_relative 'compiler/nullable'
require_relative 'compiler/recursion_at_same_position'
require_relative 'compiler/inlined_calls'
require_relative 'compiler/char_sets'
require_relative 'compiler/class_set'
require_relative 'compiler/ir'
require_relative 'compiler/first_bytes'
require_relative 'compiler/tree_rewrites'
require_relative 'compiler/lengths'
require_relative 'compiler/prefilter'
require_relative 'compiler/builder'
require_relative 'compiler/alphabet'
require_relative 'compiler/automaton'
require_relative 'compiler/lowering'
