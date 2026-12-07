# frozen_string_literal: true

module Naraku
  # The compiler of a pattern, from the tree of the parser to a
  # `Naraku::Program` for an encoding.
  #
  # It has two implementations that make the same programs and raise the same
  # errors: `:c`, the C translated from the Ruby by Kikyo, and `:ruby`, the
  # Ruby of lib/naraku/compiler.
  class Compiler
    # The largest code of the sets of all the characters.
    MAX_CODE = 0xFFFF_FFFF # :nodoc:

    NEWLINE = 0x0A # :nodoc:

    # The implementations of the compiler.
    IMPLEMENTATIONS = %i[c ruby].freeze

    OPCODES = Program::INSNS.each_with_index.to_h { |(name, _), op| [name, op] }.freeze # :nodoc:

    # :call-seq:
    #   compile(pattern, result, enc, encoding_cache, implementation: :c, optimize: true, **options) -> Naraku::Program
    #
    # Compiles the tree of `result`, the `Naraku::ParseResult` of `pattern`,
    # for `enc`. `encoding_cache` is a `Naraku::C::EncodingCache` that the
    # caller makes and reuses across compilations. An error of the pattern is a
    # `Naraku::ParseError`. With `optimize: false`, the program is made without
    # the optimizations. `max_linear_memo_keys_per_char:` is the most keys of
    # the memo locations for each position of a program memoized so that its
    # `linear_time?` is true. `match_limits` and `match_options` are Hashes by
    # the names of the fields of `nk_match_limits_t` and `nk_match_options_t`;
    # the execution settings at the head of the pattern lower the limits and set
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

    # The arguments of `Naraku::Program.new` after the encoding, without the
    # checks of the execution settings (for the tests).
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

    def raise_at(error_code, offset, length) # :nodoc:
      raise ParseError.new(error_code, offset, length, pattern: @pattern, enc: @enc, warnings: @result.warnings,
                                                       execution_settings: @result.execution_settings, limits: @result.limits)
    end

    private

    def tree = Tree.of(@result.tree).first

    # The options of a compilation in C (`ink_compile_options_t`).
    def c_options(settings)
      {
        optimize: @optimize, max_linear_memo_keys_per_char: @max_linear_memo_keys_per_char,
        match_limits: settings[:match_limits], match_options: settings[:match_options]
      }
    end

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

    # The arguments of `Naraku::Program.new` after the encoding, as
    # `ink_program_of` makes them in C.
    def program_args(lowered)
      insns = lowered.insns.flat_map { |op, a, b, c| [OPCODES.fetch(op), a, b, c] }
      [insns, lowered.strs, lowered.fold_strs, lowered.folds, lowered.sets.map { |ranges| ranges.flat_map { [it.first, it.last] } }, lowered.group_lists,
       repeats_args(lowered), lowered.num_atomics, lowered.num_looks, lowered.num_shortest_matches,
       lowered.num_captures, memo_args(lowered), lowered.prefilter, lowered.nfa && nfa_args(lowered.nfa)]
    end

    def repeats_args(lowered) = lowered.repeats.zip(lowered.repeat_exits).flat_map { |repeat, exit| [*repeat, exit] }

    def memo_args(lowered)
      locations, deps, linear = lowered.memo
      absences = lowered.absences
      [locations.flatten, deps.flatten, linear, lowered.memo_backward, absences && absences_args(absences)]
    end

    # The states are flattened, each `[op, arg, next]` with `op` an
    # `ink_nfa_op_t`.
    def nfa_args(nfa)
      states, start, search_start, reverse_states, reverse_start, alphabet = nfa
      [states_args(states), start, search_start, states_args(reverse_states), reverse_start, alphabet]
    end

    def absences_args(absences)
      flags_and_starts, forward_states, backward_states, alphabet = absences
      [flags_and_starts.flatten, states_args(forward_states), states_args(backward_states), alphabet]
    end

    def states_args(states) = states.flat_map(&:itself)

    # A limit written at the head of the pattern replaces the host's only if
    # it is smaller (`match_timeout_ns` 0 is no timeout, larger than any).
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
    # error code returned with the span in the context of the compiler).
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
