# frozen_string_literal: true

module Naraku
  # An error that a function of the C API returns (`nk_error_t`): its message
  # is the one of the code (`nk_error_message`), and `#error_code` is the
  # code. An error raised without a code (e.g., by Ruby code) has `nil` as
  # its `#error_code`. The superclass of `Naraku::ParseError`.
  class Error < StandardError
    # The code of the error that the C API returned (`nk_error_t`, an
    # Integer: a value of `Naraku::ErrorCode`), as a C caller gets it, or
    # `nil` for an error raised without one (e.g., by Ruby code). Its
    # category is `Naraku.error_category(error_code)`.
    attr_reader :error_code

    # The error of the code `error_code` that a function of the C API returned
    # (a function of `Naraku::C`), with the message of the code.
    def self.from_code(error_code) # :nodoc:
      error = new(C.error_message(error_code))
      error.instance_variable_set(:@error_code, error_code)
      error
    end
  end

  # An error of parsing a pattern, which `Naraku::Parser#parse` and
  # `Naraku::Parser#parse_light` raise: its code (`#error_code`), its place
  # in the pattern (`#offset` and `#length`, in bytes), and the parser
  # (`#parser`).
  #
  # Its message is the one of the code with the place, as
  # `invalid group name (at span 3...5)`, or `(at offset 13)` for an empty
  # place. For a pattern of the printable ASCII characters in an encoding
  # whose characters are one byte at least, the message goes on with the
  # pattern between `/`, and a line that marks the place under it.
  class ParseError < Error
    # The parser (`Naraku::Parser`) whose pattern (`Naraku::Parser#pattern`,
    # in `Naraku::Parser#enc`) has the error.
    attr_reader :parser

    # The place of the error in the pattern, in bytes: the offset of its
    # beginning, and its length (0 for an empty place, e.g., where a value is
    # missing).
    attr_reader :offset, :length

    # The error of the code `error_code` (an Integer, a value of
    # `Naraku::ErrorCode`) at the place of `length` bytes from the byte
    # `offset` of the pattern of `parser` (a `Naraku::Parser`), with its
    # message (see the class). `Naraku::Parser#parse` and
    # `Naraku::Parser#parse_light` make it from the error that the C API
    # returns and its place.
    def initialize(parser, error_code, offset, length)
      @parser = parser
      @error_code = error_code
      @offset = offset
      @length = length
      super(build_message(parser))
    end

    private

    def build_message(parser)
      err_msg = Naraku.error_message(@error_code)
      pattern = parser.pattern
      enc = parser.enc

      len = @length || 0
      span_end = @offset + len
      msg = if len.positive?
              "#{err_msg} (at span #{@offset}...#{span_end})"
            else
              "#{err_msg} (at offset #{@offset})"
            end
      shows_details =
        @offset && @offset >= 0 && enc.min_len == 1 && pattern&.each_byte&.all? { |b| (0x20...0x7F).include?(b) }

      if shows_details
        msg << "\n  /#{pattern}/\n"
        marker_len = (len.positive? ? len : 1) - 1
        msg << "   #{' ' * @offset}^#{'~' * marker_len}"
      end

      msg
    end
  end

  # The codes of the errors (`nk_error_t`) by their names, in `Naraku::ErrorCode`.
  module ErrorCode
    # Defines the error code `code` in `module`, by its name without `NK_ERR_`
    # (e.g., `Naraku::ErrorCode::KEEP_IN_LOOKAROUND`).
    C.constants.grep(/\AERR_/).each { const_set(it.to_s.delete_prefix('ERR_'), C.const_get(it)) }
  end

  # The codes of the warnings (`nk_warning_t`) by their names, in
  # `Naraku::WarningCode`: the values of `:warning` of `Naraku::Parser#warnings`,
  # whose messages `Naraku.warning_message` gives.
  module WarningCode
    # Defines the warning code `code` in `module`, by its name without `NK_WARN_`
    # (e.g., `Naraku::WarningCode::UNKNOWN_ESCAPE`).
    C.constants.grep(/\AWARN_/).each { const_set(it.to_s.delete_prefix('WARN_'), C.const_get(it)) }
  end
end
