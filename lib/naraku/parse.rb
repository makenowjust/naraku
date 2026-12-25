# frozen_string_literal: true

module Naraku
  # The groups of a name of a pattern, or a group of a pattern without a named
  # group.
  # @defgroup members Members
  # @group members
  CaptureEntry = Data.define(
    # `nil` in a pattern without a named group.
    :name, #: String?
    # The offset of the name in the first group of the name, in bytes.
    :name_offset, #: Integer?
    :name_length, #: Integer?
    :capture_nums #: Array[Integer]
  )

  # What `Naraku.parse` reads of a pattern.
  # @defgroup members Members
  # @defgroup types Types
  # @group members
  ParseResult = Data.define(
    # With the names and the references resolved, or `nil`.
    :tree, #: Node?
    :warnings, #: Array[ParserWarning]
    # With a named group, the groups without a name do not capture, and are not
    # counted.
    :num_capture_groups, #: Integer
    :has_named_captures?, #: bool
    # The groups of each name; in a pattern without a named group, each group.
    :capture_entries, #: Array[CaptureEntry]
    # The index in `capture_entries` of each name.
    :capture_names_map, #: Hash[String, Integer]
    :execution_settings, #: execution_settings
    # The given limits, each lowered by the one specified at the head of the
    # pattern.
    :limits #: PatternLimits
  )

  class ParseResult
    # The execution settings specified at the head of a pattern.
    # @group types
    # @rbs!
    #   type execution_settings = {
    #     ?max_interval_bound: Integer, ?max_parse_depth: Integer, ?max_parse_arena_size: Integer,
    #     ?max_parse_stack_size: Integer, ?max_nfa_size: Integer, ?max_dfa_cache_size: Integer,
    #     ?max_pike_cache_size: Integer, ?max_match_stack_size: Integer, ?max_memo_table_size: Integer,
    #     ?match_timeout_ns: Integer, ?no_backtrack: true, ?must_be_memoizable: true,
    #     ?memo_table: :auto | :keep_all | :evict | :none, ?upgrade_len: Integer, ?upgrade_ticks: Integer
    #   }

    # The parse result of C, for the compiler in C.
    # @nodoc
    attr_reader :c_result

    # @nodoc
    def initialize(c_result: nil, **)
      @c_result = c_result
      super(**)
    end
  end

  # What `Naraku.parse_light` reads of a pattern.
  # @defgroup members Members
  # @group members
  LightParseResult = Data.define(
    :warnings, #: Array[ParserWarning]
    :num_capture_groups, #: Integer
    :has_named_captures?, #: bool
    # Empty without a named group.
    :capture_entries, #: Array[CaptureEntry]
    # The index in `capture_entries` of each name.
    :capture_names_map, #: Hash[String, Integer]
    # The encoding of the pattern (`nk_parse_light_encoding_t`); `:not_fixed` is
    # US-ASCII, to which it is not fixed.
    :encoding #: :not_fixed | :given | :utf_8 | :ascii_8bit
  )

  # @nodoc
  module Parsing
    OPTIONS = {
      extended_mode: false, ignore_case: false, dot_allows_newline: false, char_type_is_ascii_only: true,
      posix_bracket_is_ascii_only: false, class_sets: false, string_escapes: false, unicode_consistent: false,
      strict_escapes: false, grapheme_cluster_boundaries: false, strict_assertion_quantifiers: false, character_names: false,
      possessive_intervals: false, strict_class_ranges: false, case_fold: CaseFold::DEFAULT, limits: PatternLimits::DEFAULT
    }.freeze

    def self.names_of(prefix)
      C.constants.grep(/\A#{prefix}/).to_h { [C.const_get(it), it.to_s.delete_prefix(prefix).downcase.to_sym] }.freeze
    end

    def self.classes_of(prefix, namespace)
      C.constants.grep(/\A#{prefix}/).to_h do |name|
        [C.const_get(name), namespace.const_get(name.to_s.delete_prefix(prefix).split('_').map(&:capitalize).join, false)]
      end.freeze
    end

    NODE_CLASSES = classes_of('NODE_TYPE_', Node)
    CLASS_EXPR_CLASSES = classes_of('CLASS_EXPR_', ClassExpr)
    REF_TARGET_KINDS = names_of('REF_TARGET_KIND_')
    CALL_TARGET_KINDS = names_of('CALL_TARGET_KIND_')
    MEMO_TABLE_STRATEGIES = names_of('MEMO_TABLE_STRATEGY_')
    LIGHT_ENCODINGS = names_of('PARSE_LIGHT_ENCODING_')

    # `target_kind` is of an enumeration by the node.
    ENUMERATIONS = {
      char_type: names_of('CHAR_TYPE_'), posix_bracket: names_of('POSIX_BRACKET_'),
      assertion_type: names_of('ASSERTION_TYPE_'), quantifier_type: names_of('QUANTIFIER_TYPE_'),
      charset_mode: { C::CHARSET_COMPAT => :compat, C::CHARSET_CONSISTENT => :consistent }.freeze
    }.freeze

    # The C API gives the fields of either a code or a name of each end.
    RANGE_ENDS = {
      begin_code: nil, begin_name: nil, begin_name_offset: nil, begin_name_length: nil,
      end_code: nil, end_name: nil, end_name_offset: nil, end_name_length: nil
    }.freeze

    EXECUTION_SETTINGS = [
      [C::EXECUTION_SETTING_MAX_INTERVAL_BOUND, :max_interval_bound, :pattern_limits],
      [C::EXECUTION_SETTING_MAX_PARSE_DEPTH, :max_parse_depth, :pattern_limits],
      [C::EXECUTION_SETTING_MAX_PARSE_ARENA_SIZE, :max_parse_arena_size, :pattern_limits],
      [C::EXECUTION_SETTING_MAX_PARSE_STACK_SIZE, :max_parse_stack_size, :pattern_limits],
      [C::EXECUTION_SETTING_MAX_NFA_SIZE, :max_nfa_size, :pattern_limits],
      [C::EXECUTION_SETTING_MAX_DFA_CACHE_SIZE, :max_dfa_cache_size, :pattern_limits],
      [C::EXECUTION_SETTING_MAX_PIKE_CACHE_SIZE, :max_pike_cache_size, :pattern_limits],
      [C::EXECUTION_SETTING_MAX_MATCH_STACK_SIZE, :max_match_stack_size, :match_limits],
      [C::EXECUTION_SETTING_MAX_MEMO_TABLE_SIZE, :max_memo_table_size, :match_limits],
      [C::EXECUTION_SETTING_MATCH_TIMEOUT_NS, :match_timeout_ns, :match_limits],
      [C::EXECUTION_SETTING_NO_BACKTRACK, :no_backtrack, nil],
      [C::EXECUTION_SETTING_MUST_BE_MEMOIZABLE, :must_be_memoizable, nil],
      [C::EXECUTION_SETTING_MEMO_TABLE, :memo_table, :match_options],
      [C::EXECUTION_SETTING_UPGRADE_LEN, :upgrade_len, :match_options],
      [C::EXECUTION_SETTING_UPGRADE_TICKS, :upgrade_ticks, :match_options],
    ].freeze

    def self.options(enc, options)
      raise TypeError, "not a Naraku::Encoding: #{enc.inspect}" unless enc.is_a?(Encoding)

      unknown = options.keys - OPTIONS.keys
      raise ArgumentError, "unknown option#{'s' if unknown.size > 1}: #{unknown.map(&:inspect).join(', ')}" unless unknown.empty?

      options = OPTIONS.merge(options)
      options.merge(case_fold: options[:case_fold].to_ext, limits: options[:limits].to_ext, stack_base: 0)
    end

    def self.fragments(fragments)
      after_interpolation = false
      fragments.each_with_object([]) do |fragment, c_fragments|
        if fragment == :interpolation
          after_interpolation = true
        else
          c_fragments << { bytes: fragment, after_interpolation: }
          after_interpolation = false
        end
      end
    end

    def self.warnings(warnings, pattern, enc)
      warnings.map { ParserWarning.new(code: it[:warning], **it.except(:warning), pattern:, enc:) }
    end

    def self.execution_settings(settings)
      specified = settings[:specified]
      EXECUTION_SETTINGS.each_with_object({}) do |(bit, name, field), result|
        next unless specified.anybits?(bit)

        result[name] = case field
                       when nil then true
                       when :match_options then match_option(name, settings[:match_options][name])
                       else settings[field][name]
                       end
      end
    end

    def self.match_option(name, value) = name == :memo_table ? MEMO_TABLE_STRATEGIES[value] : value

    def self.capture_entries(entries)
      entries.map do |entry|
        entry = entry.merge(name_offset: nil, name_length: nil) unless entry[:name]
        CaptureEntry.new(**entry)
      end
    end

    # The Hashes are walked without recursion, as a tree may be deep.
    def self.objects_of(root, children)
      hashes = [root]
      index = 0
      while index < hashes.size
        hashes.concat(children.call(hashes[index]))
        index += 1
      end
      objects = {}.compare_by_identity
      hashes.reverse_each { objects[it] = yield it, objects }
      objects
    end

    def self.tree(root)
      children = ->(node) { [node[:child], node[:yes_child], node[:no_child], *node[:children]].compact }
      nodes = objects_of(root, children) do |node, objects|
        klass = NODE_CLASSES.fetch(node[:type])
        fields = fields_of(node.except(:type), objects)
        if fields.key?(:target_kind)
          fields[:target_kind] = (klass == Node::Call ? CALL_TARGET_KINDS : REF_TARGET_KINDS).fetch(fields[:target_kind])
        end
        fields[:case_fold] = CaseFold.from_ext(fields[:case_fold]) if fields.key?(:case_fold)
        fields[:expr] = class_expr(fields[:expr]) if fields.key?(:expr)
        raise Error.from_code(C::ERR_INTERNAL_ERROR) if fields.key?(:resolved_capture_nums) && fields[:resolved_capture_nums].nil?

        klass.new(**fields)
      end
      nodes.fetch(root)
    end

    def self.class_expr(root)
      children = ->(expr) { [expr[:child], *expr[:children]].compact }
      exprs = objects_of(root, children) do |expr, objects|
        klass = CLASS_EXPR_CLASSES.fetch(expr[:type])
        fields = fields_of(expr.except(:type), objects)
        klass.new(**(klass == ClassExpr::Range ? RANGE_ENDS.merge(fields) : fields))
      end
      exprs.fetch(root)
    end

    def self.fields_of(fields, objects)
      %i[child yes_child no_child].each { fields[it] &&= objects.fetch(fields[it]) }
      fields[:children] = fields[:children].map { objects.fetch(it) }.freeze if fields.key?(:children)
      ENUMERATIONS.each { |name, names| fields[name] = names.fetch(fields[name]) if fields.key?(name) }
      Members.of(fields)
    end
  end
  private_constant :Parsing

  # Parses the pattern `pattern` in the encoding `enc`, and resolves the names
  # and the references in it. The options set the fields of
  # `nk_parser_options_t` of the same names; the switches among them act as if
  # the pattern began with them.
  #
  # Raises `Naraku::ParseError` on an error of the pattern, `Naraku::Error` on
  # an error of the options, and `ArgumentError` for an unknown option.
  # @group parse
  # @rbs (String pattern, Encoding enc, ?extended_mode: bool, ?ignore_case: bool, ?dot_allows_newline: bool,
  #       ?char_type_is_ascii_only: bool, ?posix_bracket_is_ascii_only: bool, ?case_fold: CaseFold, ?class_sets: bool,
  #       ?string_escapes: bool, ?unicode_consistent: bool, ?strict_escapes: bool, ?grapheme_cluster_boundaries: bool,
  #       ?strict_assertion_quantifiers: bool, ?character_names: bool, ?possessive_intervals: bool,
  #       ?strict_class_ranges: bool, ?limits: PatternLimits) -> ParseResult
  def self.parse(pattern, enc, **options)
    options = Parsing.options(enc, options)
    error, result = C.parse(pattern, enc.c_encoding, options)

    # The parse result of C is kept for the compiler in C, and freed on an
    # error.
    begin
      # What was read up to an error, as C can read it after the error.
      warnings = Parsing.warnings(C.parse_result_warnings(result), pattern, enc)
      execution_settings = Parsing.execution_settings(C.parse_result_execution_settings(result))
      limits = PatternLimits.from_ext(C.parse_result_limits(result))
      unless error[:error] == C::SUCCESS
        raise ParseError.new(error[:error], error[:offset], error[:length], pattern:, enc:, warnings:, execution_settings:, limits:)
      end

      capture_entries = Parsing.capture_entries(C.parse_result_capture_entries(result))
      ParseResult.new(
        tree: Parsing.tree(C.node_t(C.parse_result_root(result))), warnings:, capture_entries:,
        num_capture_groups: C.parse_result_num_capture_groups(result),
        has_named_captures?: C.parse_result_has_named_captures(result),
        capture_names_map: capture_entries.each_with_index.filter_map { |entry, index| [entry.name, index] if entry.name }.to_h,
        execution_settings:, limits:, c_result: result
      )
    rescue StandardError
      C.parse_result_free(result)
      raise
    end
  end

  # Parses the pattern `pattern` in the encoding `enc` by the light parser
  # (`nk_parse_light`), with the options of `Naraku.parse`, and decides its
  # encoding as `Naraku::Regexp.new` does with `fixed_encoding` and
  # `no_encoding`. With `recovers_errors`, it reads on after the errors that
  # keep the structure of the pattern, and the `Naraku::ParseError` raised has
  # all the errors.
  # @group parse
  # @rbs (String pattern, Encoding enc, ?recovers_errors: bool, ?fixed_encoding: bool, ?no_encoding: bool,
  #       ?extended_mode: bool, ?ignore_case: bool, ?dot_allows_newline: bool, ?char_type_is_ascii_only: bool,
  #       ?posix_bracket_is_ascii_only: bool, ?case_fold: CaseFold, ?class_sets: bool, ?string_escapes: bool,
  #       ?unicode_consistent: bool, ?strict_escapes: bool, ?grapheme_cluster_boundaries: bool,
  #       ?strict_assertion_quantifiers: bool, ?character_names: bool, ?possessive_intervals: bool,
  #       ?strict_class_ranges: bool, ?limits: PatternLimits) -> LightParseResult
  def self.parse_light(pattern, enc, recovers_errors: false, fixed_encoding: false, no_encoding: false, **options)
    options = Parsing.options(enc, options)
    warnings = []
    errors = []
    capture_entries = []
    capture_names_map = {}
    callbacks = {
      data: nil,
      warning: ->(_, code, offset, length) { warnings << ParserWarning.new(code:, offset:, length:, pattern:, enc:) },
      named_capture: lambda do |_, name, name_offset, name_length, capture_nums|
        capture_names_map[name] = capture_entries.size
        capture_entries << CaptureEntry.new(name:, name_offset:, name_length:, capture_nums:)
      end,
      error: recovers_errors ? ->(_, code, offset, length) { errors << ParseError.new(code, offset, length, pattern:, enc:) } : nil,
    }
    result = C.parse_light(pattern, enc.c_encoding, options, fixed_encoding, no_encoding, callbacks)
    error = [result[:error], result[:error_offset], result[:error_length]]
    raise ParseError.new(*error, pattern:, enc:, warnings:, errors:) unless result[:error] == C::SUCCESS

    LightParseResult.new(
      warnings:, **Members.of(result.slice(:num_capture_groups, :has_named_captures)), capture_entries:, capture_names_map:,
      encoding: Parsing::LIGHT_ENCODINGS.fetch(result[:encoding])
    )
  end

  # Checks the escapes in the fragments of a regexp literal
  # (`nk_parse_fragments`), the Strings of `fragments` with `:interpolation` for
  # each interpolation between them, with the arguments of `Naraku.parse_light`.
  # The part between two interpolations is read alone. A `Naraku::ParseError`
  # has the index of its fragment as `fragment_index`.
  # @group parse
  # @rbs (Array[String | :interpolation] fragments, Encoding enc, ?recovers_errors: bool, ?fixed_encoding: bool,
  #       ?no_encoding: bool, ?extended_mode: bool, ?ignore_case: bool, ?dot_allows_newline: bool,
  #       ?char_type_is_ascii_only: bool, ?posix_bracket_is_ascii_only: bool, ?case_fold: CaseFold, ?class_sets: bool,
  #       ?string_escapes: bool, ?unicode_consistent: bool, ?strict_escapes: bool, ?grapheme_cluster_boundaries: bool,
  #       ?strict_assertion_quantifiers: bool, ?character_names: bool, ?possessive_intervals: bool,
  #       ?strict_class_ranges: bool, ?limits: PatternLimits) -> nil
  def self.parse_fragments(fragments, enc, recovers_errors: false, fixed_encoding: false, no_encoding: false, **options)
    options = Parsing.options(enc, options)
    c_fragments = Parsing.fragments(fragments)
    error_of = lambda do |code, fragment_index, offset, length, errors: []|
      ParseError.new(code, offset, length, pattern: c_fragments.dig(fragment_index, :bytes), enc:, fragment_index:, errors:)
    end
    errors = []
    callbacks = { data: nil, error: recovers_errors ? ->(_, *error) { errors << error_of.call(*error) } : nil }
    result = C.parse_fragments(c_fragments, enc.c_encoding, options, fixed_encoding, no_encoding, callbacks)
    error = result.values_at(:error, :error_fragment_index, :error_offset, :error_length)
    raise error_of.call(*error, errors:) unless result[:error] == C::SUCCESS
  end
end
