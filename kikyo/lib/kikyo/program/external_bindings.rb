# frozen_string_literal: true

module Kikyo
  class Program
    # Feed the ordinary checker small, closed forms of declarations from RBS.
    # The .rbs path owns the generated functions and their diagnostics.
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
            read_namespace(file, parent, node, [], {})
          end
        end

        @signature_store.each_binding do |owner, entry|
          ns = @namespaces.fetch(owner)
          file, node = binding_node(entry, binding_method(ns, entry))
          read_statement(file, ns, node, State.new)
        end
      end

      def binding_node(entry, source)
        file = SourceFile.new(entry.file.path, ("\n" * (entry.line - 1)) + source)
        [file, file.prism.value.statements.body.fetch(0)]
      end

      def binding_method(ns, entry)
        decl = entry.decl
        invalid = -> { raise Error.new(entry.file.path, entry.line, "invalid external binding for #{ns.name}##{decl.name}") }
        invalid.call unless %i[instance singleton].include?(decl.kind) && entry.directives.size == 1
        invalid.call unless /\A(?:[a-z_]\w*[!?=]?|<<|\[\]=?)\z/.match?(decl.name)
        fn = decl.overloads.first.method_type.type
        invalid.call unless fn.is_a?(RBS::Types::Function)
        params = fn.required_positionals.map { it.name.to_s }
        invalid.call unless params.all? { /\A[a-z_]\w*\z/.match?(it) }
        body = if (fixed = entry.directives['fixed'])
                 invalid.call unless params.empty? && /\A(?:true|false|0|[1-9]\d*)\z/.match?(fixed)
                 fixed
               elsif (path = entry.directives['forward']) && params.include?(path.split('.').first)
                 invalid.call unless /\A[a-z_]\w*(?:\.[a-z_]\w*)?\z/.match?(path)
                 path
               else
                 target, *args = entry.directives.fetch('forward', '').split
                 invalid.call unless /\A[A-Z]\w*(?:::[A-Z]\w*)*\.[a-z_]\w*\z/.match?(target)
                 invalid.call unless lookup_namespace(target.split('.').first.split('::'), ns).is_a?(CApi)
                 invalid.call unless args.all? { params.include?(it) || /\A@[a-z_]\w*\z/.match?(it) }
                 "#{target}(#{args.join(', ')})"
               end
        prefix = 'self.' if decl.kind == :singleton
        "def #{prefix}#{decl.name}(#{params.join(', ')}); #{body}; end"
      end
    end
  end
end
