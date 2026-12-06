# frozen_string_literal: true

module Naraku
  # A parser of a pattern (`nk_parser_t`). `Naraku::Parser.new` takes the
  # pattern, its encoding and the options of parsing, and one of these parses
  # it, once (again, `RuntimeError`):
  #
  # - `#parse` parses the pattern, resolves the names and the references in
  #   it, and returns the tree as Hashes;
  # - `#parse_light` parses it by the light parser (`nk_prism_parse_regexp`),
  #   without the tree.
  #
  # The other attributes are the results of parsing (the warnings, the
  # errors, the execution settings, the limits, and the information of the
  # captures). The tree lives in the arena of the C parser, so the C parser
  # is freed as soon as the tree and the results are converted (kept in the
  # attributes).
  class Parser
    # The default limit of the largest number in an interval (e.g., `a{n,m}`)
    # (`NK_DEFAULT_MAX_INTERVAL_BOUND`), the default of the option
    # `max_interval_bound_limit` of `Naraku::Parser.new`.
    DEFAULT_MAX_INTERVAL_BOUND = C::DEFAULT_MAX_INTERVAL_BOUND

    # The default limit of the deepest nesting of groups and character classes
    # (`NK_DEFAULT_MAX_PARSE_DEPTH`), the default of the option
    # `max_parse_depth_limit` of `Naraku::Parser.new`.
    DEFAULT_MAX_PARSE_DEPTH = C::DEFAULT_MAX_PARSE_DEPTH

    # The default limit of the memory for the tree, in bytes
    # (`NK_DEFAULT_MAX_PARSE_ARENA_SIZE`), the default of the option
    # `max_parse_arena_size_limit` of `Naraku::Parser.new`.
    DEFAULT_MAX_PARSE_ARENA_SIZE = C::DEFAULT_MAX_PARSE_ARENA_SIZE

    # The default limit of the memory of the NFA of a pattern, in bytes
    # (`NK_DEFAULT_MAX_NFA_SIZE`), the default of the option
    # `max_nfa_size_limit` of `Naraku::Parser.new`.
    DEFAULT_MAX_NFA_SIZE = C::DEFAULT_MAX_NFA_SIZE

    # The names of the values of an enumeration of the C API by the values:
    # of each constant of `Naraku::C` whose name begins with `prefix`, the
    # rest of its name in lower case (e.g., `:char_class` for
    # `NODE_TYPE_CHAR_CLASS`), and `unknown` for another value.
    def self.names_of(prefix, unknown = :unknown)
      names = C.constants.grep(/\A#{prefix}/).to_h { [C.const_get(it), it.to_s.delete_prefix(prefix).downcase.to_sym] }
      names.default = unknown
      names.freeze
    end
    private_class_method :names_of

    # The names of the values of the enumerations of the tree
    # (`nk_node_type_t` and the like), by the values.
    NODE_TYPES = names_of('NODE_TYPE_')
    CHAR_TYPES = names_of('CHAR_TYPE_')
    POSIX_CHAR_CLASSES = names_of('POSIX_CHAR_CLASS_')
    CLASS_EXPR_TYPES = names_of('CLASS_EXPR_')
    REF_TARGET_KINDS = names_of('REF_TARGET_KIND_')
    CALL_TARGET_KINDS = names_of('CALL_TARGET_KIND_')
    ASSERTION_TYPES = names_of('ASSERTION_TYPE_')
    QUANTIFIER_TYPES = names_of('QUANTIFIER_TYPE_')
    CHARSET_MODES = Encoding::MODES.invert.freeze
    private_constant :NODE_TYPES, :CHAR_TYPES, :POSIX_CHAR_CLASSES, :CLASS_EXPR_TYPES, :REF_TARGET_KINDS, :CALL_TARGET_KINDS,
                     :ASSERTION_TYPES, :QUANTIFIER_TYPES, :CHARSET_MODES

    # The names of the values of `(**memo_table=...)`
    # (`nk_memo_table_strategy_t`), by the values.
    MEMO_TABLE_STRATEGIES = names_of('MEMO_TABLE_STRATEGY_', nil)
    private_constant :MEMO_TABLE_STRATEGIES

    # The execution settings (`nk_execution_setting_t`), in the order of
    # `#execution_settings`: the bit of each in `written`, its name, and the
    # field of an `nk_execution_settings_t` that has its value (`nil` for a
    # setting without a value).
    EXECUTION_SETTINGS = [
      [C::EXECUTION_SETTING_MAX_INTERVAL_BOUND, :max_interval_bound, :pattern_limits],
      [C::EXECUTION_SETTING_MAX_PARSE_DEPTH, :max_parse_depth, :pattern_limits],
      [C::EXECUTION_SETTING_MAX_PARSE_ARENA_SIZE, :max_parse_arena_size, :pattern_limits],
      [C::EXECUTION_SETTING_MAX_PARSE_STACK_SIZE, :max_parse_stack_size, :pattern_limits],
      [C::EXECUTION_SETTING_MAX_NFA_SIZE, :max_nfa_size, :pattern_limits],
      [C::EXECUTION_SETTING_MAX_MATCH_STACK_SIZE, :max_match_stack_size, :match_limits],
      [C::EXECUTION_SETTING_MAX_MEMO_TABLE_SIZE, :max_memo_table_size, :match_limits],
      [C::EXECUTION_SETTING_MAX_DFA_CACHE_SIZE, :max_dfa_cache_size, :match_limits],
      [C::EXECUTION_SETTING_MATCH_TIMEOUT_NS, :match_timeout_ns, :match_limits],
      [C::EXECUTION_SETTING_NO_BACKTRACK, :no_backtrack, nil],
      [C::EXECUTION_SETTING_MUST_BE_MEMOIZABLE, :must_be_memoizable, nil],
      [C::EXECUTION_SETTING_MEMO_TABLE, :memo_table, :match_options],
    ].freeze
    private_constant :EXECUTION_SETTINGS

    # The fields of an `nk_parser_options_t`, which an `nk_parser_t` has by
    # the same names.
    OPTIONS = %i[
      is_extended_mode is_ignore_case dot_allows_newline char_type_is_ascii_only posix_char_class_is_ascii_only
      class_sets string_escapes unicode_consistent strict_escapes grapheme_cluster_boundaries strict_assertion_quantifiers
      character_names possessive_intervals case_fold limits stack_base
    ].freeze
    private_constant :OPTIONS

    # :call-seq:
    #   new(enc, pattern,
    #       is_extended_mode: false, is_ignore_case: false, dot_allows_newline: false,
    #       char_type_is_ascii_only: true, posix_char_class_is_ascii_only: false,
    #       case_fold: Naraku::CaseFold::DEFAULT,
    #       class_sets: false, string_escapes: false, unicode_consistent: false, strict_escapes: false,
    #       grapheme_cluster_boundaries: false, strict_assertion_quantifiers: false,
    #       character_names: false, possessive_intervals: false,
    #       max_interval_bound_limit: DEFAULT_MAX_INTERVAL_BOUND, max_parse_depth_limit: DEFAULT_MAX_PARSE_DEPTH,
    #       max_parse_arena_size_limit: DEFAULT_MAX_PARSE_ARENA_SIZE, max_parse_stack_size_limit: nil,
    #       max_nfa_size_limit: DEFAULT_MAX_NFA_SIZE) -> parser
    #
    # A parser of the pattern `pattern` (a String) in the encoding `enc` (a
    # `Naraku::Encoding`), with the options of parsing (`nk_parser_init`,
    # with an `nk_parser_options_t`), before parsing: `#parse` or
    # `#parse_light` parses it. The parser reads a copy of the bytes of
    # `pattern`, by `enc`; the strings that it makes (e.g., the names in the
    # tree) have the encoding of `pattern`. Raises `Naraku::Error` on an
    # error of `nk_parser_init`.
    #
    # The options set the fields of `nk_parser_options_t` of the same names.
    # The flags of the pattern, which the options of a group change in the
    # group:
    #
    # - `is_extended_mode` (`false`): the extended mode, as `x`.
    # - `is_ignore_case` (`false`): ignoring the case, as `i`.
    # - `dot_allows_newline` (`false`): `.` matches a newline too, as `m`.
    # - `char_type_is_ascii_only` (`true`): `\w`, `\d`, `\s` and `\h` (and
    #   `\W`, `\D`, `\S` and `\H`) are of ASCII only, as under `d` and `a`
    #   (`false` as under `u`).
    # - `posix_char_class_is_ascii_only` (`false`): the POSIX brackets (e.g.,
    #   `[[:alpha:]]`) and the word characters of `\b` and `\B` are of ASCII
    #   only, as under `a`.
    #
    # The switches, as if the pattern began with them (a switch in the
    # pattern overrides them):
    #
    # - `case_fold` (`Naraku::CaseFold::DEFAULT`): the case folding, a
    #   `Naraku::CaseFold`, as `(*case_fold=...)` (its mode) and
    #   `(*case_fold_locale=...)` (its locale).
    # - `class_sets`, `string_escapes`, `unicode_consistent`,
    #   `strict_escapes`, `grapheme_cluster_boundaries`,
    #   `strict_assertion_quantifiers`, `character_names`,
    #   `possessive_intervals` (each `false`): the switch of the same name
    #   (e.g., `(*class_sets)`).
    #
    # The limits, which set the fields of the same names without `_limit` of
    # `nk_pattern_limits_t` (the `limits` of `nk_parser_options_t`). The
    # switches at the head of the pattern may lower them, but not raise them
    # (`#limits` has the ones that the parser keeps); parsing that exceeds a
    # limit raises a `Naraku::ParseError` of a limit (e.g.,
    # `Naraku::ErrorCode::PARSE_DEPTH_LIMIT_EXCEEDED`):
    #
    # - `max_interval_bound_limit` (`DEFAULT_MAX_INTERVAL_BOUND`): the largest
    #   number in an interval (e.g., `a{n,m}`).
    # - `max_parse_depth_limit` (`DEFAULT_MAX_PARSE_DEPTH`): the deepest
    #   nesting of groups and character classes.
    # - `max_parse_arena_size_limit` (`DEFAULT_MAX_PARSE_ARENA_SIZE`): the
    #   most memory for the tree, in bytes.
    # - `max_parse_stack_size_limit` (`nil`): the most stack that parsing may
    #   use, in bytes, from where parsing begins (the `stack_base` of the
    #   options is 0); `nil` (`SIZE_MAX`) does not check it.
    # - `max_nfa_size_limit` (`DEFAULT_MAX_NFA_SIZE`): the most memory of the
    #   NFA of the pattern, in bytes, which the parser only keeps for the
    #   compiler.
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

      options = {
        is_extended_mode:,
        is_ignore_case:,
        dot_allows_newline:,
        char_type_is_ascii_only:,
        posix_char_class_is_ascii_only:,
        class_sets:,
        string_escapes:,
        unicode_consistent:,
        strict_escapes:,
        grapheme_cluster_boundaries:,
        strict_assertion_quantifiers:,
        character_names:,
        possessive_intervals:,
        case_fold: case_fold.to_ext,
        limits: {
          max_interval_bound: max_interval_bound_limit,
          max_parse_depth: max_parse_depth_limit,
          max_parse_arena_size: max_parse_arena_size_limit,
          # No limit is `SIZE_MAX`, the default of the C API.
          max_parse_stack_size: max_parse_stack_size_limit.nil? ? C::DEFAULT_MAX_PARSE_STACK_SIZE : max_parse_stack_size_limit,
          max_nfa_size: max_nfa_size_limit,
        },
        stack_base: 0,
      }
      parser = allocate
      err = C.parser_init(enc, pattern, options, parser)
      raise Error.from_code(err) unless err == C::SUCCESS

      parser.send(:set_pattern, enc, pattern)
      parser
    end

    # The encoding of the pattern (a `Naraku::Encoding`), as given to `.new`.
    attr_reader :enc

    # The pattern (a String), as given to `.new`.
    attr_reader :pattern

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

    # :call-seq:
    #   parse -> hash or nil
    #
    # Parses the pattern and resolves the names and the references in it (once).
    # Returns the tree as Hashes (`nil` without a tree), and sets
    # `@warnings`, the execution settings written at the head of the pattern
    # (`@execution_settings`), the limits that the parser keeps (`@limits`), and
    # the information of the captures
    # (`@num_capture_groups`, `@has_named_captures`, `@capture_entries`,
    # `@capture_names_map`). Raises `Naraku::ParseError` on an error of either
    # step, with the warnings, the execution settings and the limits read until
    # it.
    def parse
      raise 'the pattern is already parsed' if @parsed

      @parsed = true
      begin
        err, node = C.parser_parse(self)
        err = C.parser_postprocess(self, node) if err == C::SUCCESS && node
        # What was read up to an error, as C can read it after the error.
        @warnings = C.parser_warnings(self)
        @execution_settings = execution_settings_of(C.parser_execution_settings(self))
        fields = C.parser_t(self)
        @limits = limits_of(fields[:limits])
        raise parse_error(err, fields) unless err == C::SUCCESS

        @num_capture_groups = fields[:num_capture_groups]
        @has_named_captures = fields[:has_named_captures]
        @capture_entries = fields[:capture_entries]
        @capture_names_map = fields[:capture_names_map]
        node && tree_of(C.node_t(node))
      ensure
        C.parser_free(self)
      end
    end

    # :call-seq:
    #   parse_light(recovers_errors = false) -> nil
    #
    # Parses the pattern by the light parser (`nk_prism_parse_regexp`), with the encoding
    # for prism of the same name, in place of `parse` (once): returns `nil`, and
    # sets the warnings and the information of the captures as `parse` does
    # (without the names, no entries of the captures). Raises
    # `Naraku::ParseError` on an error (the first), and `ArgumentError` if the
    # encoding has no encoding for prism. With `recovers_errors` true, it reads
    # on after the errors that keep the structure, and sets all the errors
    # (`[{error:, offset:, length:}, ...]`, also when it raises).
    def parse_light(recovers_errors = false) # rubocop:disable Style/OptionalBooleanParameter
      raise 'the pattern is already parsed' if @parsed

      prism_enc = @enc.prism_encoding || raise(ArgumentError, 'the encoding has no encoding for prism')
      # The pattern and the options are the ones of the parser.
      fields = C.parser_t(self)
      warnings = []
      errors = []
      capture_entries = []
      capture_names_map = {}
      callbacks = {
        data: nil,
        warning: ->(_, warning, offset, length) { warnings << { warning:, offset:, length: } },
        named_capture: lambda do |_, name, name_offset, name_length, capture_nums|
          capture_names_map[name] = capture_entries.size
          capture_entries << { name:, name_offset:, name_length:, capture_nums: }
        end,
        error: recovers_errors ? ->(_, error, offset, length) { errors << { error:, offset:, length: } } : nil,
      }
      result = C.prism_parse_regexp(prism_enc, fields[:pattern_bytes_begin], fields.slice(*OPTIONS), callbacks)
      @parsed = true
      C.parser_free(self)

      @warnings = warnings
      @errors = errors
      raise ParseError.new(self, result[:error], result[:error_offset], result[:error_length]) unless result[:error] == C::SUCCESS

      @num_capture_groups = result[:num_capture_groups]
      @has_named_captures = result[:has_named_captures]
      @capture_entries = capture_entries
      @capture_names_map = capture_names_map
      nil
    end

    private

    # Sets the encoding and the pattern, and empties the results of parsing
    # (for `Parser.new`).
    def set_pattern(enc, pattern)
      @enc = enc
      @pattern = pattern
      @parsed = false
      @warnings = []
      @errors = []
      @execution_settings = {}
      @limits = {}
      @num_capture_groups = 0
      @has_named_captures = false
      @capture_entries = []
      @capture_names_map = {}
    end

    # The `Naraku::ParseError` of the error code `err` at the place that the
    # parser tells (`error_bytes` and `error_bytes_end` of its fields).
    def parse_error(err, fields)
      offset = 0
      length = 0
      error_bytes = fields[:error_bytes]
      if error_bytes && error_bytes >= 0
        offset = error_bytes
        error_bytes_end = fields[:error_bytes_end]
        length = error_bytes_end - error_bytes if error_bytes_end && error_bytes_end >= error_bytes
      end
      ParseError.new(self, err, offset, length)
    end

    # The execution settings of an `nk_execution_settings_t`, as
    # `#execution_settings` has them: the written ones only, by their names.
    def execution_settings_of(settings)
      written = settings[:written]
      EXECUTION_SETTINGS.each_with_object({}) do |(bit, name, field), result|
        next unless written.anybits?(bit)

        result[name] = case field
                       when nil then true
                       when :match_options then MEMO_TABLE_STRATEGIES[settings[:match_options][:memo_table]]
                       else settings[field][name]
                       end
      end
    end

    # The limits of an `nk_pattern_limits_t`, as `#limits` has them: `nil` for
    # no limit of `max_parse_stack_size` (`SIZE_MAX`), as in the options.
    def limits_of(limits)
      limits[:max_parse_stack_size] = nil if limits[:max_parse_stack_size] == C::DEFAULT_MAX_PARSE_STACK_SIZE
      limits
    end

    # The settings of reading characters of a node, in place: the case folding
    # as a `Naraku::CaseFold`, and the charset by its name.
    def char_settings_of(node)
      node[:case_fold] = CaseFold.from_ext(node[:case_fold])
      node[:charset_mode] = CHARSET_MODES[node[:charset_mode]]
    end

    # The numbers of the groups that a reference is resolved to, which the C
    # API gave without an error.
    def check_resolved(node)
      raise Error.from_code(C::ERR_INTERNAL_ERROR) if node[:resolved_capture_nums].nil?
    end

    # The tree of `Naraku::C.node_t` as the tree of `#parse`, in place: the
    # values of the enumerations by their names, and the case foldings as
    # `Naraku::CaseFold`s. The nodes are walked without recursion, as a tree
    # may be deep.
    def tree_of(root)
      nodes = [root]
      exprs = []
      until nodes.empty?
        node = nodes.pop
        next if node.nil?

        case node[:type] = NODE_TYPES[node[:type]]
        when :literal, :char_prop, :char_name
          char_settings_of(node)
        when :char_class
          char_settings_of(node)
          exprs << node[:expr]
        when :char_type
          char_settings_of(node)
          node[:char_type] = CHAR_TYPES[node[:char_type]]
        when :grapheme_cluster
          node[:charset_mode] = CHARSET_MODES[node[:charset_mode]]
        when :back_ref
          node[:target_kind] = REF_TARGET_KINDS[node[:target_kind]]
          char_settings_of(node)
          check_resolved(node)
        when :call
          node[:target_kind] = CALL_TARGET_KINDS[node[:target_kind]]
        when :assertion
          node[:assertion_type] = ASSERTION_TYPES[node[:assertion_type]]
          node[:charset_mode] = CHARSET_MODES[node[:charset_mode]]
          nodes << node[:child]
        when :quantifier
          node[:quantifier_type] = QUANTIFIER_TYPES[node[:quantifier_type]]
          nodes << node[:child]
        when :capture, :group, :atomic, :absence
          nodes << node[:child]
        when :conditional
          node[:target_kind] = REF_TARGET_KINDS[node[:target_kind]]
          check_resolved(node)
          nodes << node[:yes_child] << node[:no_child]
        when :concat, :alt
          nodes.concat(node[:children])
        end
      end
      until exprs.empty?
        expr = exprs.pop
        case expr[:type] = CLASS_EXPR_TYPES[expr[:type]]
        when :char_type
          expr[:char_type] = CHAR_TYPES[expr[:char_type]]
        when :posix_class
          expr[:posix_class] = POSIX_CHAR_CLASSES[expr[:posix_class]]
        when :string, :union, :intersection, :difference, :symmetric_difference
          exprs.concat(expr[:children])
        when :complement
          exprs << expr[:child]
        end
      end
      root
    end
  end
end
