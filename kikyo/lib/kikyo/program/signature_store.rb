# frozen_string_literal: true

module Kikyo
  class Program
    # One index per translation. Keep Prism nodes and their original locations.
    class SignatureStore
      Signature = Data.define(:source_path, :file, :node, :doc, :directives, :type, :type_file, :line)
      FileRef = Data.define(:path)
      Entry = Data.define(:file, :decl, :directives, :locals) do
        def line = decl.location.start_line
      end

      def initialize(project, sources)
        @project = project
        @entries = {}
        @members = Hash.new { |h, k| h[k] = [] }
        @namespaces = {}
        @unused = {}.compare_by_identity
        @replacement_methods = {}
        @locals = {}
        project.signatures.each do |path|
          parse(FileRef.new(path), sources.fetch(path) { File.read(path) })
        end
        project.overlays.each do |path|
          file = SourceFile.new(path, sources.fetch(path) { File.read(path) })
          index_overlay(file, [], file.prism.value.statements)
        end
      end

      def empty_array?(name) = @entries[name]&.directives&.key?('empty_array')

      def each_external
        @entries.each do |key, entry|
          next unless key.is_a?(String) && entry.directives.key?('extern')

          @unused.delete(entry)
          yield key, entry
        end
      end

      # External classes already have their methods synthesized in each_binding.
      def forwarded_method(ns, node)
        @entries.fetch(key_for(ns, node)) unless @entries[ns.name]&.directives&.key?('extern')
      end

      def each_binding
        @entries.each do |key, entry|
          next unless key.is_a?(Array) && key[1] != :constant && @entries[key.first]&.directives&.key?('extern')

          yield key.first, entry
        end
      end

      def unmatched_instances
        @entries.filter_map do |key, entry|
          [key.first, key.last] if key.is_a?(Array) && key[1] == :instance && @unused.key?(entry)
        end
      end

      def check!
        if (entry = @unused.each_key.first)
          raise Error.new(entry.file.path, entry.line, "no Ruby definition for #{entry.decl.name}")
        end
        return if @replacement_methods.empty?

        file, node = @replacement_methods.values.first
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
        if entry&.directives&.key?('extern')
          raise Error.at(file.path, node, "external namespace #{key} has a Ruby definition") if key.is_a?(String)

          return
        end

        entry = @entries[[*ns.names, node.name].join('::')] if !entry && node.is_a?(Prism::ConstantWriteNode)
        return if @project.only_signatures?(file.path) && !entry && !@namespaces[key] && !visibility?(node)

        source_path = file.path
        annotations, doc, flags = file.leading_annotations(node)
        if entry
          @unused.delete(entry)
          flags = flags.merge(entry.directives) { |k| raise Error.at(file.path, node, "duplicate @kikyo #{k}") }
          raise Error.at(file.path, node, '@kikyo skip must appear alone') if flags.key?('skip') && flags.size > 1

          if flags.key?('replace')
            replacement = @replacement_methods.delete(key) or raise Error.at(file.path, node, "missing replacement for #{node.name}")
            file, node = replacement
          end
        end
        bind_locals(entry, node, ns) if entry && !entry.locals.empty?
        type = declaration_type(file, node, annotations, entry) unless flags.key?('skip')
        Signature.new(source_path, file, node, doc, flags, type, entry&.file || file, entry&.line || node.location.start_line)
      end

      def local_type(file, node, ns)
        inline = file.trailing_type(node)
        if (types = @locals[node])
          ns = ns.superclass while ns && !types.key?(ns)
          external = types[ns]
        end
        duplicate_type(file, node) if inline && external
        external || (inline && [inline, file, node.location.start_line])
      end

      private

      def visibility?(node)
        node.is_a?(Prism::CallNode) && !node.receiver && !node.arguments && !node.block && %i[module_function private].include?(node.name)
      end

      def declaration_type(file, node, annotations, entry)
        case node
        when Prism::DefNode
          return inline_method_type(file, node, annotations) unless entry

          duplicate_type(file, node) unless annotations.empty? && !file.trailing_type(node)
          entry.decl.overloads.first.method_type
        when Prism::ConstantTargetNode then entry&.decl&.type
        when Prism::ConstantWriteNode
          if entry && !entry.decl.is_a?(RBS::AST::Declarations::Constant)
            unless entry.decl.is_a?(RBS::AST::Declarations::Class) && node.value.is_a?(Prism::CallNode) && %i[new define].include?(node.value.name)
              raise Error.new(entry.file.path, entry.line, "expected a record for #{node.name}")
            end

            return
          end
          inline = file.trailing_type(node)
          duplicate_type(file, node) if inline && entry
          entry ? entry.decl.type : inline
        when Prism::ClassNode, Prism::ModuleNode
          if entry && node.is_a?(Prism::ClassNode) != entry.decl.is_a?(RBS::AST::Declarations::Class)
            raise Error.new(entry.file.path, entry.line, "class/module mismatch for #{entry.decl.name}")
          end
        end
      end

      def inline_method_type(file, node, annotations)
        types = annotations.grep(RBS::AST::Ruby::Annotations::ColonMethodTypeAnnotation)
        others = annotations - types
        raise Error.at(file.path, node, "an annotation out of the subset of a method: #{others.first.class.name.split('::').last}") unless others.empty?

        if types.empty?
          rbs = file.trailing_type(node)
          raise Error.at(file.path, node, "the method #{node.name} needs its type: #: (PARAMS) -> TYPE") unless rbs && node.parameters.nil?

          return RBS::MethodType.new(type_params: [], type: RBS::Types::Function.empty(rbs), block: nil, location: nil)
        end
        raise Error.at(file.path, node, "the method #{node.name} has one type (no overloads)") if types.size > 1

        if (annotation = types.first.annotations.first)
          raise Error.at(file.path, node, "an annotation out of the subset of a method: %a{#{annotation.string}}")
        end

        types.first.method_type
      end

      def duplicate_type(file, node)
        raise Error.at(file.path, node, "duplicate type for #{node.name}")
      end

      def key_for(ns, node)
        case node
        when Prism::ClassNode, Prism::ModuleNode
          [*ns.names, node.constant_path.slice].join('::')
        when Prism::DefNode then [ns.name, node.receiver ? :singleton : :instance, node.name]
        when Prism::ConstantWriteNode, Prism::ConstantTargetNode then [ns.name, :constant, node.name]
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
          allowed = decl.is_a?(RBS::AST::Declarations::Module) ? %w[skip c_header c_prefix extern] : %w[skip flatten fields extern empty_array cext]
          entry = entry_for(file, decl, allowed)
          if entry.directives.key?('empty_array') && !entry.directives.key?('extern')
            raise Error.new(file.path, entry.line, 'empty_array needs an external class')
          end
          if entry.directives.key?('extern') && entry.directives.keys.intersect?(%w[flatten fields])
            raise Error.new(file.path, entry.line, 'external classes cannot use flatten or fields')
          end

          register(name, entry) unless @entries[name] && entry.directives.empty?
          decl.members.each { index(file, name, it) } unless entry.directives.key?('skip')
        when RBS::AST::Members::MethodDefinition
          external = @entries[owner]&.directives&.key?('extern')
          entry = entry_for(file, decl, external ? %w[forward fixed] : %w[skip arena_boundary no_arena cext c local replace forward])
          if entry.directives.key?('forward') && (!entry.locals.empty? || entry.directives.size > 1)
            raise Error.new(file.path, entry.line, 'forward must appear alone')
          end
          unless entry.directives.key?('skip') || (decl.overloads.size == 1 && !decl.overloading?)
            raise Error.new(file.path, entry.line, 'expected one method type (no overloads)')
          end

          register([owner, decl.kind, decl.name], entry)
        when RBS::AST::Declarations::Constant
          parts = qualify(owner, decl.name).split('::')
          name = parts.pop.to_sym
          owner = parts.join('::')
          entry = entry_for(file, decl, %w[skip extern static])
          register([owner, :constant, name], entry)
          @members[owner] << entry if entry.directives.key?('extern')
        when RBS::AST::Declarations::TypeAlias, RBS::AST::Members::InstanceVariable,
             RBS::AST::Members::AttrReader, RBS::AST::Members::AttrAccessor
          allowed = decl.is_a?(RBS::AST::Declarations::TypeAlias) ? Signatures.alias_directives(decl) : %w[cext]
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
              locals[name.to_sym] = [RBS::Parser.parse_type(type, require_eof: true), file, line]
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

      def bind_locals(entry, node, ns)
        names = node.locals.dup
        writes = {}
        visit = lambda do |child|
          next if child.is_a?(Prism::DefNode)

          names.concat(child.locals) if child.is_a?(Prism::BlockNode)
          writes[child.name] ||= child if child.is_a?(Prism::LocalVariableWriteNode)
          child.compact_child_nodes.each { visit.call(it) }
        end
        visit.call(node.body) if node.body
        entry.locals.each do |name, type|
          raise Error.new(entry.file.path, entry.line, "unknown local #{name}") unless writes[name]
          raise Error.new(entry.file.path, entry.line, "ambiguous local #{name}") if names.count(name) > 1

          (@locals[writes[name]] ||= {})[ns] = type
        end
      end

      def index_overlay(file, names, statements)
        statements&.body&.each do |node|
          case node
          when Prism::ModuleNode, Prism::ClassNode
            index_overlay(file, [*names, node.constant_path.slice], node.body)
          when Prism::DefNode
            key = [names.join('::'), node.receiver ? :singleton : :instance, node.name]
            raise Error.at(file.path, node, "duplicate replacement for #{node.name}") if @replacement_methods.key?(key)

            @replacement_methods[key] = [file, node]
          else raise Error.at(file.path, node, 'expected a replacement method, class or module')
          end
        end
      end
    end
  end
end
