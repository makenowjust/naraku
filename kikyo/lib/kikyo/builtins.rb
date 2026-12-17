# frozen_string_literal: true

require 'rbs'
require_relative 'types'

module Kikyo
  # The signatures of ordinary receiver calls. Special forms are checked separately.
  module Builtins
    Signature = Data.define(:variables, :method_type, :operation) do
      def bindings(type)
        type = Types.ruby_type(type)
        arguments =
          case type
          when Types::Array, Types::Set then [type.elem]
          when Types::Map then [type.key, type.value]
          else []
          end
        raise "wrong number of type arguments for #{type}" unless arguments.size == variables.size

        variables.zip(arguments).to_h
      end
    end

    def self.owner(type)
      case Types.ruby_type(type)
      when Types::Array then :Array
      when Types::Map then :Hash
      when Types::Set then :Set
      when Types::Str then :String
      when Types::Int, Types::Literal, Types::Bits then :Integer
      end
    end

    def self.register(methods, owner, member, variables)
      unless member.is_a?(RBS::AST::Members::MethodDefinition) && member.kind == :instance && !member.overloading?
        raise "expected an instance method at #{member.location}"
      end

      member.overloads.each do |overload|
        method = overload.method_type
        fn = method.type
        unless method.type_params.empty? && !method.block && fn.is_a?(RBS::Types::Function) && !fn.has_keyword? &&
               fn.optional_positionals.empty? && !fn.rest_positionals && fn.trailing_positionals.empty?
          raise "expected required positional arguments at #{member.location}"
        end

        arity = fn.required_positionals.size
        annotations = member.annotations + overload.annotations
        raise "missing lowering at #{member.location}" if annotations.empty?

        annotations.each do |annotation|
          match = /\Alower (?:(indexed|compare_by_identity|bits) )?([a-z_]+)\z/.match(annotation.string)
          raise "expected %a{lower [layout] operation} at #{member.location}" unless match

          layout = (match[1] || 'default').to_sym
          variants = methods[[owner, member.name, layout]] ||= {}
          raise "duplicate lowering for #{owner}##{member.name} (#{layout}, #{arity} arguments)" if variants.key?(arity)

          variants[arity] = Signature.new(variables, method, match[2].to_sym)
        end
      end
    end

    def self.load_signatures
      methods = {}
      Dir.glob(File.expand_path('../../runtime_sig/*.rbs', __dir__)).each do |path|
        buffer = RBS::Buffer.new(name: path, content: File.read(path))
        RBS::Parser.parse_signature(buffer).last.each do |decl|
          owner = decl.name.name
          variables = decl.type_params.map(&:name).freeze
          decl.members.each { register(methods, owner, it, variables) }
        end
      end
      methods.each_value(&:freeze).freeze
    end

    METHODS = load_signatures

    def self.lookup(type, name, arity = nil)
      variants = METHODS[[owner(type), name, Types.layout(type)]]
      return unless variants
      return variants.values.first if arity.nil? && variants.one?

      variants.fetch(arity) { yield variants.keys if block_given? }
    end

    def self.each
      METHODS.each do |(owner, name, layout), variants|
        variants.each_value { yield owner, name, layout, it }
      end
    end

    def self.report(out)
      out.puts '# Built-in receiver calls', '', '| Ruby | RBS | Lowering |', '| --- | --- | --- |'
      each do |owner, name, layout, sig|
        label = layout == :default ? owner : "#{owner} (#{layout})"
        out.puts "| `#{label}##{name}` | `#{sig.method_type}` | `#{sig.operation}` |"
      end
      out.puts
    end
  end
end
