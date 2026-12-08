# frozen_string_literal: true

module Naraku
  # The errors of the C API.
  Error = C::Error

  # An error that a function of the C API returns (`nk_error_t`).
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
    # `nil` for an error raised without a code.

    # The error of the code `code` (a value of `Naraku::ErrorCode`).
    def self.from_code(code)
      error = new(C.error_message(code))
      error.instance_variable_set(:@code, code)
      error
    end

    # The category of the error (`nk_error_category`) as a Symbol, or `nil` for
    # an error without a code.
    def category
      code && CATEGORIES[C.error_category(code)]
    end
  end

  module Diagnostics # :nodoc:
    # `message` with the place of `length` bytes from the byte `offset` of
    # `pattern`, as `Naraku::ParseError` shows it.
    def self.message(message, offset, length, pattern, enc)
      len = length || 0
      msg = len.positive? ? "#{message} (at span #{offset}...#{offset + len})" : "#{message} (at offset #{offset})"
      shows_details =
        offset && offset >= 0 && enc.min_len == 1 && pattern&.each_byte&.all? { |b| (0x20...0x7F).include?(b) }

      if shows_details
        msg << "\n  /#{pattern}/\n"
        msg << "   #{' ' * offset}^#{'~' * ((len.positive? ? len : 1) - 1)}"
      end

      msg
    end
  end
  private_constant :Diagnostics

  # An error of parsing a pattern. For a pattern of the printable ASCII
  # characters in an encoding whose characters are one byte at least, the
  # message also shows the pattern with a mark under the place.
  class ParseError < Error
    attr_reader :pattern

    # A `Naraku::Encoding`.
    attr_reader :enc

    # The place of the error in the pattern, in bytes.
    attr_reader :offset, :length

    # The warnings found up to the error.
    attr_reader :warnings

    # The execution settings read up to the error; empty for an error of
    # `Naraku.parse_light`.
    attr_reader :execution_settings

    # The limits of reading the pattern up to the error; `nil` for an error of
    # `Naraku.parse_light`.
    attr_reader :limits

    # All the errors that `Naraku.parse_light` found with `recovers_errors`,
    # this one among them; empty otherwise.
    attr_reader :errors

    # The error of `code` at `length` bytes from the byte `offset` of `pattern`.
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
      super(Diagnostics.message(C.error_message(code), offset, length, pattern, enc))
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

  # A warning of parsing a pattern (`nk_parser_warning_t`). Its message is in
  # the form of that of `Naraku::ParseError`.
  Warning = Data.define(:code, :offset, :length, :pattern, :enc)

  class Warning
    ##
    # :attr_reader: offset
    #
    # In bytes.

    ##
    # :attr_reader: length
    #
    # In bytes.

    ##
    # :attr_reader: enc
    #
    # A `Naraku::Encoding`.

    # The message of the code of the warning (`nk_warning_message`) with its
    # place in the pattern.
    def message = Diagnostics.message(C.warning_message(code), offset, length, pattern, enc)
  end
end
