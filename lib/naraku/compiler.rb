# frozen_string_literal: true

module Naraku
  # The compiler of a pattern, from the tree of the parser to a
  # `Naraku::Program` for an encoding.
  class Compiler
    MAX_CODE = 0xFFFF_FFFF # :nodoc:

    NEWLINE = 0x0A # :nodoc:

    # The implementations of the compiler, which make the same programs: `:c`,
    # the C translated by Kikyo, and `:ruby`.
    IMPLEMENTATIONS = %i[c ruby].freeze

    OPCODES = Program::INSNS.each_with_index.to_h { |(name, _), op| [name, op] }.freeze # :nodoc:

    # :call-seq:
    #   compile(pattern, result, enc, encoding_cache, implementation: :c, optimize: true, fast_compile: false, **options) -> Naraku::Program
    #
    # Compiles the tree of `result`, the `Naraku::ParseResult` of `pattern`,
    # for `enc`, raising a `Naraku::ParseError` for an error of the pattern.
    # `encoding_cache` is a `Naraku::C::EncodingCache` that the caller reuses
    # across compilations. `fast_compile` leaves out the automata, the memoization
    # and the prefilter but one of the first bytes alone, with `optimize` and of
    # a pattern that the lowering without the IR takes; any other pattern has
    # the full compile.
    def self.compile(pattern, result, enc, encoding_cache, **) = new(pattern, result, enc, encoding_cache, **).compile

    # :nodoc:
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

    def compile # :nodoc:
      if @implementation == :c
        options = c_options(Program.settings_of(match_limits: @match_limits, match_options: @match_options))
        return Program.new(@enc, @encoding_cache) do
          C::Program.allocate.tap { Internal.program_of(@result.c_result, @enc.c_encoding, @encoding_cache, options, it) }
        end
      end

      settings = pipeline_settings
      program = onepass?(settings) && onepass_program
      return program if program

      lowered = pipeline_compile(settings)
      Program.new(@enc, @encoding_cache, *program_args(lowered), program_settings(@result.execution_settings))
    rescue PatternError => e
      raise_at(e.code, e.offset, e.length)
    end

    # Without the checks of the execution settings.
    def lower # :nodoc:
      if @implementation == :c
        options = c_options(Program.settings_of(match_options: @match_options))
        return Program.args_of(Internal.lower(@result.c_result, @enc.c_encoding, @encoding_cache, options))
      end

      program_args(pipeline_compile(pipeline_settings(checks: false)))
    rescue PatternError => e
      raise_at(e.code, e.offset, e.length)
    end

    def build # :nodoc:
      nodes, exprs = checked_flat_nodes
      Pipeline.build(nodes, exprs, @enc.c_encoding, @encoding_cache, @result.num_capture_groups, @optimize)
    rescue PatternError => e
      raise_at(e.code, e.offset, e.length)
    end

    def raise_at(error_code, offset, length) # :nodoc:
      raise ParseError.new(error_code, offset, length, pattern: @pattern, enc: @enc, warnings: @result.warnings,
                                                       execution_settings: @result.execution_settings, limits: @result.limits)
    end

    private

    def pipeline_compile(settings)
      nodes, exprs = checked_flat_nodes
      enc = @enc.c_encoding
      num_captures = @result.num_capture_groups
      return Pipeline.compile_tree(nodes, exprs, enc, @encoding_cache, num_captures, settings) if Pipeline.tree_lowering?(nodes, settings)

      Pipeline.compile(nodes, exprs, enc, @encoding_cache, num_captures, settings)
    end

    # As `ink_onepass_allowed` of the C.
    def onepass?(settings)
      settings.fast_compile && settings.optimize && !settings.no_backtrack && !settings.must_be_memoizable &&
        [Scheme::UTF_8, Scheme::US_ASCII, Scheme::SINGLE_BYTE].include?(@enc.scheme)
    end

    # The program of the onepass compile, made by the C of the program from
    # the arrays that the walk writes; nil if it does not take the pattern.
    def onepass_program
      nodes = Internal.parse_result_flat_nodes(@result.c_result)
      exprs = Internal.parse_result_flat_class_exprs(@result.c_result)
      bounds = Onepass.bounds(nodes, exprs)
      return nil unless bounds.kinds && [bounds.units, bounds.strs + 1, bounds.sets].all? { it <= Pipeline::MAX_PARTS }

      parts = Onepass::Parts.new(
        Array.new(2 * bounds.units, 0), Array.new(2 * bounds.strs, 0), Array.new(bounds.bytes, 0),
        Array.new(bounds.ranges, 0), Array.new(bounds.sets, 0), Array.new(bounds.peeks) { Onepass::Peek.new(0, 0, false, 0) },
        Array.new(bounds.warnings) { Onepass::Warning.new(0, 0, 0) },
        Array.new(bounds.frames) { Onepass::Frame.new(0, 0, 0, 0, 0, false, 0, 0) },
        Array.new(bounds.class_frames) { Onepass::ClassFrame.new(0, 0) }
      )
      walked = Onepass.walk(nodes, exprs, parts)
      return nil if walked.nil?

      options = c_options(Program.settings_of(match_limits: @match_limits, match_options: @match_options))
      Program.new(@enc, @encoding_cache) do
        C::Program.allocate.tap { Internal.onepass_program(@result.c_result, @enc.c_encoding, options, parts, walked, it) }
      end
    end

    def checked_flat_nodes
      nodes = Internal.parse_result_flat_nodes(@result.c_result)
      exprs = Internal.parse_result_flat_class_exprs(@result.c_result)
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

    def nfa_args(nfa)
      states, start, search_start, reverse_states, reverse_start, reverse_search_start, alphabet = nfa
      [states_args(states), start, search_start, states_args(reverse_states), reverse_start, reverse_search_start,
       alphabet]
    end

    def absences_args(absences)
      flags_and_starts, forward_states, backward_states, alphabet = absences
      [flags_and_starts.flatten, states_args(forward_states), states_args(backward_states), alphabet]
    end

    def states_args(states) = states.flat_map(&:itself)

    def upgrade_options(settings)
      options = { upgrade_len: C::DEFAULT_UPGRADE_LEN, upgrade_ticks: C::DEFAULT_UPGRADE_TICKS }.merge(@match_options.slice(:upgrade_len, :upgrade_ticks))
      options.merge(settings.slice(:upgrade_len, :upgrade_ticks))
    end

    # The matchings upgrade the fast compile from the start.
    def upgrades_at_start?(settings) = upgrade_options(settings).value?(0)

    def program_settings(settings)
      limits = @match_limits.to_h { |field, host| [field, [host, settings[field]].compact.min] }
      options = { memo_table: :auto }.merge(@match_options)
      options[:memo_table] = settings[:memo_table] if settings.key?(:memo_table)
      options.merge!(upgrade_options(settings))
      { pattern_limits: @result.limits, match_limits: MatchLimits.new(**limits), match_options: options,
        no_backtrack: @no_backtrack || settings.fetch(:no_backtrack, false) }
    end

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

require_relative 'compiler/runtime'
require_relative 'compiler/code_ranges'
require_relative 'compiler/names'
require_relative 'compiler/case_folds'
require_relative 'compiler/ir'
require_relative 'compiler/pass/ir/memo_locations'
require_relative 'compiler/flat_nodes'
require_relative 'compiler/tree_reads'
require_relative 'compiler/pass/tree/nullable'
require_relative 'compiler/pass/tree/recursion_at_same_position'
require_relative 'compiler/pass/tree/inlined_calls'
require_relative 'compiler/char_sets'
require_relative 'compiler/class_set'
require_relative 'compiler/pass/tree/pattern_checks'
require_relative 'compiler/first_byte_sets'
require_relative 'compiler/pass/ir/first_bytes'
require_relative 'compiler/pass/tree/tree_rewrites'
require_relative 'compiler/pass/ir/lengths'
require_relative 'compiler/pass/ir/prefilter'
require_relative 'compiler/pass/build'
require_relative 'compiler/pass/ir/alphabet'
require_relative 'compiler/pass/ir/automaton'
require_relative 'compiler/pass/lower'
require_relative 'compiler/pass/lower_tree'
require_relative 'compiler/pass/onepass'
require_relative 'compiler/pipeline'
