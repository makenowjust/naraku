# frozen_string_literal: true

module Kikyo
  class Program
    module Signatures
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
          raise Error.new(file.path, line, 'a generic type is out of the subset') unless decl.type_params.empty?

          if (annotation = decl.annotations.first)
            raise Error.new(file.path, line, "an annotation out of the subset of a type: %a{#{annotation.string}}")
          end

          doc = decl.comment&.string.to_s.lines(chomp: true)
          allowed = case decl.type
                    when RBS::Types::Tuple then %w[fields]
                    when RBS::Types::ClassInstance then %w[bits]
                    when RBS::Types::Union then %w[c_enum]
                    else []
                    end
          directives = file.directives(doc, line - doc.size, allowed)
          doc.reject! { it.match?(SourceFile::DIRECTIVE) }
          ns.aliases[decl.name.name] = TypeAlias.new(ns, file, decl, line, directives, doc)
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
