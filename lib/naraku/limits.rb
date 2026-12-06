# frozen_string_literal: true

module Naraku
  # The limits of reading and compiling a pattern (`nk_pattern_limits_t`),
  # which `Naraku.parse` and `Naraku.parse_light` take as `limits:`: a limit
  # that is not given is the default one of the C API
  # (`nk_pattern_limits_default`). The switches at the head of a pattern may
  # lower them, but not raise them: `Naraku::ParseResult#limits` has the ones
  # that the parser keeps.
  PatternLimits = Data.define(:max_interval_bound, :max_parse_depth, :max_parse_arena_size, :max_parse_stack_size, :max_nfa_size)

  class PatternLimits
    ##
    # :attr_reader: max_interval_bound
    #
    # The largest number in an interval (e.g., `a{n,m}`)
    # (`NK_DEFAULT_MAX_INTERVAL_BOUND` by default).

    ##
    # :attr_reader: max_parse_depth
    #
    # The deepest nesting of groups and character classes
    # (`NK_DEFAULT_MAX_PARSE_DEPTH` by default).

    ##
    # :attr_reader: max_parse_arena_size
    #
    # The most memory for the tree, in bytes
    # (`NK_DEFAULT_MAX_PARSE_ARENA_SIZE` by default).

    ##
    # :attr_reader: max_parse_stack_size
    #
    # The most stack that parsing may use, in bytes, from where parsing
    # begins, or `nil` (the default) for no limit
    # (`NK_DEFAULT_MAX_PARSE_STACK_SIZE`, which is `SIZE_MAX`).

    ##
    # :attr_reader: max_nfa_size
    #
    # The most memory of the NFA of the pattern, in bytes, which the parser
    # only keeps for the compiler (`NK_DEFAULT_MAX_NFA_SIZE` by default).

    # The limits, each the default one of the C API unless it is given.
    def initialize(max_interval_bound: C::DEFAULT_MAX_INTERVAL_BOUND, max_parse_depth: C::DEFAULT_MAX_PARSE_DEPTH,
                   max_parse_arena_size: C::DEFAULT_MAX_PARSE_ARENA_SIZE, max_parse_stack_size: nil,
                   max_nfa_size: C::DEFAULT_MAX_NFA_SIZE)
      super
    end

    # The default limits (`nk_pattern_limits_default`).
    DEFAULT = new

    # From the values of the C API, an `nk_pattern_limits_t` of `Naraku::C`
    # (for `Naraku::C`): no limit of the stack is `SIZE_MAX` there.
    def self.from_ext(limits) # :nodoc:
      no_limit = limits[:max_parse_stack_size] == C::DEFAULT_MAX_PARSE_STACK_SIZE
      new(**limits, max_parse_stack_size: no_limit ? nil : limits[:max_parse_stack_size])
    end

    # The limits as the C API takes them, an `nk_pattern_limits_t` of
    # `Naraku::C`: a Hash of its fields, where no limit of the stack
    # (`max_parse_stack_size` of `nil`) is `NK_DEFAULT_MAX_PARSE_STACK_SIZE`.
    # `Naraku.parse` and `Naraku.parse_light` call it on the object given as
    # `limits:`.
    def to_ext
      to_h.merge(max_parse_stack_size: max_parse_stack_size.nil? ? C::DEFAULT_MAX_PARSE_STACK_SIZE : max_parse_stack_size)
    end
  end
end
