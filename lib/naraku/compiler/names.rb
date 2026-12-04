# frozen_string_literal: true

module Naraku
  class Compiler
    # The names written in a pattern: the properties of `\p{...}` and the
    # characters of `\N{...}`. The parser leaves them as they are written;
    # the compiler resolves them by the charset of the place, in the encoding
    # it compiles for.
    class Names # :nodoc:
      # The error codes of the names (`NK_ERR_*` of `naraku/error.h`).
      ERR_INVALID_CHAR_PROP_NAME = 342
      ERR_UNSUPPORTED_CHAR_PROPERTY = 343
      ERR_CLASS_SETS_REQUIRED = 427
      ERR_STRING_ESCAPES_REQUIRED = 428
      ERR_INVALID_CHAR_NAME = 452
      ERR_CHAR_NAME_NOT_IN_ENCODING = 453
      ERR_UNSUPPORTED_CHAR_NAME = 454
      ERR_INVALID_CHAR_CLASS_RANGE = 421
      ERR_CHAR_CLASS_RANGE_OUT_OF_ORDER = 422

      # The properties of the POSIX brackets, which the compat charsets of the
      # encodings that are not of Unicode may name: from Alpha to Punct, but
      # XPosixPunct (the property of `[[:punct:]]`, internal).
      POSIX_PROPS = (Encoding.prop_lookup('Alpha')..Encoding.prop_lookup('Punct')).to_a -
                    [Encoding.prop_lookup('XPosixPunct')]

      # The scripts that the compat charsets of the Japanese encodings may name
      # besides the POSIX ones.
      JIS_SCRIPT_PROPS = %w[Latin Greek Cyrillic Hiragana Katakana Han].map { Encoding.prop_lookup(it) }

      NEWLINE_PROP = Encoding.prop_lookup('Newline')

      # The longest name looked up (a longer one is unknown).
      MAX_NAME_LENGTH = 256

      # The errors of `Naraku::Encoding#char_name_lookup`, by their messages,
      # and the errors of the pattern for them.
      LOOKUP_ERRORS = {
        820 => ERR_INVALID_CHAR_NAME, # an unknown name
        821 => ERR_CHAR_NAME_NOT_IN_ENCODING, # a character without a code in the charset
        801 => ERR_UNSUPPORTED_CHAR_NAME, # a compat charset of an encoding not of Unicode
      }.transform_keys { |code| Naraku.error_message(code) }.freeze

      def initialize(enc, errors)
        @enc = enc
        @errors = errors
      end

      # The property of `\p{...}` (the node or the class item `written`):
      # `[:char, char_prop]`, or `[:string, string_prop]` (only under both
      # `(*string_escapes)` and `(*class_sets)`).
      def prop(written, mode, class_sets, string_escapes)
        span = [written[:name_offset], written[:name_length]]
        ascii = ascii_name(written[:name]) or @errors.raise_at(ERR_INVALID_CHAR_PROP_NAME, *span)
        kind, number =
          begin
            Encoding.prop_name_lookup(ascii)
          rescue Naraku::Error
            @errors.raise_at(ERR_INVALID_CHAR_PROP_NAME, *span)
          end
        if kind == :char
          @errors.raise_at(ERR_UNSUPPORTED_CHAR_PROPERTY, *span) unless char_prop_allowed?(mode, number)
        else
          @errors.raise_at(ERR_STRING_ESCAPES_REQUIRED, *span) unless string_escapes
          @errors.raise_at(ERR_CLASS_SETS_REQUIRED, *span) unless class_sets
          @errors.raise_at(ERR_UNSUPPORTED_CHAR_PROPERTY, *span) unless string_prop_available?(mode, number)
        end
        [kind, number]
      end

      # The characters of `\N{...}` (the node or the class item `written`):
      # `[:char, [code]]`, or `[:sequence, codes]` (a named character
      # sequence, only under `(*string_escapes)`).
      def char_name(written, mode, string_escapes)
        char_name_at(written[:name], [written[:name_offset], written[:name_length]], mode, string_escapes)
      end

      # An end of a range of a class given by `\N{...}`: one character.
      def range_end(range, which, mode, string_escapes)
        name = range[:"#{which}_name"]
        span = [range[:"#{which}_name_offset"], range[:"#{which}_name_length"]]
        kind, codes = char_name_at(name, span, mode, string_escapes)
        @errors.raise_at(ERR_INVALID_CHAR_CLASS_RANGE, *span) unless kind == :char
        codes[0]
      end

      private

      def char_name_at(name, span, mode, string_escapes)
        ascii = ascii_name(name) or @errors.raise_at(ERR_INVALID_CHAR_NAME, *span)
        kind, codes =
          begin
            @enc.char_name_lookup(ascii, mode:)
          rescue Naraku::Error => e
            @errors.raise_at(LOOKUP_ERRORS.fetch(e.message), *span)
          end
        @errors.raise_at(ERR_STRING_ESCAPES_REQUIRED, *span) if kind == :sequence && !string_escapes
        [kind, codes]
      end

      # Whether the charset may name the property of characters `char_prop`
      # (as Ruby does): all the names of Unicode but Newline (internal) in
      # the consistent mode and in the compat mode of an encoding of Unicode;
      # the POSIX names, and in the compat mode of the Japanese encodings the
      # scripts of JIS, in the others.
      def char_prop_allowed?(mode, char_prop)
        return char_prop != NEWLINE_PROP if mode == :consistent || @enc.unicode?
        return true if POSIX_PROPS.include?(char_prop)

        @enc.flags.anybits?(Encoding::FLAG_COMPAT_JIS_SCRIPT_NAMES) && JIS_SCRIPT_PROPS.include?(char_prop)
      end

      def string_prop_available?(mode, string_prop)
        @enc.string_prop_strings(string_prop, mode:)
        true
      rescue Naraku::Error
        false
      end

      # The name as ASCII bytes, or `nil` if it has a character out of ASCII
      # (or an invalid sequence), or is too long.
      def ascii_name(name)
        bytes = name.b
        out = +''.b
        pos = 0
        while pos < bytes.bytesize
          status, len, code, = @enc.next_char(bytes.byteslice(pos, bytes.bytesize - pos))
          return nil unless status == :valid && code < 0x80 && out.bytesize < MAX_NAME_LENGTH

          out << code
          pos += len
        end
        out
      end
    end
  end
end
