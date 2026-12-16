# frozen_string_literal: true

module Kikyo
  class Checker
    module ExceptionClasses
      private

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

      def exception_class(node)
        return nil unless node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode)

        ns = @program.lookup_namespace(constant_name(node), @ns)
        ns if ns&.exception?
      end

      # The statements before `rescue` become a private function, so the clauses
      # cannot read their locals.
      def rescued_classes(method, node)
        start(method)
        raise error(node.else_clause, 'a rescue of the subset has no else') if node.else_clause
        raise error(node.ensure_clause, 'ensure is out of the subset') if node.ensure_clause && node.rescue_clause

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
        @params = params
        args = params.map { IR::LocalRef.new(it, method.node) }
        call = IR::Call.new(body_decl, nil, args, method.node)
        caught = []
        clauses = rescue_clauses.map { |c, namespaces| rescue_clause(c, namespaces, method.return_type, caught) }
        cleanup = check_ensure(node.ensure_clause, body_function) if node.ensure_clause
        target = method.return_type == Types::VOID ? nil : :result
        function = IR::Function.new(decl: method, params:, body: [IR::RescueClasses.new(target, call, clauses, cleanup, method.node)],
                                    locals: @locals)
        [body_function, function]
      end

      def check_ensure(clause, body)
        # The body executes in another C function. Its reassigned arguments
        # cannot be read from the original parameter slots on exceptional exit.
        written = []
        IR.walk(body.body) { |ir| written << ir.local.name if ir.is_a?(IR::LocalTarget) }
        cleanup = method_body(clause.statements, Types::VOID)
        IR.walk(cleanup) do |ir|
          raise error(ir.node, "ensure cannot read #{ir.local.name} assigned in the method body") if ir.is_a?(IR::LocalRef) && written.include?(ir.local.name)
        end
        cleanup
      end

      def body_method(method)
        name = :"#{method.name.to_s.delete_suffix('?').delete_suffix('!')}_body"
        raise error(method.node, "#{method.name} ends with rescue, and #{name} is a method") if method.namespace.methods.key?(name)

        decl = Program::MethodDecl.new(name:, namespace: method.namespace, kind: method.kind, params: method.params,
                                       return_type: method.return_type, node: method.node, file: method.file,
                                       doc: ["The protected statements of `#{method.name}`."], private: true)
        decl.body_of = method
        decl.no_arena = method.no_arena
        decl
      end

      def rescued_namespaces(clause)
        unless clause.reference.nil? && !clause.exceptions.empty?
          raise error(clause, 'a rescue of exception classes names them, and takes no variable (rescue Unsupported)')
        end

        clause.exceptions.map do |exception|
          names = constant_name(exception)
          ns = names && @program.lookup_namespace(names, @ns)
          unless ns&.exception?
            base = @project.bindings.error
            alternative = "#{base.name} or of " if base
            raise error(exception, "a rescue of the subset ends a method, of #{alternative}the exception classes of " \
                                   "the translated files (not #{exception.slice})")
          end

          ns
        end
      end

      def rescue_clause(clause, namespaces, return_type, caught)
        exceptions = @program.exceptions.select { |ns| namespaces.any? { ns.subclass_of?(it) } && !caught.include?(ns) }
        caught.concat(exceptions)
        handler = rescue_handler(clause, return_type)
        IR::RescueClause.new(exceptions, handler, clause)
      end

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
end
