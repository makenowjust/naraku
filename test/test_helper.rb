# frozen_string_literal: true

# The test helper. The tests load Naraku through the CRuby extension
# (`ext/naraku`, built by `rake naraku:build_ext`) and check the results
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
# `rake naraku:test_cruby`): the parts take the tests in turn, in the order of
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
