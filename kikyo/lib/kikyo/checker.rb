# frozen_string_literal: true

require_relative 'builtins'
require_relative 'c_copies'
require_relative 'ir'
require_relative 'program'

require_relative 'checker/arena_boundaries'
require_relative 'checker/array_calls'
require_relative 'checker/assignments'
require_relative 'checker/branches'
require_relative 'checker/builtin_calls'
require_relative 'checker/c_api_checks'
require_relative 'checker/c_functions'
require_relative 'checker/call_graph'
require_relative 'checker/call_patterns'
require_relative 'checker/calls'
require_relative 'checker/default_arguments'
require_relative 'checker/dispatch'
require_relative 'checker/exception_classes'
require_relative 'checker/expressions'
require_relative 'checker/library_blocks'
require_relative 'checker/loops'
require_relative 'checker/multiple_assignments'
require_relative 'checker/narrowings'
require_relative 'checker/no_arena'
require_relative 'checker/operator_calls'
require_relative 'checker/operators'
require_relative 'checker/statements'
require_relative 'checker/written_structs'

module Kikyo
  # Checks the bodies of the methods against the subset and the types, and makes their `IR`.
  class Checker
    include CCode::TypeNames
    include ArenaBoundaries
    include ArrayCalls
    include Assignments
    include Branches
    include BuiltinCalls
    include CApiChecks
    include CFunctions
    include CallPatterns
    include Calls
    include DefaultArguments
    include Dispatch
    include ExceptionClasses
    include Expressions
    include LibraryBlocks
    include Loops
    include MultipleAssignments
    include Narrowings
    include NoArena
    include OperatorCalls
    include Operators
    include Statements
    include WrittenStructs

    def initialize(program)
      @program = program
      @project = program.project
    end

    def check_all
      @default_methods = {}
      @default_targets = {}
      @dispatchers = {}
      @super_methods = {}
      @pending_methods = @program.methods
      functions = []
      @pending_methods.each { functions.concat(check(it)) }
      functions.concat(@dispatchers.values)
      @project.arenas.each do |name, selector|
        function = functions.find { it.decl.to_s == name }
        raise ArgumentError, "unknown method #{name}" unless function

        method = function.decl
        unless method.instance? && method.params.empty? && method.return_type == Types::VOID && !method.no_arena && !method.arena_boundary
          raise ArgumentError, "a bound arena requires a zero-argument void instance method: #{name}"
        end

        IR.walk(function.body) do |ir|
          if ir.is_a?(IR::Call) || ir.is_a?(IR::CCall) || (ir.is_a?(IR::NewInstance) && ir.init) || ir.is_a?(IR::CArrayField)
            raise ArgumentError, "a bound arena requires a leaf method: #{name}"
          end
        end
        method.arena_selector = selector
        method.fallible = true
      end
      CallGraph.mark(functions, allow_recursion: @project.allow_recursion)
      no_arena_methods(functions)
      functions.each do |function|
        function.decl.pointer_params = function.params.map { pointer_param?(function, it) }
        blocks_cannot_fail(function)
        clauses_rescue_raised(function)
        c_errors_rescued(function)
      end
      check_arena_boundary_callers(functions)
      functions
    end

    # A method that ends with `rescue` of exception classes has a function of its statements before `rescue`, too.
    def check(method)
      target = @default_targets[method]
      return [default_function(method, target)] if target

      node = method.node.body
      @ns = method.namespace
      return rescued_classes(method, node) if node.is_a?(Prism::BeginNode) && !node.begin_keyword_loc && node.ensure_clause && !node.rescue_clause
      return rescued_classes(method, node) if rescued?(node) && !rescues_c_error?(node.rescue_clause)

      [function_of(method, node)]
    end

    private

    def function_of(method, node)
      start(method)
      params = method.params.map { |name, type| declare(name, type) }
      @params = params
      body = rescued?(node) ? rescued_body(node, method.return_type) : method_body(node, method.return_type)
      body = arena_boundary_statements(body, params)
      written_structs(body)
      IR::Function.new(decl: method, params:, body:, locals: @locals)
    end

    def start(method)
      @method = method
      @file = method.file
      @ns = method.namespace
      @scopes = [{}]
      @locals = []
      @written_structs = []
      @loops = 0
      @loop_floor = 0
      @narrowings = []
      @local_names = local_names(method.node)
      @it_name = @local_names.include?(:item) ? 'item_' : 'item'
    end

    def error(node, message) = Error.at(@file.path, node, message)

    def pointer_param?(function, local)
      return false unless local.type.is_a?(Types::Record)
      return false if local.type.extern && @program.changed_records[local.type.c]

      assigned = false
      IR.walk(function.body) { assigned = true if it.is_a?(IR::LocalTarget) && it.local.equal?(local) }
      !assigned
    end

    # Rescues.

    def rescue_handler(clause, return_type)
      handler = method_body(clause.statements, return_type)
      handler += [IR::Return.new(nil, clause)] if return_type == Types::VOID && !IR.ends_method?(handler)
      handler
    end

    # A method body that ends with `rescue` is a `begin` without the keyword.
    def rescued?(node) = node.is_a?(Prism::BeginNode) && node.begin_keyword_loc.nil? && !node.rescue_clause.nil?

    def rescues_c_error?(clause) = clause.exceptions.any? { c_error_class?(it) }

    # A block that is a C function of its own returns its value to the runtime, which has no error to return.
    def blocks_cannot_fail(function)
      IR.walk(function.body) do |ir|
        next unless ir.is_a?(IR::Block)

        IR.walk(ir.body) do |inner|
          fails =
            case inner
            when IR::Call then inner.callee.fallible || inner.callee.throws
            when IR::CCall then inner.fallible?
            when IR::NewArray, IR::FilledArray, IR::DupArray, IR::Concat, IR::SortedCopy, IR::ArrayLiteral, IR::NewMap,
                 IR::ArrayCache, IR::MapCache, IR::CArrayField, IR::MapArray, IR::BlockArray, IR::Freeze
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
      local = IR::Local.new(name, type, @project.local_name(name))
      scope[name] = local
      @locals << local
      local
    end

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

    # What a guard tells is known in the statements after it.
    def statement_list(stmts, &check)
      return [] if stmts.empty?

      first, *rest = stmts
      checked = check.call(first, rest.empty?)
      guard = checked.size == 1 && checked[0].is_a?(IR::If) && checked[0].else_body.empty? &&
              !checked[0].then_body.empty? && IR::JUMPS.include?(checked[0].then_body.last.class)
      return checked if guard && Evaluator::Conditions.known(checked[0].cond) == true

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

    def returning(node, type)
      case node
      when Prism::ReturnNode then statement(node)
      when Prism::LocalVariableWriteNode, Prism::InstanceVariableWriteNode
        writes = variable_writes(node)
        writes << IR::Return.new(coerce(assigned_value(writes.last), type, node), node)
      when Prism::CallOperatorWriteNode
        writes = attribute_operator_write(node)
        target = writes.last.target
        stored = IR::InstanceField.new(target.instance, target.field, node)
        writes << IR::Return.new(coerce(stored, type, node), node)
      when Prism::IfNode
        return [IR::Return.new(value(node, type), node)] if ternary?(node)

        cond = condition(node.predicate)
        else_body = node.subsequent ? narrowed(false_facts_of(cond)) { returning_else(node.subsequent, type) } : missing_value(node, type)
        [IR::If.new(cond, narrowed(facts_of(cond)) { returning_body(node.statements, type, node) }, else_body, node)]
      when Prism::CaseNode
        subject, arms = case_arms(node) { returning_body(it, type, node) }
        else_body =
          if node.else_clause then returning_body(node.else_clause.statements, type, node)
          elsif exhaustive?(subject, arms) then []
          else missing_value(node, type)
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

    # A missing `else` of a method of `T?` gives `nil`, as in Ruby.
    def missing_value(node, type)
      raise error(node, "a branch without else has no value (nil is not of #{type})") unless type.is_a?(Types::Optional)

      [IR::Return.new(IR::NilLit.new(type, node), node)]
    end
  end
end
