# frozen_string_literal: true

require_relative 'spec_cases'

module SpecCases
  module Inputs
    ENCODINGS = Naraku::Encoding.constants.map { Naraku::Encoding.const_get(it) }
                                          .grep(Naraku::Encoding).to_h { [it.name, it] }.freeze

    FLAG_OPTIONS = {
      'i' => { ignore_case: true },
      'm' => { dot_allows_newline: true },
      'x' => { extended_mode: true },
      'a' => { char_type_is_ascii_only: true, posix_bracket_is_ascii_only: true },
    }.freeze

    ERROR_NAMES = Naraku::ErrorCode.constants.to_h { [Naraku::ErrorCode.const_get(it), it.to_s] }.freeze

    Pattern = Data.define(:bytes, :encoding, :fixed_encoding, :no_encoding, :options)

    module_function

    def pattern_of(assert)
      options = {}
      pattern_encoding = assert.encoding
      fixed_encoding = no_encoding = false
      assert.flags.each_char do |flag|
        if (encoding_flag = ENCODING_FLAGS[flag])
          pattern_encoding, fixed_encoding, no_encoding = encoding_flag
        else
          options.merge!(FLAG_OPTIONS.fetch(flag) { yield flag })
        end
      end
      Pattern.new(
        bytes: SpecCases.encode_pattern(assert.pattern, assert.encoding, pattern_encoding),
        encoding: ENCODINGS.fetch(pattern_encoding), fixed_encoding:, no_encoding:, options:
      )
    end

    def string_of(assert)
      [SpecCases.encode_string(assert.string, assert.encoding, assert.string_encoding),
       ENCODINGS.fetch(assert.string_encoding)]
    end
  end
end
