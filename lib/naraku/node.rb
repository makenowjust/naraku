# frozen_string_literal: true

module Naraku
  # A node of the tree of a pattern (`nk_node_t`), an object of the class of
  # its type. A field that another field makes void is `nil`. The offsets and
  # the lengths are in bytes.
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

    # A node of no type (`NK_NODE_TYPE_UNKNOWN`), which the parser never makes.
    Unknown = Data.define(:span_offset, :span_length)

    class Unknown
      include Node
    end

    # A literal (`nk_literal_node_t`), characters in a row without a quantifier.
    Literal = Data.define(:span_offset, :span_length, :buf, :ignore_case?, :case_fold, :charset_mode)

    class Literal
      include Node

      ##
      # :attr_reader: buf
      #
      # The bytes of the characters, with the escapes as what they write.

      ##
      # :attr_reader: charset_mode
      #
      # `:compat` or `:consistent`.
    end

    # A character class (`nk_char_class_node_t`).
    CharClass = Data.define(:span_offset, :span_length, :class_sets?, :string_escapes?, :ignore_case?, :case_fold, :charset_mode,
                            :expr)

    class CharClass
      include Node

      ##
      # :attr_reader: charset_mode
      #
      # `:compat` or `:consistent`.
    end

    # A character type (`nk_char_type_node_t`).
    CharType = Data.define(:span_offset, :span_length, :ignore_case?, :case_fold, :charset_mode, :positive?, :ascii_only?,
                           :char_type)

    class CharType
      include Node

      ##
      # :attr_reader: charset_mode
      #
      # `:compat` or `:consistent`.

      ##
      # :attr_reader: char_type
      #
      # A Symbol of `nk_char_type_t`.
    end

    # A property (`nk_char_prop_node_t`), with its name not looked up.
    CharProp = Data.define(:span_offset, :span_length, :ignore_case?, :case_fold, :charset_mode, :class_sets?, :string_escapes?,
                           :positive?, :name, :name_offset, :name_length)

    class CharProp
      include Node

      ##
      # :attr_reader: charset_mode
      #
      # `:compat` or `:consistent`.

      ##
      # :attr_reader: name
      #
      # Without `^`.
    end

    # A name of a character (`nk_char_name_node_t`), not looked up.
    CharName = Data.define(:span_offset, :span_length, :ignore_case?, :case_fold, :charset_mode, :string_escapes?, :name,
                           :name_offset, :name_length)

    class CharName
      include Node

      ##
      # :attr_reader: charset_mode
      #
      # `:compat` or `:consistent`.
    end

    # A dot (`nk_dot_node_t`; `.`).
    Dot = Data.define(:span_offset, :span_length, :allows_newline?)

    class Dot
      include Node
    end

    # A newline (`nk_newline_node_t`; `\R`).
    Newline = Data.define(:span_offset, :span_length)

    class Newline
      include Node
    end

    # A grapheme cluster (`nk_grapheme_cluster_node_t`; `\X`).
    GraphemeCluster = Data.define(:span_offset, :span_length, :charset_mode)

    class GraphemeCluster
      include Node

      ##
      # :attr_reader: charset_mode
      #
      # `:compat` or `:consistent`.
    end

    # A keep (`nk_keep_node_t`; `\K`).
    Keep = Data.define(:span_offset, :span_length)

    class Keep
      include Node
    end

    # A back reference (`nk_back_ref_node_t`).
    BackRef = Data.define(:span_offset, :span_length, :target_kind, :ignore_case?, :case_fold, :charset_mode, :has_name?, :name,
                          :capture_num, :resolved_capture_nums, :has_depth?, :depth)

    class BackRef
      include Node

      ##
      # :attr_reader: target_kind
      #
      # A Symbol of `nk_ref_target_kind_t`.

      ##
      # :attr_reader: charset_mode
      #
      # `:compat` or `:consistent`.

      ##
      # :attr_reader: capture_num
      #
      # The number of the group as written.

      ##
      # :attr_reader: depth
      #
      # The recursion level relative to the reference.
    end

    # A call of a group (`nk_call_node_t`).
    Call = Data.define(:span_offset, :span_length, :target_kind, :has_name?, :name, :capture_num, :resolved_capture_num)

    class Call
      include Node

      ##
      # :attr_reader: target_kind
      #
      # A Symbol of `nk_call_target_kind_t`.

      ##
      # :attr_reader: capture_num
      #
      # The number of the group as written.

      ##
      # :attr_reader: resolved_capture_num
      #
      # 0 for the whole pattern.
    end

    # An assertion (`nk_assertion_node_t`), with the lookarounds.
    Assertion = Data.define(:span_offset, :span_length, :assertion_type, :charset_mode, :ascii_only?, :child)

    class Assertion
      include Node

      ##
      # :attr_reader: assertion_type
      #
      # A Symbol of `nk_assertion_type_t`.

      ##
      # :attr_reader: charset_mode
      #
      # `:compat` or `:consistent`.

      ##
      # :attr_reader: ascii_only?
      #
      # Whether the word characters of `\b` and `\B` are of ASCII only.

      ##
      # :attr_reader: child
      #
      # The contents of a lookaround.
    end

    # A quantifier (`nk_quantifier_node_t`).
    Quantifier = Data.define(:span_offset, :span_length, :min, :has_max?, :max, :quantifier_type, :child)

    class Quantifier
      include Node

      ##
      # :attr_reader: quantifier_type
      #
      # A Symbol of `nk_quantifier_type_t`.
    end

    # A capturing group (`nk_capture_node_t`).
    Capture = Data.define(:span_offset, :span_length, :has_name?, :name, :name_offset, :name_length, :capture_num, :child)

    class Capture
      include Node
    end

    # A group that does not capture (`nk_group_node_t`).
    Group = Data.define(:span_offset, :span_length, :has_flags?, :child)

    class Group
      include Node

      ##
      # :attr_reader: has_flags?
      #
      # Whether a flag is between `(?` and `:`, false for `(?flags)`.
    end

    # An atomic group (`nk_atomic_node_t`).
    Atomic = Data.define(:span_offset, :span_length, :child)

    class Atomic
      include Node
    end

    # An absence operator (`nk_absence_node_t`).
    Absence = Data.define(:span_offset, :span_length, :child)

    class Absence
      include Node
    end

    # A conditional (`nk_conditional_node_t`).
    Conditional = Data.define(:span_offset, :span_length, :target_kind, :has_name?, :name, :capture_num, :resolved_capture_nums,
                              :has_depth?, :depth, :yes_child, :no_child)

    class Conditional
      include Node

      ##
      # :attr_reader: target_kind
      #
      # A Symbol of `nk_ref_target_kind_t`.

      ##
      # :attr_reader: capture_num
      #
      # The number of the group as written.

      ##
      # :attr_reader: depth
      #
      # The recursion level relative to the reference.

      ##
      # :attr_reader: no_child
      #
      # What is matched when the group is not set, or `nil`.
    end

    # A concatenation (`nk_concat_node_t`).
    Concat = Data.define(:span_offset, :span_length, :children)

    class Concat
      include Node
    end

    # An alternation (`nk_alt_node_t`).
    Alt = Data.define(:span_offset, :span_length, :children)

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
  module ClassExpr
    # The type of the expression (`nk_class_expr_type_t`), as a Symbol.
    def type
      TYPES.fetch(self.class)
    end

    # The expressions in the expression, as an Array of `Naraku::ClassExpr`.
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
    end

    # A range (`NK_CLASS_EXPR_RANGE`), with codes or names of `\N{...}` as ends.
    Range = Data.define(:span_offset, :span_length, :begin_code, :begin_name, :begin_name_offset, :begin_name_length, :end_code,
                        :end_name, :end_name_offset, :end_name_length)

    class Range
      include ClassExpr
    end

    # A character type (`NK_CLASS_EXPR_CHAR_TYPE`).
    CharType = Data.define(:span_offset, :span_length, :positive?, :ascii_only?, :char_type)

    class CharType
      include ClassExpr

      ##
      # :attr_reader: char_type
      #
      # A Symbol of `nk_char_type_t`.
    end

    # A POSIX bracket (`NK_CLASS_EXPR_POSIX_CLASS`).
    PosixClass = Data.define(:span_offset, :span_length, :positive?, :ascii_only?, :posix_class)

    class PosixClass
      include ClassExpr

      ##
      # :attr_reader: posix_class
      #
      # A Symbol of `nk_posix_char_class_t`.
    end

    # A property (`NK_CLASS_EXPR_CHAR_PROP`), with its name as it is written.
    CharProp = Data.define(:span_offset, :span_length, :positive?, :name, :name_offset, :name_length)

    class CharProp
      include ClassExpr

      ##
      # :attr_reader: name
      #
      # Without `^`.
    end

    # A name of a character (`NK_CLASS_EXPR_CHAR_NAME`), with the name as it
    # is written.
    CharName = Data.define(:span_offset, :span_length, :name, :name_offset, :name_length)

    class CharName
      include ClassExpr
    end

    # A string (`NK_CLASS_EXPR_STRING`), of no characters or of two or more.
    String = Data.define(:span_offset, :span_length, :children)

    class String
      include ClassExpr

      ##
      # :attr_reader: children
      #
      # An Array of `Naraku::ClassExpr::Code` and `Naraku::ClassExpr::CharName`.
    end

    # The items written in a row (`NK_CLASS_EXPR_UNION`), and the alternatives
    # of `\q{...}`.
    Union = Data.define(:span_offset, :span_length, :children)

    class Union
      include ClassExpr

      ##
      # :attr_reader: children
      #
      # Two or more.
    end

    # An intersection (`NK_CLASS_EXPR_INTERSECTION`; `&&`).
    Intersection = Data.define(:span_offset, :span_length, :children)

    class Intersection
      include ClassExpr

      ##
      # :attr_reader: children
      #
      # Two or more.
    end

    # A difference under `(*class_sets)` (`NK_CLASS_EXPR_DIFFERENCE`; `--`).
    Difference = Data.define(:span_offset, :span_length, :children)

    class Difference
      include ClassExpr

      ##
      # :attr_reader: children
      #
      # The operands, folded from the left.
    end

    # A symmetric difference (`NK_CLASS_EXPR_SYMMETRIC_DIFFERENCE`; `~~`).
    SymmetricDifference = Data.define(:span_offset, :span_length, :children)

    class SymmetricDifference
      include ClassExpr

      ##
      # :attr_reader: children
      #
      # Two or more.
    end

    # A complement (`NK_CLASS_EXPR_COMPLEMENT`; `[^...]`).
    Complement = Data.define(:span_offset, :span_length, :child)

    class Complement
      include ClassExpr
    end

    TYPES = {
      Code => :code, Range => :range, CharType => :char_type, PosixClass => :posix_class,
      CharProp => :char_prop, CharName => :char_name, String => :string, Union => :union,
      Intersection => :intersection, Difference => :difference, SymmetricDifference => :symmetric_difference, Complement => :complement
    }.compare_by_identity.freeze
    private_constant :TYPES
  end
end
