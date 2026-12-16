# frozen_string_literal: true

module Kikyo
  class Program
    # One index per translation. Keep Prism nodes and their original locations.
    class SignatureStore
      FileRef = Data.define(:path)
      Entry = Data.define(:file, :decl, :directives, :locals) do
        def line = decl.location.start_line
      end

      def initialize(project, sources)
        @select = project.only_signatures
        @entries = {}
        @members = Hash.new { |h, k| h[k] = [] }
        @namespaces = {}
        @unused = {}
        @replacements = {}
        @locals = {}
        project.signatures.each do |path|
          parse(FileRef.new(path), sources.fetch(path) { File.read(path) })
        end
        project.replacements.each do |path|
          file = SourceFile.new(path, sources.fetch(path) { File.read(path) })
          index_bodies(file, [], file.prism.value.statements)
        end
      end

      def check!
        if (entry = @unused.each_key.first)
          raise Error.new(entry.file.path, entry.line, "no Ruby definition for #{entry.decl.name}")
        end
        return if @replacements.empty?

        file, node = @replacements.values.first
        raise Error.at(file.path, node, "unused replacement for #{node.name}")
      end

      def members(name)
        entries = @members.delete(name) || []
        entries.each { @unused.delete(it) }
        entries
      end

      def signature(file, ns, node)
        key = key_for(ns, node)
        entry = @entries[key]
        return if @select && !entry && !(@namespaces[key] || (node.is_a?(Prism::CallNode) && %i[module_function private].include?(node.name)))

        annotations, doc, flags = file.leading_annotations(node)
        if entry
          @unused.delete(entry)
          flags = flags.merge(entry.directives) { |k| raise Error.at(file.path, node, "duplicate @kikyo #{k}") }
          raise Error.at(file.path, node, '@kikyo skip must appear alone') if flags.key?('skip') && flags.size > 1

          file, node = @replacements.delete(key) || raise(Error.at(file.path, node, "missing replacement for #{node.name}")) if flags.key?('replace')
          unless flags.key?('skip')
            if node.is_a?(Prism::DefNode)
              bind_locals(entry, node) unless entry.locals.empty?
              duplicate_type(file, node) unless annotations.empty? && !file.trailing_type(node)
            elsif node.is_a?(Prism::ConstantWriteNode) && file.trailing_type(node)
              duplicate_type(file, node)
            end
          end
        end
        [file, node, annotations, doc, flags, entry]
      end

      def local_type(file, node)
        inline = file.trailing_type(node)
        external = @locals[node]
        duplicate_type(file, node) if inline && external
        external || inline
      end

      private

      def duplicate_type(file, node)
        raise Error.at(file.path, node, "duplicate type for #{node.name}")
      end

      def key_for(ns, node)
        case node
        when Prism::ClassNode, Prism::ModuleNode
          [*ns.names, node.constant_path.slice].join('::')
        when Prism::DefNode then [ns.name, node.receiver ? :singleton : :instance, node.name]
        when Prism::ConstantWriteNode then [ns.name, :constant, node.name]
        end
      end

      def parse(file, source)
        buffer = RBS::Buffer.new(name: file.path, content: source)
        _, imports, declarations = RBS::Parser.parse_signature(buffer)
        raise Error.new(file.path, 1, 'RBS imports are unsupported') unless imports.empty?

        declarations.each { index(file, '', it) }
      rescue RBS::ParsingError => e
        raise Error.new(file.path, e.location.start_line, e.message)
      end

      def index(file, owner, decl)
        case decl
        when RBS::AST::Declarations::Module, RBS::AST::Declarations::Class
          name = qualify(owner, decl.name)
          parts = name.split('::')
          parts.size.times { @namespaces[parts.take(it + 1).join('::')] = true }
          allowed = decl.is_a?(RBS::AST::Declarations::Module) ? %w[skip c_header c_prefix] : %w[skip]
          entry = entry_for(file, decl, allowed)
          register(name, entry) unless @entries[name] && entry.directives.empty?
          decl.members.each { index(file, name, it) } unless entry.directives.key?('skip')
        when RBS::AST::Members::MethodDefinition
          entry = entry_for(file, decl, %w[skip arena_boundary no_arena cext c local replace])
          unless entry.directives.key?('skip') || (decl.overloads.size == 1 && !decl.overloading?)
            raise Error.new(file.path, entry.line, 'expected one method type (no overloads)')
          end

          register([owner, decl.kind, decl.name], entry)
        when RBS::AST::Declarations::Constant
          parts = qualify(owner, decl.name).split('::')
          name = parts.pop.to_sym
          register([parts.join('::'), :constant, name], entry_for(file, decl, %w[skip]))
        when RBS::AST::Declarations::TypeAlias, RBS::AST::Members::InstanceVariable,
             RBS::AST::Members::AttrReader, RBS::AST::Members::AttrAccessor
          allowed = decl.is_a?(RBS::AST::Declarations::TypeAlias) ? Signatures.alias_directives(decl) : []
          entry = entry_for(file, decl, allowed)
          @members[owner] << entry
          @unused[entry] = true
        else raise Error.new(file.path, decl.location.start_line, "unsupported RBS declaration #{decl.class}")
        end
      end

      def qualify(owner, name)
        return name.to_s.delete_prefix('::') if owner.empty? || name.namespace.absolute?

        "#{owner}::#{name}"
      end

      def register(key, entry)
        raise Error.new(entry.file.path, entry.line, "duplicate signature for #{entry.decl.name}") if @entries.key?(key)

        @entries[key] = entry
        @unused[entry] = true
      end

      def entry_for(file, decl, allowed)
        flags = {}
        locals = {}
        annotations = decl.respond_to?(:annotations) ? decl.annotations : []
        annotations.each do |annotation|
          next unless annotation.string.start_with?('kikyo:')

          line = annotation.location.start_line
          key, value = annotation.string.delete_prefix('kikyo:').split(/\s+/, 2)
          if key == 'local' && allowed.include?(key)
            name, type = value.to_s.split(/\s+/, 2)
            raise Error.new(file.path, line, 'expected local NAME TYPE') unless type
            raise Error.new(file.path, line, "duplicate local #{name}") if locals.key?(name.to_sym)

            begin
              locals[name.to_sym] = RBS::Parser.parse_type(type, require_eof: true)
            rescue RBS::ParsingError => e
              raise Error.new(file.path, line, e.message)
            end
          else
            SourceFile.add_directive(flags, key, value, allowed, file.path, line)
          end
        end
        raise Error.new(file.path, decl.location.start_line, '@kikyo skip must appear alone') if flags.key?('skip') && locals.any?

        Entry.new(file, decl, flags, locals)
      end

      def bind_locals(entry, node)
        names = node.locals.dup
        writes = {}
        visit = lambda do |child|
          names.concat(child.locals) if child.is_a?(Prism::BlockNode)
          writes[child.name] ||= child if child.is_a?(Prism::LocalVariableWriteNode)
          child.compact_child_nodes.each { visit.call(it) }
        end
        visit.call(node.body) if node.body
        entry.locals.each do |name, type|
          raise Error.new(entry.file.path, entry.line, "unknown local #{name}") unless writes[name]
          raise Error.new(entry.file.path, entry.line, "ambiguous local #{name}") if names.count(name) > 1

          @locals[writes[name]] = type
        end
      end

      def index_bodies(file, names, statements)
        statements&.body&.each do |node|
          case node
          when Prism::ModuleNode, Prism::ClassNode
            index_bodies(file, [*names, node.constant_path.slice], node.body)
          when Prism::DefNode
            key = [names.join('::'), node.receiver ? :singleton : :instance, node.name]
            raise Error.at(file.path, node, "duplicate replacement for #{node.name}") if @replacements.key?(key)

            @replacements[key] = [file, node]
          else raise Error.at(file.path, node, 'expected a replacement method, class or module')
          end
        end
      end
    end
  end
end
