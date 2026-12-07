# frozen_string_literal: true

# The test helper. The tests load Naraku through the CRuby extension
# (`ext/naraku`, built by `rake build:ext`) and check the results
# against expected values and invariants. Any Ruby that can build the
# extension can run them.

require 'naraku'
require 'minitest/autorun'

# The encoding cache that the tests give to the compilations of the patterns
# (`Naraku::Compiler.compile`, `Naraku::Regexp.new`): one for all of them.
NARAKU_ENCODING_CACHE = Naraku::C.encoding_cache_new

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

# The test that the process runs, for the watchdog of the memory of the tests
# (`rake test:ruby`, rakelib/memory_watchdog.rb): with NARAKU_TEST_RUNNING_DIR,
# its name is the first line of the file of the process there, which the
# watchdog names when it kills the tests.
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

# The tests that compile patterns run under each implementation of the
# compiler (`implementation:` of `Naraku::Compiler.compile`): a file writes
# them in a module that includes this one, and `test_classes` makes a test
# class of the module for each implementation, `MODULE::C` and `MODULE::Ruby`
# (the implementation is in the names of the tests). The tests compile by the
# helpers below, which pass the implementation of their class on, so that a
# new test runs under both.
module NarakuImplementations
  # The test classes by the implementations.
  IMPLEMENTATIONS = { C: :c, Ruby: :ruby }.freeze

  def self.test_classes(tests)
    IMPLEMENTATIONS.each do |name, implementation|
      tests.const_set(name, Class.new(Minitest::Test) do
        include tests

        define_method(:implementation) { implementation }
      end)
    end
  end

  # `Naraku::Regexp.new` by the implementation of the test class.
  def new_regexp(pattern, enc, **) = Naraku::Regexp.new(pattern, enc, NARAKU_ENCODING_CACHE, implementation:, **)

  # `Naraku::Compiler.compile` of the tree of `result` (`Naraku.parse` of
  # `pattern`) by the implementation of the test class.
  def compile_tree(pattern, result, enc, **)
    Naraku::Compiler.compile(pattern, result, enc, NARAKU_ENCODING_CACHE, implementation:, **)
  end

  # The arguments of `Naraku::Program.new` (but the encoding) of the program
  # of the tree of `result` (`Naraku.parse` of `pattern`), by the
  # implementation of the test class (`Naraku::Compiler#lower`).
  def lower_tree(pattern, result, enc, **)
    Naraku::Compiler.new(pattern, result, enc, NARAKU_ENCODING_CACHE, implementation:, **).lower
  end
end

# The light parser (`Naraku.parse_light`) decides as the parser
# (`Naraku.parse`): the same error at the same place, the same warnings, and
# the same table of the captures (only with the names). It is only for the
# encodings for prism (not UTF-16 and UTF-32).
module NarakuLightParserCheck
  # The encodings that have an encoding for prism.
  PRISM_ENCODINGS = Naraku::Encoding.constants.map { Naraku::Encoding.const_get(it) }.select do |encoding|
    encoding.is_a?(Naraku::Encoding) && encoding.has_prism_encoding?
  end.freeze

  def assert_light_parser_agrees(pattern, encoding: Naraku::Encoding::UTF_8, **)
    full, full_error = result_or_error { Naraku.parse(pattern, encoding, **) }
    return unless PRISM_ENCODINGS.include?(encoding)

    light, light_error = result_or_error { Naraku.parse_light(pattern, encoding, **) }
    assert_equal (full || full_error).warnings, (light || light_error).warnings, "the warnings of the light parser: #{pattern.inspect}"

    # Reading on after the errors, the error is still the error of the parser.
    _, recovering_error = result_or_error { Naraku.parse_light(pattern, encoding, recovers_errors: true, **) }
    if full_error
      assert_equal error_summary(full_error), error_summary(recovering_error), "recovering: #{pattern.inspect}"
    else
      assert_nil error_summary(recovering_error), "recovering: #{pattern.inspect}"
    end
    # The errors are in the order of their places, and have the error of the
    # parser.
    errors = recovering_error ? recovering_error.errors.map { error_summary(it) } : []
    assert_equal errors.sort_by.with_index { |(_, offset), i| [offset, i] }, errors, "recovering: #{pattern.inspect}"
    if full_error
      assert_includes errors, error_summary(full_error), "recovering: #{pattern.inspect}"
    else
      assert_empty errors, "recovering: #{pattern.inspect}"
    end
    # Without reading on, an error has no list of the errors.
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

  # The result of the block, or the error of parsing that it raises:
  # `[result, nil]` or `[nil, error]`.
  def result_or_error
    [yield, nil]
  rescue Naraku::ParseError => e
    [nil, e]
  end

  def error_summary(error) = error && [error.code, error.offset, error.length]
end
