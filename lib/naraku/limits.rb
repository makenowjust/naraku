# frozen_string_literal: true

module Naraku
  # The limits of reading and compiling a pattern (`nk_pattern_limits_t`). The
  # switches at the head of a pattern may lower them, but not raise them.
  PatternLimits = Data.define(:max_interval_bound, :max_parse_depth, :max_parse_arena_size, :max_parse_stack_size, :max_nfa_size)

  class PatternLimits
    ##
    # :attr_reader: max_parse_depth
    #
    # The deepest nesting of groups and character classes.

    ##
    # :attr_reader: max_parse_arena_size
    #
    # The most memory for the tree, in bytes.

    ##
    # :attr_reader: max_parse_stack_size
    #
    # In bytes, or `nil` for no limit.

    ##
    # :attr_reader: max_nfa_size
    #
    # In bytes.

    # The limits, each the default one of the C API unless it is given.
    def initialize(max_interval_bound: C::DEFAULT_MAX_INTERVAL_BOUND, max_parse_depth: C::DEFAULT_MAX_PARSE_DEPTH,
                   max_parse_arena_size: C::DEFAULT_MAX_PARSE_ARENA_SIZE, max_parse_stack_size: nil,
                   max_nfa_size: C::DEFAULT_MAX_NFA_SIZE)
      super
    end

    # The default limits (`nk_pattern_limits_default`).
    DEFAULT = new

    def self.from_ext(limits)
      no_limit = limits[:max_parse_stack_size] == C::DEFAULT_MAX_PARSE_STACK_SIZE
      new(**limits, max_parse_stack_size: no_limit ? nil : limits[:max_parse_stack_size])
    end

    def to_ext
      to_h.merge(max_parse_stack_size: max_parse_stack_size.nil? ? C::DEFAULT_MAX_PARSE_STACK_SIZE : max_parse_stack_size)
    end
  end

  # The limits of a matching (`nk_match_limits_t`). The switches at the head of
  # a pattern may lower them, but not raise them.
  MatchLimits = Data.define(:max_match_stack_size, :max_memo_table_size, :max_dfa_cache_size, :match_timeout_ns)

  class MatchLimits
    ##
    # :attr_reader: max_match_stack_size
    #
    # In bytes, or `nil` for no limit.

    ##
    # :attr_reader: max_memo_table_size
    #
    # In bytes with the tables of the absence operators, or `nil` for no limit.

    ##
    # :attr_reader: max_dfa_cache_size
    #
    # In bytes for each DFA; exceeding it drops the states without an error.

    ##
    # :attr_reader: match_timeout_ns
    #
    # In nanoseconds, or `nil` for no timeout.

    SIZE_MAX = [-1].pack('j').unpack1('J')
    NO_LIMITS = { max_match_stack_size: SIZE_MAX, max_memo_table_size: SIZE_MAX, match_timeout_ns: 0 }.freeze
    private_constant :SIZE_MAX, :NO_LIMITS

    # The limits, each the default one of the C API unless it is given.
    def initialize(max_match_stack_size: C::DEFAULT_MAX_MATCH_STACK_SIZE, max_memo_table_size: C::DEFAULT_MAX_MEMO_TABLE_SIZE,
                   max_dfa_cache_size: C::DEFAULT_MAX_DFA_CACHE_SIZE, match_timeout_ns: nil)
      super
    end

    # The default limits (`nk_match_limits_default`).
    DEFAULT = new

    def self.from_ext(limits) = new(**limits.to_h { |field, value| [field, NO_LIMITS[field] == value ? nil : value] })

    def to_ext = to_h { |field, value| [field, value.nil? ? NO_LIMITS.fetch(field) : value] }
  end
end
