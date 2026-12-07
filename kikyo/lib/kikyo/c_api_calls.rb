# frozen_string_literal: true

require_relative 'c_code'
require_relative 'ir'
require_relative 'types'

module Kikyo
  # The C of the calls of the C API for `CEmitter` (see `CApi::Signature`).
  #
  # The arguments are the inputs in the order of the parameters: a String is
  # its bytes and their length (a view `s.byteslice(start, length)` the
  # bytes from `start`, both asserted to be in it), or a view `nk_pbuf_t`
  # of them; an Array its items and their length; a struct that a `const T*`
  # points to the address of a variable of it. The outputs are given as
  # variables: an Array or a String of a capacity is made with it, and then
  # has as many elements as the total, if not more; a fixed output is an
  # array of C of the most elements, copied into an Array of the number
  # returned; a view, and the ranges of `nk_ranges_t`, are an Array of the
  # elements of C, read in place; and `nk_strings_t` is converted into an
  # Array of Arrays. The error code of a function that returns one is
  # returned (as that of an allocation), or rescued, before the outputs are
  # read.
  module CApiCalls
    include CCode

    private

    # A call as a value (of one result): the call, or, if it has outputs, the
    # variable of its result, made before the statement.
    def c_call_value(ir)
      return hoist(ir) if ir.function.statements?

      call = Call.new(ir.function.name, c_arguments(ir, c_inputs(ir), []))
      ir.function.returned.kind == :struct ? text("*#{call.flat}", UNARY) : call
    end

    # A call whose results are not used.
    def c_call_statement(ir)
      return c_call_into(ir, ir.results.map { nil }) if ir.function.statements?

      @out.statement('', Call.new(ir.function.name, c_arguments(ir, c_inputs(ir), [])), ';')
    end

    # `a, b = C.f(...)`: the results into the locals, each declared at its
    # first assignment.
    def c_results_statement(ir)
      targets = ir.targets.map do |target|
        next nil unless target

        local = target.local
        declare = @declared[local] ? nil : local.type
        @declared[local] = true
        [local.c_name, declare]
      end
      c_call_into(ir.call, targets)
    end

    # The pointer to the struct that `ir` is, a struct of an object
    # (`C.NAME_t(object)`) or of a call that returns a `const T*`, or nil.
    def c_struct_pointer(ir)
      case ir
      when IR::CStruct then value(ir.object)
      when IR::CCall
        return nil unless ir.function.returned.kind == :struct && !ir.function.statements?

        Call.new(ir.function.name, c_arguments(ir, c_inputs(ir), []))
      end
    end

    # A field of a tuple or a struct: of its pointer if it is one.
    def member(ir)
      pointer = c_struct_pointer(ir.base)
      return text("#{operand(pointer, PRIMARY)}->#{ir.field}") if pointer

      text("#{operand(value(ir.base), PRIMARY)}.#{ir.field}")
    end

    # The C of the results of the call `ir` into `targets`: for each result,
    # `[lvalue, type]` (the C of a variable or a place, and its type if it is
    # declared there), or nil for a result that is not kept.
    def c_call_into(ir, targets)
      function = ir.function
      @c_call_arena = arena_for(ir)
      returned = function.returned
      return_target, *output_targets = returned.result? ? targets : [nil, *targets]
      inputs = c_inputs(ir)
      # The statements after the call (and after the check of its error), of
      # the returned value.
      after = []
      outputs = function.outputs.each_with_index.map { |output, j| c_output(output, output_targets[j], inputs, after) }
      call = Call.new(function.name, c_arguments(ir, inputs, outputs))
      call_value = returned.kind == :struct ? text("*#{call.flat}", UNARY) : call
      returned_value =
        if function.error?
          @out.statement('err = ', call, ';')
          c_error_check(ir)
          nil
        elsif return_target
          lvalue, declare = return_target
          @out.statement(declare ? "#{Types.c_value(declare)} #{lvalue} = " : "#{lvalue} = ", call_value, ';')
          lvalue_text(lvalue)
        elsif !after.empty?
          name = temp_name(returned.kind == :count ? 'count' : c_base(function.name))
          @out.statement("#{returned.c} #{name} = ", call, ';')
          text(name)
        else
          @out.statement('', call, ';')
          nil
        end
      after.each { it.call(returned_value) }
    end

    # The check of the error that a call of the C API returned (in `err`):
    # returned, or, of the call that `rescue Naraku::C::Error` rescues
    # (`@rescued`, a `RescueCall`), the statements of the rescue, with the
    # local of the error if they read it.
    def c_error_check(ir)
      rescued = @rescued if @rescued&.call.equal?(ir)
      return return_on_error(@out) unless rescued

      @out.line('if (err != NK_SUCCESS) {')
      @out.indented do
        exception = rescued.exception
        if exception && reads?(rescued.handler, exception)
          @declared[exception] = true
          @out.line("#{Types.c_value(exception.type)} #{exception.c_name} = err;")
        end
        block(rescued.handler, @placement.id_of(rescued.handler))
      end
      @out.line('}')
    end

    # `rescue Naraku::C::Error`: the statement of its call, whose error runs
    # the statements of the rescue.
    def rescue_call_statement(ir)
      @rescued = ir
      statement(ir.stmt)
    ensure
      @rescued = nil
    end

    def reads?(stmts, local)
      found = false
      IR.walk(stmts) { found = true if it.is_a?(IR::LocalRef) && it.local.equal?(local) }
      found
    end

    # The C of the inputs of a call: of each, its arguments.
    def c_inputs(ir)
      ir.function.inputs.zip(ir.args).map do |input, arg|
        case input.kind
        when :value then [value(arg)]
        when :cap then [stable(value(arg), Types::USIZE, 'cap')]
        when :pointer then [c_pointer(arg, input)]
        when :array
          array = operand(stable(value(arg), arg.type, 'array'), PRIMARY)
          [text("#{array}->items"), text("#{array}->len")]
        when :bytes then c_bytes(arg).values_at(0, 1)
        when :bytes_end then c_bytes(arg).values_at(0, 2)
        when :pbuf
          from, _, to = c_bytes(arg)
          name = temp_name(input.params[0].name || 'buf')
          fields = [[:type, text('NK_PBUF_VIEW')], [:cap, text('0')], [:bytes, from], [:bytes_end, to]]
          @out.statement("nk_pbuf_t #{name} = ", Braced.new('nk_pbuf_t', fields), ';')
          [text("&#{name}", UNARY)]
        end
      end
    end

    # The arguments of a call, in the order of the parameters, of the C of
    # its inputs and of its outputs.
    def c_arguments(ir, inputs, outputs)
      ir.function.slots.map do |kind, i, part|
        if kind == :input then inputs[i][part]
        elsif part then outputs[i][part]
        else outputs[i]
        end
      end
    end

    # The bytes of a String argument: `[from, length, to]`, the C of the
    # pointer to the first, their number, and the pointer after the last.
    def c_bytes(arg)
      at = array_fn(Types::STRING, :at)
      if arg.is_a?(IR::ByteView)
        string = stable(value(arg.string), Types::STRING, 'bytes')
        start = stable(value(arg.start), Types::USIZE, 'start')
        length = stable(value(arg.length), Types::USIZE, 'length')
        len = "#{operand(string, PRIMARY)}->len"
        assert_line("#{operand(start, RELATIONAL + 1)} <= #{len}")
        assert_line("#{operand(length, RELATIONAL + 1)} <= #{len} - #{operand(start, ADDITIVE + 1)}")
        end_index = text("#{operand(start, ADDITIVE)} + #{operand(length, ADDITIVE + 1)}", ADDITIVE)
        return [Call.new(at, [string, start]), length, Call.new(at, [string, end_index])]
      end

      string = stable(value(arg), Types::STRING, 'bytes')
      s = operand(string, PRIMARY)
      [text("#{s}->items"), text("#{s}->len"), Call.new(at, [string, text("#{s}->len")])]
    end

    # The pointer to a struct of an argument of `const T*`: the object, the
    # pointer that it is, or the address of a variable of it.
    def c_pointer(arg, input)
      return value(arg) if input.object && arg.type == input.object

      pointer = c_struct_pointer(arg)
      return pointer if pointer

      c = value(arg)
      return text("&#{c.flat}", UNARY) if c.flat.match?(/\A[a-z_][a-z0-9_]*(?:(?:->|\.)[a-z_][a-z0-9_]*)*\z/)

      name = temp_name(input.params[0].name || 'value')
      @out.statement("#{Types.c_value(input.type)} #{name} = ", c, ';')
      text("&#{name}", UNARY)
    end

    # The C of the argument of an output, with its variable declared, and the
    # statements after the call added to `after`.
    def c_output(output, target, inputs, after)
      lvalue = c_output_target(output, target)
      case output.kind
      when :capped
        cap = inputs[output.cap][0]
        array = operand(lvalue_text(lvalue), PRIMARY)
        call_checked(Call.new(array_fn(output.type, :new_capacity), [text('compiler'), @c_call_arena, cap, text(address_of(lvalue))]))
        after << (lambda do |total|
          total = text("#{operand(total, PRIMARY)}.written") if output.total == :written
          @out.line("#{array}->len = #{operand(total, RELATIONAL + 1)} < #{operand(cap, RELATIONAL + 1)} ? " \
                    "#{operand(total, CONDITIONAL + 1)} : #{operand(cap, CONDITIONAL)};")
        end)
        text("#{array}->items")
      when :fixed
        items = temp_name(output.param.name.delete_prefix('out_'))
        @out.line("#{Types.c_value(output.elem)} #{items}[#{output.fixed}];")
        after << (lambda do |count|
          assert_line("#{operand(count, RELATIONAL + 1)} <= #{output.fixed}")
          call_checked(Call.new(array_fn(output.type, :from), [text('compiler'), @c_call_arena, text(items), count, text(address_of(lvalue))]))
        end)
        text(items)
      when :view
        base = output.param.name.delete_prefix('out_')
        items = temp_name(base)
        len = temp_name("#{base}_len")
        @out.line("const #{Types.c_value(output.elem)}* #{items} = NULL;")
        @out.line("size_t #{len} = 0;")
        after << (lambda do |_|
          call_checked(Call.new(array_fn(output.type, :view), [text('compiler'), @c_call_arena, text(items), text(len), text(address_of(lvalue))]))
        end)
        [text("&#{items}", UNARY), text("&#{len}", UNARY)]
      when :ranges
        ranges = temp_name(output.param.name.delete_prefix('out_'))
        @out.line("nk_ranges_t #{ranges} = {0};")
        after << (lambda do |_|
          call_checked(Call.new(array_fn(output.type, :view),
                                [text('compiler'), @c_call_arena, text("#{ranges}.ranges"), text("#{ranges}.len"), text(address_of(lvalue))]))
        end)
        text("&#{ranges}", UNARY)
      when :strings
        strings = temp_name(output.param.name.delete_prefix('out_'))
        @out.line("nk_strings_t #{strings} = {0};")
        after << (lambda do |_|
          call_checked(Call.new(array_fn(Types.storage(output.type), :of_strings),
                                [text('compiler'), @c_call_arena, text(strings), text(address_of(lvalue))]))
        end)
        text("&#{strings}", UNARY)
      else text(address_of(lvalue), UNARY)
      end
    end

    # The variable or the place of an output: the target (declared if it is
    # declared there), or a new variable.
    def c_output_target(output, target)
      lvalue, declare = target || [temp_name(output.param.name.delete_prefix('out_')), output.type]
      @out.line("#{Types.c_value(declare)} #{lvalue} = #{Types.c_zero(declare)};") if declare
      lvalue
    end

    # The C of an lvalue as an expression (`*out_result` is of a unary
    # operator).
    def lvalue_text(lvalue) = lvalue.start_with?('*') ? text(lvalue, UNARY) : text(lvalue)

    # The base of the names of the variables of the C function `name`.
    def c_base(name) = name.sub(/\A(?:nk|ink)_/, '')
  end
end
