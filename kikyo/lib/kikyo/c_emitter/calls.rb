# frozen_string_literal: true

require_relative '../c_code'

module Kikyo
  class CEmitter
    module Calls
      include CCode

      # Nodes that fallible_call can emit directly into a return or assignment.
      DIRECT_ALLOCATIONS = [IR::NewArray, IR::FilledArray, IR::DupArray, IR::Concat, IR::NewMap, IR::Uniq,
                            IR::Flatten, IR::Slice, IR::CArrayField].freeze
      DIRECT_CALLS = [IR::Call, *DIRECT_ALLOCATIONS].freeze

      private

      def perform(call)
        return if call.is_a?(IR::Call) && call.foldable?

        return c_call_statement(call) if call.is_a?(IR::CCall)
        return array_mutation(call, discard: true) if call.is_a?(IR::ArrayMutation)

        @out.statement('', call.callee.fallible ? fallible_call(call) : value(call), ';')
      end

      def fallible_call(ir)
        case ir
        when IR::Call
          args = [text(ctx), arena_for(ir)]
          args << (ir.receiver ? value(ir.receiver) : text('self')) if ir.callee.instance? && ir.callee.uses_self
          args.concat(call_args(ir.callee, ir.args))
          Call.new(ir.callee.c_name, args)
        when IR::NewArray
          return Call.new(array_fn(ir.type, :new), [text(ctx), arena_for(ir)]) unless ir.capacity

          Call.new(array_fn(ir.type, :new_capacity), [text(ctx), arena_for(ir), value(ir.capacity)])
        when IR::NewMap
          create = Call.new(array_fn(ir.type, :new), [text(ctx), arena_for(ir)])
          return create if ir.pairs.empty?

          map = text(save_value('map', ir.type, create))
          map_entries(map, ir)
          map
        when IR::FilledArray then Call.new(array_fn(ir.type, :new_filled), [text(ctx), arena_for(ir), value(ir.size), value(ir.value)])
        when IR::DupArray then Call.new(array_fn(ir.type, :dup), [text(ctx), arena_for(ir), value(ir.array)])
        when IR::Concat then Call.new(array_fn(ir.type, :concat), [text(ctx), arena_for(ir), value(ir.left), value(ir.right)])
        when IR::Uniq then Call.new(array_fn(ir.type, :uniq), [text(ctx), arena_for(ir), value(ir.array)])
        when IR::Flatten
          args = [text(ctx), arena_for(ir), value(ir.array)]
          args << text(ir.width.to_s) if ir.width
          Call.new(array_fn(ir.array.type, :flatten), args)
        when IR::Slice
          Call.new(array_fn(ir.type, ir.operation), [text(ctx), arena_for(ir), value(ir.array), value(ir.start), value(ir.length)])
        when IR::CArrayField
          base = c_struct_pointer(ir.base)
          member = base ? "#{operand(base, PRIMARY)}->" : dot(value(ir.base))
          length = ir.len_field ? "#{member}#{ir.len_field}" : ir.length.to_s
          return field_view(ir, "#{member}#{ir.field}", length) if ir.view?

          Call.new(array_fn(ir.type, :from), [text(ctx), arena_for(ir), text("#{member}#{ir.field}"), text(length)])
        else raise "unknown direct call #{ir.class}"
        end
      end

      def map_entries(map, ir)
        ir.pairs.each do |key, item|
          k = text(save_value('key', key.type, value(key)))
          call_statement(Call.new(array_fn(ir.type, :put), [text(ctx), arena_for(ir), map, k, value(item)]))
        end
      end

      def call_statement(call) = @out.statement('', call, ';')

      # The compiler, for a method of `@kikyo no_arena` that may raise.
      def thrown_to(method) = method.throws ? [text(ctx)] : []

      # The view of the items of a field is a struct of the function unless it
      # is kept, and then it is allocated where the objects that keep it are.
      def field_view(ir, items, length)
        type = Types.storage(ir.type)
        if @escapes_of.kept?(ir)
          if @method.no_arena
            name = (@method.body_of || @method).name
            raise Error.at(@file.path, ir.node, "#{name} is @kikyo no_arena, but keeps the view `#{ir.node.slice}` in an arena")
          end

          return Call.new(array_fn(type, :view), [text(ctx), arena_for(ir), text(items), text(length)])
        end

        slot = temp_name("#{ir.field}_view")
        @names << slot
        @view_slots << [c_type(type), slot]
        elem = c_value(type.elem)
        @out.line("#{slot} = (#{c_type(type)}){.items = (#{elem}*)#{items}, .len = #{length}, .cap = #{length}};")
        Address.new(slot)
      end

      # A Struct that the callee takes as a pointer is passed as that of the
      # parameter or the local, or of a copy.
      def call_args(callee, args)
        args.each_with_index.map do |arg, i|
          next before_index_write(arg, args.drop(i + 1)) if @has_index_writes && !callee.pointer_params[i]
          next value(arg) unless callee.pointer_params[i]

          expr = value(arg)
          next text(expr.pointer) if expr.is_a?(Deref)
          next text("&#{expr.flat}", UNARY) if arg.is_a?(IR::LocalRef) || (arg.is_a?(IR::Element) && arg.type.extern)

          text("&#{save_value(Names.snake(arg.type.short_name), arg.type, expr)}", UNARY)
        end
      end

      def throw_statement(code) = call_statement(Call.new(runtime.function(:throw), [text(ctx), code]))

      # On error, context_free also releases the arenas saved at the boundary.
      def arena_boundary_statement(ir)
        call = ir.call
        local = ir.target&.local
        expr = call.callee.fallible ? fallible_call(call) : value(call)
        @out.line("#{runtime.function(:begin_arena_boundary)}(#{ctx});")
        if local
          @out.statement(@declared[local] ? "#{local.c_name} = " : "#{c_value(local.type)} #{local.c_name} = ", expr, ';')
          @declared[local] = true
        else
          call_statement(expr)
        end
        @out.line("#{runtime.function(:prepare_arena_boundary_copy)}(#{ctx});")
        if local && CCopies.copied(local.type)
          copy = Call.new(copy_function(local.type), [text(ctx), text('arena'), text(local.c_name)])
          @out.statement("#{local.c_name} = ", copy, ';')
        end
        @out.line("#{runtime.function(:end_arena_boundary)}(#{ctx});")
      end

      def rescued_struct(method) = "#{method.c_name}_rescued_t"

      # The fields of the context of `context_run` for the call of the
      # statements before `rescue`: its arguments and its result.
      def rescued_fields(ir)
        callee = ir.call.callee
        fields = callee.fallible ? [["#{runtime.arena}_t*", 'arena']] : []
        fields << ["#{callee.namespace.c_struct}*", 'self'] if callee.instance? && callee.uses_self
        callee.params.each { |name, type| fields << [c_value(type), @project.local_name(name)] }
        fields << [c_value(callee.return_type), 'result'] unless callee.return_type == Types::VOID
        fields
      end

      # The context and the body of `context_run` for the `rescue` of `function`.
      def rescued_body(out, function)
        ir = function.body[0]
        return unless ir.is_a?(IR::RescueClasses)

        method = function.decl
        fields = rescued_fields(ir)
        out.line
        out.line('typedef struct {')
        out.indented { fields.each { |type, name| out.line("#{type} #{name};") } }
        out.line("} #{rescued_struct(method)};")
        out.line
        out.line("static void #{method.c_name}_rescued(#{context_param}, void* context) {")
        out.indented do
          out.line("#{rescued_struct(method)}* rescued = (#{rescued_struct(method)}*)context;")
          callee = ir.call.callee
          pointers = callee.params.zip(callee.pointer_params).to_h { |(name, _), pointer| [@project.local_name(name), pointer] }
          args = fields.reject { it[1] == 'result' }.map { |_, name| text("#{'&' if pointers[name]}rescued->#{name}") }
          call = Call.new(callee.c_name, [text(ctx), *args])
          out.statement(fields.last[1] == 'result' ? 'rescued->result = ' : '', call, ';')
        end
        out.line('}')
      end

      # An `if` per clause, not a `switch`: the codes are not of `the error type`, so
      # a `case` would be out of the enum.
      def rescue_classes_statement(ir)
        call = ir.call
        values = call.callee.fallible ? [['arena', arena_for(call)]] : []
        values << ['self', call.receiver ? value(call.receiver) : text('self')] if call.callee.instance? && call.callee.uses_self
        call.callee.params.map(&:first).zip(call.args) { |name, arg| values << [@project.local_name(name), value(arg)] }
        @out.statement("#{rescued_struct(@method)} rescued = ", Braced.new(rescued_struct(@method), values), ';')
        @out.statement('err = ', Call.new(runtime.function(:run), [text(ctx), text("#{@method.c_name}_rescued"), text('&rescued')]), ';')
        if ir.cleanup
          # A fallible C API call in the cleanup can reuse err.
          @out.line("const #{runtime.errors.type} saved_error = err;")
          block(ir.cleanup, @placement.id_of(ir.cleanup))
          @out.line('err = saved_error;')
        end
        @out.line("if (err == #{runtime.errors.success}) {")
        @out.indented { leave(@out, ir.target == :result ? 'rescued.result' : nil) }
        @out.line('}')
        ir.clauses.each do |clause|
          @out.line("if (#{clause.exceptions.map { "err == #{it.c_code}" }.join(' || ')}) {")
          @out.indented { block(clause.handler, @placement.id_of(clause.handler)) }
          @out.line('}')
        end
        throw_statement(text('err'))
      end
    end
  end
end
