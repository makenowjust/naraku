# frozen_string_literal: true

require 'prism'
require 'rbs'

require_relative '../error'

module Kikyo
  class Program
    class SourceFile
      # RBS reads `@rbs %a{...}` as a method type, so Kikyo reads that of a module itself.
      MODULE_ANNOTATIONS = /\A@rbs((?:\s+%a\{[^}]*\})+)\s*\z/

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
        return [[], []] if block.nil? || signature?(block)

        annotations(block, of_module: node.is_a?(Prism::ModuleNode))
      end

      def signature?(block) = block.comments.first.location.slice.match?(/\A#\s*@rbs!\s*\z/)

      def annotations(block, of_module: false)
        found = []
        block.each_paragraph([]) do |paragraph|
          case paragraph
          when RBS::AST::Ruby::CommentBlock::AnnotationSyntaxError
            if of_module && (match = MODULE_ANNOTATIONS.match(paragraph.location.local_source))
              found << ModuleAnnotations.new(match[1].scan(/%a\{([^}]*)\}/).flatten.map(&:strip))
              next
            end
            raise Error.new(path, paragraph.location.start_line, "a syntax error of the annotation: #{paragraph.error.message}")
          when RBS::Location then nil
          else found << paragraph
          end
        end
        [found, doc_lines(block)]
      end

      def doc_lines(block)
        lines = []
        block.comments.each do |comment|
          slice = comment.location.slice
          break if slice.start_with?('#:') || slice.match?(/\A#\s*@rbs/)

          lines << slice.sub(/\A#\s?/, '')
        end
        lines.pop while lines.last&.strip&.empty?
        lines
      end
    end
  end
end
