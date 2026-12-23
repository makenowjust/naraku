# frozen_string_literal: true

module Naraku
  # A matching program compiled for one encoding.
  # @defgroup match Matching
  # The searches give the begin and the end of the whole match and then of
  # each group, `nil` for a group not set, and where the matching began.
  # @defgroup program The program
  class Program
    MONOTONIC_CLOCK = -> { Process.clock_gettime(Process::CLOCK_MONOTONIC, :nanosecond) }
    private_constant :MONOTONIC_CLOCK

    # @nodoc
    INSNS = Array.new(Internal::Engine.insn_count) do |op|
      kinds = Array.new(Compiler::Runtime.insn_num_operands(op)) { Internal::Engine.insn_operand_kind(op, it).to_sym }
      [Internal::Engine.insn_name(op).to_sym, kinds.freeze, Compiler::Runtime.insn_units(op)].freeze
    end.freeze

    PREFILTER_FIELDS = %i[kind str offset offset2 min_distance max_distance flags head min_len max_to_end max_reach].freeze
    private_constant :PREFILTER_FIELDS

    MEMO_TABLE_STRATEGIES = {
      auto: C::MEMO_TABLE_STRATEGY_AUTO, keep_all: C::MEMO_TABLE_STRATEGY_KEEP_ALL,
      evict: C::MEMO_TABLE_STRATEGY_EVICT, none: C::MEMO_TABLE_STRATEGY_NONE
    }.freeze
    private_constant :MEMO_TABLE_STRATEGIES

    # @nodoc
    DEFAULT_MATCH_OPTIONS = {
      memo_table: C::DEFAULT_MEMO_TABLE_STRATEGY, upgrade_len: C::DEFAULT_UPGRADE_LEN,
      upgrade_ticks: C::DEFAULT_UPGRADE_TICKS
    }.freeze

    MEMO_MODES = { auto: Internal::Engine::MEMO_AUTO, always: Internal::Engine::MEMO_ALWAYS, never: Internal::Engine::MEMO_NEVER }.freeze
    ENGINES = {
      auto: Internal::Engine::ENGINE_AUTO, backtrack: Internal::Engine::ENGINE_BACKTRACK, pike: Internal::Engine::ENGINE_PIKE,
      dfa: Internal::Engine::ENGINE_DFA
    }.freeze
    private_constant :MEMO_MODES, :ENGINES

    # @group program
    attr_reader :encoding #: Encoding

    # @nodoc
    #
    # With a block, the block gives the `Naraku::C::Program`. The matchings
    # build what they need into `encoding_cache`.
    def initialize(enc, encoding_cache, *args)
      if block_given?
        @program = yield
      else
        @program = C::Program.allocate
        *parts, settings = args
        desc = Program.desc_of(*parts).merge(Program.settings_of(settings))
        Internal::Engine.program_new(enc.c_encoding, desc, @program)
      end
      @encoding = enc
      @encoding_cache = encoding_cache
      @state = nil
      @last = nil
      @clock = MONOTONIC_CLOCK
      @clock_now = 0
      @interrupt_calls = 0
    end

    # @nodoc
    #
    # The fields of `ink_program_desc_t` of the arguments of `new` after the
    # encoding, without the settings.
    def self.desc_of(insns, strs, fold_strs, folds, sets, group_lists, repeats, num_atomics, num_looks, # rubocop:disable Metrics/ParameterLists
                     num_shortest_matches, num_captures, memo, prefilter, nfa)
      locations, deps, linear, backward, absences = memo
      states, start, unanchored_start, reverse_states, reverse_start, reverse_unanchored_start, alphabet =
        nfa || [[], 0, 0, [], 0, 0, nil]
      fields, absences_states, absences_reverse_states, absences_alphabet = absences || [nil, [], [], nil]
      {
        insns:, strs:, fold_strs:, folds: folds.flatten, sets:, group_lists:, repeats:, num_atomics:, num_looks:,
        num_shortest_matches:, num_captures:, memo_locations: locations, memo_deps: deps, memo_linear: linear,
        memo_backward: backward, no_backtrack: false, prefilter: PREFILTER_FIELDS.zip(prefilter).to_h,
        nfa: { states:, start:, unanchored_start: },
        reverse_nfa: { states: reverse_states, start: reverse_start, unanchored_start: reverse_unanchored_start },
        alphabet: alphabet_desc(alphabet), absences: fields,
        absences_nfa: { states: absences_states, start: 0, unanchored_start: 0 },
        absences_reverse_nfa: { states: absences_reverse_states, start: 0, unanchored_start: 0 },
        absences_alphabet: alphabet_desc(absences_alphabet), pattern_limits: nil, match_limits: nil, match_options: nil
      }
    end

    # @nodoc
    #
    # The inverse of `desc_of`.
    def self.args_of(desc)
      nfa, reverse_nfa = desc.values_at(:nfa, :reverse_nfa)
      nfa = nil if nfa[:states].empty?
      nfa &&= [*nfa.values_at(:states, :start, :unanchored_start), *reverse_nfa.values_at(:states, :start, :unanchored_start),
               alphabet_args(desc[:alphabet])]
      absences = desc[:absences] && [desc[:absences], desc[:absences_nfa][:states], desc[:absences_reverse_nfa][:states],
                                     alphabet_args(desc[:absences_alphabet])]
      memo = [*desc.values_at(:memo_locations, :memo_deps, :memo_linear, :memo_backward), absences]
      [*desc.values_at(:insns, :strs, :fold_strs), desc[:folds].each_slice(3).to_a,
       *desc.values_at(:sets, :group_lists, :repeats, :num_atomics, :num_looks, :num_shortest_matches, :num_captures),
       memo, desc[:prefilter].values_at(*PREFILTER_FIELDS), nfa]
    end

    # @nodoc
    #
    # `nil` for the defaults.
    def self.settings_of(settings)
      settings ||= {}
      {
        pattern_limits: (settings[:pattern_limits] || PatternLimits::DEFAULT).to_ext,
        match_limits: (settings[:match_limits] || MatchLimits::DEFAULT).to_ext,
        match_options: options_of(DEFAULT_MATCH_OPTIONS, settings[:match_options]),
        no_backtrack: settings.fetch(:no_backtrack, false),
      }
    end

    def self.alphabet_desc(alphabet)
      num_classes, invalid, end_class, final_newline, ranges = alphabet || [0, 0, 0, 0, []]
      { num_classes:, invalid:, end: end_class, final_newline:, ranges: }
    end

    def self.alphabet_args(alphabet)
      return nil if alphabet[:num_classes].zero?

      alphabet.values_at(:num_classes, :invalid, :end, :final_newline, :ranges)
    end

    # @nodoc
    def self.options_of(options, hash)
      return options if hash.nil?

      hash.each do |key, value|
        options = options.merge(key => option_value(key, value))
      end
      options
    end

    def self.option_value(key, value)
      case key
      when :memo_table
        MEMO_TABLE_STRATEGIES.fetch(value) { raise ArgumentError, "unknown strategy of the memo table: #{value.inspect}" }
      when :upgrade_len, :upgrade_ticks
        raise ArgumentError, "invalid #{key}: #{value.inspect}" unless value.is_a?(Integer) && !value.negative?

        value
      else
        raise ArgumentError, "unknown option of the matchings: #{key.inspect}"
      end
    end
    private_class_method :alphabet_desc, :alphabet_args, :option_value

    # Searches the bytes of `string` from the byte `start`, with `\G` at
    # `start`.
    # @group match
    #: (String string, Integer start) -> [Array[Integer?], Integer]?
    def search(string, start)
      run(Internal::Engine.match_by_state(new_state, @encoding_cache, string, { begin: start, end: string.bytesize }, false, true))
    end

    # Whether `search` finds a match.
    # @group match
    #: (String string, Integer start) -> bool
    def search_exists?(string, start)
      Internal::Engine.match_by_state(new_state, @encoding_cache, string, { begin: start, end: string.bytesize }, false, false).last
    end

    # The successive matches of `string` from the byte `start`, as `gsub`,
    # `scan` and `split` take them.
    # @group match
    #: (String string, Integer start) { ([Array[Integer?], Integer]) -> void } -> void
    #: (String string, Integer start) -> Enumerator[[Array[Integer?], Integer], void]
    def each_match(string, start)
      return enum_for(__method__, string, start) unless block_given?

      iter = configure(C.match_iter_init(@program, settings, @encoding_cache, string, { begin: start, end: string.bytesize }, false))
      @last = iter
      while (result = run(C.match_iter_next(iter)))
        yield result
      end
    end

    # Searches the bytes of `string` from the byte `start` toward its head, as
    # `String#rindex` does, with `\G` at `start`.
    # @group match
    #: (String string, Integer start) -> [Array[Integer?], Integer]?
    def search_backward(string, start)
      run(Internal::Engine.match_backward_by_state(new_state, @encoding_cache, string, { begin: 0, end: start }, false, true))
    end

    # `search` with `\G` at `end_of_previous_match`, on the same string as the
    # last search, keeping the records of its memo table.
    # @group match
    #: (String string, Integer start, Integer end_of_previous_match) -> [Array[Integer?], Integer]?
    def search_again(string, start, end_of_previous_match)
      @last = @state ||= new_state
      run(Internal::Engine.match_again(@state, @encoding_cache, string, start, end_of_previous_match))
    end

    # `search` only from the byte `pos`.
    # @group match
    #: (String string, Integer pos) -> [Array[Integer?], Integer]?
    def match_at(string, pos)
      run(Internal::Engine.match_by_state(new_state, @encoding_cache, string, { begin: pos, end: pos }, false, true))
    end

    # @nodoc
    def memo_mode=(mode)
      @memo_mode = MEMO_MODES.fetch(mode) { raise ArgumentError, "unknown memo mode: #{mode.inspect}" }
      Internal::Engine.match_state_set_memo_mode(@state, @memo_mode) if @state
    end

    # An engine that the program has no NFA or DFA for falls back to the
    # virtual machine.
    # @nodoc
    def engine=(engine)
      @engine = ENGINES.fetch(engine) { raise ArgumentError, "unknown engine: #{engine.inspect}" }
      Internal::Engine.match_state_set_engine(@state, @engine) if @state
    end

    # `nil` for those of the program.
    # @nodoc
    def match_limits=(limits)
      @match_limits = limits
      @state = nil
    end

    # The limits of the matchings that the program keeps.
    # @group program
    #: () -> MatchLimits
    def match_limits = MatchLimits.from_ext(C.program_match_limits(@program))

    # `nil` for those of the program.
    # @nodoc
    def match_options=(options)
      @match_options = options && Program.options_of(C.program_match_options(@program), options)
      @state = nil
    end

    # The options of the matchings that the program keeps.
    # @group program
    #: () -> { memo_table: :auto | :keep_all | :evict | :none, upgrade_len: Integer, upgrade_ticks: Integer }
    def match_options
      options = C.program_match_options(@program)
      options.merge(memo_table: MEMO_TABLE_STRATEGIES.key(options[:memo_table]))
    end

    # @nodoc
    def engines_used
      used = @last ? Internal::Engine.match_state_engines_used(@last) : 0
      %i[backtrack pike dfa].select { used.anybits?(1 << ENGINES.fetch(it)) }
    end

    # The time of the fake clock goes on by `ns` nanoseconds at each call; no
    # clock for `nil`.
    # @nodoc
    def clock_step=(ns)
      @clock_calls = 0
      @clock_step = ns
      @clock = ns && method(:tick)
      @state = nil
    end

    # The calls of the fake clock since its step was set.
    # @nodoc
    attr_reader :clock_calls

    # The interrupt check stops the matchings after its first `n` calls; none
    # for `nil`.
    # @nodoc
    def interrupt_after=(n)
      @interrupt_calls = 0
      @interrupt_after = n
      @interrupt_check = n && method(:interrupt?)
      @state = nil
    end

    # The calls of the interrupt check since it was set.
    # @nodoc
    attr_reader :interrupt_calls

    # Whether the program has an NFA.
    # @group program
    #: () -> bool
    def nfa?
      upgrade
      Internal::Engine.program_has_nfa(@program)
    end

    # Whether the program has a DFA of its NFA.
    # @group program
    #: () -> bool
    def dfa?
      upgrade
      Internal::Engine.program_has_dfa(@program)
    end

    # The number of the capture groups.
    # @group program
    #: () -> Integer
    def num_captures = C.program_num_captures(@program)

    # Whether the compiler has memoized the whole program, or the program does
    # not backtrack.
    # @group program
    #: () -> bool
    def linear_time? = C.program_linear_time(@program)

    # The bytes that the program takes.
    # @group program
    #: () -> Integer
    def size = C.program_size(@program)

    # Upgrades a fast compile that needs its full compile and frees its body,
    # makes every cache that the matchings of the program may use, and returns
    # whether the program is stateless: not, from the first try on, if the
    # caches would exceed their limits.
    # @group program
    #: () -> bool
    def complete = C.program_complete(@program)

    # Whether the matchings write nothing to the program.
    # @group program
    #: () -> bool
    def stateless? = C.program_stateless(@program)

    # Whether the program is a fast compile, and upgrades to its full compile when it needs to.
    # @nodoc
    def fast_compile? = Internal::Engine.program_t(@program).values_at(:fast_compile, :upgraded).any?

    # The arguments of `new` after the encoding, of the body that the matchings
    # begin by, without the settings.
    # @nodoc
    def args = Program.args_of(Internal::Engine.program_t(@program))

    # Whether a matching has upgraded the fast compile.
    # @nodoc
    def upgraded? = Internal::Engine.program_t(@program)[:upgraded]

    # Upgrades the fast compile to its full compile, by which the matchings go
    # on from then.
    # @nodoc
    def upgrade
      Internal::Engine.program_upgrade(@program, @encoding_cache)
      self
    end

    # Those of the full compile.
    # @nodoc
    def repeats = full_compile_t[:repeats].each_slice(4).map { |min, max| [min, max] }

    # The keys that the countdown of `:auto` counts before using the memo table.
    # @nodoc
    def memo_countdown_keys = full_compile_t[:memo_countdown_keys]

    # The keys of each position of the memo locations without groups.
    # @nodoc
    def memo_keys = full_compile_t[:memo_keys]

    # @nodoc
    def memo_all_keys = full_compile_t[:memo_all_keys]

    # The visits of the memo locations by the last search and the searches
    # again after it, while they used the memo table.
    # @nodoc
    def memo_visits = @last ? Internal::Engine.match_state_memo_visits(@last) : 0

    # The bytes that the DFAs of the absence operators read by the last search
    # and the searches again after it.
    # @nodoc
    def absence_reads = @last ? Internal::Engine.match_state_absence_reads(@last) : 0

    private

    def full_compile_t
      upgrade
      Internal::Engine.program_t(@program)
    end

    def settings
      { match_limits: @match_limits&.to_ext, match_options: @match_options, clock: @clock, interrupt_check: @interrupt_check }
    end

    def new_state
      @last = @state = configure(Internal::Engine.match_state_init(@program, settings))
    end

    def configure(state)
      Internal::Engine.match_state_set_memo_mode(state, @memo_mode) if @memo_mode
      Internal::Engine.match_state_set_engine(state, @engine) if @engine
      state
    end

    def run(result)
      match, matched = result
      return nil unless matched

      captures, tried_at = match.values_at(:captures, :tried_at)
      [captures.flat_map { it.values_at(:begin, :end) }.map { it == C::UNSET ? nil : it }, tried_at]
    end

    def tick
      return @clock_now unless @clock_step

      @clock_calls += 1
      now = @clock_now
      @clock_now += @clock_step
      now
    end

    def interrupt?
      return false unless @interrupt_after

      @interrupt_calls += 1
      @interrupt_calls > @interrupt_after
    end
  end
end
