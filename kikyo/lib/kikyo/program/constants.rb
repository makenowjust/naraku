# frozen_string_literal: true

require_relative '../evaluator'

module Kikyo
  class Program
    module Constants
      private

      def external_constant(ns, entry)
        name = entry.decl.name.name.to_s
        @pending << lambda do
          type = resolve_type(entry.decl.type, ns, entry.file, entry.line)
          unless type.is_a?(Types::Instance) || type.is_a?(Types::Array) || (type.is_a?(Types::Record) && type.extern)
            raise Error.new(entry.file.path, entry.line, 'an external constant needs an instance or array type or an imported C record')
          end
          raise Error.new(entry.file.path, entry.line, "duplicate constant #{name}") if ns.constants.key?(name)

          ns.constants[name] = ExternalConstant.new(name:, namespace: ns, type:)
        end
      end

      def read_constant(file, ns, node, signature)
        doc = signature.doc
        name = node.name.to_s
        return ns.constants[name] = Skipped.new(name:, namespace: ns, node:) if signature.directives.key?('skip')

        value = node.value
        if struct_new?(value)
          ns.records[name] = read_record(file, ns, name, value, doc, data: false)
        elsif data_define?(file, value)
          ns.records[name] = read_record(file, ns, name, value, doc, data: true)
        else
          @pending << lambda do
            evaluated = evaluate_constant(file, ns, value)
            define_constant(file, ns, node, signature, name, evaluated)
          end
        end
      end

      def read_multiple_constants(file, ns, node)
        targets = node.lefts.map { @signature_store.signature(file, ns, it) }
        return if targets.compact.all? { it.directives.key?('skip') }

        @pending << lambda do
          values = evaluate_constant(file, ns, node.value)
          raise Error.at(file.path, node, "expected #{targets.size} constant values") unless values.is_a?(Array) && values.size == targets.size

          targets.each_with_index do |signature, i|
            next if !signature || signature.directives.key?('skip')

            define_constant(file, ns, node, signature, node.lefts[i].name.to_s, values[i])
          end
        end
      end

      def evaluate_constant(file, ns, node)
        evaluator = Evaluator.new(file.path) do |ref|
          const = lookup([ref.name], ns, :constants)
          raise Error.at(file.path, ref, "unknown constant #{ref.name}") unless const.is_a?(Constant)

          const.value
        end
        evaluator.evaluate(node)
      end

      def define_constant(file, ns, node, signature, name, value)
        rbs = signature.type or raise Error.at(file.path, node, "the constant #{name} needs its type: #: TYPE (or @kikyo skip)")
        type = resolve_type(rbs, ns, signature.type_file, signature.line)
        case type
        when Types::Int, Types::Bits
          fits = value.is_a?(Integer) && (type.is_a?(Types::Int) ? type.include?(value..value) : value.between?(0, type.max))
          raise Error.at(file.path, node, "the value of #{name} is not of #{type}") unless fits
        when Types::Tuple
          unless value.is_a?(Array) && value.size == type.types.size && type.types.all?(Types::Int)
            raise Error.at(file.path, node, "expected an integer tuple of #{type.types.size} elements for #{name}")
          end

          value.zip(type.types).each do |n, elem|
            raise Error.at(file.path, node, "constant tuple element #{n} is out of #{elem}") unless n.is_a?(Integer) && elem.include?(n..n)
          end
        when Types::Array
          type = Types::FrozenArray.new(type.elem)
          raise Error.at(file.path, node, 'a constant array needs integer elements') unless type.elem.is_a?(Types::Int)
          raise Error.at(file.path, node, 'expected nonempty constant array') unless value.is_a?(Array) && !value.empty?

          value.each do |n|
            next if n.is_a?(Integer) && type.elem.include?(n..n)

            raise Error.at(file.path, node, "constant array element #{n} is out of #{type.elem}")
          end
        when Types::Str
          raise Error.at(file.path, node, "the value of #{name} is a string literal") unless value.is_a?(String)

          value = value.b
        else
          raise Error.at(file.path, node, "unsupported constant type #{type} for #{name}")
        end
        ns.constants[name] = Constant.new(name:, namespace: ns, type:, value: value.freeze, doc: signature.doc, node:)
      end

      def struct_new?(node)
        node.is_a?(Prism::CallNode) && node.name == :new && node.receiver.is_a?(Prism::ConstantReadNode) &&
          node.receiver.name == :Struct && node.block.nil?
      end

      def data_define?(file, node)
        return false unless node.is_a?(Prism::CallNode) && node.name == :define && node.receiver.is_a?(Prism::ConstantReadNode) &&
                            node.receiver.name == :Data

        block = node.block
        return true if block.nil?

        body = statements(block.is_a?(Prism::BlockNode) ? block.body : nil)
        unless block.is_a?(Prism::BlockNode) && body.all?(Prism::DefNode)
          raise Error.at(file.path, node, 'the block of a Data of the subset has methods (which are Ruby only)')
        end

        true
      end

      def read_record(file, ns, name, node, doc, data:)
        members = node.arguments&.arguments || []
        external = {}
        @signature_store.members([*ns.names, name].join('::')).each do |entry|
          field = entry.decl.name.to_s.delete_prefix('@').to_sym
          raise Error.new(entry.file.path, entry.line, "duplicate record field #{field}") if external.key?(field)

          external[field] = entry
        end
        fields = []
        types = []
        docs = []
        members.each do |member|
          raise Error.at(file.path, member, 'a member of a Struct is a symbol') unless member.is_a?(Prism::SymbolNode)

          field = member.unescaped.to_sym
          entry = external.delete(field)
          inline = file.trailing_type(member)
          raise Error.at(file.path, member, "duplicate type for #{field}") if inline && entry

          rbs = inline || entry&.decl&.type or raise Error.at(file.path, member, "the member #{field} needs its type: #: TYPE")
          fields << field
          types << [rbs, entry&.file || file, entry&.line || member.location.start_line]
          docs << (file.leading_block(member)&.then { file.doc_lines(it) } || [])
        end
        if (unused = external.values.first)
          raise Error.new(unused.file.path, unused.line, "unknown record field #{unused.decl.name}")
        end

        stem = "#{ns.c_prefix}_#{Names.snake(name)}"
        record = Types::Record.new(name: "#{ns.name}::#{name}", c: "#{stem}_t", stem:, fields:, types: [], docs:, doc:,
                                   extern: false, data:)
        @pending << -> { types.each { |type, source, line| record.types << resolve_type(type, ns, source, line) } }
        record
      end
    end
  end
end
