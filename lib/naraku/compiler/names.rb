# frozen_string_literal: true

module Naraku
  class Compiler
    # The names of `\p{...}` and `\N{...}`, which the parser leaves as written
    # and the compiler resolves in the encoding it compiles for.
    # @nodoc
    class Names
      # @rbs!
      #   # @kikyo fields: kind number
      #   type prop_name = [C::prop_name_kind_t, u32]
      #
      #   # @kikyo fields: kind codes
      #   type char_name = [C::char_name_kind_t, Array[u32]]

      # @rbs @enc: C::Encoding

      #: (C::Encoding enc) -> void
      def initialize(enc)
        @enc = enc
      end

      # A property of strings is named only under both `(*string_escapes)` and
      # `(*class_sets)`.
      #
      # @kikyo c_ext
      #: (String name, usize name_offset, usize name_length, C::charset_mode_t mode, bool class_sets, bool string_escapes) -> prop_name
      def prop(name, name_offset, name_length, mode, class_sets, string_escapes)
        found = C.encoding_prop_name_lookup(@enc, mode, name)
        if found[:kind] == C::PROP_NAME_STRING
          raise PatternError.new(C::ERR_STRING_ESCAPES_REQUIRED, name_offset, name_length) unless string_escapes
          raise PatternError.new(C::ERR_CLASS_SETS_REQUIRED, name_offset, name_length) unless class_sets
        end
        [found[:kind], found[:kind] == C::PROP_NAME_CHAR ? found[:char_prop] : found[:string_prop]]
      rescue C::Error => e
        raise PatternError.new(prop_error_in_pattern(e.code), name_offset, name_length)
      end

      # A named character sequence is named only under `(*string_escapes)`.
      #
      # @kikyo c_ext
      #: (String name, usize name_offset, usize name_length, C::charset_mode_t mode, bool string_escapes) -> char_name
      def char_name(name, name_offset, name_length, mode, string_escapes)
        found = C.encoding_char_name_lookup(@enc, mode, name)
        raise PatternError.new(C::ERR_STRING_ESCAPES_REQUIRED, name_offset, name_length) if found[:kind] == C::CHAR_NAME_SEQUENCE && !string_escapes

        [found[:kind], found[:codes]]
      rescue C::Error => e
        raise PatternError.new(char_name_error_in_pattern(e.code), name_offset, name_length)
      end

      # @kikyo c_ext
      #: (String name, usize name_offset, usize name_length, C::charset_mode_t mode, bool string_escapes) -> u32
      def range_end(name, name_offset, name_length, mode, string_escapes)
        kind, codes = char_name(name, name_offset, name_length, mode, string_escapes)
        raise PatternError.new(C::ERR_INVALID_CHAR_CLASS_RANGE, name_offset, name_length) unless kind == C::CHAR_NAME_CHAR

        codes.first
      end

      private

      #: (C::error_t code) -> C::error_t
      def prop_error_in_pattern(code)
        case code
        when C::ERR_INVALID_CHAR_PROP_NAME then C::ERR_INVALID_CHAR_PROP_NAME_IN_PATTERN
        when C::ERR_UNSUPPORTED_CHAR_PROPERTY then C::ERR_UNSUPPORTED_CHAR_PROPERTY_IN_PATTERN
        else code
        end
      end

      #: (C::error_t code) -> C::error_t
      def char_name_error_in_pattern(code)
        case code
        when C::ERR_INVALID_CHAR_NAME then C::ERR_INVALID_CHAR_NAME_IN_PATTERN
        when C::ERR_CHAR_NAME_NOT_IN_ENCODING then C::ERR_CHAR_NAME_NOT_IN_ENCODING_IN_PATTERN
        when C::ERR_UNSUPPORTED_ENCODING then C::ERR_UNSUPPORTED_CHAR_NAME_IN_PATTERN
        else code
        end
      end
    end
  end
end
