# frozen_string_literal: true

module Kikyo
  class Checker
    module BuiltinCalls
      # These IR nodes take the receiver, positional arguments, result type and source node.
      DIRECT = {
        lookup: IR::Lookup, fetch: IR::MapFetch, length: IR::ArraySize, empty: IR::ArrayEmpty, byte_size: IR::ByteSize, get_byte: IR::GetByte,
        has_key: IR::MapHas, contains: IR::Contains, max: IR::ArrayMax, copy: IR::DupArray,
        push: IR::PushValue, pop: IR::Pop, rotate: IR::Rotate
      }.freeze

      private

      def builtin_signature(type, name, arity, node)
        Builtins.lookup(type, name, arity) do |counts|
          expected = case counts
                     when [0] then 'no arguments'
                     when [1] then 'a value'
                     else "#{counts.sort.join(' or ')} arguments"
                     end
          raise error(node, "#{name} takes #{expected}")
        end
      end

      def builtin_call(signature, receiver, args, node)
        fn = signature.method_type.type
        params = fn.required_positionals
        bindings = signature.bindings(receiver.type)
        resolve = lambda do |rbs|
          type = @program.resolve_type(rbs, @ns, @file, node.location.start_line, variables: signature.variables)
          Types.substitute(type, bindings)
        end
        type = resolve.call(fn.return_type)
        op = signature.operation
        check_builtin_receiver(op, receiver, node)
        values = params.zip(args).map do |param, arg|
          expected = resolve.call(param.type)
          if block_given?
            yield(expected, arg)
          elsif op == :element && (receiver.is_a?(IR::ConstRef) || receiver.is_a?(IR::FieldRef))
            index_value(arg, expected)
          else
            value(arg, expected)
          end
        end
        ir = lower_builtin(op, receiver, values, type, node)
        raise "inconsistent result of #{op}: #{ir.type} vs #{type}" unless ir.type == type

        ir
      end

      def check_builtin_receiver(op, receiver, node)
        case op
        when :push, :pop, :rotate, :append, :replace, :clear, :set, :remove_slice then mutable(receiver, node.name, node)
        when :contains, :uniq
          elem = receiver.type.elem
          raise error(node, "#{node.name} of an array of #{elem} (whose elements are not compared by their contents)") unless Types.hashable?(elem)
        when :max
          elem = receiver.type.elem
          raise error(node, "max of an array of #{elem}") unless elem.is_a?(Types::Int)
        when :sort
          elem = receiver.type.elem
          unless elem.is_a?(Types::Int) || elem.is_a?(Types::Str) || (elem.is_a?(Types::Array) && elem.elem.is_a?(Types::Int))
            raise error(node, "sort of an array of #{elem} (use sort_by)")
          end
        end
      end

      def lower_builtin(op, receiver, args, type, node)
        args = [required_array(args.first)] if op == :replace
        return IR::ArrayMutation.new(op, receiver, args, type, node) if %i[append replace clear set].include?(op)
        return DIRECT.fetch(op).new(receiver, *args, type, node) if DIRECT.key?(op)

        case op
        when :element
          if receiver.is_a?(IR::CArrayField) && receiver.base.type.field_type(receiver.field).is_a?(Types::FixedArray)
            return IR::FixedElement.new(receiver.base, receiver.field, args.first, type, node)
          end

          IR::Element.new(receiver, args.first, sparse_array?(receiver.type) ? :sparse : :index, node)
        when :slice, :remove_slice then IR::Slice.new(receiver, *args, op, node)
        when :identity then IR::Compare.new(:equal?, receiver, args.fetch(0), node)
        when :first, :last then IR::Element.new(receiver, nil, op, node)
        when :concat then IR::Concat.new(receiver, args.fetch(0), node)
        when :uniq then IR::Uniq.new(receiver, node)
        when :sort then IR::SortedCopy.new(receiver, identity_key(receiver.type.elem, node), node)
        when :bit_at then IR::IntBit.new(coerce_int(receiver, node), args.fetch(0), type, node)
        when :complement then IR::Complement.new(coerce(receiver, type, node), type, node)
        when :odd, :even, :zero, :positive, :negative then IR::IntTest.new(op, coerce_int(receiver, node), type, node)
        else raise "unknown builtin lowering #{op}"
        end
      end
    end
  end
end
