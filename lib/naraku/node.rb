# frozen_string_literal: true

module Naraku
  # A node of the tree of a pattern (`nk_node_t`): an object of the class of
  # its type. The classes include this module.
  #
  # The fields are the ones of the struct of the node in C, but the fields of
  # an `nk_char_settings_t` are fields of the node itself, the values of the
  # enumerations are Symbols, a field that another field makes void is `nil`,
  # and a field of true or false is named as a question (`positive?` for
  # `is_positive`).
  module Node
    # The type of the node (`nk_node_type_t`), as a Symbol.
    def type
      TYPES.fetch(self.class)
    end

    # The nodes in the node, in their order, as an Array of `Naraku::Node`.
    def child_nodes
      case self
      when Assertion, Quantifier, Capture, Group, Atomic, Absence then [child].compact
      when Conditional then [yes_child, no_child].compact
      when Concat, Alt then children
      else []
      end
    end

    # A node of no type (`NK_NODE_TYPE_UNKNOWN`), which the parser does not
    # make.
    Unknown = Data.define(:span_offset, :span_length)

    class Unknown
      include Node

      ##
      # :attr_reader: span_offset
      #
      # The offset of the node in the pattern, in bytes.

      ##
      # :attr_reader: span_length
      #
      # The length of the node in the pattern, in bytes.
    end

    # A literal (`nk_literal_node_t`): the characters written in a row,
    # without a quantifier.
    Literal = Data.define(:span_offset, :span_length, :buf, :ignore_case?, :case_fold, :charset_mode)

    class Literal
      include Node

      ##
      # :attr_reader: span_offset
      #
      # The offset of the node in the pattern, in bytes.

      ##
      # :attr_reader: span_length
      #
      # The length of the node in the pattern, in bytes.

      ##
      # :attr_reader: buf
      #
      # The bytes of the characters, the escapes as the characters that they
      # write.

      ##
      # :attr_reader: ignore_case?
      #
      # Whether the case is ignored there (as under `i`).

      ##
      # :attr_reader: case_fold
      #
      # The case folding there, a `Naraku::CaseFold`.

      ##
      # :attr_reader: charset_mode
      #
      # The charset there (`nk_charset_mode_t`): `:compat`, or `:consistent`
      # under `(*unicode_consistent)`.
    end

    # A character class (`nk_char_class_node_t`).
    CharClass = Data.define(:span_offset, :span_length, :class_sets?, :string_escapes?, :ignore_case?, :case_fold, :charset_mode,
                            :expr)

    class CharClass
      include Node

      ##
      # :attr_reader: span_offset
      #
      # The offset of the node in the pattern, in bytes.

      ##
      # :attr_reader: span_length
      #
      # The length of the node in the pattern, in bytes.

      ##
      # :attr_reader: class_sets?
      #
      # Whether `(*class_sets)` is on there.

      ##
      # :attr_reader: string_escapes?
      #
      # Whether `(*string_escapes)` is on there.

      ##
      # :attr_reader: ignore_case?
      #
      # Whether the case is ignored there (as under `i`).

      ##
      # :attr_reader: case_fold
      #
      # The case folding there, a `Naraku::CaseFold`.

      ##
      # :attr_reader: charset_mode
      #
      # The charset there (`nk_charset_mode_t`): `:compat`, or `:consistent`
      # under `(*unicode_consistent)`.

      ##
      # :attr_reader: expr
      #
      # The expression of the class, a `Naraku::ClassExpr`.
    end

    # A character type (`nk_char_type_node_t`).
    CharType = Data.define(:span_offset, :span_length, :ignore_case?, :case_fold, :charset_mode, :positive?, :ascii_only?,
                           :char_type)

    class CharType
      include Node

      ##
      # :attr_reader: span_offset
      #
      # The offset of the node in the pattern, in bytes.

      ##
      # :attr_reader: span_length
      #
      # The length of the node in the pattern, in bytes.

      ##
      # :attr_reader: ignore_case?
      #
      # Whether the case is ignored there (as under `i`).

      ##
      # :attr_reader: case_fold
      #
      # The case folding there, a `Naraku::CaseFold`.

      ##
      # :attr_reader: charset_mode
      #
      # The charset there (`nk_charset_mode_t`): `:compat`, or `:consistent`
      # under `(*unicode_consistent)`.

      ##
      # :attr_reader: positive?
      #
      # Whether it is not negated (`\w`, not `\W`).

      ##
      # :attr_reader: ascii_only?
      #
      # Whether it is of ASCII only (as under `d` and `a`).

      ##
      # :attr_reader: char_type
      #
      # The type (`nk_char_type_t`): `:word`, `:digit`, `:space` or
      # `:hex_digit`.
    end

    # A property (`nk_char_prop_node_t`), with its name as it is written: the
    # parser does not look it up.
    CharProp = Data.define(:span_offset, :span_length, :ignore_case?, :case_fold, :charset_mode, :class_sets?, :string_escapes?,
                           :positive?, :name, :name_offset, :name_length)

    class CharProp
      include Node

      ##
      # :attr_reader: span_offset
      #
      # The offset of the node in the pattern, in bytes.

      ##
      # :attr_reader: span_length
      #
      # The length of the node in the pattern, in bytes.

      ##
      # :attr_reader: ignore_case?
      #
      # Whether the case is ignored there (as under `i`).

      ##
      # :attr_reader: case_fold
      #
      # The case folding there, a `Naraku::CaseFold`.

      ##
      # :attr_reader: charset_mode
      #
      # The charset there (`nk_charset_mode_t`): `:compat`, or `:consistent`
      # under `(*unicode_consistent)`.

      ##
      # :attr_reader: class_sets?
      #
      # Whether `(*class_sets)` is on there.

      ##
      # :attr_reader: string_escapes?
      #
      # Whether `(*string_escapes)` is on there.

      ##
      # :attr_reader: positive?
      #
      # Whether it is not negated (`\p{...}`, not `\P{...}` or `\p{^...}`).

      ##
      # :attr_reader: name
      #
      # The name in the braces, without `^`.

      ##
      # :attr_reader: name_offset
      #
      # The offset of the name in the pattern, in bytes.

      ##
      # :attr_reader: name_length
      #
      # The length of the name in the pattern, in bytes.
    end

    # A name of a character (`nk_char_name_node_t`), with the name as it is
    # written: the parser does not look it up.
    CharName = Data.define(:span_offset, :span_length, :ignore_case?, :case_fold, :charset_mode, :string_escapes?, :name,
                           :name_offset, :name_length)

    class CharName
      include Node

      ##
      # :attr_reader: span_offset
      #
      # The offset of the node in the pattern, in bytes.

      ##
      # :attr_reader: span_length
      #
      # The length of the node in the pattern, in bytes.

      ##
      # :attr_reader: ignore_case?
      #
      # Whether the case is ignored there (as under `i`).

      ##
      # :attr_reader: case_fold
      #
      # The case folding there, a `Naraku::CaseFold`.

      ##
      # :attr_reader: charset_mode
      #
      # The charset there (`nk_charset_mode_t`): `:compat`, or `:consistent`
      # under `(*unicode_consistent)`.

      ##
      # :attr_reader: string_escapes?
      #
      # Whether `(*string_escapes)` is on there.

      ##
      # :attr_reader: name
      #
      # The name in the braces.

      ##
      # :attr_reader: name_offset
      #
      # The offset of the name in the pattern, in bytes.

      ##
      # :attr_reader: name_length
      #
      # The length of the name in the pattern, in bytes.
    end

    # A dot (`nk_dot_node_t`; `.`).
    Dot = Data.define(:span_offset, :span_length, :allows_newline?)

    class Dot
      include Node

      ##
      # :attr_reader: span_offset
      #
      # The offset of the node in the pattern, in bytes.

      ##
      # :attr_reader: span_length
      #
      # The length of the node in the pattern, in bytes.

      ##
      # :attr_reader: allows_newline?
      #
      # Whether it matches a newline too (as under `m`).
    end

    # A newline (`nk_newline_node_t`; `\R`).
    Newline = Data.define(:span_offset, :span_length)

    class Newline
      include Node

      ##
      # :attr_reader: span_offset
      #
      # The offset of the node in the pattern, in bytes.

      ##
      # :attr_reader: span_length
      #
      # The length of the node in the pattern, in bytes.
    end

    # A grapheme cluster (`nk_grapheme_cluster_node_t`; `\X`).
    GraphemeCluster = Data.define(:span_offset, :span_length, :charset_mode)

    class GraphemeCluster
      include Node

      ##
      # :attr_reader: span_offset
      #
      # The offset of the node in the pattern, in bytes.

      ##
      # :attr_reader: span_length
      #
      # The length of the node in the pattern, in bytes.

      ##
      # :attr_reader: charset_mode
      #
      # The charset whose properties decide the clusters
      # (`nk_charset_mode_t`): `:compat`, or `:consistent` under
      # `(*unicode_consistent)`.
    end

    # A keep (`nk_keep_node_t`; `\K`).
    Keep = Data.define(:span_offset, :span_length)

    class Keep
      include Node

      ##
      # :attr_reader: span_offset
      #
      # The offset of the node in the pattern, in bytes.

      ##
      # :attr_reader: span_length
      #
      # The length of the node in the pattern, in bytes.
    end

    # A back reference (`nk_back_ref_node_t`).
    BackRef = Data.define(:span_offset, :span_length, :target_kind, :ignore_case?, :case_fold, :charset_mode, :has_name?, :name,
                          :capture_num, :resolved_capture_nums, :has_depth?, :depth)

    class BackRef
      include Node

      ##
      # :attr_reader: span_offset
      #
      # The offset of the node in the pattern, in bytes.

      ##
      # :attr_reader: span_length
      #
      # The length of the node in the pattern, in bytes.

      ##
      # :attr_reader: target_kind
      #
      # How it names its group (`nk_ref_target_kind_t`): `:capture_num` or
      # `:name`.

      ##
      # :attr_reader: ignore_case?
      #
      # Whether the case is ignored there (as under `i`).

      ##
      # :attr_reader: case_fold
      #
      # The case folding there, a `Naraku::CaseFold`.

      ##
      # :attr_reader: charset_mode
      #
      # The charset there (`nk_charset_mode_t`): `:compat`, or `:consistent`
      # under `(*unicode_consistent)`.

      ##
      # :attr_reader: has_name?
      #
      # Whether it names its group by a name (`target_kind` is `:name`).

      ##
      # :attr_reader: name
      #
      # The name of the group, or `nil`.

      ##
      # :attr_reader: capture_num
      #
      # The number of the group as written (`nil` for a name).

      ##
      # :attr_reader: resolved_capture_nums
      #
      # The numbers of the groups that it is resolved to, as an Array
      # (`nk_node_get_resolved_capture_nums`).

      ##
      # :attr_reader: has_depth?
      #
      # Whether it has a recursion level.

      ##
      # :attr_reader: depth
      #
      # The recursion level, relative to the level of the reference (`nil`
      # without one).
    end

    # A call of a group (`nk_call_node_t`).
    Call = Data.define(:span_offset, :span_length, :target_kind, :has_name?, :name, :capture_num, :resolved_capture_num)

    class Call
      include Node

      ##
      # :attr_reader: span_offset
      #
      # The offset of the node in the pattern, in bytes.

      ##
      # :attr_reader: span_length
      #
      # The length of the node in the pattern, in bytes.

      ##
      # :attr_reader: target_kind
      #
      # How it names its group (`nk_call_target_kind_t`): `:root` (`\g<0>`),
      # `:capture_num` or `:name`.

      ##
      # :attr_reader: has_name?
      #
      # Whether it names its group by a name (`target_kind` is `:name`).

      ##
      # :attr_reader: name
      #
      # The name of the group, or `nil`.

      ##
      # :attr_reader: capture_num
      #
      # The number of the group as written (`nil` unless `target_kind` is
      # `:capture_num`).

      ##
      # :attr_reader: resolved_capture_num
      #
      # The number of the group that it is resolved to, and 0 for the whole
      # pattern.
    end

    # An assertion (`nk_assertion_node_t`), with the lookarounds.
    Assertion = Data.define(:span_offset, :span_length, :assertion_type, :charset_mode, :ascii_only?, :child)

    class Assertion
      include Node

      ##
      # :attr_reader: span_offset
      #
      # The offset of the node in the pattern, in bytes.

      ##
      # :attr_reader: span_length
      #
      # The length of the node in the pattern, in bytes.

      ##
      # :attr_reader: assertion_type
      #
      # The type (`nk_assertion_type_t`), as a Symbol.

      ##
      # :attr_reader: charset_mode
      #
      # For the boundaries, the charset whose properties decide them
      # (`nk_charset_mode_t`).

      ##
      # :attr_reader: ascii_only?
      #
      # For `\b` and `\B`, whether the word characters are of ASCII only (as
      # under `a`).

      ##
      # :attr_reader: child
      #
      # The contents of a lookaround, a `Naraku::Node` (`nil` for the other
      # assertions).
    end

    # A quantifier (`nk_quantifier_node_t`).
    Quantifier = Data.define(:span_offset, :span_length, :min, :has_max?, :max, :quantifier_type, :child)

    class Quantifier
      include Node

      ##
      # :attr_reader: span_offset
      #
      # The offset of the node in the pattern, in bytes.

      ##
      # :attr_reader: span_length
      #
      # The length of the node in the pattern, in bytes.

      ##
      # :attr_reader: min
      #
      # The least number of the repetitions.

      ##
      # :attr_reader: has_max?
      #
      # Whether the number of the repetitions has an upper bound.

      ##
      # :attr_reader: max
      #
      # The most number of the repetitions (`nil` without an upper bound).

      ##
      # :attr_reader: quantifier_type
      #
      # The type (`nk_quantifier_type_t`): `:greedy` (`a*`), `:reluctant`
      # (`a*?`) or `:possessive` (`a*+`).

      ##
      # :attr_reader: child
      #
      # What is repeated, a `Naraku::Node`.
    end

    # A capturing group (`nk_capture_node_t`).
    Capture = Data.define(:span_offset, :span_length, :has_name?, :name, :name_offset, :name_length, :capture_num, :child)

    class Capture
      include Node

      ##
      # :attr_reader: span_offset
      #
      # The offset of the node in the pattern, in bytes.

      ##
      # :attr_reader: span_length
      #
      # The length of the node in the pattern, in bytes.

      ##
      # :attr_reader: has_name?
      #
      # Whether the group has a name.

      ##
      # :attr_reader: name
      #
      # The name of the group, or `nil`.

      ##
      # :attr_reader: name_offset
      #
      # The offset of the name in this group, in bytes, or `nil`.

      ##
      # :attr_reader: name_length
      #
      # The length of the name in this group, in bytes, or `nil`.

      ##
      # :attr_reader: capture_num
      #
      # The number of the group.

      ##
      # :attr_reader: child
      #
      # The contents of the group, a `Naraku::Node`.
    end

    # A group that does not capture (`nk_group_node_t`).
    Group = Data.define(:span_offset, :span_length, :child)

    class Group
      include Node

      ##
      # :attr_reader: span_offset
      #
      # The offset of the node in the pattern, in bytes.

      ##
      # :attr_reader: span_length
      #
      # The length of the node in the pattern, in bytes.

      ##
      # :attr_reader: child
      #
      # The contents of the group, a `Naraku::Node`.
    end

    # An atomic group (`nk_atomic_node_t`).
    Atomic = Data.define(:span_offset, :span_length, :child)

    class Atomic
      include Node

      ##
      # :attr_reader: span_offset
      #
      # The offset of the node in the pattern, in bytes.

      ##
      # :attr_reader: span_length
      #
      # The length of the node in the pattern, in bytes.

      ##
      # :attr_reader: child
      #
      # The contents of the group, a `Naraku::Node`.
    end

    # An absence operator (`nk_absence_node_t`).
    Absence = Data.define(:span_offset, :span_length, :child)

    class Absence
      include Node

      ##
      # :attr_reader: span_offset
      #
      # The offset of the node in the pattern, in bytes.

      ##
      # :attr_reader: span_length
      #
      # The length of the node in the pattern, in bytes.

      ##
      # :attr_reader: child
      #
      # The contents of the operator, a `Naraku::Node`.
    end

    # A conditional (`nk_conditional_node_t`).
    Conditional = Data.define(:span_offset, :span_length, :target_kind, :has_name?, :name, :capture_num, :resolved_capture_nums,
                              :has_depth?, :depth, :yes_child, :no_child)

    class Conditional
      include Node

      ##
      # :attr_reader: span_offset
      #
      # The offset of the node in the pattern, in bytes.

      ##
      # :attr_reader: span_length
      #
      # The length of the node in the pattern, in bytes.

      ##
      # :attr_reader: target_kind
      #
      # How it names its group (`nk_ref_target_kind_t`): `:capture_num` or
      # `:name`.

      ##
      # :attr_reader: has_name?
      #
      # Whether it names its group by a name (`target_kind` is `:name`).

      ##
      # :attr_reader: name
      #
      # The name of the group, or `nil`.

      ##
      # :attr_reader: capture_num
      #
      # The number of the group as written (`nil` for a name).

      ##
      # :attr_reader: resolved_capture_nums
      #
      # The numbers of the groups that it is resolved to, as an Array
      # (`nk_node_get_resolved_capture_nums`).

      ##
      # :attr_reader: has_depth?
      #
      # Whether it has a recursion level.

      ##
      # :attr_reader: depth
      #
      # The recursion level, relative to the level of the reference (`nil`
      # without one).

      ##
      # :attr_reader: yes_child
      #
      # What is matched when the group is set, a `Naraku::Node`.

      ##
      # :attr_reader: no_child
      #
      # What is matched when the group is not set, a `Naraku::Node`, or `nil`.
    end

    # A concatenation (`nk_concat_node_t`).
    Concat = Data.define(:span_offset, :span_length, :children)

    class Concat
      include Node

      ##
      # :attr_reader: span_offset
      #
      # The offset of the node in the pattern, in bytes.

      ##
      # :attr_reader: span_length
      #
      # The length of the node in the pattern, in bytes.

      ##
      # :attr_reader: children
      #
      # The nodes of the concatenation, in their order, as an Array of
      # `Naraku::Node`.
    end

    # An alternation (`nk_alt_node_t`).
    Alt = Data.define(:span_offset, :span_length, :children)

    class Alt
      include Node

      ##
      # :attr_reader: span_offset
      #
      # The offset of the node in the pattern, in bytes.

      ##
      # :attr_reader: span_length
      #
      # The length of the node in the pattern, in bytes.

      ##
      # :attr_reader: children
      #
      # The alternatives, in their order, as an Array of `Naraku::Node`.
    end

    TYPES = {
      Unknown => :unknown, Literal => :literal, CharClass => :char_class, CharType => :char_type,
      CharProp => :char_prop, CharName => :char_name, Dot => :dot, Newline => :newline,
      GraphemeCluster => :grapheme_cluster, Keep => :keep, BackRef => :back_ref, Call => :call,
      Assertion => :assertion, Quantifier => :quantifier, Capture => :capture, Group => :group,
      Atomic => :atomic, Absence => :absence, Conditional => :conditional, Concat => :concat,
      Alt => :alt
    }.compare_by_identity.freeze
    private_constant :TYPES
  end

  # An expression of a character class (`nk_class_expr_t`): an object of the
  # class of its type. The classes include this module.
  #
  # The items written in a row bind tighter than the operators, and a chain of
  # one operator is one expression. A nested class is the expression of its
  # contents, whose span is widened to the brackets.
  module ClassExpr
    # The type of the expression (`nk_class_expr_type_t`), as a Symbol.
    def type
      TYPES.fetch(self.class)
    end

    # The expressions in the expression, in their order, as an Array of
    # `Naraku::ClassExpr`.
    def child_exprs
      case self
      when String, Union, Intersection, Difference, SymmetricDifference then children
      when Complement then [child]
      else []
      end
    end

    # A character by its code (`NK_CLASS_EXPR_CODE`).
    Code = Data.define(:span_offset, :span_length, :code)

    class Code
      include ClassExpr

      ##
      # :attr_reader: span_offset
      #
      # The offset of the expression in the pattern, in bytes.

      ##
      # :attr_reader: span_length
      #
      # The length of the expression in the pattern, in bytes.

      ##
      # :attr_reader: code
      #
      # The code of the character.
    end

    # A range (`NK_CLASS_EXPR_RANGE`). An end is a code, or a name of
    # `\N{...}` as it is written.
    Range = Data.define(:span_offset, :span_length, :begin_code, :begin_name, :begin_name_offset, :begin_name_length, :end_code,
                        :end_name, :end_name_offset, :end_name_length)

    class Range
      include ClassExpr

      ##
      # :attr_reader: span_offset
      #
      # The offset of the expression in the pattern, in bytes.

      ##
      # :attr_reader: span_length
      #
      # The length of the expression in the pattern, in bytes.

      ##
      # :attr_reader: begin_code
      #
      # The code of the first character (`nil` for an end of `\N{...}`).

      ##
      # :attr_reader: begin_name
      #
      # The name of the first character of `\N{...}` (`nil` for a code).

      ##
      # :attr_reader: begin_name_offset
      #
      # The offset of the name of the first character in the pattern, in bytes
      # (`nil` for a code).

      ##
      # :attr_reader: begin_name_length
      #
      # The length of the name of the first character in the pattern, in bytes
      # (`nil` for a code).

      ##
      # :attr_reader: end_code
      #
      # The code of the last character (`nil` for an end of `\N{...}`).

      ##
      # :attr_reader: end_name
      #
      # The name of the last character of `\N{...}` (`nil` for a code).

      ##
      # :attr_reader: end_name_offset
      #
      # The offset of the name of the last character in the pattern, in bytes
      # (`nil` for a code).

      ##
      # :attr_reader: end_name_length
      #
      # The length of the name of the last character in the pattern, in bytes
      # (`nil` for a code).
    end

    # A character type (`NK_CLASS_EXPR_CHAR_TYPE`).
    CharType = Data.define(:span_offset, :span_length, :positive?, :ascii_only?, :char_type)

    class CharType
      include ClassExpr

      ##
      # :attr_reader: span_offset
      #
      # The offset of the expression in the pattern, in bytes.

      ##
      # :attr_reader: span_length
      #
      # The length of the expression in the pattern, in bytes.

      ##
      # :attr_reader: positive?
      #
      # Whether it is not negated (`\w`, not `\W`).

      ##
      # :attr_reader: ascii_only?
      #
      # Whether it is of ASCII only (as under `d` and `a`).

      ##
      # :attr_reader: char_type
      #
      # The type (`nk_char_type_t`): `:word`, `:digit`, `:space` or
      # `:hex_digit`.
    end

    # A POSIX bracket (`NK_CLASS_EXPR_POSIX_CLASS`).
    PosixClass = Data.define(:span_offset, :span_length, :positive?, :ascii_only?, :posix_class)

    class PosixClass
      include ClassExpr

      ##
      # :attr_reader: span_offset
      #
      # The offset of the expression in the pattern, in bytes.

      ##
      # :attr_reader: span_length
      #
      # The length of the expression in the pattern, in bytes.

      ##
      # :attr_reader: positive?
      #
      # Whether it is not negated (`[:alpha:]`, not `[:^alpha:]`).

      ##
      # :attr_reader: ascii_only?
      #
      # Whether it is of ASCII only (as under `a`).

      ##
      # :attr_reader: posix_class
      #
      # The class (`nk_posix_char_class_t`), as a Symbol.
    end

    # A property (`NK_CLASS_EXPR_CHAR_PROP`), with its name as it is written.
    CharProp = Data.define(:span_offset, :span_length, :positive?, :name, :name_offset, :name_length)

    class CharProp
      include ClassExpr

      ##
      # :attr_reader: span_offset
      #
      # The offset of the expression in the pattern, in bytes.

      ##
      # :attr_reader: span_length
      #
      # The length of the expression in the pattern, in bytes.

      ##
      # :attr_reader: positive?
      #
      # Whether it is not negated (`\p{...}`, not `\P{...}` or `\p{^...}`).

      ##
      # :attr_reader: name
      #
      # The name in the braces, without `^`.

      ##
      # :attr_reader: name_offset
      #
      # The offset of the name in the pattern, in bytes.

      ##
      # :attr_reader: name_length
      #
      # The length of the name in the pattern, in bytes.
    end

    # A name of a character (`NK_CLASS_EXPR_CHAR_NAME`), with the name as it
    # is written.
    CharName = Data.define(:span_offset, :span_length, :name, :name_offset, :name_length)

    class CharName
      include ClassExpr

      ##
      # :attr_reader: span_offset
      #
      # The offset of the expression in the pattern, in bytes.

      ##
      # :attr_reader: span_length
      #
      # The length of the expression in the pattern, in bytes.

      ##
      # :attr_reader: name
      #
      # The name in the braces.

      ##
      # :attr_reader: name_offset
      #
      # The offset of the name in the pattern, in bytes.

      ##
      # :attr_reader: name_length
      #
      # The length of the name in the pattern, in bytes.
    end

    # A string under `(*string_escapes)` (`NK_CLASS_EXPR_STRING`): none or two
    # or more characters.
    String = Data.define(:span_offset, :span_length, :children)

    class String
      include ClassExpr

      ##
      # :attr_reader: span_offset
      #
      # The offset of the expression in the pattern, in bytes.

      ##
      # :attr_reader: span_length
      #
      # The length of the expression in the pattern, in bytes.

      ##
      # :attr_reader: children
      #
      # The characters of the string, as an Array of `Naraku::ClassExpr::Code`
      # and `Naraku::ClassExpr::CharName`.
    end

    # The items written in a row (`NK_CLASS_EXPR_UNION`), and the alternatives
    # of `\q{...}`.
    Union = Data.define(:span_offset, :span_length, :children)

    class Union
      include ClassExpr

      ##
      # :attr_reader: span_offset
      #
      # The offset of the expression in the pattern, in bytes.

      ##
      # :attr_reader: span_length
      #
      # The length of the expression in the pattern, in bytes.

      ##
      # :attr_reader: children
      #
      # The items, as an Array of `Naraku::ClassExpr` (two or more).
    end

    # An intersection (`NK_CLASS_EXPR_INTERSECTION`; `&&`).
    Intersection = Data.define(:span_offset, :span_length, :children)

    class Intersection
      include ClassExpr

      ##
      # :attr_reader: span_offset
      #
      # The offset of the expression in the pattern, in bytes.

      ##
      # :attr_reader: span_length
      #
      # The length of the expression in the pattern, in bytes.

      ##
      # :attr_reader: children
      #
      # The operands, as an Array of `Naraku::ClassExpr` (two or more).
    end

    # A difference under `(*class_sets)` (`NK_CLASS_EXPR_DIFFERENCE`; `--`).
    Difference = Data.define(:span_offset, :span_length, :children)

    class Difference
      include ClassExpr

      ##
      # :attr_reader: span_offset
      #
      # The offset of the expression in the pattern, in bytes.

      ##
      # :attr_reader: span_length
      #
      # The length of the expression in the pattern, in bytes.

      ##
      # :attr_reader: children
      #
      # The operands, as an Array of `Naraku::ClassExpr` (two or more, folded
      # from the left).
    end

    # A symmetric difference under `(*class_sets)`
    # (`NK_CLASS_EXPR_SYMMETRIC_DIFFERENCE`; `~~`).
    SymmetricDifference = Data.define(:span_offset, :span_length, :children)

    class SymmetricDifference
      include ClassExpr

      ##
      # :attr_reader: span_offset
      #
      # The offset of the expression in the pattern, in bytes.

      ##
      # :attr_reader: span_length
      #
      # The length of the expression in the pattern, in bytes.

      ##
      # :attr_reader: children
      #
      # The operands, as an Array of `Naraku::ClassExpr` (two or more).
    end

    # A complement (`NK_CLASS_EXPR_COMPLEMENT`; `[^...]`).
    Complement = Data.define(:span_offset, :span_length, :child)

    class Complement
      include ClassExpr

      ##
      # :attr_reader: span_offset
      #
      # The offset of the expression in the pattern, in bytes.

      ##
      # :attr_reader: span_length
      #
      # The length of the expression in the pattern, in bytes.

      ##
      # :attr_reader: child
      #
      # What is complemented, a `Naraku::ClassExpr`.
    end

    TYPES = {
      Code => :code, Range => :range, CharType => :char_type, PosixClass => :posix_class,
      CharProp => :char_prop, CharName => :char_name, String => :string, Union => :union,
      Intersection => :intersection, Difference => :difference, SymmetricDifference => :symmetric_difference, Complement => :complement
    }.compare_by_identity.freeze
    private_constant :TYPES
  end
end
