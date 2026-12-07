# frozen_string_literal: true

module Naraku
  # The errors of the C API.
  Error = C::Error

  # An error that a function of the C API returns (`nk_error_t`), which a
  # function of `Naraku::C` raises. Its message is the one of the code
  # (`nk_error_message`).
  class Error
    CATEGORIES = {
      C::ERROR_CATEGORY_SUCCESS => :success, C::ERROR_CATEGORY_RESOURCE => :resource,
      C::ERROR_CATEGORY_INTERNAL => :internal, C::ERROR_CATEGORY_API_MISUSE => :api_misuse,
      C::ERROR_CATEGORY_PATTERN => :pattern, C::ERROR_CATEGORY_LIMIT => :limit, C::ERROR_CATEGORY_INPUT => :input
    }.freeze
    private_constant :CATEGORIES

    ##
    # :attr_reader: code
    #
    # The code of the error (a value of `Naraku::ErrorCode`), or `nil` for an
    # error raised without one.

    # The error of the code `code` (a value of `Naraku::ErrorCode`).
    def self.from_code(code)
      error = new(C.error_message(code))
      error.instance_variable_set(:@code, code)
      error
    end

    # The category of the error (`nk_error_category`), as a Symbol:
    # `:resource`, `:internal`, `:api_misuse`, `:pattern`, `:limit` or
    # `:input`. `nil` for an error without a code.
    def category
      code && CATEGORIES[C.error_category(code)]
    end
  end

  # An error of parsing a pattern, which `Naraku.parse` and
  # `Naraku.parse_light` raise.
  #
  # Its message is the one of the code with the place, as
  # `invalid group name (at span 3...5)`. For a pattern of the printable ASCII
  # characters in an encoding whose characters are one byte at least, the
  # message goes on with the pattern and a line that marks the place under it.
  class ParseError < Error
    # The pattern that has the error, as given to the parser.
    attr_reader :pattern

    # The encoding of the pattern (a `Naraku::Encoding`).
    attr_reader :enc

    # The place of the error in the pattern, in bytes.
    attr_reader :offset, :length

    # The warnings found up to the error (an Array of `Naraku::Warning`).
    attr_reader :warnings

    # The execution settings read up to the error, as
    # `Naraku::ParseResult#execution_settings` has them. Empty for an error of
    # `Naraku.parse_light`.
    attr_reader :execution_settings

    # The limits of reading the pattern (a `Naraku::PatternLimits`) up to the
    # error, as `Naraku::ParseResult#limits` has them. `nil` for an error of
    # `Naraku.parse_light`.
    attr_reader :limits

    # All the errors that `Naraku.parse_light` found with `recovers_errors`,
    # in the order of their places, this error among them. Empty otherwise.
    attr_reader :errors

    # The error of the code `code` at the place of `length` bytes from the
    # byte `offset` of the pattern `pattern` in the encoding `enc`.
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

  # The codes of the errors (`nk_error_t`) by their names.
  module ErrorCode
    # The error codes by their names without `NK_ERR_`.
    C.constants.grep(/\AERR_/).each { const_set(it.to_s.delete_prefix('ERR_'), C.const_get(it)) }
  end

  # The codes of the warnings (`nk_warning_t`) by their names.
  module WarningCode
    # The warning codes by their names without `NK_WARN_`.
    C.constants.grep(/\AWARN_/).each { const_set(it.to_s.delete_prefix('WARN_'), C.const_get(it)) }
  end

  # A warning of parsing a pattern (`nk_parser_warning_t`).
  Warning = Data.define(:code, :offset, :length)

  class Warning
    ##
    # :attr_reader: code
    #
    # The code of the warning (a value of `Naraku::WarningCode`).

    ##
    # :attr_reader: offset
    #
    # The offset of the place of the warning in the pattern, in bytes.

    ##
    # :attr_reader: length
    #
    # The length of the place of the warning in the pattern, in bytes.

    # The message of the code of the warning (`nk_warning_message`).
    def message
      C.warning_message(code)
    end
  end
end
