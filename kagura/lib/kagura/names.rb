# frozen_string_literal: true

module Kagura
  # The names written in a pattern: the properties of `\p{...}` and the
  # characters of `\N{...}`. The parser leaves them as they are written; they
  # are resolved when the pattern is compiled, by the charset of the place.
  module Names
    # A name that cannot be resolved, with the error code of the pattern.
    class Unresolved < StandardError
      attr_reader :error_code

      def initialize(error_code)
        @error_code = error_code
        super("unresolved name (error #{error_code})")
      end
    end

    # The properties of the POSIX brackets, which the compat charsets of the
    # encodings that are not of Unicode may name: from Alpha to Punct, but
    # XPosixPunct (the property of `[[:punct:]]`, internal).
    POSIX_PROPS = (Naraku::Encoding.prop_lookup('Alpha')..Naraku::Encoding.prop_lookup('Punct')).to_a -
                  [Naraku::Encoding.prop_lookup('XPosixPunct')]

    # The scripts that the compat charsets of the Japanese encodings may name
    # besides the POSIX ones.
    JIS_SCRIPT_PROPS = %w[Latin Greek Cyrillic Hiragana Katakana Han].map { Naraku::Encoding.prop_lookup(it) }

    NEWLINE_PROP = Naraku::Encoding.prop_lookup('Newline')

    # The longest name looked up (a longer one is unknown).
    MAX_NAME_LENGTH = 256

    module_function

    # The property of `\p{name}` at a place of the charset of `mode`:
    # `[:char, char_prop]`, or `[:string, string_prop]` (only under both
    # `(*string_escapes)` and `(*class_sets)`, the switches of the place).
    # `name` is in the encoding of the pattern.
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

    # Whether the charset may name the property of characters `char_prop`
    # (as Ruby does):
    #
    # - the consistent mode, and the compat mode of an encoding of Unicode:
    #   all the names of Unicode, but Newline (internal);
    # - the compat mode of the Japanese encodings: the POSIX names, and Latin,
    #   Greek, Cyrillic, Hiragana, Katakana and Han;
    # - the compat mode of the other encodings: the POSIX names.
    def char_prop_allowed?(enc, mode, char_prop)
      return char_prop != NEWLINE_PROP if mode == :consistent || enc.unicode?
      return true if POSIX_PROPS.include?(char_prop)

      enc.compat_jis_script_names? && JIS_SCRIPT_PROPS.include?(char_prop)
    end

    # Whether the charset has the strings of the property of strings (not the
    # compat mode of an encoding that is not of Unicode).
    def string_prop_available?(enc, mode, string_prop)
      enc.string_prop_strings(string_prop, mode:)
      true
    rescue Naraku::Error
      false
    end

    # The characters of `\N{name}` at a place of the charset of `mode`:
    # `[:char, [code]]`, or `[:sequence, codes]` (a named character sequence,
    # only under `(*string_escapes)`, the switch of the place). `name` is in
    # the encoding of the pattern.
    def char_name(enc, mode, name, string_escapes:)
      ascii = ascii_name(enc, name) or raise Unresolved, Naraku::ErrorCode::INVALID_CHAR_NAME_IN_PATTERN
      kind, codes = char_name_lookup(enc, mode, ascii)
      raise Unresolved, Naraku::ErrorCode::STRING_ESCAPES_REQUIRED if kind == :sequence && !string_escapes

      [kind, codes]
    end

    # The errors of the lookup of `Naraku::Encoding#char_name_lookup`, by their
    # codes, and the errors of the pattern for them.
    LOOKUP_ERRORS = {
      # an unknown name
      Naraku::ErrorCode::INVALID_CHAR_NAME => Naraku::ErrorCode::INVALID_CHAR_NAME_IN_PATTERN,
      # a character without a code in the charset
      Naraku::ErrorCode::CHAR_NAME_NOT_IN_ENCODING => Naraku::ErrorCode::CHAR_NAME_NOT_IN_ENCODING_IN_PATTERN,
      # a compat charset of an encoding not of Unicode
      Naraku::ErrorCode::UNSUPPORTED_ENCODING => Naraku::ErrorCode::UNSUPPORTED_CHAR_NAME_IN_PATTERN,
    }.freeze

    def char_name_lookup(enc, mode, ascii)
      char_name = enc.char_name_lookup(ascii, mode:)
      [char_name.kind, char_name.codes]
    rescue Naraku::Error => e
      raise Unresolved, LOOKUP_ERRORS.fetch(e.code)
    end

    # The name as ASCII bytes, or `nil` if it has a character out of ASCII
    # (or an invalid sequence), or is too long.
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
