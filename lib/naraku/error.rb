# frozen_string_literal: true

module Naraku
  # The errors of the C API.
  # @group errors
  Error = C::Error

  # An error that a function of the C API returns (`nk_error_t`).
  # @defgroup errors Errors
  # @group errors
  class Error
    CATEGORIES = {
      C::ERROR_CATEGORY_SUCCESS => :success, C::ERROR_CATEGORY_RESOURCE => :resource,
      C::ERROR_CATEGORY_INTERNAL => :internal, C::ERROR_CATEGORY_API_MISUSE => :api_misuse,
      C::ERROR_CATEGORY_PATTERN => :pattern, C::ERROR_CATEGORY_LIMIT => :limit, C::ERROR_CATEGORY_INPUT => :input
    }.freeze
    private_constant :CATEGORIES

    # `nil` for an error raised without a code.
    # @rbs!
    #   attr_reader code: Integer?

    # The error of the code `code` (a value of `Naraku::ErrorCode`).
    #: (Integer code) -> Error
    def self.from_code(code)
      error = new(C.error_message(code))
      error.instance_variable_set(:@code, code)
      error
    end

    # The category of the error (`nk_error_category`), or `nil` for an error
    # without a code.
    #: () -> (:success | :resource | :internal | :api_misuse | :pattern | :limit | :input)?
    def category
      code && CATEGORIES[C.error_category(code)]
    end
  end

  # An error of parsing a pattern. For a pattern of the printable ASCII
  # characters in an encoding whose characters are one byte at least, the
  # message also shows the pattern with a mark under the place.
  # @defgroup errors Errors
  # @group errors
  class ParseError < Error
    attr_reader :pattern #: String

    attr_reader :enc #: Encoding

    # The place of the error in the pattern, in bytes.
    attr_reader :offset, :length #: Integer

    # The index of the fragment that is `pattern`, for an error of
    # `Naraku.parse_fragments`; `nil` otherwise.
    attr_reader :fragment_index #: Integer?

    # The warnings found up to the error.
    attr_reader :warnings #: Array[ParserWarning]

    # The execution settings read up to the error; empty for an error of
    # `Naraku.parse_light` and `Naraku.parse_fragments`.
    attr_reader :execution_settings #: ParseResult::execution_settings

    # The limits of reading the pattern up to the error; `nil` for an error of
    # `Naraku.parse_light` and `Naraku.parse_fragments`.
    attr_reader :limits #: PatternLimits?

    # All the errors that `Naraku.parse_light` or `Naraku.parse_fragments`
    # found with `recovers_errors`, this one among them; empty otherwise.
    attr_reader :errors #: Array[ParseError]

    # The error of `code` at `length` bytes from the byte `offset` of `pattern`.
    # @rbs (Integer code, Integer offset, Integer? length, pattern: String, enc: Encoding, ?warnings: Array[ParserWarning],
    #        ?execution_settings: ParseResult::execution_settings, ?limits: PatternLimits?, ?errors: Array[ParseError],
    #        ?fragment_index: Integer?) -> void
    def initialize(code, offset, length, pattern:, enc:, warnings: [], execution_settings: {}, limits: nil, errors: [],
                   fragment_index: nil)
      @code = code
      @fragment_index = fragment_index
      @offset = offset
      @length = length
      @pattern = pattern
      @enc = enc
      @warnings = warnings
      @execution_settings = execution_settings
      @limits = limits
      @errors = errors
      super(ParseError.build_message(C.error_message(code), offset, length, pattern, enc))
    end

    # @nodoc
    def self.build_message(message, offset, length, pattern, enc)
      len = length || 0
      msg = len.positive? ? "#{message} (at span #{offset}...#{offset + len})" : "#{message} (at offset #{offset})"
      shows_details =
        offset && offset >= 0 && enc.scheme.min_len == 1 && pattern&.each_byte&.all? { |b| (0x20...0x7F).include?(b) }

      if shows_details
        msg << "\n  /#{pattern}/\n"
        msg << "   #{' ' * offset}^#{'~' * ((len.positive? ? len : 1) - 1)}"
      end

      msg
    end
  end

  # The codes of the errors (`nk_error_t`) by their names.
  # @defgroup codes Codes
  # @group codes
  module ErrorCode
    # The error codes by their names without `NK_ERR_`.
    C.constants.grep(/\AERR_/).each { const_set(it.to_s.delete_prefix('ERR_'), C.const_get(it)) }
  end

  # The codes of the warnings (`nk_warning_t`) by their names.
  # @defgroup codes Codes
  # @group codes
  module WarningCode
    # The warning codes by their names without `NK_WARN_`.
    C.constants.grep(/\AWARN_/).each { const_set(it.to_s.delete_prefix('WARN_'), C.const_get(it)) }
  end

  # A warning of parsing a pattern (`nk_parser_warning_t`).
  # @defgroup warnings Warnings
  # @group warnings
  ParserWarning = Data.define(
    :code, #: Integer
    # In bytes.
    :offset, #: Integer
    # In bytes.
    :length, #: Integer
    :pattern, #: String
    :enc #: Encoding
  )

  class ParserWarning
    #: () -> String
    def message = ParseError.build_message(C.warning_message(code), offset, length, pattern, enc)
  end
end
