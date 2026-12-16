# frozen_string_literal: true

module Kikyo
  class Escapes
    module Expressions
      private

      def value(ir)
        return [] if ir.nil?

        nodes = expression(ir)
        tracked?(ir.type) ? nodes.map(&:find).uniq : []
      end

      # A view of a field shares the items of C of its base, so the base is kept
      # wherever the view is: its type is followed with those of the arena.
      def tracked?(type)
        case type
        when Types::Opaque, Types::PointerArray then true
        when Types::Tuple, Types::Record then Types.arena?(type) || type.types.any? { tracked?(it) }
        when Types::Optional then tracked?(type.inner)
        when Types::Union then type.variants.any? { tracked?(it) }
        else Types.arena?(type)
        end
      end

      def array_from_block(ir)
        nodes = allocate(ir)
        value(ir.size) if ir.is_a?(IR::BlockArray)
        elements = ir.is_a?(IR::MapArray) ? elements(ir.array, ir.params) : []
        loop_of do
          elements.each { |local, items| bind(local, items) }
          run(ir.body)
          store(nodes, :items, value(ir.value)) if @env
        end
        nodes
      end

      def array_mutation(ir)
        nodes = value(ir.array)
        args = ir.args.map { value(it) }
        place(ir, nodes) if ir.grows?

        write(ir, nodes)
        case ir.operation
        when :set then store(nodes, :items, args.last)
        when :append, :replace then store(nodes, :items, part(args.first, :items))
        end
        ir.operation == :set ? args.last : nodes
      end

      def constant_nodes(ir)
        node = made(ir, dirty: false)
        node.constant = true
        if ir.const.is_a?(Program::StaticTable)
          type = ir.type
          entry = node
          while type.is_a?(Types::Array)
            entry.view = ir.const.symbol
            type = type.elem
            entry = part([entry], :items).first if type.is_a?(Types::Array)
          end
        end
        [node]
      end

      def element_value(ir)
        value(ir.index)
        key = ir.is_a?(IR::Lookup) && (ir.array.type.is_a?(Types::Map) || ir.array.type.identity?) ? :values : :items
        part(value(ir.array), key)
      end

      def new_instance(ir)
        nodes = allocate(ir)
        if ir.init
          call(ir, ir.init, nodes, ir.args)
        elsif ir.type.klass.kind == :reference_tuple
          ir.type.klass.indexed_fields.zip(ir.args) { |key, arg| store(nodes, Escapes.field_key(ir.type.klass, key), value(arg)) }
        end
        nodes
      end

      def cached_element(ir)
        nodes = value(ir.array)
        key = ir.field? ? Escapes.field_key(ir.array.type.klass, ir.index.name) : :items
        value(ir.index) unless ir.field?
        place(ir, nodes)
        store(nodes, key, value(ir.value))
        write(ir, nodes)
        part(nodes, key)
      end

      def new_map(ir)
        nodes = allocate(ir)
        ir.pairs.each do |key, item|
          store(nodes, :keys, value(key))
          store(nodes, :values, value(item))
        end
        nodes
      end

      def c_array_field(ir)
        base = value(ir.base)
        nodes = [made(ir)]
        allocate_all(ir, nodes, ir.type)
        if ir.view?
          nodes[0].view = "the field #{ir.field}"
          part(nodes, :base).each { |slot| base.each { unify(slot, it) } }
        end
        nodes
      end

      def expression(ir)
        case ir
        when IR::ArrayMutation then array_mutation(ir)
        when IR::SelfRef then [@self]
        when IR::LocalRef then @env.fetch(ir.local, [])
        when IR::FieldRef then part([@self], Escapes.field_key(@function.decl.namespace, ir.field.name))
        when IR::MapFetch
          value(ir.index)
          part(value(ir.array), :values) | value(ir.fallback)
        when IR::Element, IR::Lookup then element_value(ir)
        when IR::InstanceField then part(value(ir.instance), Escapes.field_key(ir.instance.type.klass, ir.field.name))
        when IR::Member then part(value(ir.base), ir.field)
        when IR::Pop
          array = value(ir.array)
          write(ir, array)
          part(array, :items)
        when IR::Some, IR::Unwrap, IR::Narrowed, IR::ToUnion, IR::Variant then value(ir.value)
        when IR::ByteView
          value(ir.start)
          value(ir.length)
          value(ir.string)
        when IR::Choice
          value(ir.cond)
          value(ir.then_value) | value(ir.else_value)
        when IR::CaseValue
          value(ir.subject)
          ir.arms.reduce(value(ir.else_value)) do |nodes, (values, arm)|
            values.each { value(it) }
            nodes | value(arm)
          end
        when IR::Compose
          node = made(ir, dirty: false)
          ir.values.zip(ir.type.fields) { |field, name| store([node], name, value(field)) }
          [node]
        when IR::Call then call(ir, ir.callee, ir.receiver ? value(ir.receiver) : [@self].compact, ir.args)
        when IR::NewArray then allocate(ir)
        when IR::NewMap then new_map(ir)
        when IR::CArrayField then c_array_field(ir)
        when IR::CStruct then value(ir.object)
        when IR::FilledArray
          value(ir.size)
          nodes = allocate(ir)
          store(nodes, :items, value(ir.value))
          nodes
        when IR::DupArray, IR::Uniq then allocate(ir, ir.array)
        when IR::MapArray, IR::BlockArray then array_from_block(ir)
        when IR::Freeze
          nodes = value(ir.array)
          nodes.each { it.find.frozen = true }
          nodes
        when IR::Flatten
          nodes = allocate(ir)
          store(nodes, :items, part(part(value(ir.array), :items), :items))
          nodes
        when IR::SortedCopy
          nodes = allocate(ir, ir.array)
          block(ir.block, ir.array)
          nodes
        when IR::BsearchIndex
          block(ir.block, ir.array)
          value(ir.fallback)
          []
        when IR::Slice
          value(ir.start)
          value(ir.length)
          allocate(ir, ir.array)
        when IR::Concat
          nodes = allocate(ir, ir.left)
          store(nodes, :items, part(value(ir.right), :items))
          nodes
        when IR::ArrayLiteral
          nodes = allocate(ir)
          ir.elements.each { store(nodes, :items, value(it)) }
          nodes
        when IR::NewInstance then new_instance(ir)
        when IR::ArrayCache then cached_element(ir)
        when IR::MapCache then part(put(ir, ir.map, ir.key, ir.value), :values)
        when IR::Rotate
          nodes = value(ir.array)
          value(ir.count)
          write(ir, nodes)
          nodes
        when IR::PushValue
          nodes = add(ir, ir.array, :items, ir.value)
          write(ir, nodes)
          nodes
        when IR::Items
          ir.elements.each { value(it) }
          []
        when IR::Quantified
          elements(ir.array, ir.params).each { |local, nodes| bind(local, nodes) }
          value(ir.cond)
          []
        when IR::CCall
          ir.args.each { value(it) }
          # One class for all the objects of the results.
          nodes = [made(ir)]
          nodes[0].view = ir.function if ir.function.outputs.any? { %i[view list].include?(it.kind) }
          ir.results.each { allocate_all(ir, nodes, it) }
          ir.results.any? { tracked?(it) } ? nodes : []
        when IR::ConstRef then constant_nodes(ir)
        when IR::NilLit then []
        when IR::With
          nodes = value(ir.base)
          fields = ir.values
          fields.each { |name, field| store(nodes, name, value(field)) }
          nodes
        else
          raise ArgumentError, "unknown expression #{ir.class}" if Types.arena?(ir.type)

          parts(ir)
          []
        end
      end

      def parts(ir) = ir.to_h.each_value { visit(it) }

      def visit(ir)
        case ir
        when ::Array then ir.each { visit(it) }
        when IR::SortKey then visit(ir.values)
        else value(ir) if IR.node?(ir) && ir.respond_to?(:type)
        end
      end

      def block(block, array)
        elements(array, block.params).each { |local, nodes| bind(local, nodes) }
        visit(block.body)
      end

      def allocate_all(ir, nodes, type)
        return unless Types.arena?(type)

        case type
        when Types::Optional then return allocate_all(ir, nodes, type.inner)
        when Types::Tuple, Types::Record
          type.fields.zip(type.types) { |field, inner| allocate_all(ir, part(nodes, field), inner) }
          return
        end
        place(ir, nodes)
        case type
        when Types::Array, Types::Set then allocate_all(ir, part(nodes, :items), type.elem)
        when Types::Map
          allocate_all(ir, part(nodes, :keys), type.key)
          allocate_all(ir, part(nodes, :values), type.value)
        end
      end

      def allocate(ir, source = nil)
        nodes = [made(ir)]
        place(ir, nodes)
        return nodes unless source && Types.arena?(source.type)

        sources = value(source)
        write(ir, sources) if ir.is_a?(IR::Slice) && ir.remove?
        (ir.type.is_a?(Types::Map) ? %i[keys values] : %i[items]).each { store(nodes, it, part(sources, it)) }
        nodes
      end
    end
  end
end
