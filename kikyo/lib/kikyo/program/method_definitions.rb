# frozen_string_literal: true

module Kikyo
  class Program
    module MethodDefinitions
      private

      def read_method(file, ns, node, doc, annotations, skip, state)
        name = node.name
        if skip
          ns.methods[name] = Skipped.new(name:, namespace: ns, node:)
          return
        end

        kind =
          if node.receiver.is_a?(Prism::SelfNode) then :singleton
          elsif node.receiver then raise Error.at(file.path, node, 'a method of the subset is of self or of the module')
          elsif state.module_function then :module
          elsif ns.class? then :instance
          else raise Error.at(file.path, node, "a method of a module is a module_function: #{name}")
          end
        method_type, strings = method_type(file, node, annotations)
        stage = strings.include?('kikyo:stage')
        noarena = strings.include?('kikyo:noarena')
        private = state.private
        raise Error.at(file.path, node, "#{name} is defined twice") if ns.methods.key?(name)

        c_name = c_function_name(file, node, strings, method_type, kind, stage, noarena)
        unless c_name || method_type.type_params.empty?
          raise Error.at(file.path, node, "#{name} has type variables, which only a method of %a(kikyo:c: NAME) has")
        end

        ns.methods[name] = nil
        line = node.location.start_line
        @pending << lambda do
          typed = params(file, node, method_type)
          next ns.methods[name] = c_function(file, ns, node, c_name, method_type, typed) if c_name

          params = typed.map { |param, type| [param, resolve_type(type, ns, file, line)] }
          return_type = resolve_type(method_type.type.return_type, ns, file, line)
          return_type = Types::VOID if kind == :instance && name == :initialize
          ns.methods[name] = MethodDecl.new(name:, namespace: ns, kind:, params:, return_type:, node:, file:, doc:,
                                            private:).tap do |decl|
            decl.stage = stage
            decl.noarena = noarena
          end
        end
      end

      def c_function_name(file, node, strings, method_type, kind, stage, noarena)
        found = strings.grep(/\Akikyo:c:/)
        return nil if found.empty?

        name = found[0][/\Akikyo:c:\s*([a-z]\w*(?:\{\w+\}\w*)*)\z/, 1]
        raise Error.at(file.path, node, "the C of #{node.name} is one function: %a(kikyo:c: NAME)") unless found.size == 1 && name
        raise Error.at(file.path, node, "#{node.name} of %a(kikyo:c: #{name}) is a method of self or a module_function") if kind == :instance
        raise Error.at(file.path, node, "#{node.name} of %a(kikyo:c: #{name}) is not a stage") if stage
        raise Error.at(file.path, node, "#{node.name} of %a(kikyo:c: #{name}) is not %a{kikyo:noarena}") if noarena

        variables = method_type.type_params.map(&:name)
        unknown = name.scan(/\{(\w+)\}/).flatten.map(&:to_sym) - variables
        raise Error.at(file.path, node, "{#{unknown[0]}} of %a(kikyo:c: #{name}) is not a type variable of #{node.name}") unless unknown.empty?

        name
      end

      def c_function(file, ns, node, c_name, method_type, typed)
        line = node.location.start_line
        variables = method_type.type_params.map(&:name)
        params = typed.map { |param, type| [param, resolve_type(type, ns, file, line, variables:)] }
        return_type = resolve_type(method_type.type.return_type, ns, file, line, variables:)
        CFunctionMethod.new(name: node.name, namespace: ns, c_name:, params:, return_type:, unresolved: nil, node:)
      rescue Error => e
        unresolved = e.message.delete_prefix("#{e.path}:#{e.line}: ")
        CFunctionMethod.new(name: node.name, namespace: ns, c_name:, params: nil, return_type: nil, unresolved:, node:)
      end

      def method_type(file, node, annotations)
        types = annotations.grep(RBS::AST::Ruby::Annotations::ColonMethodTypeAnnotation)
        others = annotations - types
        raise Error.at(file.path, node, "an annotation out of the subset of a method: #{others.first.class.name.split('::').last}") unless others.empty?

        if types.empty?
          rbs = file.trailing_type(node)
          raise Error.at(file.path, node, "the method #{node.name} needs its type: #: (PARAMS) -> TYPE") unless rbs && node.parameters.nil?

          return [RBS::MethodType.new(type_params: [], type: RBS::Types::Function.empty(rbs), block: nil, location: nil), []]
        end
        raise Error.at(file.path, node, "the method #{node.name} has one type (no overloads)") if types.size > 1

        strings = types[0].annotations.map { it.string.strip }
        unknown = strings.reject { %w[kikyo:stage kikyo:noarena].include?(it) || it.start_with?('kikyo:c:') }
        raise Error.at(file.path, node, "an annotation out of the subset of a method: %a{#{unknown.first}}") unless unknown.empty?

        [types[0].method_type, strings]
      end

      def params(file, node, method_type)
        params = node.parameters
        others = params && [*params.optionals, params.rest, *params.posts, *params.keywords, params.keyword_rest, params.block]
        raise Error.at(file.path, node, "the parameters of #{node.name} are positional and required") if others&.any?
        raise Error.at(file.path, node, "a method of the subset takes no block: #{node.name}") if method_type.block

        names = params ? params.requireds.map(&:name) : []
        function = method_type.type
        unless function.optional_positionals.empty? && function.rest_positionals.nil? && function.trailing_positionals.empty? &&
               function.required_keywords.empty? && function.optional_keywords.empty? && function.rest_keywords.nil?
          raise Error.at(file.path, node, "the type of #{node.name} has positional and required parameters")
        end

        types = function.required_positionals
        raise Error.at(file.path, node, "the type of #{node.name} has #{types.size} parameters for #{names.size}") unless types.size == names.size

        names.zip(types).map do |name, param|
          raise Error.at(file.path, node, "the parameter #{param.name} of the type of #{node.name} is #{name}") if param.name && param.name != name

          [name, param.type]
        end
      end
    end
  end
end
