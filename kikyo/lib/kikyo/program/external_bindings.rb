# frozen_string_literal: true

module Kikyo
  class Program
    # C owns external class layouts and supplies the method implementations.
    module ExternalBindings
      private

      def read_external_bindings
        @signature_store.each_external do |name, entry|
          *path, local = name.split('::')
          parent = path.empty? ? @top : @namespaces[path.join('::')]
          raise Error.new(entry.file.path, entry.line, "missing enclosing namespace for #{name}") unless parent
          raise Error.new(entry.file.path, entry.line, "#{name} is already defined") if parent.children.key?(local)

          decl = entry.decl
          if decl.is_a?(RBS::AST::Declarations::Module)
            raise Error.new(entry.file.path, entry.line, 'an external C module has no members') unless decl.members.empty?

            file, node = binding_node(entry, "module #{local}; end")
            read_c_module(file, parent, node, entry.directives)
          else
            if decl.super_class || !decl.type_params.empty?
              raise Error.new(entry.file.path, entry.line, 'external classes cannot inherit or take type parameters')
            end

            file, node = binding_node(entry, "class #{local}; end")
            raise Error.new(entry.file.path, entry.line, 'external classes only declare methods') unless decl.members.all?(RBS::AST::Members::MethodDefinition)

            read_namespace(file, parent, node, [], {})
            @namespaces.fetch(name).external = true
          end
        end

        @signature_store.each_binding do |owner, entry|
          ns = @namespaces[owner]
          raise Error.new(entry.file.path, entry.line, "unknown external method owner #{owner}") unless ns

          read_external_method(ns, entry)
        end
      end

      def binding_node(entry, source)
        file = SourceFile.new(entry.file.path, ("\n" * (entry.line - 1)) + source)
        [file, file.prism.value.statements.body.fetch(0)]
      end

      def read_external_method(ns, entry)
        decl = entry.decl
        file = entry.file
        line = entry.line
        method = decl.overloads.first.method_type
        fn = method.type
        unless (decl.kind == :singleton || (ns.class? && decl.name != :initialize)) && !ns.methods.key?(decl.name) &&
               /\A(?:[a-z_]\w*[!?=]?|<<|\[\]=?)\z/.match?(decl.name) &&
               method.type_params.empty? && !method.block && required_positionals_only?(fn)
          raise Error.new(file.path, line, "invalid external method #{ns.name}##{decl.name}")
        end

        ns.methods[decl.name] = nil
        @pending << lambda do
          params = fn.required_positionals.map.with_index do |param, i|
            [:"arg#{i}", resolve_type(param.type, ns, file, line)]
          end
          result = fn.return_type
          if result.is_a?(RBS::Types::Literal)
            literal = result.literal
            return_type = case literal
                          when true, false then Types::BOOL
                          when Types::INTS.fetch(:u32).range then Types::INTS.fetch(:u32)
                          when Types::I64.range then Types::I64
                          else raise Error.new(file.path, line, 'expected a boolean or integer external literal')
                          end
          else
            return_type = resolve_type(result, ns, file, line)
          end
          ns.methods[decl.name] = MethodDecl.new(name: decl.name, namespace: ns, kind: decl.kind, params:, return_type:,
                                                 node: nil, file:, doc: [], private: false).tap do |binding|
            binding.external = true
            binding.uses_self = binding.instance?
            binding.literal = literal
            binding.pure = decl.annotations.any? { it.string == 'pure' }
          end
        end
      end
    end
  end
end
