# frozen_string_literal: true

module Naraku
  # A node of the tree of a pattern (`nk_node_t`), an object of the class of
  # its type. A field that another field makes void is `nil`. The offsets and
  # the lengths are in bytes.
  # @defgroup node The node
  # @group node
  module Node
    # The type of the node (`nk_node_type_t`).
    #: () -> Symbol
    def type
      TYPES.fetch(self.class)
    end

    # The nodes in the node, in their order.
    #: () -> Array[Node]
    def child_nodes
      case self
      when Assertion, Quantifier, Capture, Group, Atomic, Absence then [child].compact
      when Conditional then [yes_child, no_child].compact
      when Concat, Alt then children
      else []
      end
    end

    # A node of no type (`NK_NODE_TYPE_UNKNOWN`), which the parser never makes.
    # @defgroup members Members
    # @group members
    Unknown = Data.define(
      :span_offset, #: Integer
      :span_length #: Integer
    )

    class Unknown
      include Node
    end

    # A literal (`nk_literal_node_t`), characters in a row without a quantifier.
    # @defgroup members Members
    # @group members
    Literal = Data.define(
      :span_offset, #: Integer
      :span_length, #: Integer
      # The bytes of the characters, with the escapes as what they write.
      :buf, #: String
      :ignore_case?, #: bool
      :case_fold, #: CaseFold
      :charset_mode #: :compat | :consistent
    )

    class Literal
      include Node
    end

    # A character class (`nk_char_class_node_t`).
    # @defgroup members Members
    # @group members
    CharClass = Data.define(
      :span_offset, #: Integer
      :span_length, #: Integer
      :class_sets?, #: bool
      :string_escapes?, #: bool
      :ignore_case?, #: bool
      :case_fold, #: CaseFold
      :charset_mode, #: :compat | :consistent
      :expr #: ClassExpr
    )

    class CharClass
      include Node
    end

    # A character type (`nk_char_type_node_t`).
    # @defgroup members Members
    # @group members
    CharType = Data.define(
      :span_offset, #: Integer
      :span_length, #: Integer
      :ignore_case?, #: bool
      :case_fold, #: CaseFold
      :charset_mode, #: :compat | :consistent
      :positive?, #: bool
      :ascii_only?, #: bool
      :char_type #: :word | :digit | :space | :hex_digit
    )

    class CharType
      include Node
    end

    # A property (`nk_char_prop_node_t`), with its name not looked up.
    # @defgroup members Members
    # @group members
    CharProp = Data.define(
      :span_offset, #: Integer
      :span_length, #: Integer
      :ignore_case?, #: bool
      :case_fold, #: CaseFold
      :charset_mode, #: :compat | :consistent
      :class_sets?, #: bool
      :string_escapes?, #: bool
      :positive?, #: bool
      # Without `^`.
      :name, #: String
      :name_offset, #: Integer
      :name_length #: Integer
    )

    class CharProp
      include Node
    end

    # A name of a character (`nk_char_name_node_t`), not looked up.
    # @defgroup members Members
    # @group members
    CharName = Data.define(
      :span_offset, #: Integer
      :span_length, #: Integer
      :ignore_case?, #: bool
      :case_fold, #: CaseFold
      :charset_mode, #: :compat | :consistent
      :string_escapes?, #: bool
      :name, #: String
      :name_offset, #: Integer
      :name_length #: Integer
    )

    class CharName
      include Node
    end

    # A dot (`nk_dot_node_t`; `.`).
    # @defgroup members Members
    # @group members
    Dot = Data.define(
      :span_offset, #: Integer
      :span_length, #: Integer
      :allows_newline? #: bool
    )

    class Dot
      include Node
    end

    # A newline (`nk_newline_node_t`; `\R`).
    # @defgroup members Members
    # @group members
    Newline = Data.define(
      :span_offset, #: Integer
      :span_length #: Integer
    )

    class Newline
      include Node
    end

    # A grapheme cluster (`nk_grapheme_cluster_node_t`; `\X`).
    # @defgroup members Members
    # @group members
    GraphemeCluster = Data.define(
      :span_offset, #: Integer
      :span_length, #: Integer
      :charset_mode #: :compat | :consistent
    )

    class GraphemeCluster
      include Node
    end

    # A keep (`nk_keep_node_t`; `\K`).
    # @defgroup members Members
    # @group members
    Keep = Data.define(
      :span_offset, #: Integer
      :span_length #: Integer
    )

    class Keep
      include Node
    end

    # A back reference (`nk_back_ref_node_t`).
    # @defgroup members Members
    # @group members
    BackRef = Data.define(
      :span_offset, #: Integer
      :span_length, #: Integer
      :target_kind, #: :capture_num | :name
      :ignore_case?, #: bool
      :case_fold, #: CaseFold
      :charset_mode, #: :compat | :consistent
      :has_name?, #: bool
      :name, #: String?
      # The number of the group as written.
      :capture_num, #: Integer?
      :resolved_capture_nums, #: Array[Integer]
      :has_depth?, #: bool
      # The recursion level relative to the reference.
      :depth #: Integer?
    )

    class BackRef
      include Node
    end

    # A call of a group (`nk_call_node_t`).
    # @defgroup members Members
    # @group members
    Call = Data.define(
      :span_offset, #: Integer
      :span_length, #: Integer
      :target_kind, #: :root | :capture_num | :name
      :has_name?, #: bool
      :name, #: String?
      # The number of the group as written.
      :capture_num, #: Integer?
      # 0 for the whole pattern.
      :resolved_capture_num #: Integer
    )

    class Call
      include Node
    end

    # An assertion (`nk_assertion_node_t`), with the lookarounds.
    # @defgroup members Members
    # @defgroup types Types
    # @group members
    Assertion = Data.define(
      :span_offset, #: Integer
      :span_length, #: Integer
      :assertion_type, #: assertion_type
      :charset_mode, #: :compat | :consistent
      # Whether the word characters of `\b` and `\B` are of ASCII only.
      :ascii_only?, #: bool
      # The contents of a lookaround.
      :child #: Node?
    )

    class Assertion
      include Node

      # The types of the assertions (`nk_assertion_type_t`).
      # @group types
      # @rbs!
      #   type assertion_type = :begin_of_line | :end_of_line | :begin_of_string | :end_of_string_strict
      #                       | :end_of_string_loose | :end_of_previous_match | :word_boundary | :non_word_boundary
      #                       | :grapheme_boundary | :non_grapheme_boundary | :positive_lookahead | :negative_lookahead
      #                       | :positive_lookbehind | :negative_lookbehind
    end

    # A quantifier (`nk_quantifier_node_t`).
    # @defgroup members Members
    # @group members
    Quantifier = Data.define(
      :span_offset, #: Integer
      :span_length, #: Integer
      :min, #: Integer
      :has_max?, #: bool
      :max, #: Integer?
      :quantifier_type, #: :greedy | :reluctant | :possessive
      :child #: Node
    )

    class Quantifier
      include Node
    end

    # A capturing group (`nk_capture_node_t`).
    # @defgroup members Members
    # @group members
    Capture = Data.define(
      :span_offset, #: Integer
      :span_length, #: Integer
      :has_name?, #: bool
      :name, #: String?
      :name_offset, #: Integer?
      :name_length, #: Integer?
      :capture_num, #: Integer
      :child #: Node
    )

    class Capture
      include Node
    end

    # A group that does not capture (`nk_group_node_t`).
    # @defgroup members Members
    # @group members
    Group = Data.define(
      :span_offset, #: Integer
      :span_length, #: Integer
      :has_flags?, #: bool
      :child #: Node
    )

    class Group
      include Node
    end

    # An atomic group (`nk_atomic_node_t`).
    # @defgroup members Members
    # @group members
    Atomic = Data.define(
      :span_offset, #: Integer
      :span_length, #: Integer
      :child #: Node
    )

    class Atomic
      include Node
    end

    # An absence operator (`nk_absence_node_t`).
    # @defgroup members Members
    # @group members
    Absence = Data.define(
      :span_offset, #: Integer
      :span_length, #: Integer
      :child #: Node
    )

    class Absence
      include Node
    end

    # A conditional (`nk_conditional_node_t`).
    # @defgroup members Members
    # @group members
    Conditional = Data.define(
      :span_offset, #: Integer
      :span_length, #: Integer
      :target_kind, #: :capture_num | :name
      :has_name?, #: bool
      :name, #: String?
      # The number of the group as written.
      :capture_num, #: Integer?
      :resolved_capture_nums, #: Array[Integer]
      :has_depth?, #: bool
      # The recursion level relative to the reference.
      :depth, #: Integer?
      :yes_child, #: Node
      # What is matched when the group is not set.
      :no_child #: Node?
    )

    class Conditional
      include Node
    end

    # A concatenation (`nk_concat_node_t`).
    # @defgroup members Members
    # @group members
    Concat = Data.define(
      :span_offset, #: Integer
      :span_length, #: Integer
      :children #: Array[Node]
    )

    class Concat
      include Node
    end

    # An alternation (`nk_alt_node_t`).
    # @defgroup members Members
    # @group members
    Alt = Data.define(
      :span_offset, #: Integer
      :span_length, #: Integer
      :children #: Array[Node]
    )

    class Alt
      include Node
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

  # An expression of a character class (`nk_class_expr_t`), an object of the
  # class of its type. A nested class is the expression of its contents, with
  # the span of the brackets. The offsets and the lengths are in bytes.
  # @defgroup expr The expression
  # @group expr
  module ClassExpr
    # The type of the expression (`nk_class_expr_type_t`).
    #: () -> Symbol
    def type
      TYPES.fetch(self.class)
    end

    # The expressions in the expression.
    #: () -> Array[ClassExpr]
    def child_exprs
      case self
      when String, Union, Intersection, Difference, SymmetricDifference then children
      when Complement then [child]
      else []
      end
    end

    # A character by its code (`NK_CLASS_EXPR_CODE`).
    # @defgroup members Members
    # @group members
    Code = Data.define(
      :span_offset, #: Integer
      :span_length, #: Integer
      :code #: Integer
    )

    class Code
      include ClassExpr
    end

    # A range (`NK_CLASS_EXPR_RANGE`), with codes or names of `\N{...}` as ends.
    # @defgroup members Members
    # @group members
    Range = Data.define(
      :span_offset, #: Integer
      :span_length, #: Integer
      :begin_code, #: Integer?
      :begin_name, #: ::String?
      :begin_name_offset, #: Integer?
      :begin_name_length, #: Integer?
      :end_code, #: Integer?
      :end_name, #: ::String?
      :end_name_offset, #: Integer?
      :end_name_length #: Integer?
    )

    class Range
      include ClassExpr
    end

    # A character type (`NK_CLASS_EXPR_CHAR_TYPE`).
    # @defgroup members Members
    # @group members
    CharType = Data.define(
      :span_offset, #: Integer
      :span_length, #: Integer
      :positive?, #: bool
      :ascii_only?, #: bool
      :char_type #: :word | :digit | :space | :hex_digit
    )

    class CharType
      include ClassExpr
    end

    # A POSIX bracket (`NK_CLASS_EXPR_POSIX_BRACKET`).
    # @defgroup members Members
    # @group members
    PosixBracket = Data.define(
      :span_offset, #: Integer
      :span_length, #: Integer
      :positive?, #: bool
      :ascii_only?, #: bool
      :posix_bracket #: :alnum | :alpha | :blank | :cntrl | :digit | :graph | :lower | :print | :punct | :space | :upper | :xdigit | :ascii | :word
    )

    class PosixBracket
      include ClassExpr
    end

    # A property (`NK_CLASS_EXPR_CHAR_PROP`), with its name as it is written.
    # @defgroup members Members
    # @group members
    CharProp = Data.define(
      :span_offset, #: Integer
      :span_length, #: Integer
      :positive?, #: bool
      # Without `^`.
      :name, #: ::String
      :name_offset, #: Integer
      :name_length #: Integer
    )

    class CharProp
      include ClassExpr
    end

    # A name of a character (`NK_CLASS_EXPR_CHAR_NAME`), with the name as it
    # is written.
    # @defgroup members Members
    # @group members
    CharName = Data.define(
      :span_offset, #: Integer
      :span_length, #: Integer
      :name, #: ::String
      :name_offset, #: Integer
      :name_length #: Integer
    )

    class CharName
      include ClassExpr
    end

    # A string (`NK_CLASS_EXPR_STRING`), of no characters or of two or more.
    # @defgroup members Members
    # @group members
    String = Data.define(
      :span_offset, #: Integer
      :span_length, #: Integer
      :children #: Array[ClassExpr::Code | ClassExpr::CharName]
    )

    class String
      include ClassExpr
    end

    # The items written in a row (`NK_CLASS_EXPR_UNION`), and the alternatives
    # of `\q{...}`.
    # @defgroup members Members
    # @group members
    Union = Data.define(
      :span_offset, #: Integer
      :span_length, #: Integer
      # Two or more.
      :children #: Array[ClassExpr]
    )

    class Union
      include ClassExpr
    end

    # An intersection (`NK_CLASS_EXPR_INTERSECTION`; `&&`).
    # @defgroup members Members
    # @group members
    Intersection = Data.define(
      :span_offset, #: Integer
      :span_length, #: Integer
      # Two or more.
      :children #: Array[ClassExpr]
    )

    class Intersection
      include ClassExpr
    end

    # A difference under `(*class_sets)` (`NK_CLASS_EXPR_DIFFERENCE`; `--`).
    # @defgroup members Members
    # @group members
    Difference = Data.define(
      :span_offset, #: Integer
      :span_length, #: Integer
      # The operands, folded from the left.
      :children #: Array[ClassExpr]
    )

    class Difference
      include ClassExpr
    end

    # A symmetric difference (`NK_CLASS_EXPR_SYMMETRIC_DIFFERENCE`; `~~`).
    # @defgroup members Members
    # @group members
    SymmetricDifference = Data.define(
      :span_offset, #: Integer
      :span_length, #: Integer
      # Two or more.
      :children #: Array[ClassExpr]
    )

    class SymmetricDifference
      include ClassExpr
    end

    # A complement (`NK_CLASS_EXPR_COMPLEMENT`; `[^...]`).
    # @defgroup members Members
    # @group members
    Complement = Data.define(
      :span_offset, #: Integer
      :span_length, #: Integer
      :child #: ClassExpr
    )

    class Complement
      include ClassExpr
    end

    TYPES = {
      Code => :code, Range => :range, CharType => :char_type, PosixBracket => :posix_bracket,
      CharProp => :char_prop, CharName => :char_name, String => :string, Union => :union,
      Intersection => :intersection, Difference => :difference, SymmetricDifference => :symmetric_difference, Complement => :complement
    }.compare_by_identity.freeze
    private_constant :TYPES
  end
end
