# frozen_string_literal: true

require_relative 'declarations'
require_relative 'ir'
require_relative 'types'

module Kikyo
  # The exception classes of the translated files for `Checker` (see
  # "Exception classes" of tools/lib/kikyo/README.md): `raise Unsupported`, and a
  # method that ends with `rescue Unsupported`.
  module ExceptionClasses
    private

    # `raise Unsupported` (or with a message) of an exception class, or nil
    # if `raise` names none.
    def raise_exception_class(node, args)
      error_node = args[0]
      if error_node.is_a?(Prism::CallNode) && error_node.name == :new && exception_class(error_node.receiver)
        raise error(node, "an exception class is raised as raise #{error_node.receiver.slice} (or with a message), not by new")
      end

      exception = error_node && exception_class(error_node)
      return nil unless exception

      unless args.size == 1 || (args.size == 2 && args[1].is_a?(Prism::StringNode))
        raise error(node, "raise #{exception.names.last} takes a string literal as its message, or none " \
                          '(Ruby only: the C returns its error code)')
      end
      IR::RaiseException.new(exception, node)
    end

    # The exception class of the translated files that a constant names, or
    # nil.
    def exception_class(node)
      return nil unless node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode)

      ns = @program.lookup_namespace(constant_name(node), @ns)
      ns if ns&.exception?
    end

    # A method that ends with `rescue` of exception classes (`rescue
    # Unsupported`, without `=> e`; one or more, without `else` and
    # `ensure`): the function of its statements before `rescue`, which raise
    # them (a private function of its own, `NAME_body`, of the parameters of
    # the method), and that of the method, which calls it and runs the
    # statements of the clause of the class of its error (which end the
    # method, and cannot read the locals of the statements before `rescue`).
    def rescued_classes(method, node)
      start(method)
      raise error(node.else_clause, 'a rescue of the subset has no else') if node.else_clause
      raise error(node.ensure_clause, 'ensure is out of the subset') if node.ensure_clause

      rescue_clauses = []
      clause = node.rescue_clause
      while clause
        rescue_clauses << [clause, rescued_namespaces(clause)]
        clause = clause.subsequent
      end
      body_decl = body_method(method)
      body_function = function_of(body_decl, node.statements)
      start(method)
      params = method.params.map { |name, type| declare(name, type) }
      args = params.map { IR::LocalRef.new(it, method.node) }
      call = IR::Call.new(body_decl, nil, args, method.node)
      caught = []
      clauses = rescue_clauses.map { |c, namespaces| rescue_clause(c, namespaces, method.return_type, caught) }
      target = method.return_type == Types::VOID ? nil : :result
      function = IR::Function.new(decl: method, params:, body: [IR::RescueClasses.new(target, call, clauses, method.node)],
                                  locals: @locals)
      [body_function, function]
    end

    # The private method of the statements of `method` before `rescue`, of
    # its parameters and its type (and its node, for its lines).
    def body_method(method)
      name = :"#{method.name.to_s.delete_suffix('?').delete_suffix('!')}_body"
      raise error(method.node, "#{method.name} ends with rescue, and #{name} is a method") if method.namespace.methods.key?(name)

      decl = MethodDecl.new(name:, namespace: method.namespace, kind: method.kind, params: method.params,
                            return_type: method.return_type, node: method.node, file: method.file,
                            doc: ["The statements of `#{method.name}` before its `rescue`."], private: true)
      decl.body_of = method
      decl
    end

    # The exception classes that a clause of `rescue` names.
    def rescued_namespaces(clause)
      unless clause.reference.nil? && !clause.exceptions.empty?
        raise error(clause, 'a rescue of exception classes names them, and takes no variable (rescue Unsupported)')
      end

      clause.exceptions.map do |exception|
        names = constant_name(exception)
        ns = names && @program.lookup_namespace(names, @ns)
        unless ns&.exception?
          raise error(exception, 'a rescue of the subset ends a method: rescue Naraku::Error (or => e), or rescue of the ' \
                                 "exception classes of the translated files (not #{exception.slice})")
        end

        ns
      end
    end

    # A clause of `rescue` of exception classes: the classes that it rescues
    # (those of `namespaces` and their subclasses) but those that the clauses
    # before it do (`caught`, to which it adds them), and its statements.
    def rescue_clause(clause, namespaces, return_type, caught)
      exceptions = @program.exceptions.select { |ns| namespaces.any? { ns.subclass_of?(it) } && !caught.include?(ns) }
      caught.concat(exceptions)
      handler = method_body(clause.statements, return_type)
      handler += [IR::Return.new(nil, clause)] if return_type == Types::VOID && !ends_method?(handler)
      IR::RescueClause.new(exceptions, handler, clause)
    end

    # Each clause of a `rescue` of exception classes rescues one that the
    # statements before `rescue` may raise (by `CallGraph.mark`).
    def clauses_rescue_raised(function)
      IR.walk(function.body) do |ir|
        next unless ir.is_a?(IR::RescueClasses)

        raised = ir.call.callee.exceptions
        ir.clauses.each do |clause|
          next if clause.exceptions.intersect?(raised)

          raise Error.at(function.decl.file.path, clause.node, "#{function.decl.name} rescues " \
                                                               "#{clause.node.exceptions.map(&:slice).join(', ')}, " \
                                                               'but its statements before rescue raise none of it')
        end
      end
    end
  end
end
