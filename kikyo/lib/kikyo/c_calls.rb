# frozen_string_literal: true

require_relative 'c_code'
require_relative 'c_copies'
require_relative 'ir'
require_relative 'types'

module Kikyo
  # The calls of the functions that may fail for `CEmitter`: a call whose
  # error the function returns, a call that raises `Naraku::Error`, rescued
  # by the method, and the call of the statements of a method before its
  # `rescue` of exception classes.
  module CCalls
    include CCode

    private

    # A call whose value is not used. A function that may fail and gives a
    # value writes it to a temporary, named after the method.
    def perform(call, tail: false)
      if call.callee.fallible
        result = nil
        unless call.type == Types::VOID
          name = temp_name(temp_base(call))
          @out.line("#{Types.c_value(call.type)} #{name};")
          result = text("&#{name}")
        end
        return @out.statement('return ', fallible_call(call, result), ';') if tail

        call_checked(fallible_call(call, result))
      else
        @out.statement('', value(call), ';')
      end
    end

    # A call of a function that may fail, with the address of its result.
    def fallible_call(ir, result)
      case ir
      when IR::Call
        args = [text('compiler')]
        args << (ir.receiver ? value(ir.receiver) : text('self')) if ir.callee.instance? && ir.callee.uses_self
        args.concat(ir.args.map { value(it) })
        args << result if result
        Call.new(ir.callee.c_name, args)
      when IR::NewArray, IR::NewMap then Call.new(array_fn(ir.type, :new), [text('compiler'), result])
      when IR::FilledArray then Call.new(array_fn(ir.type, :new_filled), [text('compiler'), value(ir.size), value(ir.value), result])
      when IR::DupArray then Call.new(array_fn(ir.type, :dup), [text('compiler'), value(ir.array), result])
      when IR::Concat then Call.new(array_fn(ir.type, :concat), [text('compiler'), value(ir.left), value(ir.right), result])
      when IR::Uniq then Call.new(array_fn(ir.type, :uniq), [text('compiler'), value(ir.array), result])
      when IR::Flatten then Call.new(array_fn(ir.array.type, :flatten), [text('compiler'), value(ir.array), result])
      when IR::Slice
        Call.new(array_fn(ir.type, :slice), [text('compiler'), value(ir.array), value(ir.start), value(ir.length), result])
      end
    end

    def call_checked(call)
      @out.statement('err = ', call, ';')
      return_on_error(@out)
    end

    # The call of a stage (`IR::Stage`) in an arena of its own: its arguments
    # in the arena of the caller, the stage in a new one (whose arena is freed
    # if it fails), and its result copied into another (`CCopies`), which is
    # then the arena of the caller, with the arena of the stage and that of
    # the caller before it freed (naraku/internal/compiler_runtime.h).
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
          @out.line('return err;')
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

      copy = Call.new(CCopies.function(local.type), [text('compiler'), text(local.c_name), text("&#{local.c_name}")])
      @out.statement('err = ', copy, ';')
      @out.line('ink_compiler_end_stage(compiler);')
      return_on_error(@out)
    end

    # The call of a function that raises `Naraku::Error`, rescued: a switch
    # on its error, whose arm of the codes that it raises runs the handler
    # (with the local of the error, if the handler reads it), and then the
    # other errors returned.
    def rescue_statement(ir)
      result =
        case ir.target
        when nil then nil
        when :result then text('out_result')
        else
          local = ir.target.local
          @out.line("#{Types.c_value(local.type)} #{local.c_name};") unless @declared[local]
          @declared[local] = true
          text("&#{local.c_name}")
        end
      @out.statement('err = ', fallible_call(ir.call, result), ';')
      handler = lambda do
        if ir.exception && reads?(ir.handler, ir.exception)
          @declared[ir.exception] = true
          @out.line("#{Types.c_value(ir.exception.type)} #{ir.exception.c_name} = err;")
        end
        block(ir.handler, @placement.id_of(ir.handler))
      end
      err = IR::LocalRef.new(IR::Local.new(:err, Types::ERROR_CODE, 'err'), nil)
      codes = ir.codes.map { IR::ErrorCodeRef.new(it, nil) }
      switch(err, [[codes, handler, ir.handler]], nil, exhaustive: false, bodies: [ir.handler])
      # The value of the method is that of the call, with its error.
      return @out.line('return err;') if ir.target == :result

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
      @out.line('return err;')
    end

    def reads?(stmts, local)
      found = false
      IR.walk(stmts) { found = true if it.is_a?(IR::LocalRef) && it.local.equal?(local) }
      found
    end
  end
end
