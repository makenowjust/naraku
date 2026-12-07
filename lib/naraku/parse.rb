# frozen_string_literal: true

module Naraku
  # The groups of a name of a pattern, or a group of a pattern without a named
  # group (`nk_capture_entry_t`), an item of
  # `Naraku::ParseResult#capture_entries`.
  CaptureEntry = Data.define(:name, :name_offset, :name_length, :capture_nums)

  class CaptureEntry
    ##
    # :attr_reader: name
    #
    # The name of the groups, a String in the encoding of the pattern (`nil`
    # in a pattern without a named group).

    ##
    # :attr_reader: name_offset
    #
    # The offset of the name in the pattern, as written in the first group of
    # the name, in bytes (`nil` in a pattern without a named group).

    ##
    # :attr_reader: name_length
    #
    # The length of the name in the pattern, as written in the first group of
    # the name, in bytes (`nil` in a pattern without a named group).

    ##
    # :attr_reader: capture_nums
    #
    # The numbers of the groups of the name, as an Array (the number of the
    # group, in a pattern without a named group).
  end

  # What `Naraku.parse` reads of a pattern: its tree, its warnings, the
  # information of its captures, and the execution settings and the limits
  # that it writes at its head.
  ParseResult = Data.define(:tree, :warnings, :num_capture_groups, :has_named_captures?, :capture_entries, :capture_names_map,
                            :execution_settings, :limits)

  class ParseResult
    ##
    # :attr_reader: tree
    #
    # The tree of the pattern, a `Naraku::Node`, with the names and the
    # references in it resolved (`nil` without a tree).

    ##
    # :attr_reader: warnings
    #
    # The warnings of the pattern, in the order they are found, as an Array of
    # `Naraku::Warning` (`nk_parser_warnings`).

    ##
    # :attr_reader: num_capture_groups
    #
    # The number of the capturing groups of the pattern: with a named group,
    # the groups without a name do not capture, and are not counted.

    ##
    # :attr_reader: has_named_captures?
    #
    # Whether the pattern has a named group (`has_named_captures` of
    # `nk_parser_t`): `true` or `false`.

    ##
    # :attr_reader: capture_entries
    #
    # The groups of each name of the pattern, as an Array of
    # `Naraku::CaptureEntry`; in a pattern without a named group, each group,
    # without a name.

    ##
    # :attr_reader: capture_names_map
    #
    # The index in `capture_entries` of each name, as a Hash by the names
    # (Strings in the encoding of the pattern).

    ##
    # :attr_reader: execution_settings
    #
    # The execution settings written at the head of the pattern
    # (`nk_parser_execution_settings`): a Hash of the written ones only, by
    # the names of their fields, with `true` for a setting without a value,
    # and the name of the value of `memo_table` (e.g., `{max_parse_depth: 10,
    # match_timeout_ns: 500_000_000, no_backtrack: true, memo_table: :evict}`).

    ##
    # :attr_reader: limits
    #
    # The limits of reading the pattern that the parser keeps, a
    # `Naraku::PatternLimits`: the given ones (`limits:`), each lowered by the
    # one written at the head of the pattern. The limit of compiling,
    # `max_nfa_size`, is kept for the compiler.

    # The root of the tree of the pattern as the parser of C has it (a
    # `Naraku::C::Node`, `nil` without a tree), which `Naraku.parse` keeps
    # for the compiler in C (`Naraku::Compiler`): the parser of C lives as
    # long as it.
    attr_reader :c_root # :nodoc:

    # The result of the members, and the root of the tree of C `c_root`
    # (for `Naraku.parse`).
    def initialize(c_root: nil, **) # :nodoc:
      @c_root = c_root
      super(**)
    end
  end

  # What `Naraku.parse_light` reads of a pattern: its warnings, and the
  # information of its captures. The light parser makes no tree, and gives no
  # execution settings and no limits.
  LightParseResult = Data.define(:warnings, :num_capture_groups, :has_named_captures?, :capture_entries, :capture_names_map)

  class LightParseResult
    ##
    # :attr_reader: warnings
    #
    # The warnings of the pattern, in the order they are found, as an Array of
    # `Naraku::Warning`.

    ##
    # :attr_reader: num_capture_groups
    #
    # The number of the capturing groups of the pattern, as
    # `Naraku::ParseResult#num_capture_groups`.

    ##
    # :attr_reader: has_named_captures?
    #
    # Whether the pattern has a named group (`has_named_captures` of
    # `nk_prism_regexp_result_t`): `true` or `false`.

    ##
    # :attr_reader: capture_entries
    #
    # The groups of each name of the pattern, as an Array of
    # `Naraku::CaptureEntry` (empty without a named group).

    ##
    # :attr_reader: capture_names_map
    #
    # The index in `capture_entries` of each name, as a Hash by the names
    # (Strings in the encoding of the pattern).
  end

  # What `Naraku.parse` and `Naraku.parse_light` share: the options as the C
  # API takes them, and the results of the C API as the objects of the API.
  module Parsing # :nodoc:
    # The options of parsing with their defaults: the fields of an
    # `nk_parser_options_t`, but `stack_base`.
    OPTIONS = {
      extended_mode: false, ignore_case: false, dot_allows_newline: false, char_type_is_ascii_only: true,
      posix_char_class_is_ascii_only: false, class_sets: false, string_escapes: false, unicode_consistent: false,
      strict_escapes: false, grapheme_cluster_boundaries: false, strict_assertion_quantifiers: false, character_names: false,
      possessive_intervals: false, case_fold: CaseFold::DEFAULT, limits: PatternLimits::DEFAULT
    }.freeze

    # The names of the values of an enumeration of the C API by the values:
    # of each constant of `Naraku::C` whose name begins with `prefix`, the
    # rest of its name in lower case (e.g., `:greedy` for
    # `QUANTIFIER_TYPE_GREEDY`).
    def self.names_of(prefix)
      C.constants.grep(/\A#{prefix}/).to_h { [C.const_get(it), it.to_s.delete_prefix(prefix).downcase.to_sym] }.freeze
    end

    # The classes of `namespace` of the values of an enumeration of the C API
    # by the values: of each constant of `Naraku::C` whose name begins with
    # `prefix`, the class of the rest of its name (e.g.,
    # `Naraku::Node::CharClass` for `NODE_TYPE_CHAR_CLASS`). A value without
    # its class is a `NameError`.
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

    # The fields of a node and of an expression of a class whose values are
    # of an enumeration, with the names of the values (`target_kind` is of an
    # enumeration by the node).
    ENUMERATIONS = {
      char_type: names_of('CHAR_TYPE_'), posix_class: names_of('POSIX_CHAR_CLASS_'),
      assertion_type: names_of('ASSERTION_TYPE_'), quantifier_type: names_of('QUANTIFIER_TYPE_'),
      charset_mode: { C::CHARSET_COMPAT => :compat, C::CHARSET_CONSISTENT => :consistent }.freeze
    }.freeze

    # The fields of the ends of a range of a class, each a code or a name:
    # the C API gives the ones of either.
    RANGE_ENDS = {
      begin_code: nil, begin_name: nil, begin_name_offset: nil, begin_name_length: nil,
      end_code: nil, end_name: nil, end_name_offset: nil, end_name_length: nil
    }.freeze

    # The execution settings (`nk_execution_setting_t`), in the order of
    # `Naraku::ParseResult#execution_settings`: the bit of each in `written`,
    # its name, and the field of an `nk_execution_settings_t` that has its
    # value (`nil` for a setting without a value).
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

    # The options of parsing as an `nk_parser_options_t` of `Naraku::C`: the
    # given ones over the defaults. Raises `TypeError` for an encoding that is
    # not one, and `ArgumentError` for an option that is not one.
    def self.options(enc, options)
      raise TypeError, "not a Naraku::Encoding: #{enc.inspect}" unless enc.is_a?(Encoding)

      unknown = options.keys - OPTIONS.keys
      raise ArgumentError, "unknown option#{'s' if unknown.size > 1}: #{unknown.map(&:inspect).join(', ')}" unless unknown.empty?

      options = OPTIONS.merge(options)
      options.merge(case_fold: options[:case_fold].to_ext, limits: options[:limits].to_ext, stack_base: 0)
    end

    # The warnings of `nk_parser_warning_t`s.
    def self.warnings(warnings) = warnings.map { Warning.new(code: it[:warning], **it.except(:warning)) }

    # The execution settings of an `nk_execution_settings_t`, as
    # `Naraku::ParseResult#execution_settings` has them: the written ones
    # only, by their names.
    def self.execution_settings(settings)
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

    # The place of the error of a parser, as its offset and its length
    # (`error_bytes` and `error_bytes_end` of its fields).
    def self.error_place(fields)
      error_bytes = fields[:error_bytes]
      return [0, 0] unless error_bytes && error_bytes >= 0

      error_bytes_end = fields[:error_bytes_end]
      [error_bytes, error_bytes_end && error_bytes_end >= error_bytes ? error_bytes_end - error_bytes : 0]
    end

    # The objects of the Hashes of the tree of `root`, by the Hashes:
    # `children` gives the Hashes in a Hash, and the block makes the object
    # of a Hash from the objects of the Hashes in it. The Hashes are walked
    # without recursion, as a tree may be deep.
    def self.objects_of(root, children)
      # A Hash is before the Hashes in it.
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

    # The tree of `Naraku::C.node_t` as a `Naraku::Node`: the values of the
    # enumerations by their names, and the case foldings as
    # `Naraku::CaseFold`s. A field that the class of a node does not have,
    # and one that it has alone, is an `ArgumentError`.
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
        # The numbers of the groups that a reference is resolved to, which
        # the C API gave without an error.
        raise Error.from_code(C::ERR_INTERNAL_ERROR) if fields.key?(:resolved_capture_nums) && fields[:resolved_capture_nums].nil?

        klass.new(**fields)
      end
      nodes.fetch(root)
    end

    # The expression of a class of `Naraku::C.node_t` as a
    # `Naraku::ClassExpr`.
    def self.class_expr(root)
      children = ->(expr) { [expr[:child], *expr[:children]].compact }
      exprs = objects_of(root, children) do |expr, objects|
        klass = CLASS_EXPR_CLASSES.fetch(expr[:type])
        fields = fields_of(expr.except(:type), objects)
        klass.new(**(klass == ClassExpr::Range ? RANGE_ENDS.merge(fields) : fields))
      end
      exprs.fetch(root)
    end

    # The fields of a node or of an expression of a class, with the objects
    # of the Hashes in it (`objects`), and the values of the enumerations by
    # their names: by the names of the members of the classes (`Members`).
    def self.fields_of(fields, objects)
      %i[child yes_child no_child].each { fields[it] &&= objects.fetch(fields[it]) }
      fields[:children] = fields[:children].map { objects.fetch(it) }.freeze if fields.key?(:children)
      ENUMERATIONS.each { |name, names| fields[name] = names.fetch(fields[name]) if fields.key?(name) }
      Members.of(fields)
    end
  end
  private_constant :Parsing

  # :call-seq:
  #   parse(pattern, enc,
  #         extended_mode: false, ignore_case: false, dot_allows_newline: false,
  #         char_type_is_ascii_only: true, posix_char_class_is_ascii_only: false,
  #         case_fold: Naraku::CaseFold::DEFAULT,
  #         class_sets: false, string_escapes: false, unicode_consistent: false, strict_escapes: false,
  #         grapheme_cluster_boundaries: false, strict_assertion_quantifiers: false,
  #         character_names: false, possessive_intervals: false,
  #         limits: Naraku::PatternLimits::DEFAULT) -> parse_result
  #
  # Parses the pattern `pattern` (a String) in the encoding `enc` (a
  # `Naraku::Encoding`) with the options of parsing, and resolves the names
  # and the references in it (`nk_parser_init` with an `nk_parser_options_t`,
  # `nk_parser_parse` and `nk_parser_postprocess`): a `Naraku::ParseResult`,
  # with the tree, the warnings, the information of the captures, and the
  # execution settings and the limits written at the head of the pattern.
  # The parser reads the bytes of `pattern`, by `enc`; the strings that
  # it makes (e.g., the names in the tree) have the encoding of `pattern`.
  #
  # Raises `Naraku::ParseError` on an error of parsing or of resolving, with
  # the warnings, the execution settings and the limits read up to it;
  # `Naraku::Error` on an error of `nk_parser_init`; and `ArgumentError` for
  # an option that is not one of these.
  #
  # The options set the fields of `nk_parser_options_t` of the same names.
  # The flags of the pattern, which the options of a group change in the
  # group:
  #
  # - `extended_mode` (`false`): the extended mode, as `x`.
  # - `ignore_case` (`false`): ignoring the case, as `i`.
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
  #   `Naraku::CaseFold`, as `(*case_fold=...)` (its kind) and
  #   `(*case_fold_locale=...)` (its locale).
  # - `class_sets`, `string_escapes`, `unicode_consistent`,
  #   `strict_escapes`, `grapheme_cluster_boundaries`,
  #   `strict_assertion_quantifiers`, `character_names`,
  #   `possessive_intervals` (each `false`): the switch of the same name
  #   (e.g., `(*class_sets)`).
  #
  # The limits:
  #
  # - `limits` (`Naraku::PatternLimits::DEFAULT`): the limits of reading and
  #   compiling the pattern, a `Naraku::PatternLimits` (the `limits` of
  #   `nk_parser_options_t`; the stack is counted from where parsing begins,
  #   as the `stack_base` of the options is 0). The switches at the head of
  #   the pattern may lower them, but not raise them
  #   (`Naraku::ParseResult#limits` has the ones that the parser keeps);
  #   parsing that exceeds a limit raises a `Naraku::ParseError` of a limit
  #   (e.g., `Naraku::ErrorCode::PARSE_DEPTH_LIMIT_EXCEEDED`).
  def self.parse(pattern, enc, **options)
    options = Parsing.options(enc, options)
    parser = C::Parser.allocate
    C.parser_init(pattern, enc.c_encoding, options, parser)

    # The tree lives in the arena of the parser of C, which is kept for the
    # compiler in C (`Naraku::ParseResult#c_root`) and freed on an error.
    begin
      error = begin
        node = C.parser_parse(parser)
        C.parser_postprocess(parser, node) if node
        nil
      rescue C::Error => e
        e
      end
      # What was read up to an error, as C can read it after the error.
      warnings = Parsing.warnings(C.parser_warnings(parser))
      execution_settings = Parsing.execution_settings(C.parser_execution_settings(parser))
      fields = C.parser_t(parser)
      limits = PatternLimits.from_ext(fields[:limits])
      raise ParseError.new(error.code, *Parsing.error_place(fields), pattern:, enc:, warnings:, execution_settings:, limits:) if error

      ParseResult.new(
        tree: node && Parsing.tree(C.node_t(node)), warnings:, capture_entries: fields[:capture_entries].map { CaptureEntry.new(**it) },
        **Members.of(fields.slice(:num_capture_groups, :has_named_captures, :capture_names_map)), execution_settings:, limits:,
        c_root: node
      )
    rescue StandardError
      C.parser_free(parser)
      raise
    end
  end

  # :call-seq:
  #   parse_light(pattern, enc, recovers_errors: false, **options) -> light_parse_result
  #
  # Parses the pattern `pattern` (a String) in the encoding `enc` (a
  # `Naraku::Encoding`) by the light parser (`nk_prism_parse_regexp`), with
  # the encoding for prism of the same name and the options of parsing (the
  # ones of `Naraku.parse`), in place of `Naraku.parse`: a
  # `Naraku::LightParseResult`, with the warnings and the information of the
  # captures as `Naraku.parse` gives them (without the names, no entries of
  # the captures), and without the tree.
  #
  # Raises `Naraku::ParseError` on an error (the first one found), with the
  # warnings found up to it, and `ArgumentError` if the encoding has no
  # encoding for prism (`Naraku::Encoding#has_prism_encoding?`), and for an
  # option that is not one. With `recovers_errors` true, it reads on after
  # the errors that keep the structure of the pattern, and the error has all
  # the errors (`Naraku::ParseError#errors`).
  def self.parse_light(pattern, enc, recovers_errors: false, **options)
    options = Parsing.options(enc, options)
    prism_enc = enc.prism_encoding || raise(ArgumentError, 'the encoding has no encoding for prism')
    warnings = []
    errors = []
    capture_entries = []
    capture_names_map = {}
    callbacks = {
      data: nil,
      warning: ->(_, code, offset, length) { warnings << Warning.new(code:, offset:, length:) },
      named_capture: lambda do |_, name, name_offset, name_length, capture_nums|
        capture_names_map[name] = capture_entries.size
        capture_entries << CaptureEntry.new(name:, name_offset:, name_length:, capture_nums:)
      end,
      error: recovers_errors ? ->(_, code, offset, length) { errors << ParseError.new(code, offset, length, pattern:, enc:) } : nil,
    }
    result = C.prism_parse_regexp(pattern, prism_enc, options, callbacks)
    error = [result[:error], result[:error_offset], result[:error_length]]
    raise ParseError.new(*error, pattern:, enc:, warnings:, errors:) unless result[:error] == C::SUCCESS

    LightParseResult.new(
      warnings:, **Members.of(result.slice(:num_capture_groups, :has_named_captures)), capture_entries:, capture_names_map:
    )
  end
end
