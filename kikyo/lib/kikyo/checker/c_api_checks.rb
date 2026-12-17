# frozen_string_literal: true

module Kikyo
  class Checker
    module CApiChecks
      private

      def c_api_of(receiver)
        return nil unless receiver.is_a?(Prism::ConstantReadNode) || receiver.is_a?(Prism::ConstantPathNode)

        ns = @program.lookup_namespace(constant_name(receiver), @ns)
        ns.is_a?(CApi) ? ns : nil
      end

      def host_call(receiver, node)
        return unless receiver.type.is_a?(Types::Record)

        api, bindings = @program.host_methods[receiver.type]
        name = bindings&.[](node.name)
        return unless name

        c_api_call(api, node, receiver:, name:)
      end

      def c_api_call(api, node, multiple: false, receiver: nil, name: node.name.to_s)
        args = node.arguments&.arguments || []
        called = "#{node.receiver.slice}.#{node.name}"
        raise error(node, "#{called} takes no block") if node.block
        raise error(node, "the arguments of #{called} are positional (no keywords, splats or blocks)") if args.any? { c_argument_form?(it) }

        record = api.object_struct(name) if !receiver && name.end_with?('_t')
        return c_struct_of(record, called, args, node) if record

        function =
          begin
            api.function(name)
          rescue CApi::Unsupported => e
            raise error(node, e.message)
          end
        raise error(node, "unknown function #{called} (#{api.prefix}_#{name} is not a function of the headers)") unless function

        inputs = function.inputs
        if receiver
          raise error(node, "invalid host receiver for #{called}") unless inputs.first&.type == receiver.type

          inputs = inputs.drop(1)
        end
        count = inputs.size
        raise error(node, "#{called} takes #{count} argument#{'s' unless count == 1}, not #{args.size}") unless args.size == count

        values = args.zip(inputs).map do |arg, input|
          receiver && node.name == :[] && args.one? ? index_value(arg, input.type) : c_argument(arg, input)
        end
        values.unshift(receiver) if receiver
        call = IR::CCall.new(function, values, node)
        if call.results.size > 1 && !multiple
          raise error(node, "#{called} gives #{call.results.size} results: they are assigned to locals (a, b = #{called}(...))")
        end

        call
      end

      # A Hash literal of a struct is given without braces as the last argument.
      def c_argument_form?(arg)
        arg.is_a?(Prism::SplatNode) || arg.is_a?(Prism::BlockArgumentNode) ||
          (arg.is_a?(Prism::KeywordHashNode) && arg.elements.any? { !it.is_a?(Prism::AssocNode) })
      end

      def c_struct_of(record, called, args, node)
        raise error(node, "#{called} takes an object") unless args.size == 1

        object = expression(args[0])
        type = object.type
        unless type.is_a?(Types::Opaque) && type.c.delete_prefix('const ').delete_suffix('*') == record.c
          raise error(node, "#{called} reads the struct of an object of #{record.c}, not of #{type}")
        end

        IR::CStruct.new(object, record, node)
      end

      def c_argument(arg, input)
        case input.kind
        when :bytes then byte_view(arg) || value(arg, Types::STRING)
        when :pointer
          return value(arg, input.type) if arg.is_a?(Prism::HashNode) || arg.is_a?(Prism::KeywordHashNode)

          ir = expression(arg, input.type)
          input.object && ir.type == input.object ? ir : coerce(ir, input.type, arg)
        when :array
          ir = expression(arg, input.type)
          ir.type.is_a?(Types::Bits) && input.type.elem == Types::INTS.fetch(:u64) ? ir : coerce(ir, input.type, arg)
        else value(arg, input.type)
        end
      end

      def byte_view(node)
        return nil unless node.is_a?(Prism::CallNode) && node.name == :byteslice && node.receiver && !node.block

        args = node.arguments&.arguments || []
        raise error(node, 'byteslice of the subset takes a start and a length') unless args.size == 2

        string = expression(node.receiver)
        raise error(node, "byteslice of #{string.type}") unless string.type == Types::STRING

        IR::ByteView.new(string, value(args[0], Types::USIZE), value(args[1], Types::USIZE), node)
      end

      def c_results(node, api)
        raise error(node, 'a multiple assignment of the subset has no splat') if node.rest || !node.rights.empty?

        call = c_api_call(api, node.value, multiple: true)
        results = call.is_a?(IR::CCall) ? call.results : []
        unless results.size == node.lefts.size
          called = "#{node.value.receiver.slice}.#{node.value.name}"
          raise error(node, "#{called} gives #{results.size} result#{'s' unless results.size == 1}, not #{node.lefts.size}")
        end

        targets = node.lefts.zip(results).map do |left, type|
          raise error(left, "a result of a function of the C API is assigned to a local, not #{left.type}") unless left.is_a?(Prism::LocalVariableTargetNode)
          next nil if left.name.start_with?('_')

          scope = @scopes[-1 - left.depth]
          if (local = scope[left.name])
            raise error(left, "#{left.name} is of #{local.type}, not of #{type} (a result of the call)") unless local.type == type

            assigned(local, left)
          else
            local = declare(left.name, type, scope)
          end
          IR::LocalTarget.new(local, left)
        end
        [IR::CResults.new(call, targets, node)]
      end

      def struct_literal(node, record)
        values = {}
        node.elements.each do |assoc|
          raise error(assoc, "a Hash of #{record.c} is of its fields, name: value") unless assoc.is_a?(Prism::AssocNode) && assoc.key.is_a?(Prism::SymbolNode)

          field = assoc.key.unescaped.to_sym
          raise error(assoc, "#{record.c} has no field #{field}") unless record.fields.include?(field)
          raise error(assoc, "the field #{field} of #{record.c} is given twice") if values.key?(field)

          values[field] = assoc.value
        end
        missing = record.fields - values.keys
        raise error(node, "a Hash of #{record.c} has all its fields (not #{missing.join(', ')})") unless missing.empty?

        IR::Compose.new(record, record.fields.map { field_value(record, it, values[it], node) }, node)
      end

      # A field of a fixed array of integers or structs takes an array literal of its length.
      def field_value(record, field, arg, node)
        type = record.field_type(field)
        return value(arg, c_field_type(record, field, node)) unless type.is_a?(Types::FixedArray)

        unless arg.is_a?(Prism::ArrayNode) && arg.elements.size == type.length
          raise error(arg, "the field #{field} of #{record.c} is #{type}: an array literal of #{type.length} items")
        end

        IR::FixedArrayLiteral.new(type, arg.elements.map { value(it, type.elem) }, arg)
      end

      def c_field(base, args, node)
        record = base.type
        raise error(node, "a field of #{record.c} is read by its name, struct[:name]") unless args.size == 1 && args[0].is_a?(Prism::SymbolNode)

        field = args[0].unescaped.to_sym
        raise error(node, "#{record.c} has no field #{field}") unless record.fields.include?(field)

        type = record.field_type(field)
        array_field, len_field = @program.project.bindings.array_field_lengths[record.c]&.map(&:to_sym)
        if type.is_a?(Types::FixedArray)
          return IR::CArrayField.new(base, field, field == array_field ? len_field : nil, Types::Array.new(type.elem), node)
        end

        if type.is_a?(Types::PointerArray)
          array = type.elem == Types::INTS.fetch(:u8) ? Types::STRING : Types::Array.new(type.elem)
          return IR::CArrayField.new(base, field, type.len_field, array, node)
        end
        pointer = record.types.index { it.is_a?(Types::PointerArray) && it.len_field == field }
        array_field = record.fields[pointer] if pointer
        raise error(node, "the field #{field} of #{record.c} is the size of #{array_field}, struct[:#{array_field}].size") if field == len_field || pointer

        c_field_type(record, field, node)
        IR::Member.new(base, field, node)
      end

      def c_merge(base, args, node)
        record = base.type
        positional, keywords = split_keywords(args, node)
        raise error(node, 'merge takes the fields as keywords') unless positional.empty? && !keywords.empty?

        values = keywords.map do |field, arg|
          raise error(node, "#{record.c} has no field #{field}") unless record.fields.include?(field)

          [field, value(arg, c_field_type(record, field, node))]
        end
        IR::With.new(base, values, node)
      end

      def c_field_type(record, field, node)
        type = record.field_type(field)
        if type.is_a?(Types::Unsupported) || type.is_a?(Types::FixedArray) || type.is_a?(Types::PointerArray)
          raise error(node, "the field #{field} of #{record.c} is #{type}, out of the values that Kikyo translates")
        end

        type
      end

      def c_error_class?(node)
        names = constant_name(node)
        return false unless names && names.size > 1

        ns = @program.lookup_namespace(names[...-1], @ns)
        ns.is_a?(CApi) && "#{ns.name}::#{names.last}" == @program.project.bindings.error&.name.to_s
      end

      def rescued_body(node, return_type)
        clause = node.rescue_clause
        unless node.else_clause.nil? && node.ensure_clause.nil? && clause.subsequent.nil? && clause.exceptions.size == 1 &&
               c_error_class?(clause.exceptions[0]) &&
               (clause.reference.nil? || clause.reference.is_a?(Prism::LocalVariableTargetNode))
          raise error(clause, "a rescue of #{@program.project.bindings.error&.name} ends a method, of it alone and without else and ensure: " \
                              'rescue C::Error, or rescue C::Error => e')
        end

        body = method_body(node.statements, return_type)
        exception = clause.reference && declare(clause.reference.name, @program.project.bindings.error)
        handler = rescue_handler(clause, return_type)
        index = body.index { rescued_c_call(it) }
        unless index
          raise error(clause, "#{@method.name} rescues #{@program.project.bindings.error&.name}, but no statement of its body calls a function of " \
                              'the C API that returns an error code (x = C.f(...), a, b = C.f(...), C.f(...), or its value)')
        end

        stmt = body[index]
        body[index] = IR::RescueCall.new(stmt, rescued_c_call(stmt), exception, handler, stmt.node)
        body
      end

      def rescued_c_call(stmt)
        call =
          case stmt
          when IR::Assign then stmt.value if stmt.target.is_a?(IR::LocalTarget)
          when IR::CResults, IR::Perform then stmt.call
          when IR::Return then stmt.value
          end
        call if call.is_a?(IR::CCall) && call.function.error?
      end

      def c_called(call) = [call.node.receiver&.slice, call.node.name].compact.join('.')

      # In C, an error code of the C API other than the rescued call's would pass up, where the Ruby rescues it.
      def c_errors_rescued(function)
        rescue_call = function.body.find { it.is_a?(IR::RescueCall) }
        return unless rescue_call

        IR.walk(function.body.map { it.equal?(rescue_call) ? it.stmt : it }) do |ir|
          other =
            case ir
            when IR::CCall then c_called(ir) if ir.function.error? && !ir.equal?(rescue_call.call)
            when IR::RaiseCError then 'raise'
            when IR::Call then ir.callee.to_s if ir.callee.c_errors
            end
          next unless other

          raise Error.at(function.decl.file.path, ir.node, "#{other} may raise #{@program.project.bindings.error&.name}, which " \
                                                           "#{function.decl.name} rescues only of its call of " \
                                                           "#{c_called(rescue_call.call)}")
        end
      end

      def range_by_first_and_last(type, node)
        return unless type == @program.project.bindings.range

        raise error(node, 'a range of the C API is a Range of Ruby: its ends are read by first and last')
      end
    end
  end
end
