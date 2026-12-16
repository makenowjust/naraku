# frozen_string_literal: true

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
        elsif (rbs = signature.type)
          @pending << lambda do
            type = resolve_type(rbs, ns, signature.type_file, signature.line)
            case type
            when Types::Int, Types::Bits
              const_value = constant_bits(file, ns, value)
              fits = type.is_a?(Types::Int) ? type.include?(const_value..const_value) : const_value.between?(0, type.max)
              raise Error.at(file.path, node, "the value of #{name} is not of #{type}") unless fits
            when Types::Tuple
              unless value.is_a?(Prism::ArrayNode) && value.elements.size == type.types.size && type.types.all?(Types::Int)
                raise Error.at(file.path, node, "expected an integer tuple of #{type.types.size} elements for #{name}")
              end

              const_value = value.elements.zip(type.types).map do |item, elem|
                n = constant_bits(file, ns, item)
                raise Error.at(file.path, item, "constant tuple element #{n} is out of #{elem}") unless elem.include?(n..n)

                n
              end.freeze
            when Types::Array
              type = Types::FrozenArray.new(type.elem)
              const_value = integer_table(file, ns, value, type.elem)
            when Types::Str
              raise Error.at(file.path, node, "the value of #{name} is a string literal") unless value.is_a?(Prism::StringNode)

              const_value = value.unescaped.b.freeze
            else
              raise Error.at(file.path, node, "a constant of the subset is an integer, a set of bits, an integer array or tuple, a String or a Struct: #{name}")
            end
            ns.constants[name] = Constant.new(name:, namespace: ns, type:, value: const_value, doc:, node:)
          end
        else
          raise Error.at(file.path, node, "the constant #{name} needs its type: #: TYPE (or @kikyo skip)")
        end
      end

      def integer_table(file, ns, node, elem)
        raise Error.at(file.path, node, 'a constant array needs integer elements') unless elem.is_a?(Types::Int)

        array = node
        if node.is_a?(Prism::CallNode) && node.name == :map && !node.arguments && node.block.is_a?(Prism::BlockNode)
          array = node.receiver
          params = node.block.parameters
          body = node.block.body
          unless params.is_a?(Prism::BlockParametersNode) && params.parameters&.compact_child_nodes&.one? &&
                 params.parameters.requireds.first.is_a?(Prism::RequiredParameterNode) && body.is_a?(Prism::StatementsNode) && body.body.one?
            raise Error.at(file.path, node, 'a constant map needs one parameter and one expression')
          end

          param = params.parameters.requireds.first.name
        end
        raise Error.at(file.path, node, 'a constant array needs a nonempty array literal') unless array.is_a?(Prism::ArrayNode) && !array.elements.empty?

        array.elements.map do |item|
          n = constant_bits(file, ns, item)
          n = constant_bits(file, ns, body.body.first, { param => n }) if param
          raise Error.at(file.path, item, "constant array element #{n} is out of #{elem}") unless elem.include?(n..n)

          n
        end.freeze
      end

      def constant_bits(file, ns, node, locals = {})
        case node
        when Prism::IntegerNode then node.value
        when Prism::LocalVariableReadNode
          locals.fetch(node.name) { raise Error.at(file.path, node, "unknown local in constant: #{node.name}") }
        when Prism::ParenthesesNode
          body = node.body
          raise Error.at(file.path, node, 'parentheses of a constant have an expression') unless body.is_a?(Prism::StatementsNode) && body.body.size == 1

          constant_bits(file, ns, body.body[0], locals)
        when Prism::ConstantReadNode
          const = lookup([node.name], ns, :constants)
          unless const.is_a?(Constant) && const.value.is_a?(Integer)
            raise Error.at(file.path, node, "#{node.name} is not a constant of an integer before it of the module")
          end

          const.value
        when Prism::CallNode
          args = node.arguments&.arguments || []
          unless %i[<< >> | & ^ + - * /].include?(node.name) && node.receiver && args.size == 1 && !node.block
            raise Error.at(file.path, node, "an operation out of a constant: #{node.name}")
          end

          left = constant_bits(file, ns, node.receiver, locals)
          right = constant_bits(file, ns, args[0], locals)
          raise Error.at(file.path, node, 'division by zero in a constant') if node.name == :/ && right.zero?

          left.public_send(node.name, right)
        else raise Error.at(file.path, node, "an expression out of a constant: #{node.type}")
        end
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
