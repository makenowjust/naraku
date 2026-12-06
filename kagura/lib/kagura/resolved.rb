# frozen_string_literal: true

module Kagura
  # The nodes and the items of a class of the tree of a compiled pattern that
  # the tree of the parser (`Naraku::Node`, `Naraku::ClassExpr`) does not
  # have: the ones that `NameResolver` makes of the names. They answer `type`
  # as the nodes and the expressions of the parser do, and the nodes
  # `child_nodes`.
  module Resolved
    # `\p{...}` of a property of characters out of a class: the node of the
    # parser, with the number of the property (`char_prop`) in the place of
    # its name.
    CharProp = Data.define(:span_offset, :span_length, :ignore_case, :case_fold, :charset_mode, :class_sets, :is_positive, :char_prop) do
      def type = :char_prop

      def child_nodes = []
    end

    # `\p{...}` of a property of strings out of a class, with the number of
    # the property (`string_prop`).
    StringProp = Data.define(:span_offset, :span_length, :ignore_case, :case_fold, :charset_mode, :is_positive, :string_prop) do
      def type = :string_prop

      def child_nodes = []
    end

    # `\p{...}` of a property of characters in a class, with the number of
    # the property.
    CharPropItem = Data.define(:span_offset, :span_length, :is_positive, :char_prop) do
      def type = :char_prop
    end

    # `\p{...}` of a property of strings in a class, with the number of the
    # property.
    StringPropItem = Data.define(:span_offset, :span_length, :is_positive, :string_prop) do
      def type = :string_prop
    end

    # A string in a class (`\u{61 62}`, `\q{ab}`, a named character
    # sequence), as the codes of its characters.
    StringItem = Data.define(:span_offset, :span_length, :codes) do
      def type = :string
    end
  end
end
