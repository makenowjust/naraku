# frozen_string_literal: true

module Naraku
  # The errors of the C API: `Naraku::C::Error`, which a function of
  # `Naraku::C` raises for the error code that its function in C returns,
  # with the methods of the API added to it here.
  Error = C::Error

  # An error that a function of the C API returns (`nk_error_t`), which a
  # function of `Naraku::C` raises (`Naraku::Error`): its message is the one
  # of the code (`nk_error_message`), `#code` is the code, and `#category`
  # its category. An error raised without a code (e.g., by Ruby code) has
  # `nil` as its `#code`. The superclass of `Naraku::ParseError`.
  class Error
    # The names of the categories of the errors (`nk_error_category_t`), by
    # their values.
    CATEGORIES = {
      C::ERROR_CATEGORY_SUCCESS => :success, C::ERROR_CATEGORY_RESOURCE => :resource,
      C::ERROR_CATEGORY_INTERNAL => :internal, C::ERROR_CATEGORY_API_MISUSE => :api_misuse,
      C::ERROR_CATEGORY_PATTERN => :pattern, C::ERROR_CATEGORY_LIMIT => :limit, C::ERROR_CATEGORY_INPUT => :input
    }.freeze
    private_constant :CATEGORIES

    ##
    # :attr_reader: code
    #
    # The code of the error that the C API returned (`nk_error_t`, an
    # Integer: a value of `Naraku::ErrorCode`), as a C caller gets it, or
    # `nil` for an error raised without one (e.g., by Ruby code).

    # The error of the code `code` (an Integer, a value of
    # `Naraku::ErrorCode`), as a function of the C API returns it: its message
    # is the one of the code (`nk_error_message`).
    def self.from_code(code)
      error = new(C.error_message(code))
      error.instance_variable_set(:@code, code)
      error
    end

    # The category of the error, told by the range of its code
    # (`nk_error_category`, whose `nk_error_category_t` it names without
    # `NK_ERROR_CATEGORY_`), as a Symbol: `:resource`, `:internal`,
    # `:api_misuse`, `:pattern`, `:limit` or `:input` (and `:success` for the
    # code 0, which is not of an error). `nil` for an error without a code.
    def category
      code && CATEGORIES[C.error_category(code)]
    end
  end

  # An error of parsing a pattern, which `Naraku.parse` and
  # `Naraku.parse_light` raise: its code (`#code`), its place in the
  # pattern (`#offset` and `#length`, in bytes), the pattern and its encoding
  # (`#pattern`, `#enc`), and what the parser read up to the error
  # (`#warnings`, `#execution_settings`, `#limits`).
  #
  # Its message is the one of the code with the place, as
  # `invalid group name (at span 3...5)`, or `(at offset 13)` for an empty
  # place. For a pattern of the printable ASCII characters in an encoding
  # whose characters are one byte at least, the message goes on with the
  # pattern between `/`, and a line that marks the place under it.
  class ParseError < Error
    # The pattern that has the error (a String), as given to the parser.
    attr_reader :pattern

    # The encoding of the pattern (a `Naraku::Encoding`), as given to the
    # parser.
    attr_reader :enc

    # The place of the error in the pattern, in bytes: the offset of its
    # beginning, and its length (0 for an empty place, e.g., where a value is
    # missing).
    attr_reader :offset, :length

    # The warnings found up to the error (an Array of `Naraku::Warning`), in
    # the order they are found.
    attr_reader :warnings

    # The execution settings written at the head of the pattern that were
    # read up to the error, as `Naraku::ParseResult#execution_settings` has
    # them (as `nk_parser_execution_settings` gives them after an error).
    # Empty for an error of `Naraku.parse_light`.
    attr_reader :execution_settings

    # The limits of reading the pattern (a `Naraku::PatternLimits`): the given
    # ones, each lowered by the one written at the head of the pattern that
    # was read up to the error, as `Naraku::ParseResult#limits` has them.
    # `nil` for an error of `Naraku.parse_light`, and for an error made
    # without them.
    attr_reader :limits

    # All the errors that `Naraku.parse_light` found with `recovers_errors`,
    # reading on after the errors that keep the structure of the pattern (an
    # Array of `Naraku::ParseError`, in the order of their places; this error
    # is the first one found, which is one of them). Empty without
    # `recovers_errors`, and for an error of `Naraku.parse`.
    attr_reader :errors

    # The error of the code `code` (an Integer, a value of
    # `Naraku::ErrorCode`) at the place of `length` bytes from the byte
    # `offset` of the pattern `pattern` (a String) in the encoding `enc`
    # (a `Naraku::Encoding`), with its message (see the class), and with what
    # the parser read up to the error (`warnings`, `execution_settings`,
    # `limits` and `errors`, as the attributes of their names).
    # `Naraku.parse` and `Naraku.parse_light` make it from the error that the
    # C API returns and its place.
    def initialize(code, offset, length, pattern:, enc:, warnings: [], execution_settings: {}, limits: nil, errors: [])
      @code = code
      @offset = offset
      @length = length
      @pattern = pattern
      @enc = enc
      @warnings = warnings
      @execution_settings = execution_settings
      @limits = limits
      @errors = errors
      super(build_message)
    end

    private

    def build_message
      err_msg = C.error_message(@code)

      len = @length || 0
      span_end = @offset + len
      msg = if len.positive?
              "#{err_msg} (at span #{@offset}...#{span_end})"
            else
              "#{err_msg} (at offset #{@offset})"
            end
      shows_details =
        @offset && @offset >= 0 && @enc.min_len == 1 && @pattern&.each_byte&.all? { |b| (0x20...0x7F).include?(b) }

      if shows_details
        msg << "\n  /#{@pattern}/\n"
        marker_len = (len.positive? ? len : 1) - 1
        msg << "   #{' ' * @offset}^#{'~' * marker_len}"
      end

      msg
    end
  end

  # The codes of the errors (`nk_error_t`) by their names, in
  # `Naraku::ErrorCode`: the values of `Naraku::Error#code`.
  module ErrorCode
    # Defines the error code `code` in `module`, by its name without `NK_ERR_`
    # (e.g., `Naraku::ErrorCode::KEEP_IN_LOOKAROUND`).
    C.constants.grep(/\AERR_/).each { const_set(it.to_s.delete_prefix('ERR_'), C.const_get(it)) }
  end

  # The codes of the warnings (`nk_warning_t`) by their names, in
  # `Naraku::WarningCode`: the values of `Naraku::Warning#code`.
  module WarningCode
    # Defines the warning code `code` in `module`, by its name without `NK_WARN_`
    # (e.g., `Naraku::WarningCode::UNKNOWN_ESCAPE`).
    C.constants.grep(/\AWARN_/).each { const_set(it.to_s.delete_prefix('WARN_'), C.const_get(it)) }
  end

  # A warning of parsing a pattern (`nk_parser_warning_t`), which is not an
  # exception: its code, and its place in the pattern. `Naraku.parse` and
  # `Naraku.parse_light` give the warnings of a pattern
  # (`Naraku::ParseResult#warnings`, `Naraku::ParseError#warnings`).
  Warning = Data.define(:code, :offset, :length)

  class Warning
    ##
    # :attr_reader: code
    #
    # The code of the warning (`nk_warning_t`, an Integer: a value of
    # `Naraku::WarningCode`).

    ##
    # :attr_reader: offset
    #
    # The offset of the beginning of the place of the warning in the pattern,
    # in bytes.

    ##
    # :attr_reader: length
    #
    # The length of the place of the warning in the pattern, in bytes.

    # The message of the warning, the one of its code (`nk_warning_message`):
    # a String.
    def message
      C.warning_message(code)
    end
  end
end
