# frozen_string_literal: true

module Kikyo
  class Checker
    module ArrayCalls
      private

      def sparse_array?(type)
        !@program.project.assume_array_bounds && type.is_a?(Types::Array) && type.elem.is_a?(Types::Optional)
      end

      def checked_array(receiver, node)
        if receiver.is_a?(IR::FieldRef) && receiver.type.is_a?(Types::Optional) && receiver.type.inner.is_a?(Types::Array)
          return IR::CheckedUnwrap.new(receiver, node)
        end

        receiver
      end

      def array_call(array, name, args, node)
        elem = array.type.elem
        case name
        when :pack
          unless elem == Types::INTS.fetch(:u8) && args.size == 1 && args[0].is_a?(Prism::StringNode) && args[0].unescaped == 'C*'
            raise error(node, "pack of the subset is pack('C*') of an array of u8")
          end

          IR::DupArray.new(array, Types::STRING, node)
        when *CallPatterns::QUANTIFIERS.keys
          if name == :any? && args.empty? && node.block.nil?
            empty = builtin_call(Builtins.lookup(array.type, :empty?, 0), array, [], node)
            return IR::Not.new(empty, node)
          end

          quantified(array, name, node)
        when :sort_by
          raise error(node, "#{name} takes no arguments") unless args.empty?

          IR::SortedCopy.new(array, sort_block(node, elem), node)
        when :sort_by! then raise error(node, 'sort_by! is a statement (its value is not used)')
        when :flatten
          raise error(node, "#{name} takes no arguments") unless args.empty?

          unless elem.is_a?(Types::Tuple) && elem != @program.project.bindings.range && elem.types.uniq.size == 1 && elem.types[0].is_a?(Types::Int)
            raise error(node, "flatten of an array of #{elem} (of the subset, of tuples of integers of one type)")
          end

          IR::Flatten.new(array, Types::Array.new(elem.types[0]), node, nil)
        when :bsearch_index
          raise error(node, 'bsearch_index gives nil if no element is found (nil is out of the subset): ' \
                            'write array.bsearch_index { ... } || default')
        else raise error(node, "a method of an array out of the subset: #{name}")
        end
      end

      def quantified(array, name, node)
        block = node.block
        args = node.arguments&.arguments || []
        return quantified_kind(array, name, args[0], node) if block.nil? && args.size == 1

        raise error(node, "#{name} of the subset takes a block") unless block.is_a?(Prism::BlockNode)

        @scopes.push({})
        params = block_params(block)
        params = [:it] if params.empty?
        locals = element_locals(node, params, array.type.elem)
        stmts = statements_of(block.body)
        raise error(node, "the block of #{name} is one condition") unless stmts.size == 1

        IR::Quantified.new(CallPatterns::QUANTIFIERS.fetch(name), array, locals, condition(stmts[0]), node)
      ensure
        @scopes.pop if block.is_a?(Prism::BlockNode)
      end

      # `any?(Klass)` of an array of a union, as `any? { it.is_a?(Klass) }`.
      def quantified_kind(array, name, klass, node)
        union = union_of(array.type.elem)
        raise error(node, "#{name} of the subset takes a block or a class of a union") if union.nil?

        @scopes.push({})
        local = declare_param(:it, array.type.elem)
        cond = IR::IsA.new(IR::LocalRef.new(local, node), class_of(klass, union), node)
        IR::Quantified.new(CallPatterns::QUANTIFIERS.fetch(name), array, [local], cond, node)
      ensure
        @scopes.pop if union
      end
    end
  end
end
