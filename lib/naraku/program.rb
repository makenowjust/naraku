# frozen_string_literal: true

module Naraku
  # A program of the matching, which the compiler makes of a pattern for an
  # encoding (`Naraku::Compiler.compile`). Its matchings run on the bytes of a
  # string by the virtual machine, which backtracks, or, when the program has
  # an NFA, by the Pike VM and the DFA of the NFA. It holds the program of C
  # (`Naraku::Internal::Program`, an `ink_program_t`).
  #
  # A program has a matching state of its own, which runs its matchings. For
  # the tests, the state reads a fake clock by default, whose time goes on by
  # 1 millisecond at each call, and the program has the timeout of 10 seconds
  # (`DEFAULT_MATCH_LIMITS`): a matching that does not end (a bug, or a
  # pattern whose loop never ends) stops after as many check points, whatever
  # the speed.
  class Program
    # The step of the fake clock, and the timeout of the matchings by default
    # (`DEFAULT_MATCH_LIMITS`), in nanoseconds.
    TEST_CLOCK_STEP_NS = 1_000_000
    TEST_TIMEOUT_NS = 10_000_000_000
    private_constant :TEST_CLOCK_STEP_NS, :TEST_TIMEOUT_NS

    # The limits of the matchings by a program by default, as a Hash by the
    # names of the fields of `nk_match_limits_t`: the defaults of the C API,
    # with the timeout of the tests.
    DEFAULT_MATCH_LIMITS = { # :nodoc:
      max_match_stack_size: C::DEFAULT_MAX_MATCH_STACK_SIZE,
      max_memo_table_size: C::DEFAULT_MAX_MEMO_TABLE_SIZE,
      max_dfa_cache_size: C::DEFAULT_MAX_DFA_CACHE_SIZE,
      match_timeout_ns: TEST_TIMEOUT_NS,
    }.freeze

    # The bytes of each state of the NFA (the limit of its size is the
    # parser's, `max_nfa_size_limit`).
    NFA_STATE_SIZE = Internal::NFA_STATE_SIZE # :nodoc:

    # The instructions of the virtual machine by their opcodes: the name of
    # each, and the kinds of its operands (`[[name, [kind, ...]], ...]`).
    INSNS = Array.new(Internal.insn_count) do |op| # :nodoc:
      kinds = Array.new(Internal.insn_num_operands(op)) { Internal.insn_operand_kind(op, it).to_sym }
      [Internal.insn_name(op).to_sym, kinds.freeze].freeze
    end.freeze

    # The names of the kinds of the states of an NFA (`ink_nfa_op_t`).
    NFA_OPS = Array.new(Internal::NFA_OP_COUNT) { Internal.nfa_op_name(it).to_sym }.freeze # :nodoc:

    # The kinds of the prefilters (`ink_prefilter_kind_t`).
    PREFILTER_NONE = Internal::PREFILTER_NONE # :nodoc:
    PREFILTER_BEGIN_STRING = Internal::PREFILTER_BEGIN_STRING # :nodoc:
    PREFILTER_BEGIN_MATCHING = Internal::PREFILTER_BEGIN_MATCHING # :nodoc:
    PREFILTER_LITERAL = Internal::PREFILTER_LITERAL # :nodoc:
    PREFILTER_SETS = Internal::PREFILTER_SETS # :nodoc:
    PREFILTER_LITERALS = Internal::PREFILTER_LITERALS # :nodoc:

    # The flags of the prefilters (`ink_prefilter_flag_t`), and no bound of
    # their distances (`INK_PREFILTER_NO_BOUND`).
    PREFILTER_HEAD = Internal::PREFILTER_HEAD # :nodoc:
    PREFILTER_LINE_HEAD = Internal::PREFILTER_LINE_HEAD # :nodoc:
    PREFILTER_NEXT_LINE = Internal::PREFILTER_NEXT_LINE # :nodoc:
    PREFILTER_ONCE = Internal::PREFILTER_ONCE # :nodoc:
    PREFILTER_LOOP_BEFORE_NEEDLE = Internal::PREFILTER_LOOP_BEFORE_NEEDLE # :nodoc:
    PREFILTER_NO_BOUND = Internal::PREFILTER_NO_BOUND # :nodoc:

    # The fields of a prefilter (`ink_prefilter_t`), in the order of the
    # arguments of `new`.
    PREFILTER_FIELDS = %i[kind str offset offset2 min_distance max_distance flags head min_len max_to_end].freeze
    private_constant :PREFILTER_FIELDS

    # The strategies of the memo table (`nk_memo_table_strategy_t`) by their
    # names.
    MEMO_TABLE_STRATEGIES = {
      auto: C::MEMO_TABLE_STRATEGY_AUTO, keep_all: C::MEMO_TABLE_STRATEGY_KEEP_ALL,
      evict: C::MEMO_TABLE_STRATEGY_EVICT, none: C::MEMO_TABLE_STRATEGY_NONE
    }.freeze
    private_constant :MEMO_TABLE_STRATEGIES

    # When the matchings use the memo table (`ink_memo_mode_t`), and how they
    # run (`ink_engine_t`), by the names.
    MEMO_MODES = { auto: Internal::MEMO_AUTO, always: Internal::MEMO_ALWAYS, never: Internal::MEMO_NEVER }.freeze
    ENGINES = {
      auto: Internal::ENGINE_AUTO, backtrack: Internal::ENGINE_BACKTRACK, pike: Internal::ENGINE_PIKE,
      dfa: Internal::ENGINE_DFA
    }.freeze
    private_constant :MEMO_MODES, :ENGINES

    # The encoding of the program (a `Naraku::Encoding`).
    attr_reader :encoding

    # :nodoc:
    #
    # The program for `enc` of the arguments `insns, strs, fold_strs, folds,
    # sets, group_lists, repeats, num_atomics, num_looks,
    # num_shortest_matches, num_captures, memo, prefilter, nfa` (as
    # `Naraku::Compiler#program_args` makes them; see `desc_of`) and the
    # settings `settings` (see `settings_of`), or, with a block, the one that
    # the block makes of the program of C (a `Naraku::Internal::Program`, by
    # `Naraku::Internal.program_of`).
    def initialize(enc, *args)
      @program = Internal::Program.allocate
      if block_given?
        yield @program
      else
        *parts, settings = args
        desc = Program.desc_of(*parts).merge(Program.settings_of(settings))
        err = Internal.program_new(enc.c_encoding, desc, @program)
        raise Error.from_code(err) unless err == C::SUCCESS
      end
      @encoding = enc
      err, @state = Internal.matching_state_new
      raise Error.from_code(err) unless err == C::SUCCESS

      @clock_now = 0
      @interrupt_calls = 0
      self.clock_step = TEST_CLOCK_STEP_NS
    end

    # :nodoc:
    #
    # The fields of the description of a program (`ink_program_desc_t`, as
    # `Naraku::Internal.program_new` takes it) of the arguments of `new`
    # after the encoding, without the settings: `insns` is the opcodes and the
    # three operands of each instruction in a row, `strs` the strings
    # (Strings), `fold_strs` the codes of the strings after the case folding
    # (Arrays), `folds` the case foldings (`[charset mode, kind, locale]`, as
    # the values of the C API), `sets` the ranges of each set (`[first, last,
    # first, last, ...]`), `group_lists` the numbers of the groups of each
    # list (Arrays), `repeats` the lower and the upper bounds of each
    # repetition and whether its iterations are checked for emptiness, in a
    # row (`nil` for no upper bound), `memo` the memo locations: `[locations,
    # deps, linear, backward, absences]`, the instruction, the first
    # dependency, the number of the dependencies, the end of the lookaround
    # (`nil` for none) and whether the groups set are recorded of each
    # location in a row, the kind, the index and the radix of each dependency
    # in a row, whether the program is memoized so that `linear_time?` is
    # true, whether a location is in a lookbehind, and the absence operators
    # (`nil` for none): `[absences, states, reverse_states, alphabet]`, the
    # fields of each (`ink_absence_t`) in a row, and the automata of their
    # contents as those of `nfa` (an alphabet of `nil` for none); `prefilter`
    # the fields of the prefilter (`ink_prefilter_t`) in turn: `[kind, str,
    # offset, offset2, min_distance, max_distance, flags, head, min_len,
    # max_to_end]`; and `nfa` the NFA, the reverse NFA and their alphabet, or
    # `nil` for none: `[states, start, search_start, reverse_states,
    # reverse_start, alphabet]`, each state the kind, the argument, the next
    # state and the other one in a row, and the alphabet `[num_classes,
    # invalid, end, final_newline, ranges]` (the first and the last codes and
    # the class of each range in a row), or `nil` for none.
    def self.desc_of(insns, strs, fold_strs, folds, sets, group_lists, repeats, num_atomics, num_looks, # rubocop:disable Metrics/ParameterLists
                     num_shortest_matches, num_captures, memo, prefilter, nfa)
      locations, deps, linear, backward, absences = memo
      states, start, search_start, reverse_states, reverse_start, alphabet = nfa || [[], 0, 0, [], 0, nil]
      fields, absences_states, absences_reverse_states, absences_alphabet = absences || [nil, [], [], nil]
      {
        insns:, strs:, fold_strs:, folds: folds.flatten, sets:, group_lists:, repeats:, num_atomics:, num_looks:,
        num_shortest_matches:, num_captures:, memo_locations: locations, memo_deps: deps, memo_linear: linear,
        memo_backward: backward, no_backtrack: false, prefilter: PREFILTER_FIELDS.zip(prefilter).to_h,
        nfa: { states:, start:, search_start: },
        reverse_nfa: { states: reverse_states, start: reverse_start, search_start: reverse_start },
        alphabet: alphabet_desc(alphabet), absences: fields,
        absences_nfa: { states: absences_states, start: 0, search_start: 0 },
        absences_reverse_nfa: { states: absences_reverse_states, start: 0, search_start: 0 },
        absences_alphabet: alphabet_desc(absences_alphabet), match_limits: nil, match_options: nil
      }
    end

    # :nodoc:
    #
    # The arguments of `new` after the encoding, without the settings, of the
    # description of a program (as `Naraku::Internal.lower` gives it): those
    # that `desc_of` takes.
    def self.args_of(desc)
      nfa, reverse_nfa = desc.values_at(:nfa, :reverse_nfa)
      nfa = nil if nfa[:states].empty?
      nfa &&= [*nfa.values_at(:states, :start, :search_start), *reverse_nfa.values_at(:states, :start),
               alphabet_args(desc[:alphabet])]
      absences = desc[:absences] && [desc[:absences], desc[:absences_nfa][:states], desc[:absences_reverse_nfa][:states],
                                     alphabet_args(desc[:absences_alphabet])]
      memo = [*desc.values_at(:memo_locations, :memo_deps, :memo_linear, :memo_backward), absences]
      [*desc.values_at(:insns, :strs, :fold_strs), desc[:folds].each_slice(3).to_a,
       *desc.values_at(:sets, :group_lists, :repeats, :num_atomics, :num_looks, :num_shortest_matches, :num_captures),
       memo, desc[:prefilter].values_at(*PREFILTER_FIELDS), nfa]
    end

    # :nodoc:
    #
    # The fields of the description of a program of the settings `settings`
    # (a Hash, or `nil` for none) of the settings of the program that are not
    # the defaults: `match_limits:` the limits of its matchings (those of
    # `DEFAULT_MATCH_LIMITS` by default), a Hash by the names of the fields of
    # `nk_match_limits_t`; `match_options:` the options of its matchings, a
    # Hash by the names of the fields of `nk_match_options_t` (the strategy of
    # the memo table by its name, `:auto`, `:keep_all`, `:evict` or `:none`);
    # and `no_backtrack:` whether the program does not backtrack.
    def self.settings_of(settings)
      settings ||= {}
      {
        match_limits: limits_of(DEFAULT_MATCH_LIMITS, settings[:match_limits]),
        match_options: options_of({ memo_table: C::DEFAULT_MEMO_TABLE_STRATEGY }, settings[:match_options]),
        no_backtrack: settings.fetch(:no_backtrack, false),
      }
    end

    # The alphabet of a description (`ink_alphabet_t`) of the alphabet of the
    # arguments of `new`, and back.
    def self.alphabet_desc(alphabet)
      num_classes, invalid, end_class, final_newline, ranges = alphabet || [0, 0, 0, 0, []]
      { num_classes:, invalid:, end: end_class, final_newline:, ranges: }
    end

    def self.alphabet_args(alphabet)
      return nil if alphabet[:num_classes].zero?

      alphabet.values_at(:num_classes, :invalid, :end, :final_newline, :ranges)
    end

    # The limits `limits` with those of the Hash `hash` in their place.
    def self.limits_of(limits, hash) # :nodoc:
      return limits if hash.nil?

      unknown = hash.keys - limits.keys
      raise ArgumentError, "unknown limit of the matchings: #{unknown.first.inspect}" unless unknown.empty?

      limits.merge(hash)
    end

    # The options `options` (of the C API) with those of the Hash `hash` (the
    # strategy of the memo table by its name) in their place.
    def self.options_of(options, hash) # :nodoc:
      return options if hash.nil?

      hash.each do |key, value|
        raise ArgumentError, "unknown option of the matchings: #{key.inspect}" unless key == :memo_table

        options = options.merge(memo_table: MEMO_TABLE_STRATEGIES.fetch(value) do
          raise ArgumentError, "unknown strategy of the memo table: #{value.inspect}"
        end)
      end
      options
    end
    private_class_method :alphabet_desc, :alphabet_args

    # :call-seq:
    #   search(string, start, begin_of_matching) -> [ranges, tried_at] or nil
    #
    # Searches the bytes of `string` from the byte `start` to their end: the
    # match from the first position that matches, as `[ranges, tried_at]`, or
    # `nil`. `ranges` is `[begin, end, begin, end, ...]`, the range of the
    # whole match and then of each group (`nil` and `nil` for a group not
    # set), in bytes, and `tried_at` the position the matching was tried
    # from. `\G` matches at `begin_of_matching`. Raises `Naraku::Error` for an
    # error of the matching (e.g., of its limits).
    def search(string, start, begin_of_matching)
      run(Internal.search(@program, @state, string, start, begin_of_matching))
    end

    # :call-seq:
    #   search_again(string, start, begin_of_matching) -> [ranges, tried_at] or nil
    #
    # The same as `search`, on the same string (unchanged) as the last search
    # by the program, keeping the records of its memo table.
    def search_again(string, start, begin_of_matching)
      run(Internal.search_again(@program, @state, string, start, begin_of_matching))
    end

    # :call-seq:
    #   match_at(string, pos, begin_of_matching) -> [ranges, tried_at] or nil
    #
    # The match of the bytes of `string` from the byte `pos` exactly, as
    # `search` gives it, or `nil`.
    def match_at(string, pos, begin_of_matching)
      run(Internal.match_at(@program, @state, string, pos, begin_of_matching))
    end

    # Whether the last matching by the program said that it matched, and
    # whether it set any value of its match, even if it failed with an error
    # (for the tests).
    def last_matched? = @last_matched # :nodoc:
    def last_match_set? = @last_match_set # :nodoc:

    # When the matchings use the memo table, `:auto` (by default), `:always`
    # (for the tests) or `:never`.
    def memo_mode=(mode) # :nodoc:
      value = MEMO_MODES.fetch(mode) { raise ArgumentError, "unknown memo mode: #{mode.inspect}" }
      Internal.matching_state_set_memo_mode(@state, value)
    end

    # How the matchings run, `:auto` (by default), `:backtrack`, `:pike` or
    # `:dfa` (for the tests; by the virtual machine if the program has no NFA
    # or no DFA).
    def engine=(engine) # :nodoc:
      value = ENGINES.fetch(engine) { raise ArgumentError, "unknown engine: #{engine.inspect}" }
      Internal.matching_state_set_engine(@state, value)
    end

    # The limit of the memory of the states of each DFA
    # (`max_dfa_cache_size`, for the tests).
    def dfa_cache_size=(bytes) # :nodoc:
      @match_limits = (@match_limits || match_limits).merge(max_dfa_cache_size: bytes)
      Internal.matching_state_set_match_limits(@state, @match_limits)
    end

    # The limits of the matchings, those of the program with those of the
    # Hash `limits` (as in `new`) in their place, or those of the program for
    # `nil` (for the tests).
    def match_limits=(limits) # :nodoc:
      @match_limits = limits && Program.limits_of(match_limits, limits)
      Internal.matching_state_set_match_limits(@state, @match_limits)
    end

    # :call-seq:
    #   match_limits -> hash
    #
    # The limits of the matchings that the program keeps, as a Hash by the
    # names of the fields of `nk_match_limits_t`.
    def match_limits = Internal.program_match_limits(@program)

    # The options of the matchings, those of the program with those of the
    # Hash `options` (as in `new`) in their place, or those of the program for
    # `nil` (for the tests).
    def match_options=(options) # :nodoc:
      merged = options && Program.options_of(Internal.program_match_options(@program), options)
      Internal.matching_state_set_match_options(@state, merged)
    end

    # :call-seq:
    #   match_options -> hash
    #
    # The options of the matchings that the program keeps, as a Hash by the
    # names of the fields of `nk_match_options_t` (the strategy of the memo
    # table by its name, `:auto`, `:keep_all`, `:evict` or `:none`).
    def match_options
      Internal.program_match_options(@program).transform_values { MEMO_TABLE_STRATEGIES.key(it) }
    end

    # The engines that ran the last matching by the program, of `:backtrack`,
    # `:pike` and `:dfa` in this order (for the tests).
    def engines_used # :nodoc:
      used = Internal.matching_state_engines_used(@state)
      %i[backtrack pike dfa].select { used.anybits?(1 << ENGINES.fetch(it)) }
    end

    # The matchings read a fake clock whose time goes on by `ns` nanoseconds
    # at each call (1 millisecond by default), so that a timeout comes after a
    # number of the check points, whatever the speed; no clock for `nil`. The
    # calls are counted from 0 again (for the tests).
    def clock_step=(ns) # :nodoc:
      @clock_calls = 0
      @clock_step = ns
      Internal.matching_state_set_clock(@state, ns && method(:tick))
    end

    # The calls of the fake clock since its step was set (for the tests).
    attr_reader :clock_calls # :nodoc:

    # The matchings call an interrupt check that stops them at each of its
    # calls after the first `n` (counted from 0 again); none for `nil` (for
    # the tests).
    def interrupt_after=(n) # :nodoc:
      @interrupt_calls = 0
      @interrupt_after = n
      Internal.matching_state_set_interrupt_check(@state, n && method(:interrupt?))
    end

    # The calls of the interrupt check since it was set (for the tests).
    attr_reader :interrupt_calls # :nodoc:

    # Whether the program has an NFA, which the Pike VM and the DFA run.
    def nfa? = Internal.program_has_nfa(@program)

    # Whether the program has a DFA of its NFA (an alphabet for it).
    def dfa? = Internal.program_has_dfa(@program)

    # The number of the capture groups of the program.
    def num_captures = Internal.program_num_captures(@program)

    # Whether the compiler has memoized the whole program, or the program does
    # not backtrack (`(**no_backtrack)`), as `Naraku::Regexp#linear_time?`
    # tells.
    def linear_time? = Internal.program_linear_time(@program)

    # The bounds of the repetitions, `[min, max]` each (`max` nil for none),
    # as the program keeps them (for the tests).
    def repeats = Internal.program_t(@program)[:repeats] # :nodoc:

    # The keys of each position that the countdown of `:auto` counts before
    # the matchings use the memo table (for the tests).
    def memo_countdown_keys = Internal.program_t(@program)[:memo_countdown_keys] # :nodoc:

    # The keys of each position of the memo locations without groups, in the
    # bits of the memo table (for the tests).
    def memo_keys = Internal.program_t(@program)[:memo_keys] # :nodoc:

    # The keys of each position of all the memo locations (for the tests).
    def memo_all_keys = Internal.program_t(@program)[:memo_all_keys] # :nodoc:

    # The visits of the memo locations by the last search while it used the
    # memo table, with those of the searches again after it (for the tests).
    def memo_visits = Internal.matching_state_memo_visits(@state) # :nodoc:

    # The bytes that the DFAs of the absence operators read to find the
    # nearest ends of their shortest matches, by the last search and the
    # searches again after it (for the tests).
    def absence_reads = Internal.matching_state_absence_reads(@state) # :nodoc:

    private

    # The match of a matching (`[err, match, matched]`), as `search` gives it.
    def run(result)
      err, match, matched = result
      captures, tried_at = match.values_at(:captures, :tried_at)
      @last_matched = matched
      @last_match_set = !tried_at.nil? || captures.any?
      raise Error.from_code(err) unless err == C::SUCCESS
      return nil unless matched

      [captures.map { it == Internal::UNSET ? nil : it }, tried_at]
    end

    # The fake clock: the time goes on by the step at each call.
    def tick
      @clock_calls += 1
      now = @clock_now
      @clock_now += @clock_step
      now
    end

    # The interrupt check of the tests: stops the matchings after a number of
    # the calls.
    def interrupt?
      @interrupt_calls += 1
      @interrupt_calls > @interrupt_after
    end
  end
end
