# frozen_string_literal: true

module ReferenceMatcher
  # The names written in a pattern: the properties of `\p{...}` and the
  # characters of `\N{...}`. The parser leaves them as they are written; they
  # are resolved when the pattern is compiled, by the charset of the place.
  module Names
    # The error codes of the names (`NK_ERR_*` of `naraku_error.h`).
    ERR_INVALID_CHAR_PROP_NAME = 342
    ERR_UNSUPPORTED_CHAR_PROPERTY = 343
    ERR_CLASS_SETS_REQUIRED = 427
    ERR_INVALID_CHAR_NAME = 452
    ERR_CHAR_NAME_NOT_IN_ENCODING = 453
    ERR_UNSUPPORTED_CHAR_NAME = 454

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
    # `[:char, char_prop]`, or `[:string, string_prop]` (only under
    # `(*class_sets)`). `name` is in the encoding of the pattern.
    def prop(enc, mode, class_sets, name)
      ascii = ascii_name(enc, name) or raise Unresolved, ERR_INVALID_CHAR_PROP_NAME
      kind, number =
        begin
          Naraku::Encoding.prop_name_lookup(ascii)
        rescue Naraku::Error
          raise Unresolved, ERR_INVALID_CHAR_PROP_NAME
        end

      if kind == :char
        raise Unresolved, ERR_UNSUPPORTED_CHAR_PROPERTY unless char_prop_allowed?(enc, mode, number)
      else
        raise Unresolved, ERR_CLASS_SETS_REQUIRED unless class_sets
        raise Unresolved, ERR_UNSUPPORTED_CHAR_PROPERTY unless string_prop_available?(enc, mode, number)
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

      enc.flags.anybits?(Naraku::Encoding::FLAG_COMPAT_JIS_SCRIPT_NAMES) && JIS_SCRIPT_PROPS.include?(char_prop)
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
    # only under `(*class_sets)`). `name` is in the encoding of the pattern.
    def char_name(enc, mode, class_sets, name)
      ascii = ascii_name(enc, name) or raise Unresolved, ERR_INVALID_CHAR_NAME
      kind, codes = char_name_lookup(enc, mode, ascii)
      raise Unresolved, ERR_CLASS_SETS_REQUIRED if kind == :sequence && !class_sets

      [kind, codes]
    end

    # The errors of the lookup of `Naraku::Encoding#char_name_lookup`, by their
    # messages, and the errors of the pattern for them.
    LOOKUP_ERRORS = {
      820 => ERR_INVALID_CHAR_NAME, # an unknown name
      821 => ERR_CHAR_NAME_NOT_IN_ENCODING, # a character without a code in the charset
      801 => ERR_UNSUPPORTED_CHAR_NAME, # a compat charset of an encoding not of Unicode
    }.transform_keys { |code| Naraku.error_message(code) }.freeze

    def char_name_lookup(enc, mode, ascii)
      enc.char_name_lookup(ascii, mode:)
    rescue Naraku::Error => e
      raise Unresolved, LOOKUP_ERRORS.fetch(e.message)
    end

    # The name as ASCII bytes, or `nil` if it has a character out of ASCII
    # (or an invalid sequence), or is too long.
    def ascii_name(enc, name)
      bytes = name.b
      out = +''.b
      pos = 0
      while pos < bytes.bytesize
        status, len, code, = enc.next_char(bytes.byteslice(pos, bytes.bytesize - pos))
        return nil unless status == :valid && code < 0x80 && out.bytesize < MAX_NAME_LENGTH

        out << code
        pos += len
      end
      out
    end
  end
end
