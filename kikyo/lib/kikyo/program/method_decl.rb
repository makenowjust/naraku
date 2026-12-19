# frozen_string_literal: true

module Kikyo
  class Program
    # `kind` is `:module` (of `module_function`), `:singleton` or `:instance`.
    class MethodDecl
      attr_reader :name, :namespace, :kind, :params, :return_type, :node, :file, :doc
      # `uses_self` and `exceptions` include those of the methods it calls.
      attr_accessor :arena_selector
      attr_accessor :requires_escape_analysis, :external, :literal, :pure, :source_path, :c_ext, :private, :fallible, :uses_self, :exceptions, :arena_boundary,
                    :no_arena, :c_errors
      # Whether it takes the compiler but no arena: a method of `@kikyo no_arena` that may raise.
      attr_accessor :throws
      # Whether it may run in the statements of a method before its `rescue`.
      attr_accessor :rescued

      # The method whose statements before `rescue` this one has, or nil.
      attr_accessor :body_of

      # For each parameter, whether it is a Struct that the method does not
      # assign, which it takes as a pointer.
      attr_accessor :pointer_params

      def initialize(name:, namespace:, kind:, params:, return_type:, node:, file:, doc:, private:, owner: namespace)
        @name = name
        @namespace = namespace
        @owner = owner
        @kind = kind
        @params = params
        @return_type = return_type
        @node = node
        @file = file
        @source_path = file.path
        @doc = doc
        @private = private
        @c_ext = false
        @fallible = false
        @uses_self = false
        @exceptions = []
        @arena_boundary = false
        @no_arena = false
        @throws = false
        @rescued = false
        @body_of = nil
        @pointer_params = params.map { false }
      end

      # Lexical owner stays the same when the receiver is specialized.
      attr_reader :owner
      attr_writer :generated_name

      def specialize(receiver, ancestor: false, params: @params)
        copy = MethodDecl.new(name:, namespace: receiver, kind:, params:, return_type:, node:, file:, doc:, private:, owner:)
        copy.generated_name = "#{receiver.c_prefix}_super_#{c_name}" if ancestor
        copy.external = external
        copy.uses_self = true if external && instance?
        copy.literal = literal
        copy.pure = pure
        copy.source_path = source_path
        copy.no_arena = no_arena
        copy.arena_boundary = arena_boundary
        copy
      end

      def instance? = kind == :instance
      def initializer? = instance? && name == :initialize

      def c_name
        return @generated_name if @generated_name

        "#{namespace.c_prefix}_#{c_suffix}"
      end

      def c_suffix
        if initializer? then namespace.methods[:init].is_a?(MethodDecl) ? 'initialize' : 'init'
        elsif name == :[] then 'at'
        elsif name == :[]= then 'set_at'
        elsif name == :<< then 'append'
        elsif name.end_with?('=') then "set_#{Names.snake(name.to_s.delete_suffix('='))}"
        else Names.snake(name.to_s.delete_suffix('?').delete_suffix('!'))
        end
      end

      def to_s = "#{namespace.name}#{instance? ? '#' : '.'}#{name}"
    end
  end
end
