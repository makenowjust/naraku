# frozen_string_literal: true

module Naraku
  # The compiler of a pattern, from the tree of the parser
  # (`Naraku::ParseResult#tree`) to a program of the matching (`Naraku::Program`)
  # for an encoding: the tree of the compiler (`Tree`) is made of the tree of
  # the parser, and then compiled by the stages of `Pipeline` (the IR built
  # of it, and lowered to the instructions of the virtual machine).
  #
  # The compiler has two implementations of the same stages, which make the
  # same programs and raise the same errors: `:c`, the C translated from the
  # Ruby by Kikyo (kikyo/README.md), on the tree of the parser of C, through
  # the extension (`Naraku::Internal.program_of`); and `:ruby`, the Ruby of
  # lib/naraku/compiler, on the tree of the parser as Ruby has it
  # (`Naraku::Node`). The merging of
  # the limits and the options of the matchings (`program_settings`) is in
  # Ruby for both.
  class Compiler
    # The largest code of the sets of all the characters.
    MAX_CODE = 0xFFFF_FFFF # :nodoc:

    NEWLINE = 0x0A # :nodoc:

    # The implementations of the compiler.
    IMPLEMENTATIONS = %i[c ruby].freeze

    # The opcodes of the instructions, by their names (tools/lib/engine_insns.rb).
    OPCODES = Program::INSNS.each_with_index.to_h { |(name, _), op| [name, op] }.freeze # :nodoc:

    # :call-seq:
    #   compile(pattern, result, enc, encoding_cache, implementation: :c, optimize: true, **options) -> Naraku::Program
    #
    # Compiles the tree of `result`, the `Naraku::ParseResult` of the pattern
    # `pattern` (a String, `Naraku.parse`), for `enc` with the implementation
    # `implementation:` (`:c` by default, or `:ruby`). The ranges, the strings
    # and the classes of case folding of the encoding are read from
    # `encoding_cache` (a `Naraku::C::EncodingCache` that the caller makes and
    # gives to its compilations), which keeps those that it builds. An error of the pattern
    # is a `Naraku::ParseError`. With `optimize: false`, the program is made
    # without the optimizations (for the tests that compare the matchings
    # with and without them). The limits of compiling are those of `result`
    # (`Naraku::ParseResult#limits`: the host gives them to the parser, as
    # `limits:`, and the head of the pattern lowers them), and
    # `max_linear_memo_keys_per_char:`, the most keys of the memo
    # locations for each position of a program memoized so that its
    # `linear_time?` is true. The host gives the limits and the options of the
    # matchings that the program keeps (`match_limits` and `match_options`,
    # Hashes by the names of the fields of `nk_match_limits_t` and of
    # `nk_match_options_t`), each `nil` for the defaults: the execution
    # settings written at the head of the pattern lower the limits and set
    # the options.
    def self.compile(pattern, result, enc, encoding_cache, **) = new(pattern, result, enc, encoding_cache, **).compile

    # :nodoc:
    def initialize(pattern, result, enc, encoding_cache, implementation: :c, optimize: true, match_limits: nil,
                   match_options: nil, max_linear_memo_keys_per_char: Lowering::DEFAULT_MAX_LINEAR_MEMO_KEYS_PER_CHAR)
      raise ArgumentError, "unknown implementation: #{implementation.inspect}" unless IMPLEMENTATIONS.include?(implementation)

      @pattern = pattern
      @result = result
      @enc = enc
      @encoding_cache = encoding_cache
      @implementation = implementation
      @optimize = optimize
      @match_limits = match_limits || {}
      @match_options = match_options || {}
      @max_linear_memo_keys_per_char = max_linear_memo_keys_per_char
    end

    # The program of the tree of the result: the C compiles the tree of C
    # that the result keeps (`Naraku::ParseResult#c_root`), of which the tree
    # was made, and the Ruby the tree.
    def compile # :nodoc:
      settings = program_settings(@result.execution_settings)
      if @implementation == :c
        options = c_options(Program.settings_of(settings))
        return Program.new(@enc) { Internal.program_of(@result.c_root, @enc.c_encoding, @encoding_cache, options, it) }
      end

      lowered = Pipeline.compile(tree, @enc.c_encoding, @encoding_cache, @result.num_capture_groups, pipeline_settings)
      Program.new(@enc, *program_args(lowered), settings)
    rescue PatternError => e
      raise_at(e.code, e.offset, e.length)
    end

    # The arguments of `Naraku::Program.new` after the encoding of the program
    # of the tree of the result (as `compile` compiles it), without the checks
    # of the execution settings (for the tests).
    def lower # :nodoc:
      return Program.args_of(Internal.lower(@result.c_root, @enc.c_encoding, @encoding_cache, c_options({}))) if @implementation == :c

      settings = pipeline_settings(checks: false)
      program_args(Pipeline.compile(tree, @enc.c_encoding, @encoding_cache, @result.num_capture_groups, settings))
    rescue PatternError => e
      raise_at(e.code, e.offset, e.length)
    end

    # The IR of the tree of the result, by the Ruby (for the tests).
    def build # :nodoc:
      Pipeline.build(tree, @enc.c_encoding, @encoding_cache, @result.num_capture_groups, @optimize)
    rescue PatternError => e
      raise_at(e.code, e.offset, e.length)
    end

    # Raises an error of the pattern at a span of it, with what the parser
    # read of the pattern.
    def raise_at(error_code, offset, length) # :nodoc:
      raise ParseError.new(error_code, offset, length, pattern: @pattern, enc: @enc, warnings: @result.warnings,
                                                       execution_settings: @result.execution_settings, limits: @result.limits)
    end

    private

    # The tree of the compiler (`Tree`) of the tree of the result.
    def tree = Tree.of(@result.tree).first

    # The options of a compilation in C (`ink_compile_options_t`), with the
    # limits and the options of the matchings of `settings` (as
    # `Naraku::Program.settings_of` gives them).
    def c_options(settings)
      {
        optimize: @optimize, max_linear_memo_keys_per_char: @max_linear_memo_keys_per_char,
        match_limits: settings[:match_limits], match_options: settings[:match_options]
      }
    end

    # The settings of the stages (`Pipeline::Settings`) of the pattern, with
    # the execution settings written at its head that the compiler checks,
    # unless `checks` is false.
    def pipeline_settings(checks: true)
      settings = @result.execution_settings
      Pipeline::Settings.new(
        optimize: @optimize,
        max_nfa_size: @result.limits.max_nfa_size,
        max_linear_memo_keys_per_char: @max_linear_memo_keys_per_char,
        no_backtrack: checks && settings.fetch(:no_backtrack, false),
        must_be_memoizable: checks && settings.fetch(:must_be_memoizable, false),
        pattern_length: @pattern.bytesize
      )
    end

    # The arguments of `Naraku::Program.new` after the encoding, of the
    # program lowered `lowered` (`Pipeline::Lowered`), of which the C makes
    # the program by `ink_program_of`: the instructions, the parts of the IR,
    # the memo locations, the prefilter, and the NFA.
    def program_args(lowered)
      insns = lowered.insns.flat_map { |op, a, b, c| [OPCODES.fetch(op), a, b, c] }
      [insns, lowered.strs, lowered.fold_strs, lowered.folds, lowered.sets.map { |ranges| ranges.flat_map { [it.first, it.last] } }, lowered.group_lists,
       repeats_args(lowered), lowered.num_atomics, lowered.num_looks, lowered.num_shortest_matches,
       lowered.num_captures, memo_args(lowered), lowered.prefilter, lowered.nfa && nfa_args(lowered.nfa)]
    end

    # The repetitions of the program lowered `lowered` as
    # `Naraku::Program.new` takes them: the bounds, whether the iterations
    # are checked for emptiness, and the exit of each in a row.
    def repeats_args(lowered) = lowered.repeats.zip(lowered.repeat_exits).flat_map { |repeat, exit| [*repeat, exit] }

    # The memo locations of the program lowered `lowered` as
    # `Naraku::Program.new` takes them: `[locations, deps, linear, backward,
    # absences]`, with how the matching finds the nearest ends of the
    # shortest matches of the absence operators while it uses the memo table
    # (`Automaton#absences`, or nil for none).
    def memo_args(lowered)
      locations, deps, linear = lowered.memo
      absences = lowered.absences
      [locations.flatten, deps.flatten, linear, lowered.memo_backward, absences && absences_args(absences)]
    end

    # The NFA of `Automaton#to_a` as `Naraku::Program.new` takes it: the
    # states each `[op, arg, next]` in a row, `op` a kind of
    # `ink_nfa_op_t` (`Naraku::Internal::NFA_CODE`, ...).
    def nfa_args(nfa)
      states, start, search_start, reverse_states, reverse_start, alphabet = nfa
      [states_args(states), start, search_start, states_args(reverse_states), reverse_start, alphabet]
    end

    # The automata of `Automaton#absences` as `Naraku::Program.new` takes
    # them: the flags and the starts of each absence operator in a row, and
    # the states as `nfa_args` has them.
    def absences_args(absences)
      flags_and_starts, forward_states, backward_states, alphabet = absences
      [flags_and_starts.flatten, states_args(forward_states), states_args(backward_states), alphabet]
    end

    def states_args(states) = states.flat_map(&:itself)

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
