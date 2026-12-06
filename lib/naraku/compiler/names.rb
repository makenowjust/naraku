# frozen_string_literal: true

module Naraku
  class Compiler
    # The names written in a pattern: the properties of `\p{...}` and the
    # characters of `\N{...}`. The parser leaves them as they are written;
    # the compiler resolves them by the charset of the place, in the encoding
    # it compiles for (`Naraku::Internal.lookup_prop_name` and
    # `.lookup_char_name`), and gives their errors at the names. It is
    # translated to C (kikyo/README.md).
    class Names # :nodoc:
      # @rbs!
      #   # The property that a name names: its kind, and the property of
      #   # characters or of strings.
      #   %a{fields: kind number}
      #   type prop_name = [C::prop_name_kind_t, u32]
      #
      #   # The characters that a name names: its kind, and their codes.
      #   %a{fields: kind codes}
      #   type char_name = [C::char_name_kind_t, Array[u32]]

      # @rbs @enc: C::Encoding

      #: (C::Encoding enc) -> void
      def initialize(enc)
        @enc = enc
      end

      # The property of `\p{...}` whose name is `name`, written at
      # `name_offset` and `name_length` bytes long: `[C::PROP_NAME_CHAR,
      # char_prop]`, or `[C::PROP_NAME_STRING, string_prop]` (only under both
      # `(*string_escapes)` and `(*class_sets)`).
      #
      #: (String name, usize name_offset, usize name_length, C::charset_mode_t mode, bool class_sets, bool string_escapes) -> prop_name
      def prop(name, name_offset, name_length, mode, class_sets, string_escapes)
        found = Internal.lookup_prop_name(@enc, mode, class_sets, string_escapes, name)
        [found[:kind], found[:kind] == C::PROP_NAME_CHAR ? found[:char_prop] : found[:string_prop]]
      rescue C::Error => e
        raise PatternError.new(e.code, name_offset, name_length)
      end

      # The characters of `\N{...}` whose name is `name`, written at
      # `name_offset` and `name_length` bytes long: `[C::CHAR_NAME_CHAR,
      # [code]]`, or `[C::CHAR_NAME_SEQUENCE, codes]` (a named character
      # sequence, only under `(*string_escapes)`).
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

      # An end of a range of a class given by `\N{...}` whose name is `name`,
      # written at `name_offset` and `name_length` bytes long: one character
      # (a named character sequence is not an end of a range).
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
