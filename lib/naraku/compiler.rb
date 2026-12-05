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

    # Compiles the tree `tree` of `parser` for `enc`. An error of the pattern
    # is a `Naraku::ParseError`; a construction that the compiler does not
    # have yet is a `NotImplementedError`. With `optimize: false`, the
    # program is made without the optimizations (for the tests that compare
    # the matchings with and without them); `match_limits` is the limits of
    # the matchings that the program keeps, a Hash by the names of the fields
    # of `nk_match_limits_t` (`nil` for the defaults); the other options are
    # those of `Lowering.new`.
    def self.compile(parser, tree, enc, **) = new(parser, enc, **).compile(tree)

    def initialize(parser, enc, optimize: true, match_limits: nil, **options)
      @parser = parser
      @enc = enc
      @optimize = optimize
      @match_limits = match_limits
      @options = options
    end

    def compile(tree) # :nodoc:
      Program.new(*Lowering.new(build(tree), optimize: @optimize, **@options).lower(@enc), @match_limits)
    end

    # The IR of the tree (for the tests).
    def build(tree)
      Builder.new(@enc, self, optimize: @optimize).build_pattern(tree, @parser.num_capture_groups)
    end

    # Raises an error of the pattern at a span of it.
    def raise_at(error_code, offset, length) # :nodoc:
      raise ParseError.new(@parser, error_code, offset, length)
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
