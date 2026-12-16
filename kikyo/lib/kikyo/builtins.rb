# frozen_string_literal: true

require 'rbs'
require_relative 'types'

module Kikyo
  # The signatures of ordinary receiver calls. Special forms are checked separately.
  module Builtins
    Signature = Data.define(:variables, :method_type, :operations) do
      # An explicit Array[Elem] in a mutator signature uses the receiver's
      # layout. A bare Elem may itself be a collection with a different layout.
      def specialize(type, bindings, receiver)
        resolved = Types.substitute(type, bindings)
        return receiver if receiver.is_a?(Types::Bounded) && type.is_a?(Types::Array) && resolved == receiver.ruby_type

        resolved
      end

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
      when Types::Int, Types::Literal then :Integer
      end
    end

    def self.signature(member, variables)
      unless member.is_a?(RBS::AST::Members::MethodDefinition) && member.kind == :instance && !member.overloading? && member.overloads.one?
        raise "expected a single instance method at #{member.location}"
      end

      method = member.overloads.first.method_type
      fn = method.type
      unless method.type_params.empty? && !method.block && fn.is_a?(RBS::Types::Function) && !fn.has_keyword? &&
             fn.optional_positionals.empty? && !fn.rest_positionals && fn.trailing_positionals.empty?
        raise "expected required positional arguments at #{member.location}"
      end

      operations = {}
      member.annotations.each do |annotation|
        match = /\Alower (?:(bounded|indexed|compare_by_identity) )?([a-z_]+)\z/.match(annotation.string)
        raise "expected %a{lower [layout] operation} at #{member.location}" unless match

        layout = (match[1] || 'default').to_sym
        raise "duplicate lowering for #{layout} at #{member.location}" if operations.key?(layout)

        operations[layout] = match[2].to_sym
      end
      raise "missing lowering at #{member.location}" if operations.empty?

      Signature.new(variables, method, operations.freeze)
    end

    def self.load_signatures
      methods = {}
      Dir.glob(File.expand_path('../../runtime_sig/*.rbs', __dir__)).each do |path|
        buffer = RBS::Buffer.new(name: path, content: File.read(path))
        RBS::Parser.parse_signature(buffer).last.each do |decl|
          owner = decl.name.name
          variables = decl.type_params.map(&:name).freeze
          table = methods[owner] ||= {}
          decl.members.each do |member|
            sig = signature(member, variables)
            raise "duplicate builtin #{owner}##{member.name}" if table.key?(member.name)

            table[member.name] = sig
          end
        end
      end
      methods.each_value(&:freeze).freeze
    end

    METHODS = load_signatures

    def self.lookup(type, name)
      return METHODS.dig(:Integer, name) if type.is_a?(Types::Bits) && name == :[]

      signature = METHODS.dig(owner(type), name)
      signature if signature&.operations&.key?(Types.layout(type))
    end

    def self.report(out)
      out.puts '# Built-in receiver calls', '', '| Ruby | RBS | Lowering |', '| --- | --- | --- |'
      METHODS.each do |owner, methods|
        methods.each do |name, sig|
          sig.operations.each do |layout, operation|
            label = layout == :default ? owner : "#{owner} (#{layout})"
            out.puts "| `#{label}##{name}` | `#{sig.method_type}` | `#{operation}` |"
          end
        end
      end
      out.puts
    end
  end
end
