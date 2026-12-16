# frozen_string_literal: true

require 'prism'
require 'rbs'

require_relative '../error'

module Kikyo
  class Program
    class SourceFile
      DIRECTIVE = /\A\s*@kikyo\b/
      FLAGS = %w[skip arena_boundary no_arena cext replace flatten extern empty_array static reference bounded compare_by_identity].freeze

      attr_reader :path, :source, :prism, :comments, :buffer

      def initialize(path, source)
        @path = path
        @source = source
        @prism = Prism.parse(source, filepath: path)
        unless @prism.success?
          error = @prism.errors.first
          raise Error.new(path, error.location.start_line, "cannot parse: #{error.message}")
        end
        @buffer = RBS::Buffer.new(name: Pathname(path), content: source)
        @comments = RBS::InlineParser::CommentAssociation.build(@buffer, @prism)
      end

      def leading_block(node) = @comments.leading_block(node)&.block

      def trailing_block(node) = @comments.trailing_block(node)&.block

      def trailing_type(node)
        block = trailing_block(node) or return nil
        annotation = block.trailing_annotation([])
        case annotation
        when RBS::AST::Ruby::Annotations::NodeTypeAssertion then annotation.type
        when RBS::AST::Ruby::CommentBlock::AnnotationSyntaxError
          raise Error.new(path, block.start_line, "a syntax error of the annotation: #{annotation.error.message}")
        end
      end

      def leading_annotations(node)
        block = leading_block(node)
        return [[], [], {}] if block.nil? || signature?(block)

        allowed = case node
                  when Prism::DefNode then %w[skip arena_boundary no_arena cext c]
                  when Prism::ModuleNode then %w[skip c_header c_prefix]
                  when Prism::ClassNode then %w[skip fields cext]
                  when Prism::ConstantWriteNode then %w[skip static]
                  else []
                  end
        lines = block.comments.map { it.location.slice.delete_prefix('#') }
        directives = directives(lines, block.start_line, allowed)
        [annotations(block), doc_lines(block), directives]
      end

      def directives(lines, start, allowed)
        values = {}
        lines.each_with_index do |line, i|
          next unless line.match?(DIRECTIVE)

          text = line.sub(DIRECTIVE, '').strip
          raise Error.new(path, start + i, 'missing @kikyo directive') if text.empty?

          text.split(',', -1).each do |pair|
            key, value = pair.split(':', 2).map(&:strip)
            SourceFile.add_directive(values, key, value, allowed, path, start + i)
          end
        end
        values
      end

      def self.add_directive(values, key, value, allowed, path, line)
        unless allowed.include?(key) && (FLAGS.include?(key) ? value.nil? : !value.to_s.empty?)
          raise Error.new(path, line, "invalid @kikyo directive: #{[key, value].compact.join(': ')}")
        end
        raise Error.new(path, line, "duplicate @kikyo #{key}") if values.key?(key)
        raise Error.new(path, line, '@kikyo skip must appear alone') if values.any? && (key == 'skip' || values.key?('skip'))

        if (key == 'static' && values.key?('extern')) || (key == 'extern' && values.key?('static'))
          raise Error.new(path, line, 'static and extern are mutually exclusive')
        end

        values[key] = value || true
      end

      def signature?(block) = block.comments.first.location.slice.match?(/\A#\s*@rbs!\s*\z/)

      def annotations(block)
        found = []
        block.each_paragraph([]) do |paragraph|
          case paragraph
          when RBS::AST::Ruby::CommentBlock::AnnotationSyntaxError
            raise Error.new(path, paragraph.location.start_line, "a syntax error of the annotation: #{paragraph.error.message}")
          when RBS::Location, RBS::AST::Ruby::Annotations::SkipAnnotation then nil
          else found << paragraph
          end
        end
        found
      end

      def doc_lines(block)
        lines = []
        block.comments.each do |comment|
          slice = comment.location.slice
          break if slice.start_with?('#:') || slice.match?(/\A#\s*@(?:rbs|kikyo)\b/)

          lines << slice.sub(/\A#\s?/, '')
        end
        lines.pop while lines.last&.strip&.empty?
        lines
      end
    end
  end
end
