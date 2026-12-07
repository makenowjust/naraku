# frozen_string_literal: true

module Kagura
  # The nodes and the items of a class that `NameResolver` makes of the names.
  module Resolved
    CharProp = Data.define(:span_offset, :span_length, :ignore_case?, :case_fold, :charset_mode, :class_sets?, :positive?, :char_prop) do
      def type = :char_prop

      def child_nodes = []
    end

    StringProp = Data.define(:span_offset, :span_length, :ignore_case?, :case_fold, :charset_mode, :positive?, :string_prop) do
      def type = :string_prop

      def child_nodes = []
    end

    CharPropItem = Data.define(:span_offset, :span_length, :positive?, :char_prop) do
      def type = :char_prop
    end

    StringPropItem = Data.define(:span_offset, :span_length, :positive?, :string_prop) do
      def type = :string_prop
    end

    StringItem = Data.define(:span_offset, :span_length, :codes) do
      def type = :string
    end
  end
end
