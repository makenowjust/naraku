# frozen_string_literal: true

module Naraku
  # The limits of reading and compiling a pattern, and of the caches of its
  # programs (`nk_pattern_limits_t`). The switches at the head of a pattern may
  # lower them, but not raise them.
  # @defgroup limits Limits
  # @group limits
  PatternLimits = Data.define(
    :max_interval_bound, #: Integer
    :max_parse_depth, #: Integer
    :max_parse_arena_size, #: Integer
    :max_parse_stack_size, #: Integer?
    :max_nfa_size, #: Integer
    :max_dfa_cache_size, #: Integer
    :max_pike_cache_size #: Integer
  )

  class PatternLimits
    # The limits, each the default one of the C API unless it is given.
    # @rbs (?max_interval_bound: Integer, ?max_parse_depth: Integer, ?max_parse_arena_size: Integer,
    #       ?max_parse_stack_size: Integer?, ?max_nfa_size: Integer, ?max_dfa_cache_size: Integer,
    #       ?max_pike_cache_size: Integer) -> void
    def initialize(max_interval_bound: C::DEFAULT_MAX_INTERVAL_BOUND, max_parse_depth: C::DEFAULT_MAX_PARSE_DEPTH,
                   max_parse_arena_size: C::DEFAULT_MAX_PARSE_ARENA_SIZE, max_parse_stack_size: nil,
                   max_nfa_size: C::DEFAULT_MAX_NFA_SIZE, max_dfa_cache_size: C::DEFAULT_MAX_DFA_CACHE_SIZE,
                   max_pike_cache_size: C::DEFAULT_MAX_PIKE_CACHE_SIZE)
      super
    end

    # The default limits (`nk_pattern_limits_default`).
    DEFAULT = new

    #: (C::pattern_limits_t limits) -> PatternLimits
    def self.from_ext(limits)
      no_limit = limits[:max_parse_stack_size] == C::DEFAULT_MAX_PARSE_STACK_SIZE
      new(**limits, max_parse_stack_size: no_limit ? nil : limits[:max_parse_stack_size])
    end

    #: () -> C::pattern_limits_t
    def to_ext
      to_h.merge(max_parse_stack_size: max_parse_stack_size.nil? ? C::DEFAULT_MAX_PARSE_STACK_SIZE : max_parse_stack_size)
    end
  end

  # The limits of a matching (`nk_match_limits_t`). The switches at the head of
  # a pattern may lower them, but not raise them.
  # @defgroup limits Limits
  # @group limits
  MatchLimits = Data.define(
    :max_match_stack_size, #: Integer?
    :max_memo_table_size, #: Integer?
    :match_timeout_ns #: Integer?
  )

  class MatchLimits
    SIZE_MAX = [-1].pack('j').unpack1('J')
    NO_LIMITS = { max_match_stack_size: SIZE_MAX, max_memo_table_size: SIZE_MAX, match_timeout_ns: 0 }.freeze
    private_constant :SIZE_MAX, :NO_LIMITS

    # @rbs (?max_match_stack_size: Integer?, ?max_memo_table_size: Integer?, ?match_timeout_ns: Integer?) -> void
    def initialize(max_match_stack_size: C::DEFAULT_MAX_MATCH_STACK_SIZE, max_memo_table_size: C::DEFAULT_MAX_MEMO_TABLE_SIZE,
                   match_timeout_ns: nil)
      super
    end

    # The default limits (`nk_match_limits_default`).
    DEFAULT = new

    #: (C::match_limits_t limits) -> MatchLimits
    def self.from_ext(limits) = new(**limits.to_h { |field, value| [field, NO_LIMITS[field] == value ? nil : value] })

    #: () -> C::match_limits_t
    def to_ext = to_h { |field, value| [field, value.nil? ? NO_LIMITS.fetch(field) : value] }
  end
end
