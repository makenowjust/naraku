# frozen_string_literal: true

module Naraku
  class Error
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
end
