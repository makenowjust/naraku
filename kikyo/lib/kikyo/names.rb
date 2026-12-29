# frozen_string_literal: true

module Kikyo
  module Names
    RESERVED = %w[
      auto break case char const continue default do double else enum extern float for goto if inline int long
      register restrict return short signed sizeof static struct switch typedef union unsigned void volatile while
      bool true false compiler arena scratch scratch_mark scratch_frame self err returned rescued
    ].freeze

    def self.nesting(ns)
      list = []
      while ns
        list << ns
        ns = ns.parent
      end
      list
    end

    def self.identifier(name)
      raise ArgumentError, "invalid C identifier: #{name.inspect}" unless /\A[A-Za-z_]\w*\z/.match?(name)

      name
    end

    def self.local_name(name)
      name = name.to_s
      RESERVED.include?(name) ? "#{name}_" : name
    end

    def self.snake(name) = name.gsub(/([a-z\d])([A-Z])/, '\1_\2').gsub(/([A-Z]+)([A-Z][a-z])/, '\1_\2').downcase
  end
end
