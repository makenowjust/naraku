# frozen_string_literal: true

module Kagura
  # The names of `\p{...}` and `\N{...}`, resolved when the pattern is
  # compiled, by the charset of the place.
  module Names
    class Unresolved < StandardError
      attr_reader :code

      def initialize(code)
        @code = code
        super("unresolved name (error #{code})")
      end
    end

    # The properties that the compat charsets of the encodings that are not of
    # Unicode may name. XPosixPunct is internal.
    POSIX_PROPS = (Naraku::Encoding.prop_lookup('Alpha')..Naraku::Encoding.prop_lookup('Punct')).to_a -
                  [Naraku::Encoding.prop_lookup('XPosixPunct')]

    # The scripts that the compat charsets of the Japanese encodings may name
    # besides the POSIX ones.
    JIS_SCRIPT_PROPS = %w[Latin Greek Cyrillic Hiragana Katakana Han].map { Naraku::Encoding.prop_lookup(it) }

    NEWLINE_PROP = Naraku::Encoding.prop_lookup('Newline')

    MAX_NAME_LENGTH = 256

    module_function

    # `[:char, char_prop]`, or `[:string, string_prop]`.
    def prop(enc, mode, name, string_escapes:, class_sets:)
      ascii = ascii_name(enc, name) or raise Unresolved, Naraku::ErrorCode::INVALID_CHAR_PROP_NAME_IN_PATTERN
      prop =
        begin
          Naraku::Encoding.prop_name_lookup(ascii)
        rescue Naraku::Error
          raise Unresolved, Naraku::ErrorCode::INVALID_CHAR_PROP_NAME_IN_PATTERN
        end
      kind = prop.kind
      number = kind == :char ? prop.char_prop : prop.string_prop

      if kind == :char
        raise Unresolved, Naraku::ErrorCode::UNSUPPORTED_CHAR_PROPERTY_IN_PATTERN unless char_prop_allowed?(enc, mode, number)
      else
        raise Unresolved, Naraku::ErrorCode::STRING_ESCAPES_REQUIRED unless string_escapes
        raise Unresolved, Naraku::ErrorCode::CLASS_SETS_REQUIRED unless class_sets
        raise Unresolved, Naraku::ErrorCode::UNSUPPORTED_CHAR_PROPERTY_IN_PATTERN unless string_prop_available?(enc, mode, number)
      end
      [kind, number]
    end

    # As Ruby does. Newline is internal.
    def char_prop_allowed?(enc, mode, char_prop)
      return char_prop != NEWLINE_PROP if mode == :consistent || enc.unicode?
      return true if POSIX_PROPS.include?(char_prop)

      enc.compat_jis_script_names? && JIS_SCRIPT_PROPS.include?(char_prop)
    end

    def string_prop_available?(enc, mode, string_prop)
      enc.string_prop_strings(string_prop, mode:)
      true
    rescue Naraku::Error
      false
    end

    # `[:char, [code]]`, or `[:sequence, codes]`.
    def char_name(enc, mode, name, string_escapes:)
      ascii = ascii_name(enc, name) or raise Unresolved, Naraku::ErrorCode::INVALID_CHAR_NAME_IN_PATTERN
      kind, codes = char_name_lookup(enc, mode, ascii)
      raise Unresolved, Naraku::ErrorCode::STRING_ESCAPES_REQUIRED if kind == :sequence && !string_escapes

      [kind, codes]
    end

    LOOKUP_ERRORS = {
      Naraku::ErrorCode::INVALID_CHAR_NAME => Naraku::ErrorCode::INVALID_CHAR_NAME_IN_PATTERN,
      Naraku::ErrorCode::CHAR_NAME_NOT_IN_ENCODING => Naraku::ErrorCode::CHAR_NAME_NOT_IN_ENCODING_IN_PATTERN,
      Naraku::ErrorCode::UNSUPPORTED_ENCODING => Naraku::ErrorCode::UNSUPPORTED_CHAR_NAME_IN_PATTERN,
    }.freeze

    def char_name_lookup(enc, mode, ascii)
      char_name = enc.char_name_lookup(ascii, mode:)
      [char_name.kind, char_name.codes]
    rescue Naraku::Error => e
      raise Unresolved, LOOKUP_ERRORS.fetch(e.code)
    end

    # `nil` if the name has a character out of ASCII, or is too long.
    def ascii_name(enc, name)
      bytes = name.b
      out = +''.b
      pos = 0
      while pos < bytes.bytesize
        char = enc.next_char(bytes.byteslice(pos, bytes.bytesize - pos))
        return nil unless char.status == :valid && char.code < 0x80 && out.bytesize < MAX_NAME_LENGTH

        out << char.code
        pos += char.len
      end
      out
    end
  end
end
