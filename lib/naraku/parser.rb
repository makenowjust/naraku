# frozen_string_literal: true

module Naraku
  class Parser
    class << self
      private :_new
    end

    def self.new(enc, pattern, **options)
      is_extended_mode = options.include?(:is_extended_mode) ? options[:is_extended_mode] : false
      is_ignore_case = options.include?(:is_ignore_case) ? options[:is_ignore_case] : false
      dot_allows_newline = options.include?(:dot_allows_newline) ? options[:dot_allows_newline] : false
      char_type_is_ascii_only = options.include?(:char_type_is_ascii_only) ? options[:char_type_is_ascii_only] : true
      posix_char_class_is_ascii_only = options.include?(:posix_char_class_is_ascii_only) ? options[:posix_char_class_is_ascii_only] : false
      case_fold = options.include?(:case_fold) ? options[:case_fold] : CaseFold::DEFAULT
      class_sets = options.include?(:class_sets) ? options[:class_sets] : false
      string_escapes = options.include?(:string_escapes) ? options[:string_escapes] : false
      unicode_consistent = options.include?(:unicode_consistent) ? options[:unicode_consistent] : false
      strict_escapes = options.include?(:strict_escapes) ? options[:strict_escapes] : false
      grapheme_cluster_boundaries = options.include?(:grapheme_cluster_boundaries) ? options[:grapheme_cluster_boundaries] : false
      strict_assertion_quantifiers = options.include?(:strict_assertion_quantifiers) ? options[:strict_assertion_quantifiers] : false
      character_names = options.include?(:character_names) ? options[:character_names] : false
      possessive_intervals = options.include?(:possessive_intervals) ? options[:possessive_intervals] : false
      max_interval_bound_limit =
        options.include?(:max_interval_bound_limit) ? options[:max_interval_bound_limit] : DEFAULT_MAX_INTERVAL_BOUND
      max_parse_depth_limit = options.include?(:max_parse_depth_limit) ? options[:max_parse_depth_limit] : DEFAULT_MAX_PARSE_DEPTH
      max_parse_arena_size_limit =
        options.include?(:max_parse_arena_size_limit) ? options[:max_parse_arena_size_limit] : DEFAULT_MAX_PARSE_ARENA_SIZE
      # The stack that parsing may use, in bytes (`nil`, the default, does not check it).
      max_parse_stack_size_limit = options[:max_parse_stack_size_limit]
      # The memory of the NFA, in bytes, which the parser keeps for the compiler.
      max_nfa_size_limit = options.include?(:max_nfa_size_limit) ? options[:max_nfa_size_limit] : DEFAULT_MAX_NFA_SIZE

      parser = _new(
        enc,
        pattern,
        [
          is_extended_mode,
          is_ignore_case,
          dot_allows_newline,
          char_type_is_ascii_only,
          posix_char_class_is_ascii_only,
          case_fold.to_ext,
          class_sets,
          string_escapes,
          unicode_consistent,
          strict_escapes,
          grapheme_cluster_boundaries,
          strict_assertion_quantifiers,
          character_names,
          possessive_intervals,
          max_interval_bound_limit,
          max_parse_depth_limit,
          max_parse_arena_size_limit,
          max_parse_stack_size_limit,
          max_nfa_size_limit,
        ]
      )
      parser.send(:set_pattern, enc, pattern)
      parser
    end

    attr_reader :enc, :pattern

    # The warnings (`[{warning:, offset:, length:}, ...]`) and the information
    # of the captures, set by `#parse`.
    attr_reader :warnings, :num_capture_groups, :has_named_captures, :capture_entries, :capture_names_map

    # The execution settings written at the head of the pattern, set by
    # `#parse`: the written ones only, by the names of their fields, `true` for
    # a setting without a value, and the name of the value of `memo_table`
    # (e.g., `{max_parse_depth: 10, match_timeout_ns: 500_000_000,
    # no_backtrack: true, memo_table: :evict}`). Also set when `#parse` raises
    # `Naraku::ParseError`, with the ones read up to the error (as
    # `nk_parser_execution_settings` gives them after it).
    # `#parse_light` leaves it empty.
    attr_reader :execution_settings

    # The limits of reading the pattern that the parser keeps, set by
    # `#parse`: those of the options (`*_limit`), each lowered by the one
    # written at the head of the pattern, by the names of the fields of
    # `nk_pattern_limits_t` (`max_parse_stack_size` is `nil` for no limit).
    # The limit of compiling, `max_nfa_size`, is kept for the compiler. Also
    # set when `#parse` raises `Naraku::ParseError`, lowered by the settings
    # read up to the error.
    # `#parse_light` leaves it empty.
    attr_reader :limits

    # The errors (`[{error:, offset:, length:}, ...]`), set by
    # `#parse_light(true)`, which reads on after the errors that keep the
    # structure of the pattern.
    attr_reader :errors

    private

    # Sets the encoding and the pattern, and empties the results of parsing
    # (for `Parser.new`).
    def set_pattern(enc, pattern)
      @enc = enc
      @pattern = pattern
      @warnings = []
      @errors = []
      @execution_settings = {}
      @limits = {}
      @num_capture_groups = 0
      @has_named_captures = false
      @capture_entries = []
      @capture_names_map = {}
    end
  end
end
