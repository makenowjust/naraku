# frozen_string_literal: true

require 'naraku'
require 'minitest/autorun'

NARAKU_ENCODING_CACHE = Naraku::C.encoding_cache_new

# All the codes with `NARAKU_TEST_FULL=1`.
module NarakuTestCodes
  def self.full? = ENV['NARAKU_TEST_FULL'] == '1'

  def self.sample(codes)
    return codes if full?

    codes.each_with_index.filter_map { |code, i| code if i < 0x3100 || (i % 97).zero? }
  end
end

# The parts take the tests in turn, in the order of their names, so that the
# tests of each charset are spread over them.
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

# For the watchdog of the memory to name the test it kills.
module NarakuTestRunning
  def self.file = @file ||= File.open(File.join(ENV.fetch('NARAKU_TEST_RUNNING_DIR'), Process.pid.to_s), 'w')

  def before_setup
    path, line = method(name).source_location
    where = path && " (#{path.delete_prefix("#{Dir.pwd}/")}:#{line})"
    NarakuTestRunning.file.pwrite("#{self.class}##{name}#{where}\n", 0)
    super
  end
end
Minitest::Test.prepend(NarakuTestRunning) if ENV.key?('NARAKU_TEST_RUNNING_DIR')

# `test_classes` makes a test class of the module for each implementation of
# the compiler.
module NarakuImplementations
  IMPLEMENTATIONS = { C: :c, Ruby: :ruby }.freeze

  def self.test_classes(tests)
    IMPLEMENTATIONS.each do |name, implementation|
      tests.const_set(name, Class.new(Minitest::Test) do
        include tests

        define_method(:implementation) { implementation }
      end)
    end
  end

  def new_regexp(pattern, enc, **) = Naraku::Regexp.new(pattern, enc, encoding_cache: NARAKU_ENCODING_CACHE, implementation:, **)

  def compile_tree(pattern, result, enc, **)
    Naraku::Compiler.compile(pattern, result, enc, NARAKU_ENCODING_CACHE, implementation:, **)
  end

  def lower_tree(pattern, result, enc, **)
    Naraku::Compiler.new(pattern, result, enc, NARAKU_ENCODING_CACHE, implementation:, **).lower
  end
end

module NarakuRangeCheck
  def assert_ranges_ordered(ranges, message)
    ranges.each_with_index do |range, num|
      assert_operator range[0], :<=, range[1], "#{message}: the group #{num}" if range
    end
  end
end

# The light parser is only for the encodings for prism.
module NarakuLightParserCheck
  PRISM_ENCODINGS = Naraku::Encoding.constants.map { Naraku::Encoding.const_get(it) }.select do |encoding|
    encoding.is_a?(Naraku::Encoding) && encoding.has_prism_encoding?
  end.freeze

  def assert_light_parser_agrees(pattern, encoding: Naraku::Encoding::UTF_8, **)
    full, full_error = result_or_error { Naraku.parse(pattern, encoding, **) }
    return unless PRISM_ENCODINGS.include?(encoding)

    light, light_error = result_or_error { Naraku.parse_light(pattern, encoding, **) }
    assert_equal (full || full_error).warnings, (light || light_error).warnings, "the warnings of the light parser: #{pattern.inspect}"

    _, recovering_error = result_or_error { Naraku.parse_light(pattern, encoding, recovers_errors: true, **) }
    if full_error
      assert_equal error_summary(full_error), error_summary(recovering_error), "recovering: #{pattern.inspect}"
    else
      assert_nil error_summary(recovering_error), "recovering: #{pattern.inspect}"
    end
    errors = recovering_error ? recovering_error.errors.map { error_summary(it) } : []
    assert_equal errors.sort_by.with_index { |(_, offset), i| [offset, i] }, errors, "recovering: #{pattern.inspect}"
    if full_error
      assert_includes errors, error_summary(full_error), "recovering: #{pattern.inspect}"
    else
      assert_empty errors, "recovering: #{pattern.inspect}"
    end
    assert_empty light_error.errors, "the light parser: #{pattern.inspect}" if light_error

    if full_error
      assert_equal error_summary(full_error), error_summary(light_error), "the light parser: #{pattern.inspect}"
      return
    end
    assert_nil error_summary(light_error), "the light parser: #{pattern.inspect}"

    names = %i[num_capture_groups has_named_captures?]
    # Without the names, the light parser makes no table of the captures.
    names += %i[capture_entries capture_names_map] if full.has_named_captures?
    names.each do |name|
      assert_equal full.public_send(name), light.public_send(name), "the light parser: #{name} of #{pattern.inspect}"
    end
  end

  private

  def result_or_error
    [yield, nil]
  rescue Naraku::ParseError => e
    [nil, e]
  end

  def error_summary(error) = error && [error.code, error.offset, error.length]
end
