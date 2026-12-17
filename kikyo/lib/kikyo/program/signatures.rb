# frozen_string_literal: true

module Kikyo
  class Program
    module Signatures
      def self.alias_directives(decl)
        case decl.type
        when RBS::Types::Tuple then %w[fields reference]
        when RBS::Types::ClassInstance
          case decl.type.name.to_s
          when 'Method' then %w[method_set]
          when 'Array' then %w[indexed]
          when 'Hash' then %w[compare_by_identity]
          else %w[bits]
          end
        when RBS::Types::Union then %w[c_enum method_set]
        else []
        end
      end

      private

      def read_blocks(file)
        file.comments.blocks.each do |block|
          next unless block.leading?

          if file.signature?(block)
            read_signature(file, block)
          elsif block.comments.any? { it.location.slice.match?(/\A#\s*@rbs\s+@/) }
            ns = namespace_at(file, block.start_line)
            next if ns.skipped

            file.annotations(block).each do |annotation|
              unless annotation.is_a?(RBS::AST::Ruby::Annotations::InstanceVariableAnnotation)
                raise Error.new(file.path, block.start_line, 'a block of the instance variables has only @rbs @NAME: TYPE')
              end

              add_field(file, ns, annotation.ivar_name.to_s.delete_prefix('@').to_sym, annotation.type, [],
                        annotation.location.start_line)
            end
          end
        end
      end

      def read_signature(file, block)
        ns = namespace_at(file, block.start_line)
        return if ns.skipped

        lines = block.comments.drop(1).map { it.location.slice.delete_prefix('#') }
        indent = lines.reject { it.strip.empty? }.map { it[/\A */].size }.min || 0
        text = lines.map { it[indent..] || '' }.join("\n")
        begin
          _, _, decls = RBS::Parser.parse_signature(text)
        rescue RBS::ParsingError => e
          raise Error.new(file.path, block.start_line + e.location.start_line, "a syntax error of the RBS: #{e.message}")
        end
        decls.each do |decl|
          line = block.start_line + decl.location.start_line
          unless decl.is_a?(RBS::AST::Declarations::TypeAlias)
            raise Error.new(file.path, line, 'an @rbs! block of the subset declares types (type NAME = TYPE)')
          end

          if (annotation = decl.annotations.first)
            raise Error.new(file.path, line, "an annotation out of the subset of a type: %a{#{annotation.string}}")
          end

          doc = decl.comment&.string.to_s.lines(chomp: true)
          allowed = Signatures.alias_directives(decl)
          directives = file.directives(doc, line - doc.size, allowed)
          doc.reject! { it.match?(SourceFile::DIRECTIVE) }
          register_alias(ns, file, decl, line, directives, doc)
        end
      end

      def register_alias(ns, file, decl, line, directives, doc)
        raise Error.new(file.path, line, 'a generic type is out of the subset') unless decl.type_params.empty?
        raise Error.new(file.path, line, "duplicate alias #{decl.name}") if ns.aliases.key?(decl.name.name)

        if directives.key?('method_set')
          raise Error.new(file.path, line, 'method_set must appear alone') unless directives.one?

          @method_sets[[ns, decl.name.name]] = []
        end
        if directives.key?('indexed') && !%w[u8 u16].include?(directives['indexed'])
          raise Error.new(file.path, line, 'indexed arrays require u8 or u16 indices')
        end

        ns.aliases[decl.name.name] = if directives.key?('reference')
                                       reference_tuple(ns, file, decl, line, directives, doc)
                                     else
                                       TypeAlias.new(ns, file, decl, line, directives, doc)
                                     end
      end

      # Register the layout before resolving its fields so forward references
      # and recursive optional links use the same machinery as instance fields.
      def reference_tuple(ns, file, decl, line, directives, doc)
        fields = directives.fetch('fields', '').split.map(&:to_sym)
        if fields.empty? || fields.size != decl.type.types.size || fields.uniq != fields
          raise Error.new(file.path, line, "a reference tuple needs one distinct field name per element (#{decl.name})")
        end

        raise Error.new(file.path, line, "invalid reference tuple field name (#{decl.name})") unless fields.all? { /\A[A-Za-z_]\w*\z/.match?(it) }

        layout = namespace([*ns.names, decl.name.name.to_s], ns)
        layout.kind = :reference_tuple
        layout.indexed_fields = fields
        layout.doc = doc
        layout.file = file
        fields.zip(decl.type.types) do |name, type|
          raise Error.new(file.path, line, 'use an optional type for a nullable tuple field') if type.is_a?(RBS::Types::Bases::Nil)

          add_field(file, layout, name, type, [], line)
        end
        Types::Instance.new(layout)
      end

      def read_members(ns)
        @signature_store.members(ns.name).each do |entry|
          decl = entry.decl
          if decl.is_a?(RBS::AST::Declarations::Constant)
            external_constant(ns, entry)
          elsif decl.is_a?(RBS::AST::Declarations::TypeAlias)
            register_alias(ns, entry.file, decl, entry.line, entry.directives, [])
          else
            if (binding = entry.directives['method'])
              set, operation = binding.split(/\s+/, 2)
              raise Error.new(entry.file.path, entry.line, 'expected method SET []=') unless operation == '[]='

              @method_bindings << [ns, set, entry.file, entry.line, decl.type]
            end
            name = decl.name.to_s.delete_prefix('@').to_sym
            add_field(entry.file, ns, name, decl.type, [], entry.line,
                      reader: !decl.is_a?(RBS::AST::Members::InstanceVariable), writer: decl.is_a?(RBS::AST::Members::AttrAccessor))
          end
        end
      end

      def namespace_at(file, line)
        found = @top
        visit = lambda do |node, ns|
          statements(node).each do |child|
            next unless child.is_a?(Prism::ModuleNode) || child.is_a?(Prism::ClassNode)
            next unless child.location.start_line < line && line < child.location.end_line

            inner = @namespaces[[*ns.names, child.constant_path.name.to_s].join('::')]
            found = inner
            visit.call(child.body, inner) unless inner.skipped
          end
        end
        visit.call(file.prism.value.statements, @top)
        raise Error.new(file.path, line, 'a block of the annotations out of the modules') if found == @top

        found
      end
    end
  end
end
