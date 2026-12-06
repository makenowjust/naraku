# frozen_string_literal: true

module Naraku
  class Compiler
    # The names written in a pattern: the properties of `\p{...}` and the
    # characters of `\N{...}`. The parser leaves them as they are written;
    # the compiler resolves them by the charset of the place, in the encoding
    # it compiles for (`Naraku::Encoding#lookup_prop_name` and
    # `#lookup_char_name`), and gives their errors at the names. It is
    # translated to C (tools/lib/kikyo/README.md).
    class Names # :nodoc:
      # @rbs @enc: Encoding

      #: (Encoding enc) -> void
      def initialize(enc)
        @enc = enc
      end

      # The property of `\p{...}` whose name is `name`, written at
      # `name_offset` and `name_length` bytes long: `[:char, char_prop]`, or
      # `[:string, string_prop]` (only under both `(*string_escapes)` and
      # `(*class_sets)`).
      #
      #: (String name, usize name_offset, usize name_length, charset_mode mode, bool class_sets, bool string_escapes) -> Encoding::prop_name
      def prop(name, name_offset, name_length, mode, class_sets, string_escapes)
        @enc.lookup_prop_name(name, mode:, class_sets:, string_escapes:)
      rescue Naraku::Error => e
        raise PatternError.new(e.error_code, name_offset, name_length)
      end

      # The characters of `\N{...}` whose name is `name`, written at
      # `name_offset` and `name_length` bytes long: `[:char, [code]]`, or
      # `[:sequence, codes]` (a named character sequence, only under
      # `(*string_escapes)`).
      #
      #: (String name, usize name_offset, usize name_length, charset_mode mode, bool string_escapes) -> Encoding::char_name
      def char_name(name, name_offset, name_length, mode, string_escapes)
        @enc.lookup_char_name(name, mode:, string_escapes:)
      rescue Naraku::Error => e
        raise PatternError.new(e.error_code, name_offset, name_length)
      end

      # An end of a range of a class given by `\N{...}` whose name is `name`,
      # written at `name_offset` and `name_length` bytes long: one character
      # (a named character sequence is not an end of a range).
      #
      #: (String name, usize name_offset, usize name_length, charset_mode mode, bool string_escapes) -> u32
      def range_end(name, name_offset, name_length, mode, string_escapes)
        kind, codes = char_name(name, name_offset, name_length, mode, string_escapes)
        raise PatternError.new(ErrorCode::INVALID_CHAR_CLASS_RANGE, name_offset, name_length) unless kind == :char

        codes.first
      end
    end
  end
end
