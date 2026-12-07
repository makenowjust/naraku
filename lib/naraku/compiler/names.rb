# frozen_string_literal: true

module Naraku
  class Compiler
    # The names of `\p{...}` and `\N{...}`, which the parser leaves as written
    # and the compiler resolves in the encoding it compiles for.
    class Names # :nodoc:
      # @rbs!
      #   %a{fields: kind number}
      #   type prop_name = [C::prop_name_kind_t, u32]
      #
      #   %a{fields: kind codes}
      #   type char_name = [C::char_name_kind_t, Array[u32]]

      # @rbs @enc: C::Encoding

      #: (C::Encoding enc) -> void
      def initialize(enc)
        @enc = enc
      end

      # A property of strings is named only under both `(*string_escapes)` and
      # `(*class_sets)`.
      #
      #: (String name, usize name_offset, usize name_length, C::charset_mode_t mode, bool class_sets, bool string_escapes) -> prop_name
      def prop(name, name_offset, name_length, mode, class_sets, string_escapes)
        found = Internal.lookup_prop_name(@enc, mode, class_sets, string_escapes, name)
        [found[:kind], found[:kind] == C::PROP_NAME_CHAR ? found[:char_prop] : found[:string_prop]]
      rescue C::Error => e
        raise PatternError.new(e.code, name_offset, name_length)
      end

      # A named character sequence is named only under `(*string_escapes)`.
      #
      #: (String name, usize name_offset, usize name_length, C::charset_mode_t mode, bool string_escapes) -> char_name
      def char_name(name, name_offset, name_length, mode, string_escapes)
        found = Internal.lookup_char_name(@enc, mode, string_escapes, name)
        # The number of the codes, and then the codes.
        string = found[:string]
        [found[:kind], string[1, string[0]]]
      rescue C::Error => e
        raise PatternError.new(e.code, name_offset, name_length)
      end

      # An end of a range of a class given by `\N{...}`, which cannot be a named
      # character sequence.
      #
      #: (String name, usize name_offset, usize name_length, C::charset_mode_t mode, bool string_escapes) -> u32
      def range_end(name, name_offset, name_length, mode, string_escapes)
        kind, codes = char_name(name, name_offset, name_length, mode, string_escapes)
        raise PatternError.new(C::ERR_INVALID_CHAR_CLASS_RANGE, name_offset, name_length) unless kind == C::CHAR_NAME_CHAR

        codes.first
      end
    end
  end
end
