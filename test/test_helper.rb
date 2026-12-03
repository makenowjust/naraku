# frozen_string_literal: true

# The test helper. The tests load Naraku through the CRuby extension
# (`ext/naraku`, built by `rake build:ext`) and check the results
# against expected values and invariants. Any Ruby that can build the
# extension can run them.

require 'naraku'
require 'minitest/autorun'

# The codes of a charset that a test of every code takes: by default, the
# first 0x3100 codes and every 97th code; all of them with
# `NARAKU_TEST_FULL=1`.
module NarakuTestCodes
  def self.full? = ENV['NARAKU_TEST_FULL'] == '1'

  def self.sample(codes)
    return codes if full?

    codes.each_with_index.filter_map { |code, i| code if i < 0x3100 || (i % 97).zero? }
  end
end

# A part of a parallel run (`NARAKU_TEST_SHARD=INDEX/COUNT`, set by
# `rake test:ruby`): the parts take the tests in turn, in the order of
# their names, so that the tests of each charset are spread over them.
module NarakuTestShard
  def self.index_and_count = @index_and_count ||= ENV.fetch('NARAKU_TEST_SHARD').split('/').map { Integer(it) }

  def self.positions
    @positions ||= Minitest::Runnable.runnables.flat_map do |klass|
      klass.methods_matching(/\Atest_/).map { "#{klass}##{it}" }
    end.sort.each_with_index.to_h
  end

  def runnable_methods
    index, count = NarakuTestShard.index_and_count
    super.select { NarakuTestShard.positions.fetch("#{self}##{it}") % count == index }
  end
end
Minitest::Test.singleton_class.prepend(NarakuTestShard) if ENV.key?('NARAKU_TEST_SHARD')

# The light parser (`Naraku::Parser#parse_light`) decides as the parser
# (`Naraku::Parser#parse`): the same error at the same place, the same
# warnings, and the same table of the captures (only with the names), except
# for the errors that need the data of the names. It is only for the encodings
# for prism (not UTF-16 and UTF-32).
module NarakuLightParserCheck
  NAME_ERROR_MESSAGES = [
    'invalid character property name',
    'unsupported character property',
    'negated character class may contain strings',
    'strings without (*class_sets)',
    'invalid character name',
    'character name not in the encoding',
    'unsupported character name',
  ].freeze

  # The encodings that have an encoding for prism.
  PRISM_ENCODINGS = Naraku::Encoding.constants.map { Naraku::Encoding.const_get(it) }.select do |encoding|
    encoding.is_a?(Naraku::Encoding) && Naraku::Parser.new(encoding, ''.b).parse_light.nil?
  rescue ArgumentError
    false
  end.freeze

  RANGE_ERROR_MESSAGES = ['character class range out of order', 'invalid character class range'].freeze

  def assert_light_parser_agrees(pattern, encoding: Naraku::Encoding::UTF_8, **)
    full = Naraku::Parser.new(encoding, pattern, **)
    full_error = begin
      full.parse
      nil
    rescue Naraku::ParseError => e
      e
    end
    return unless PRISM_ENCODINGS.include?(encoding)

    light = Naraku::Parser.new(encoding, pattern, **)
    light_error = begin
      light.parse_light
      nil
    rescue Naraku::ParseError => e
      e
    end

    assert_equal full.warnings, light.warnings, "the warnings of the light parser: #{pattern.inspect}"
    return if full_error && name_error?(pattern, full_error)

    if full_error
      assert_equal error_summary(full_error), error_summary(light_error), "the light parser: #{pattern.inspect}"
      return
    end
    assert_nil error_summary(light_error), "the light parser: #{pattern.inspect}"

    names = %i[num_capture_groups has_named_captures]
    # Without the names, the light parser makes no table of the captures.
    names += %i[capture_entries capture_names_map] if full.has_named_captures
    names.each do |name|
      assert_equal full.public_send(name), light.public_send(name), "the light parser: #{name} of #{pattern.inspect}"
    end
  end

  private

  def name_error?(pattern, error)
    message = Naraku.error_message(error.error_code)
    NAME_ERROR_MESSAGES.include?(message) || (RANGE_ERROR_MESSAGES.include?(message) && pattern.include?('\\x{'))
  end

  def error_summary(error) = error && [error.error_code, error.offset, error.length]
end
