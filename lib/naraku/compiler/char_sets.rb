# frozen_string_literal: true

module Naraku
  class Compiler
    # The sets of characters of the nodes that read one character (character
    # types, properties, character classes), as code ranges
    # (`CodeRanges`) in the encoding the pattern is compiled for.
    class CharSets # :nodoc:
      PROPS = {
        word: 'Word', digit: 'Digit', space: 'Space', hex_digit: 'XDigit',
        alnum: 'Alnum', alpha: 'Alpha', blank: 'Blank', cntrl: 'Cntrl', graph: 'Graph', lower: 'Lower',
        print: 'Print', punct: 'XPosixPunct', upper: 'Upper', xdigit: 'XDigit', ascii: 'ASCII'
      }.transform_values { Encoding.char_prop(it) }.freeze

      ASCII = PROPS.fetch(:ascii)

      def initialize(enc, names, errors)
        @enc = enc
        @names = names
        @errors = errors
        @props = {}
      end

      # The codes of the property `prop` in the charset of `mode`.
      def prop(prop, mode)
        @props[[prop, mode]] ||= CodeRanges.from_ruby_ranges(@enc.prop_ranges(prop, mode:)).freeze
      end

      # The word characters, of ASCII only with `ascii_only` (`\b`, `\B`).
      def word(mode, ascii_only)
        named(:word, ascii_only, true, mode)
      end

      # The set of a node that reads one character, without `i` (or a
      # character type, which does not fold) and `(*class_sets)`.
      def of_node(node)
        mode = node[:charset_mode]
        case node[:type]
        when :char_type then named(node[:char_type], node[:is_ascii_only], node[:is_positive], mode)
        when :char_prop
          _, number = @names.prop(node, mode, false, node[:string_escapes])
          ranges = prop(number, mode)
          node[:is_positive] ? ranges : CodeRanges.complement(ranges)
        when :char_class then of_expr(node[:expr], mode, node[:string_escapes])
        else raise ArgumentError, "not a set: #{node[:type]}"
        end
      end

      private

      # A character type or a POSIX bracket: the codes of its property, of
      # ASCII only with `ascii_only`, or the others when it is negated.
      def named(name, ascii_only, positive, mode)
        ranges = prop(PROPS.fetch(name), mode)
        ranges = CodeRanges.intersection(ranges, prop(ASCII, mode)) if ascii_only
        positive ? ranges : CodeRanges.complement(ranges)
      end

      # The characters of the expression of a class (`string_escapes` of the
      # class).
      def of_expr(expr, mode, string_escapes)
        case expr[:type]
        when :code then [[expr[:code], expr[:code]]]
        when :range then of_range(expr, mode, string_escapes)
        when :char_type then named(expr[:char_type], expr[:is_ascii_only], expr[:is_positive], mode)
        when :posix_class then named(expr[:posix_class], expr[:is_ascii_only], expr[:is_positive], mode)
        when :char_prop
          _, number = @names.prop(expr, mode, false, string_escapes)
          ranges = prop(number, mode)
          expr[:is_positive] ? ranges : CodeRanges.complement(ranges)
        when :char_name
          kind, codes = @names.char_name(expr, mode, string_escapes)
          raise NotImplementedError, 'named character sequences in a class' if kind == :sequence

          [[codes[0], codes[0]]]
        when :union
          expr[:children].map { of_expr(it, mode, string_escapes) }.reduce(CodeRanges::EMPTY) { |a, b| CodeRanges.union(a, b) }
        when :intersection
          expr[:children].map { of_expr(it, mode, string_escapes) }.reduce(CodeRanges::ALL) { |a, b| CodeRanges.intersection(a, b) }
        when :complement then CodeRanges.complement(of_expr(expr[:child], mode, string_escapes))
        else raise NotImplementedError, "class item #{expr[:type]}"
        end
      end

      def of_range(expr, mode, string_escapes)
        first = expr[:begin_name] ? @names.range_end(expr, :begin, mode, string_escapes) : expr[:begin_code]
        last = expr[:end_name] ? @names.range_end(expr, :end, mode, string_escapes) : expr[:end_code]
        @errors.raise_at(Names::ERR_CHAR_CLASS_RANGE_OUT_OF_ORDER, expr[:span_offset], expr[:span_length]) if first > last
        [[first, last]]
      end
    end
  end
end
