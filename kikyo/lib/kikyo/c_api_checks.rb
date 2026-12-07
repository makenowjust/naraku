# frozen_string_literal: true

require_relative 'c_api'
require_relative 'ir'
require_relative 'types'

module Kikyo
  # The values and the calls of the C API for `Checker` (`Naraku::C` and
  # `Naraku::Internal`, see `CApi`): the calls of its functions, and their
  # results, assigned to locals; the structs, which are Hashes (read by
  # `h[:name]`, `h.merge(name: value)`, and Hash literals of all their
  # fields); the structs of its objects (`C.encoding_t(enc)`); the views of
  # bytes (`s.byteslice(start, length)` as an argument); and `rescue
  # Naraku::C::Error` of a call that returns an error code.
  module CApiChecks
    private

    # The namespace of the C API that the receiver of a call names, or nil.
    def c_api_of(receiver)
      return nil unless receiver.is_a?(Prism::ConstantReadNode) || receiver.is_a?(Prism::ConstantPathNode)

      ns = @program.lookup_namespace(constant_name(receiver), @ns)
      ns.is_a?(CApi) ? ns : nil
    end

    # `C.f(...)` of the namespace `api`: a call of `nk_f` (with more than one
    # result only if `multiple`, the value of a multiple assignment), or
    # `C.NAME_t(object)`, the struct of an object.
    def c_api_call(api, node, multiple: false)
      args = node.arguments&.arguments || []
      name = node.name.to_s
      called = "#{node.receiver.slice}.#{name}"
      raise error(node, "#{called} takes no block") if node.block
      raise error(node, "the arguments of #{called} are positional (no keywords, splats or blocks)") if args.any? { c_argument_form?(it) }

      record = api.object_struct(name) if name.end_with?('_t')
      return c_struct_of(record, called, args, node) if record

      function =
        begin
          api.function(name)
        rescue CApi::Unsupported => e
          raise error(node, e.message)
        end
      raise error(node, "unknown function #{called} (#{api.prefix}_#{name} is not a function of the headers)") unless function

      count = function.inputs.size
      raise error(node, "#{called} takes #{count} argument#{'s' unless count == 1}, not #{args.size}") unless args.size == count

      values = args.zip(function.inputs).map { |arg, input| c_argument(arg, input) }
      call = IR::CCall.new(function, values, node)
      if call.results.size > 1 && !multiple
        raise error(node, "#{called} gives #{call.results.size} results: they are assigned to locals (a, b = #{called}(...))")
      end

      call
    end

    # Whether an argument is out of the positional arguments of the C API: a
    # splat, a block, or keywords (but a Hash literal of a struct, which the
    # Ruby gives without braces as the last argument).
    def c_argument_form?(arg)
      arg.is_a?(Prism::SplatNode) || arg.is_a?(Prism::BlockArgumentNode) ||
        (arg.is_a?(Prism::KeywordHashNode) && arg.elements.any? { !it.is_a?(Prism::AssocNode) })
    end

    # `C.NAME_t(object)`: the struct `record` that the object points to.
    def c_struct_of(record, called, args, node)
      raise error(node, "#{called} takes an object") unless args.size == 1

      object = expression(args[0])
      type = object.type
      unless type.is_a?(Types::Opaque) && type.c.delete_prefix('const ').delete_suffix('*') == record.c
        raise error(node, "#{called} reads the struct of an object of #{record.c}, not of #{type}")
      end

      IR::CStruct.new(object, record, node)
    end

    # The value of an argument of the input `input` of a function.
    def c_argument(arg, input)
      case input.kind
      when :bytes, :bytes_end, :pbuf then byte_view(arg) || value(arg, Types::STRING)
      when :pointer
        # A struct, or an object that points to one.
        return value(arg, input.type) if arg.is_a?(Prism::HashNode) || arg.is_a?(Prism::KeywordHashNode)

        ir = expression(arg, input.type)
        input.object && ir.type == input.object ? ir : coerce(ir, input.type, arg)
      else value(arg, input.type)
      end
    end

    # `string.byteslice(start, length)` as an argument of bytes: a view of
    # them, or nil for another argument.
    def byte_view(node)
      return nil unless node.is_a?(Prism::CallNode) && node.name == :byteslice && node.receiver && !node.block

      args = node.arguments&.arguments || []
      raise error(node, 'byteslice of the subset takes a start and a length') unless args.size == 2

      string = expression(node.receiver)
      raise error(node, "byteslice of #{string.type}") unless string.type == Types::STRING

      IR::ByteView.new(string, value(args[0], Types::USIZE), value(args[1], Types::USIZE), node)
    end

    # `a, b = C.f(...)`: the results of the call, each assigned to a local
    # (new, or of the type of the result), or to none (`_`).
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

    # A Hash literal of a struct of the C API: all its fields, by their names.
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

      IR::Compose.new(record, record.fields.map { value(values[it], c_field_type(record, it, node)) }, node)
    end

    # `struct[:name]` of a struct of the C API: the value of a field, or a new
    # Array of the elements of an array of a fixed length.
    def c_field(base, args, node)
      record = base.type
      raise error(node, "a field of #{record.c} is read by its name, struct[:name]") unless args.size == 1 && args[0].is_a?(Prism::SymbolNode)

      field = args[0].unescaped.to_sym
      raise error(node, "#{record.c} has no field #{field}") unless record.fields.include?(field)

      type = record.field_type(field)
      return IR::CArrayField.new(base, field, Types::Array.new(type.elem), node) if type.is_a?(Types::FixedArray)

      c_field_type(record, field, node)
      IR::Member.new(base, field, node)
    end

    # `struct.merge(name: value, ...)`: another struct, of the values of the
    # names and of the other fields of the struct.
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

    # The type of the field `field` of a struct of the C API that is written
    # as a value: not an array, nor a type out of Kikyo.
    def c_field_type(record, field, node)
      type = record.field_type(field)
      if type.is_a?(Types::Unsupported) || type.is_a?(Types::FixedArray)
        raise error(node, "the field #{field} of #{record.c} is #{type}, out of the values that Kikyo translates")
      end

      type
    end

    # Whether a class of a clause of `rescue` is `Naraku::C::Error` (as Ruby
    # finds the constant: `C::Error` in a translated file, or `Naraku::C::Error`).
    def c_error_class?(node)
      names = constant_name(node)
      return false unless names && names.last == 'Error' && names.size > 1

      ns = @program.lookup_namespace(names[...-1], @ns)
      ns.is_a?(CApi) && ns.prefix == 'nk'
    end

    # The body of a method that ends with `rescue Naraku::C::Error` (or `=>
    # e`): its statement that calls a function of the C API that returns an
    # error code made a `RescueCall`, whose handler is the statements of the
    # rescue, which end the method.
    def rescued_body(node, return_type)
      clause = node.rescue_clause
      unless node.else_clause.nil? && node.ensure_clause.nil? && clause.subsequent.nil? && clause.exceptions.size == 1 &&
             c_error_class?(clause.exceptions[0]) &&
             (clause.reference.nil? || clause.reference.is_a?(Prism::LocalVariableTargetNode))
        raise error(clause, 'a rescue of Naraku::C::Error ends a method, of it alone and without else and ensure: ' \
                            'rescue C::Error, or rescue C::Error => e')
      end

      body = method_body(node.statements, return_type)
      exception = clause.reference && declare(clause.reference.name, Types::C_ERROR)
      handler = method_body(clause.statements, return_type)
      handler += [IR::Return.new(nil, clause)] if return_type == Types::VOID && !ends_method?(handler)
      index = body.index { rescued_c_call(it) }
      unless index
        raise error(clause, "#{@method.name} rescues Naraku::C::Error, but no statement of its body calls a function of " \
                            'the C API that returns an error code (x = C.f(...), a, b = C.f(...), C.f(...), or its value)')
      end

      stmt = body[index]
      body[index] = IR::RescueCall.new(stmt, rescued_c_call(stmt), exception, handler, stmt.node)
      body
    end

    # The call of the statement `stmt` if it calls a function of the C API
    # that returns an error code: `x = call`, `a, b = call`, `call`, or the
    # value of the method.
    def rescued_c_call(stmt)
      call =
        case stmt
        when IR::Assign then stmt.value if stmt.target.is_a?(IR::LocalTarget)
        when IR::CResults, IR::Perform then stmt.call
        when IR::Return then stmt.value
        end
      call if call.is_a?(IR::CCall) && call.function.error?
    end

    # The function of a call of the C API as the Ruby names it (`C.f`).
    def c_called(call) = "#{call.node.receiver.slice}.#{call.node.name}"

    # The statements before `rescue Naraku::C::Error` raise it only by the
    # call that the rescue takes (`RescueCall`): in C, another error code of
    # the C API would pass up, where the Ruby rescues it (by `CallGraph.mark`,
    # also through the methods that they call).
    def c_errors_rescued(function)
      rescue_call = function.body.find { it.is_a?(IR::RescueCall) }
      return unless rescue_call

      # The statements before `rescue`, without the handler.
      IR.walk(function.body.map { it.equal?(rescue_call) ? it.stmt : it }) do |ir|
        other =
          case ir
          when IR::CCall then c_called(ir) if ir.function.error? && !ir.equal?(rescue_call.call)
          when IR::RaiseCError then 'raise'
          when IR::Call then ir.callee.to_s if ir.callee.c_errors
          end
        next unless other

        raise Error.at(function.decl.file.path, ir.node, "#{other} may raise Naraku::C::Error, which " \
                                                         "#{function.decl.name} rescues only of its call of " \
                                                         "#{c_called(rescue_call.call)}")
      end
    end

    # A range of `nk_ranges_t` is a Range in Ruby, read by `first` and `last`
    # (not a tuple of its fields).
    def range_by_first_and_last(type, node)
      return unless type == CApi::Mapping::RANGE

      raise error(node, 'a range of the C API is a Range of Ruby: its ends are read by first and last')
    end
  end
end
