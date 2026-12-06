# frozen_string_literal: true

require_relative 'c_copies'
require_relative 'error'
require_relative 'ir'
require_relative 'types'

module Kikyo
  # The stages of the compilation, the methods of `#: %a{stage} (PARAMS) ->
  # TYPE`, for `Checker`. In C, a stage runs in an arena of its own, and its
  # result is copied into a new arena (by the functions of `CCopies`), which
  # is then the arena of its caller: the arena of the stage, and the arena of
  # the caller before it, with the inputs of the stage, are freed after it
  # (naraku/internal/compiler_runtime.h). In Ruby, whose objects the GC frees,
  # a stage is a call as another, and its copy the same object.
  #
  # So the caller of a stage
  #
  # - calls it as a statement of its body (not in a branch, a loop or an
  #   expression): `x = stage(...)` (`x` a local), or `stage(...)` of a stage
  #   of no value;
  # - reads after it no variable that it had before it of a type that has
  #   objects of the arena (`Types.arena?`), but the local of the result: the
  #   variables that it gives to the stage, and its other parameters and
  #   locals, are of the arena that the stage frees;
  # - is a method of a module or a singleton method, not an instance method
  #   (whose instance is in that arena);
  # - is not called by the translated methods (a method that calls a stage
  #   frees the arena of its caller as the stage does): the C calls it, as
  #   `ink_program_of` calls `Pipeline.compile`.
  #
  # And the result of a stage has no type that has itself in it (through the
  # instance variables of a class), whose copy would be a recursion.
  module Stages
    private

    # The statements `body` of a function whose parameters are `params`, with
    # the calls of the stages made `IR::Stage`, checked.
    def stage_statements(body, params)
      staged = {}.compare_by_identity
      body = body.map do |stmt|
        stage = stage_of(stmt)
        staged[stage.call] = true if stage
        stage || stmt
      end
      IR.walk(body) do |ir|
        next unless ir.is_a?(IR::Call) && ir.callee.stage && !staged.key?(ir)

        raise error(ir.node, "#{ir.callee.name} is a stage: it is called as a statement of the body of its caller " \
                             "(x = #{ir.callee.name}(...), or #{ir.callee.name}(...) of no value)")
      end
      return body if staged.empty?

      if @method.instance?
        raise error(staged.first[0].node, "#{@method.name} calls a stage: it is a method of a module or a singleton " \
                                          'method (the stage frees the arena of the instance)')
      end
      body.each_with_index { |stmt, i| read_after_stage(body, params, i) if stmt.is_a?(IR::Stage) }
      body
    end

    # The statement `stmt` as an `IR::Stage` if it is a call of a stage: `x =
    # stage(...)` or `stage(...)`; or nil.
    def stage_of(stmt)
      case stmt
      when IR::Assign
        call = stmt.value
        return nil unless call.is_a?(IR::Call) && call.callee.stage && stmt.target.is_a?(IR::LocalTarget)

        IR::Stage.new(stmt.target, call, stmt.node)
      when IR::Perform
        call = stmt.call
        return nil unless call.is_a?(IR::Call) && call.callee.stage
        raise error(stmt.node, "the value of the stage #{call.callee.name} is assigned to a local") unless call.type == Types::VOID

        IR::Stage.new(nil, call, stmt.node)
      end
    end

    # Checks that the statements after the stage `body[index]` read no
    # variable of the arena that it frees: one of a type that has objects of
    # the arena (but its result), that the function had before it.
    def read_after_stage(body, params, index)
      stage = body[index]
      before = [*params, *locals_in(body[0...index]), *locals_in(stage.call)]
      result = stage.target&.local
      IR.walk(body[(index + 1)..]) do |ir|
        next unless ir.is_a?(IR::LocalRef)

        local = ir.local
        next if local.equal?(result) || !Types.arena?(local.type) || before.none? { it.equal?(local) }

        raise error(ir.node, "#{local.name} is read after the stage #{stage.call.callee.name}, which frees the arena of " \
                             'the variables of its caller before it (those that it is given among them)')
      end
    end

    # The locals that the statements or the expressions `node` read or write.
    def locals_in(node)
      found = []
      IR.walk(node) { found << it.local if it.is_a?(IR::LocalRef) || it.is_a?(IR::LocalTarget) }
      found
    end

    # Checks, after the methods are marked (`CallGraph.mark`), that the
    # translated methods call no method that calls a stage, and that the
    # results of the stages are copied without a recursion.
    def stages_called_from_c(functions)
      callers = functions.select { |function| function.body.any?(IR::Stage) }.map(&:decl)
      functions.each do |function|
        IR.walk(function.body) do |ir|
          callee =
            case ir
            when IR::Call then ir.callee
            when IR::NewInstance then ir.init
            end
          next unless callee && callers.any? { it.equal?(callee) }

          raise Error.at(function.decl.file.path, ir.node, "#{callee} calls a stage, which frees the arena of its caller: " \
                                                           'the C calls it, not a translated method')
        end
        copied_without_recursion(function.decl) if function.decl.stage
      end
    end

    def copied_without_recursion(method)
      CCopies.order([method.return_type])
    rescue CCopies::Recursive => e
      raise Error.at(method.file.path, method.node, "the result of the stage #{method.name} has #{e.type}, which has " \
                                                    'itself in it (its copy would be a recursion)')
    end
  end
end
