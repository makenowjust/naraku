# frozen_string_literal: true

module Kikyo
  class Escapes
    module Statements
      private

      def run(stmts)
        stmts.each do |stmt|
          break if @env.nil?

          statement(stmt)
        end
      end

      def branches(bodies)
        before = @env
        after = bodies.map do |body|
          @env = before.dup
          run(body)
          @env
        end
        @env = join(*after)
      end

      # Runs a loop until the locals at its head reach a fixed point.
      def loop_of(exits: true)
        frame = { breaks: [], nexts: [] }
        @loops << frame
        head = @env
        loop do
          frame[:breaks].clear
          frame[:nexts].clear
          @env = head.dup
          yield
          joined = join(head, @env, *frame[:nexts])
          break if same?(joined, head)

          head = joined
        end
        @loops.pop
        @env = join(*(exits ? [head] : []), *frame[:breaks])
      end

      def statement(ir)
        case ir
        when IR::Assign then assign(ir.target, value(ir.value))
        when IR::SliceStore
          nodes = value(ir.array)
          value(ir.index)
          value(ir.length)
          value(ir.source)
          write(ir, nodes)
        when IR::TupleStore
          nodes = value(ir.array)
          value(ir.index)
          value(ir.tuple)
          write(ir, nodes)
        when IR::MultiAssign
          receivers = ir.targets.map { target_receiver(it) }
          values = ir.values.map { value(it) }
          ir.targets.zip(values, receivers) { |target, nodes, receiver| assign(target, nodes, receiver) }
        when IR::Push then write(ir, add(ir, ir.array, :items, ir.value))
        when IR::Append
          nodes = value(ir.string)
          place(ir, nodes)
          value(ir.value)
          write(ir, nodes)
        when IR::IndexedWrite
          nodes = value(ir.array)
          value(ir.index)
          value(ir.value)
          write(ir, nodes)
        when IR::MapPut then put(ir, ir.map, ir.key, ir.value)
        when IR::SetAdd then add(ir, ir.set, :items, ir.item)
        when IR::SetMerge
          set = value(ir.set)
          place(ir, set)
          store(set, :items, part(value(ir.array), :items))
        when IR::Drop, IR::SwapSlices then write(ir, value(ir.array))
        when IR::Clear
          nodes = value(ir.target)
          write(ir, nodes)
          @clears << [ir, nodes, @env.dup]
        when IR::SortInPlace
          write(ir, value(ir.array))
          block(ir.block, ir.array)
        when IR::Perform then value(ir.call)
        when IR::ArenaBoundary
          @arena_boundaries = true
          arena_boundary_writes(ir, ir.call.callee, ir.call.args.map { value(it) })
          # The result is copied into `arena`, and nothing from before the boundary
          # is read after it.
          assign(ir.target, [made(ir)]) if ir.target
        when IR::If
          value(ir.cond)
          branches([ir.then_body, ir.else_body])
        when IR::Case
          value(ir.subject)
          ir.arms.flat_map(&:first).each { value(it) }
          branches([*ir.arms.map(&:last), ir.else_body])
        when IR::While
          loop_of do
            value(ir.cond)
            run(ir.body)
          end
        when IR::Loop then loop_of(exits: false) { run(ir.body) }
        when IR::Each
          elements = elements(ir.array, ir.params)
          loop_of do
            elements.each { |local, nodes| bind(local, nodes) }
            run(ir.body)
          end
        when IR::Times
          value(ir.count)
          loop_of { run(ir.body) }
        when IR::Break, IR::Next
          @loops.last[ir.is_a?(IR::Break) ? :breaks : :nexts] << @env
          @env = nil
        when IR::Return
          @results.concat(value(ir.value)) if ir.value
          @env = nil
        when IR::RaisePattern, IR::RaiseCError, IR::RaiseInternal, IR::RaiseException
          parts(ir)
          @env = nil
        when IR::RescueCall
          before = @env
          statement(ir.stmt)
          after = @env
          @env = join(before, after)
          run(ir.handler)
          @env = after
        when IR::CResults
          nodes = expression(ir.call)
          ir.targets.compact.each { assign(it, nodes) }
        when IR::RescueClasses
          before = @env
          result = value(ir.call)
          @results.concat(result) if ir.target == :result
          run(ir.cleanup) if ir.cleanup
          ir.clauses.each do |clause|
            @env = before.dup
            run(clause.handler)
          end
          @env = nil
        # An expression whose value is not used (`h[k] ||= v`).
        else value(ir)
        end
      end

      def add(ir, container, key, item)
        nodes = value(container)
        place(ir, nodes)
        store(nodes, key, value(item))
        nodes
      end

      def put(ir, map, key, item)
        nodes = value(map)
        place(ir, nodes)
        store(nodes, :keys, value(key))
        store(nodes, :values, value(item))
        nodes
      end

      def target_receiver(target)
        case target
        when IR::FieldTarget then [@self]
        when IR::InstanceFieldTarget then value(target.instance)
        when IR::MemberTarget then value(target.base)
        when IR::ElementTarget
          array = value(target.array)
          value(target.index)
          array
        end
      end

      def assign(target, nodes, receiver = target_receiver(target))
        case target
        when IR::LocalTarget then bind(target.local, nodes)
        when IR::FieldTarget then store(receiver, Escapes.field_key(@function.decl.namespace, target.field.name), nodes)
        when IR::InstanceFieldTarget then store(receiver, Escapes.field_key(target.instance.type.klass, target.field.name), nodes)
        when IR::ElementTarget
          write(target, receiver)
          store(receiver, :items, nodes)
        when IR::MemberTarget then store(receiver, target.field, nodes)
        else raise ArgumentError, "unknown target #{target.class}"
        end
      end

      def elements(array, params)
        nodes = value(array)
        if array.type.is_a?(Types::Map)
          return params.zip(%i[keys values]).filter_map { |local, key| [local, part(nodes, key)] if local }
        end

        element = part(nodes, :items)
        return params[0] ? [[params[0], element]] : [] if params.size == 1

        params.zip(array.type.elem.fields).filter_map { |local, field| [local, part(element, field)] if local }
      end
    end
  end
end
