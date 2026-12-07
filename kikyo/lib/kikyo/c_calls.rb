# frozen_string_literal: true

require_relative 'c_code'
require_relative 'c_copies'
require_relative 'ir'
require_relative 'types'

module Kikyo
  # The calls of the functions that may fail for `CEmitter`: a call whose
  # error the function returns, and the call of the statements of a method
  # before its `rescue` of exception classes.
  module CCalls
    include CCode

    private

    # A call whose value is not used. A function that may fail and gives a
    # value writes it to a temporary, named after the method.
    def perform(call, tail: false)
      return c_call_statement(call) if call.is_a?(IR::CCall)

      if call.callee.fallible
        result = nil
        unless call.type == Types::VOID
          name = temp_name(temp_base(call))
          @out.line("#{Types.c_value(call.type)} #{name};")
          result = text("&#{name}")
        end
        return @out.statement('return ', leave(fallible_call(call, result)), ';') if tail

        call_checked(fallible_call(call, result))
      else
        @out.statement('', value(call), ';')
      end
    end

    # A call of a function that may fail, with the address of its result.
    def fallible_call(ir, result)
      case ir
      when IR::Call
        args = [text('compiler'), arena_for(ir)]
        args << (ir.receiver ? value(ir.receiver) : text('self')) if ir.callee.instance? && ir.callee.uses_self
        args.concat(ir.args.map { value(it) })
        args << result if result
        Call.new(ir.callee.c_name, args)
      when IR::NewArray, IR::NewMap then Call.new(array_fn(ir.type, :new), [text('compiler'), arena_for(ir), result])
      when IR::FilledArray then Call.new(array_fn(ir.type, :new_filled), [text('compiler'), arena_for(ir), value(ir.size), value(ir.value), result])
      when IR::DupArray then Call.new(array_fn(ir.type, :dup), [text('compiler'), arena_for(ir), value(ir.array), result])
      when IR::Concat then Call.new(array_fn(ir.type, :concat), [text('compiler'), arena_for(ir), value(ir.left), value(ir.right), result])
      when IR::Uniq then Call.new(array_fn(ir.type, :uniq), [text('compiler'), arena_for(ir), value(ir.array), result])
      when IR::Flatten then Call.new(array_fn(ir.array.type, :flatten), [text('compiler'), arena_for(ir), value(ir.array), result])
      when IR::Slice
        Call.new(array_fn(ir.type, :slice), [text('compiler'), arena_for(ir), value(ir.array), value(ir.start), value(ir.length), result])
      when IR::CArrayField
        base = c_struct_pointer(ir.base)
        items = base ? "#{operand(base, PRIMARY)}->#{ir.field}" : "#{operand(value(ir.base), PRIMARY)}.#{ir.field}"
        Call.new(array_fn(ir.type, :from), [text('compiler'), arena_for(ir), text(items), text(ir.length.to_s), result])
      end
    end

    def call_checked(call)
      @out.statement('err = ', call, ';')
      return_on_error(@out)
    end

    # The call of a stage (`IR::Stage`) in arenas of its own: its arguments
    # in the arenas of the caller, the stage in new ones (freed if it fails),
    # and its result copied into new ones again (`CCopies`, into `arena`),
    # which are then those of the caller, with the arenas of the stage and
    # those of the caller before it freed (naraku/internal/compiler_runtime.h).
    def stage_statement(ir)
      call = ir.call
      local = ir.target&.local
      result = nil
      if local
        @out.line("#{Types.c_value(local.type)} #{local.c_name};") unless @declared[local]
        @declared[local] = true
        result = text("&#{local.c_name}")
      end
      fallible = call.callee.fallible
      expr = fallible ? fallible_call(call, result) : value(call)
      @out.line('ink_compiler_begin_stage(compiler);')
      if fallible
        @out.statement('err = ', expr, ';')
        @out.line('if (err != NK_SUCCESS) {')
        @out.indented do
          @out.line('ink_compiler_fail_stage(compiler);')
          @out.statement('return ', leave('err'), ';')
        end
        @out.line('}')
      else
        @out.statement(local ? "#{local.c_name} = " : '', expr, ';')
      end
      @out.line('ink_compiler_copy_stage(compiler);')
      unless local && CCopies.copied(local.type)
        @out.line('ink_compiler_end_stage(compiler);')
        return
      end

      copy = Call.new(CCopies.function(local.type), [text('compiler'), text('arena'), text(local.c_name), text("&#{local.c_name}")])
      @out.statement('err = ', copy, ';')
      @out.line('ink_compiler_end_stage(compiler);')
      return_on_error(@out)
    end

    # The call of the function of the statements of a method before its
    # `rescue` of exception classes: an `if` for each clause, on the codes of
    # its classes, which runs its statements, and then the error (or none)
    # returned. The codes are not of `nk_error_t` (the `case` of a `switch`
    # would be out of the enum).
    def rescue_classes_statement(ir)
      result = ir.target == :result ? text('out_result') : nil
      @out.statement('err = ', fallible_call(ir.call, result), ';')
      ir.clauses.each do |clause|
        @out.line("if (#{clause.exceptions.map { "err == #{it.c_code}" }.join(' || ')}) {")
        @out.indented { block(clause.handler, @placement.id_of(clause.handler)) }
        @out.line('}')
      end
      @out.statement('return ', leave('err'), ';')
    end
  end
end
