# frozen_string_literal: true

require_relative 'c_code'
require_relative 'call_graph'
require_relative 'declarations'
require_relative 'expressions'
require_relative 'narrowings'
require_relative 'ir'
require_relative 'library_blocks'

module Kikyo
  # Checks the bodies of the methods of a `Program` against the subset and
  # the types, and makes their typed representation (`IR`). A construction
  # out of the subset is an `Error` at its line.
  class Checker
    include Expressions
    include Narrowings
    include LibraryBlocks

    # The statements that leave the statements after them.
    JUMPS = [IR::Break, IR::Next, IR::Return, IR::RaisePattern, IR::RaiseInternal].freeze

    def initialize(program)
      @program = program
    end

    # The functions of the methods of the program, after the methods are
    # marked (`CallGraph.mark`).
    def check_all
      functions = @program.methods.map { check(it) }
      CallGraph.mark(functions)
      functions.each { blocks_cannot_fail(it) }
      functions
    end

    def check(method)
      @method = method
      @file = method.file
      @ns = method.namespace
      @scopes = [{}]
      @locals = []
      @loops = 0
      @narrowings = []
      @local_names = local_names(method.node)
      @it_name = @local_names.include?(:item) ? 'item_' : 'item'
      params = method.params.map { |name, type| declare(name, type) }
      node = method.node.body
      body = rescued?(node) ? rescued_body(node, method.return_type) : method_body(node, method.return_type)
      raising_calls_rescued(body)
      IR::Function.new(decl: method, params:, body:, locals: @locals)
    end

    private

    def error(node, message) = Error.at(@file.path, node, message)

    # Rescues.

    # Whether the body of a method ends with `rescue` (a `begin` without the
    # keyword).
    def rescued?(node) = node.is_a?(Prism::BeginNode) && node.begin_keyword_loc.nil? && !node.rescue_clause.nil?

    # The body of a method that ends with `rescue Naraku::Error` (or `=> e`):
    # its statement that calls a function of the prelude that raises it
    # (`raises`) made a `Rescue`, whose handler is the statements of the
    # rescue, which end the method.
    def rescued_body(node, return_type)
      clause = node.rescue_clause
      unless node.else_clause.nil? && node.ensure_clause.nil? && clause.subsequent.nil? && clause.exceptions.size == 1 &&
             constant_name(clause.exceptions[0]) == %w[Naraku Error] &&
             (clause.reference.nil? || clause.reference.is_a?(Prism::LocalVariableTargetNode))
        raise error(clause, 'a rescue of the subset ends a method: rescue Naraku::Error, or rescue Naraku::Error => e')
      end

      body = method_body(node.statements, return_type)
      exception = clause.reference && declare(clause.reference.name, Types::EXCEPTION)
      handler = method_body(clause.statements, return_type)
      handler += [IR::Return.new(nil, clause)] if return_type == Types::VOID && !ends_method?(handler)
      index = body.index { raising_call(it) }
      raise error(clause, "#{@method.name} rescues Naraku::Error, but calls no function that raises it") unless index

      stmt = body[index]
      target =
        case stmt
        when IR::Assign then stmt.target
        when IR::Return then :result
        end
      call = raising_call(stmt)
      body[index] = IR::Rescue.new(target, call, call.callee.raises, exception, handler, stmt.node)
      body
    end

    def ends_method?(stmts) = [IR::Return, IR::RaisePattern, IR::RaiseInternal].any? { stmts.last.is_a?(it) }

    # The call of the statement `stmt` if it is a call of a function that
    # raises `Naraku::Error`: `x = call` (or `x, y = call` of a tuple), or the
    # value of the method.
    def raising_call(stmt)
      call =
        case stmt
        when IR::Assign then stmt.value if stmt.target.is_a?(IR::LocalTarget)
        when IR::Return then stmt.value
        end
      call if call.is_a?(IR::Call) && !call.callee.raises.empty?
    end

    # A function that raises `Naraku::Error` is called only where a `Rescue`
    # rescues it: in C, the error that it returns would otherwise pass up as
    # it is, where the Ruby raises `Naraku::Error`.
    def raising_calls_rescued(body)
      rescued = nil
      IR.walk(body) do |ir|
        rescued = ir.call if ir.is_a?(IR::Rescue)
        next unless ir.is_a?(IR::Call) && !ir.callee.raises.empty? && !ir.equal?(rescued)

        raise error(ir.node, "#{ir.callee} raises Naraku::Error: it is called once in a method that ends with " \
                             'rescue Naraku::Error, as a statement of its body (x = call, or its value)')
      end
    end

    # A block that is a C function of its own (`IR::Block`) returns its value
    # to the runtime, which has no error to return: it cannot fail (by the
    # marks of `CallGraph`).
    def blocks_cannot_fail(function)
      IR.walk(function.body) do |ir|
        next unless ir.is_a?(IR::Block)

        IR.walk(ir.body) do |inner|
          fails =
            case inner
            when IR::Call then inner.callee.fallible
            when IR::NewArray, IR::FilledArray, IR::DupArray, IR::Concat, IR::SortedCopy, IR::ArrayLiteral, IR::NewMap,
                 IR::MapCache
              true
            else false
            end
          next unless fails

          raise Error.at(function.decl.file.path, inner.node, 'a block of sort_by or bsearch_index cannot fail ' \
                                                              '(it allocates, raises, or calls a method that may)')
        end
      end
    end

    # Local variables.

    def declare(name, type, scope = @scopes.last)
      local = IR::Local.new(name, type, CCode.local_name(name))
      scope[name] = local
      @locals << local
      local
    end

    # The names of the locals of the method and of its blocks.
    def local_names(node)
      names = node.respond_to?(:locals) ? node.locals : []
      node.compact_child_nodes.reduce(names) { |all, child| all | local_names(child) }
    end

    def lookup_local(name, depth, node)
      scope = @scopes[-1 - depth] or raise error(node, "unknown variable #{name}")
      scope[name] or raise error(node, "the variable #{name} is read before it is written")
    end

    # Bodies.

    def method_body(node, return_type)
      stmts = statements_of(node)
      return statement_list(stmts) { |stmt, _| statement(stmt) } if return_type == Types::VOID

      raise error(@method.node, "#{@method.name} ends without its value") if stmts.empty?

      statement_list(stmts) { |stmt, last| last ? returning(stmt, return_type) : statement(stmt) }
    end

    # The statements `stmts`, each checked by the block (with whether it is
    # the last one), where what a guard (`break unless x.is_a?(C)`, `return
    # if x.nil?`) tells is known in the statements after it.
    def statement_list(stmts, &check)
      return [] if stmts.empty?

      first, *rest = stmts
      checked = check.call(first, rest.empty?)
      guard = checked.size == 1 && checked[0].is_a?(IR::If) && checked[0].else_body.empty? &&
              !checked[0].then_body.empty? && JUMPS.any? { checked[0].then_body.last.is_a?(it) }
      facts = guard ? false_facts_of(checked[0].cond) : []
      checked + narrowed(facts) { statement_list(rest, &check) }
    end

    def statements_of(node)
      case node
      when nil then []
      when Prism::StatementsNode then node.body
      when Prism::BeginNode
        raise error(node, 'rescue and ensure are out of the subset') if node.rescue_clause || node.ensure_clause

        statements_of(node.statements)
      else [node]
      end
    end

    def body(node) = statement_list(statements_of(node)) { |stmt, _| statement(stmt) }

    # The statements that return the value of the last statement `node` of a
    # method.
    def returning(node, type)
      case node
      when Prism::ReturnNode then statement(node)
      when Prism::IfNode
        return [IR::Return.new(value(node, type), node)] if ternary?(node)

        cond = condition(node.predicate)
        else_body = node.subsequent ? narrowed(false_facts_of(cond)) { returning_else(node.subsequent, type) } : missing_value(node)
        [IR::If.new(cond, narrowed(facts_of(cond)) { returning_body(node.statements, type, node) }, else_body, node)]
      when Prism::CaseNode
        subject, arms = case_arms(node) { returning_body(it, type, node) }
        else_body =
          if node.else_clause then returning_body(node.else_clause.statements, type, node)
          elsif exhaustive?(subject, arms) then []
          else missing_value(node)
          end
        [IR::Case.new(subject, arms, else_body, node)]
      else
        call = node.is_a?(Prism::CallNode) && node.name == :raise && node.receiver.nil?
        call ? statement(node) : [IR::Return.new(value(node, type), node)]
      end
    end

    def returning_else(node, type)
      case node
      when Prism::ElseNode then returning_body(node.statements, type, node)
      else returning(node, type)
      end
    end

    def returning_body(node, type, owner)
      stmts = statements_of(node)
      raise error(owner, 'a branch without the value of the method') if stmts.empty?

      statement_list(stmts) { |stmt, last| last ? returning(stmt, type) : statement(stmt) }
    end

    def missing_value(node) = raise(error(node, 'a branch without else has no value (nil is out of the subset)'))

    # Statements.

    def statement(node)
      case node
      when Prism::LocalVariableWriteNode then local_writes(node)
      when Prism::LocalVariableOperatorWriteNode
        local = lookup_local(node.name, node.depth, node)
        rhs = operator_value(IR::LocalRef.new(local, node), node)
        assigned(local, node)
        [IR::Assign.new(IR::LocalTarget.new(local, node), rhs, node)]
      when Prism::InstanceVariableWriteNode
        field = field_of(node.name, node)
        [IR::Assign.new(IR::FieldTarget.new(field, node), value(node.value, field.type), node)]
      when Prism::InstanceVariableOperatorWriteNode
        field = field_of(node.name, node)
        [IR::Assign.new(IR::FieldTarget.new(field, node), operator_value(IR::FieldRef.new(field, node), node), node)]
      when Prism::IndexOperatorWriteNode
        target = index_target(node.receiver, node.arguments&.arguments || [], node)
        [IR::Assign.new(target, operator_value(element_of_target(target, node), node), node)]
      when Prism::IndexOrWriteNode then [map_cache(node)]
      when Prism::MultiWriteNode then node.value.is_a?(Prism::ArrayNode) ? [multi_write(node)] : tuple_write(node)
      when Prism::IfNode then [if_statement(node)]
      when Prism::UnlessNode
        raise error(node, 'unless with else is out of the subset') if node.else_clause

        cond = condition(node.predicate)
        [IR::If.new(IR::Not.new(cond, node), narrowed(false_facts_of(cond)) { body(node.statements) }, [], node)]
      when Prism::CaseNode then [case_statement(node)]
      when Prism::WhileNode, Prism::UntilNode then [while_statement(node)]
      when Prism::BreakNode, Prism::NextNode
        raise error(node, "#{node.type == :break_node ? 'break' : 'next'} out of a loop") if @loops.zero?
        raise error(node, 'break and next take no value') if node.arguments

        [node.is_a?(Prism::BreakNode) ? IR::Break.new(node) : IR::Next.new(node)]
      when Prism::ReturnNode then [return_statement(node)]
      when Prism::CallNode then call_statement(node)
      when Prism::ParenthesesNode then body(node.body)
      else raise error(node, "a statement out of the subset: #{node.type}")
      end
    end

    # `x = v`, or `x = y = v`: `y = v` and then `x = y` (where an annotation
    # at the end of the line gives the type of each new local).
    def local_writes(node)
      return [local_write(node)] unless node.value.is_a?(Prism::LocalVariableWriteNode)

      inner = local_writes(node.value)
      [*inner, local_write(node, IR::LocalRef.new(inner.last.target.local, node.value))]
    end

    # `x = v`, or `x = ` the value `assigned` (of the node of `v`).
    def local_write(node, assigned = nil)
      annotated = @file.trailing_type(node)
      existing = (@scopes[-1 - node.depth] || {})[node.name]
      if existing
        raise error(node, "the type of #{node.name} is given where it is first written") if annotated

        rhs = assigned ? coerce(assigned, existing.type, node.value) : value(node.value, existing.type)
        assigned(existing, node)
        return IR::Assign.new(IR::LocalTarget.new(existing, node), rhs, node)
      end

      if annotated
        type = @program.resolve_type(annotated, @ns, @file, node.location.start_line)
        rhs = assigned ? coerce(assigned, type, node.value) : value(node.value, type)
      else
        rhs = assigned || expression(node.value)
        type = rhs.type
        raise error(node, "the type of #{node.name} is not known: #: TYPE") if type.is_a?(Types::Literal) || type == Types::VOID
      end
      local = declare(node.name, type, @scopes[-1 - node.depth])
      IR::Assign.new(IR::LocalTarget.new(local, node), rhs, node)
    end

    # The value of `x op= value`.
    def operator_value(current, node)
      op = node.binary_operator
      raise error(node, "the operator #{op}= is out of the subset") unless ARITH_OPS.include?(op)

      coerce(arith(op, current, expression(node.value, current.type), node), current.type, node)
    end

    def element_of_target(target, node)
      case target
      when IR::ElementTarget then IR::Element.new(target.array, target.index, :index, node)
      when IR::MemberTarget then IR::Member.new(target.base, target.field, node)
      end
    end

    def field_of(name, node)
      raise error(node, "an instance variable is of an instance method: #{name}") unless @method.instance?

      @ns.fields[name.to_s.delete_prefix('@').to_sym] or raise error(node, "#{name} is not declared: # @rbs #{name}: TYPE")
    end

    def multi_write(node)
      raise error(node, 'a multiple assignment of the subset has no splat') if node.rest || !node.rights.empty?

      values = node.value
      unless values.is_a?(Prism::ArrayNode) && values.elements.size == node.lefts.size
        raise error(node, 'a multiple assignment of the subset assigns as many values as its targets')
      end

      targets = node.lefts.map do |left|
        case left
        when Prism::IndexTargetNode then index_target(left.receiver, left.arguments&.arguments || [], left)
        when Prism::LocalVariableTargetNode then IR::LocalTarget.new(lookup_local(left.name, left.depth, left), left)
        else raise error(left, "a target of a multiple assignment out of the subset: #{left.type}")
        end
      end
      checked = values.elements.zip(targets).map { |v, t| value(v, t.type) }
      targets.each { assigned(it.local, node) if it.is_a?(IR::LocalTarget) }
      IR::MultiAssign.new(targets, checked, node)
    end

    # `a, b = tuple`: the tuple in a hidden local, and each of its fields
    # assigned to a local, new or of the type of the field (a local whose name
    # begins with `_` takes none).
    def tuple_write(node)
      raise error(node, 'a multiple assignment of the subset has no splat') if node.rest || !node.rights.empty?

      value = expression(node.value)
      type = value.type
      unless type.is_a?(Types::Tuple) && type.fields.size == node.lefts.size
        raise error(node, 'a multiple assignment of the subset assigns an array literal of as many values as its ' \
                          "targets, or a tuple of as many fields (not #{type})")
      end

      tuple = declare_hidden(type)
      stmts = [IR::Assign.new(IR::LocalTarget.new(tuple, node), value, node)]
      node.lefts.zip(type.fields) do |left, field|
        raise error(left, "a target of a multiple assignment of a tuple is a local, not #{left.type}") unless left.is_a?(Prism::LocalVariableTargetNode)
        next if left.name.start_with?('_')

        stmts << IR::Assign.new(*field_to_local(IR::Member.new(IR::LocalRef.new(tuple, left), field, left), left), left)
      end
      stmts
    end

    # The target and the value of the assignment of a field of a tuple to the
    # local `left`.
    def field_to_local(member, left)
      scope = @scopes[-1 - left.depth]
      if (local = scope[left.name])
        converted = coerce(member, local.type, left)
        raise error(left, "#{left.name} is not of #{member.type} (a field of a tuple)") if converted.is_a?(IR::Convert) && converted.check

        assigned(local, left)
      else
        converted = member
        local = declare(left.name, member.type, scope)
      end
      [IR::LocalTarget.new(local, left), converted]
    end

    # A local of a value that the Ruby does not name, named after its type, as
    # no local of the method is.
    def declare_hidden(type)
      base = type.name.to_s.split('::').last
      name = base
      count = 1
      name = "#{base}_#{count += 1}" while hidden_name_taken?(name)
      local = IR::Local.new(name.to_sym, type, CCode.local_name(name))
      @locals << local
      local
    end

    def hidden_name_taken?(name) = @local_names.include?(name.to_sym) || @locals.any? { it.c_name == name }

    # The target of `receiver[index] = ...`: an element of an array, or a
    # field of a tuple in place (in an array or an instance variable).
    def index_target(receiver_node, args, node)
      raise error(node, 'an index of the subset is one value') unless args.size == 1

      receiver = expression(receiver_node)
      case receiver.type
      when Types::Array then IR::ElementTarget.new(receiver, value(args[0], Types::USIZE), node)
      when Types::Tuple then IR::MemberTarget.new(place(receiver, node), tuple_field(receiver.type, args[0]), node)
      else raise error(node, "an assignment by index to #{receiver.type}")
      end
    end

    # A tuple or a Struct is a value in C: a field of one is written only in
    # its place (an element of an array, or an instance variable), not in a
    # copy of it in a local variable.
    def place(base, node)
      case base
      when IR::Element, IR::FieldRef then base
      when IR::Member then place(base.base, node) && base
      else raise error(node, 'a field is written in an element of an array or an instance variable, not in a copy')
      end
    end

    def tuple_field(type, index_node)
      unless index_node.is_a?(Prism::IntegerNode) && index_node.value.between?(0, type.fields.size - 1)
        raise error(index_node, "an index of the tuple #{type} is a literal from 0 to #{type.fields.size - 1}")
      end

      type.fields[index_node.value]
    end

    def if_statement(node)
      cond = condition(node.predicate)
      then_body = narrowed(facts_of(cond)) { body(node.statements) }
      else_body =
        narrowed(false_facts_of(cond)) do
          case node.subsequent
          when nil then []
          when Prism::ElseNode then body(node.subsequent.statements)
          else [if_statement(node.subsequent)]
          end
        end
      IR::If.new(cond, then_body, else_body, node)
    end

    def ternary?(node) = node.is_a?(Prism::IfNode) && node.if_keyword_loc.nil?

    def case_statement(node)
      subject, arms = case_arms(node) { body(it) }
      else_body = node.else_clause ? body(node.else_clause.statements) : []
      IR::Case.new(subject, arms, else_body, node)
    end

    # The subject and the arms `[values, yield(statements)]` of a case.
    def case_arms(node)
      raise error(node, 'a case of the subset has a subject') unless node.predicate

      subject = expression(node.predicate)
      return class_arms(node, subject) { yield it } if union_of(subject.type)
      unless subject.type.is_a?(Types::Enum) || subject.type.is_a?(Types::Int)
        raise error(node, "a case of the subset is of an enum, an integer or a union: #{subject.type}")
      end

      seen = []
      arms = node.conditions.map do |when_node|
        raise error(when_node, 'a case of the subset has when') unless when_node.is_a?(Prism::WhenNode)

        values = when_node.conditions.map { value(it, subject.type) }
        values.each do |v|
          key = v.respond_to?(:symbol) ? v.symbol : v.value
          raise error(when_node, "#{key} is in two arms") if seen.include?(key)

          seen << key
        end
        [values, yield(when_node.statements)]
      end
      [subject, arms]
    end

    # Whether the arms of a case have all the values of its subject.
    def exhaustive?(subject, arms) = IR.exhaustive?(subject, arms)

    def while_statement(node)
      raise error(node, 'begin ... end while is out of the subset') if node.begin_modifier?

      cond = condition(node.predicate)
      cond = IR::Not.new(cond, node) if node.is_a?(Prism::UntilNode)
      IR::While.new(cond, in_loop { narrowed(facts_of(cond)) { body(node.statements) } }, node)
    end

    def in_loop
      @loops += 1
      yield
    ensure
      @loops -= 1
    end

    def return_statement(node)
      args = node.arguments&.arguments || []
      if @method.return_type == Types::VOID
        raise error(node, "#{@method.name} returns no value") unless args.empty?

        return IR::Return.new(nil, node)
      end
      raise error(node, "#{@method.name} returns a value") unless args.size == 1

      IR::Return.new(value(args[0], @method.return_type), node)
    end

    def call_statement(node)
      return [raise_statement(node)] if node.name == :raise && node.receiver.nil?
      return [sort_in_place(node)] if node.name == :sort_by! && node.receiver
      return [loop_statement(node)] if node.block

      if node.name == :[]= && node.receiver
        args = node.arguments.arguments
        raise error(node, 'an index of the subset is one value') unless args.size == 2

        map = expression(node.receiver)
        return [IR::MapPut.new(map, value(args[0], map.type.key), value(args[1], map.type.value), node)] if map.type.is_a?(Types::Map)

        target = index_target(node.receiver, args[0...1], node)
        return [IR::Assign.new(target, value(args[1], target.type), node)]
      end
      set_op = operation_of_set(node)
      return [set_op] if set_op

      if node.attribute_write? && node.receiver
        base = expression(node.receiver)
        raise error(node, "an attribute is written to a Struct, not #{base.type}") unless base.type.is_a?(Types::Record)
        raise error(node, "#{base.type} is a Data, whose fields are not written") if base.type.immutable?

        field = node.name.to_s.delete_suffix('=').to_sym
        raise error(node, "#{base.type} has no member #{field}") unless base.type.fields.include?(field)

        target = IR::MemberTarget.new(place(base, node), field, node)
        return [IR::Assign.new(target, value(node.arguments.arguments[0], target.type), node)]
      end
      if %i[<< push].include?(node.name) && node.receiver
        array = expression(node.receiver)
        if array.type.is_a?(Types::Array)
          args = node.arguments&.arguments || []
          raise error(node, "#{node.name} of the subset adds one value") unless args.size == 1

          return [IR::Push.new(array, value(args[0], array.type.elem), node)]
        end
      end

      call = expression(node)
      return [IR::Drop.new(call.array, node)] if call.is_a?(IR::Pop)
      raise error(node, 'a value whose value is not used') unless call.is_a?(IR::Call)

      [IR::Perform.new(call, node)]
    end

    # `set << item`, `set.add(item)`, `set.merge(array)`, or nil if the node
    # is not one.
    def operation_of_set(node)
      return nil unless %i[<< add merge].include?(node.name) && node.receiver && !node.block

      set = expression(node.receiver)
      return nil unless set.type.is_a?(Types::Set)

      args = node.arguments&.arguments || []
      raise error(node, "#{node.name} of a set takes one value") unless args.size == 1
      return IR::SetMerge.new(set, value(args[0], Types::Array.new(set.type.elem)), node) if node.name == :merge

      IR::SetAdd.new(set, value(args[0], set.type.elem), node)
    end

    # `array.sort_by! { |x| key }`.
    def sort_in_place(node)
      raise error(node, 'sort_by! takes no arguments') if node.arguments
      raise error(node, '&. is out of the subset') if node.safe_navigation?

      array = expression(node.receiver)
      raise error(node, "sort_by! of #{array.type}") unless array.type.is_a?(Types::Array)

      IR::SortInPlace.new(array, sort_block(node, array.type.elem), node)
    end

    def raise_statement(node)
      args = node.arguments&.arguments || []
      error_node = args[0]
      if error_node.is_a?(Prism::CallNode) && error_node.name == :new && constant_name(error_node.receiver) == %w[PatternError]
        values = error_node.arguments&.arguments || []
        raise error(node, 'PatternError.new takes the code, the offset and the length') unless values.size == 3

        return IR::RaisePattern.new(value(values[0], Types::ERROR_CODE), value(values[1], Types::USIZE),
                                    value(values[2], Types::USIZE), node)
      end
      IR::RaiseInternal.new(node)
    end

    # The calls with a block: the loops.
    def loop_statement(node)
      block = node.block
      raise error(node, 'a block of the subset is a literal block') unless block.is_a?(Prism::BlockNode)

      case node.name
      when :loop
        raise error(node, 'loop takes no arguments') if node.receiver || node.arguments

        IR::Loop.new(in_block(block) { |_| body(block.body) }, node)
      when :each, :each_with_index then each_loop(node, block)
      when :times
        count = value(node.receiver, Types::USIZE)
        in_block(block) do |params|
          raise error(node, 'times gives one index') if params.size > 1

          index = params[0]&.then { declare_param(it, Types::USIZE) }
          IR::Times.new(count, index, body(block.body), node)
        end
      else raise error(node, "a call with a block out of the subset: #{node.name} (the blocks are of each, each_with_index, times and loop)")
      end
    end

    def each_loop(node, block)
      array = expression(node.receiver)
      raise error(node, "each of #{array.type}") unless array.type.is_a?(Types::Array)

      in_block(block) do |params|
        index_param = node.name == :each_with_index ? params.pop : nil
        locals = element_locals(node, params, array.type.elem)
        index = index_param && declare_param(index_param, Types::USIZE)
        IR::Each.new(array, locals, index, body(block.body), node)
      end
    end

    # Runs the block in the scope of a Ruby block, with the names of its
    # parameters (a name, `nil` for `_`, an Array for a destructured one).
    def in_block(block)
      @scopes.push({})
      @loops += 1
      yield block_params(block)
    ensure
      @loops -= 1
      @scopes.pop
    end

    def block_params(block)
      case (params = block.parameters)
      when nil then []
      when Prism::ItParametersNode then [:it]
      when Prism::NumberedParametersNode then raise error(block, 'the numbered parameters are out of the subset (use it)')
      when Prism::BlockParametersNode
        list = params.parameters
        return [] unless list

        list.requireds.map do |param|
          case param
          when Prism::RequiredParameterNode then param.name.start_with?('_') ? nil : param.name
          when Prism::MultiTargetNode
            param.lefts.map { it.is_a?(Prism::RequiredParameterNode) && !it.name.start_with?('_') ? it.name : nil }
          else raise error(block, "a parameter of a block out of the subset: #{param.type}")
          end
        end
      end
    end

    def declare_param(name, type)
      return nil if name.nil?

      declare(name, type).tap { it.c_name = @it_name if name == :it }
    end
  end
end
