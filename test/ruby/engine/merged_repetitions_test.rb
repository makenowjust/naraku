# frozen_string_literal: true

require_relative '../test_helper'

module EngineMergedRepetitionsTest
  include NarakuImplementations

  UTF_8 = Naraku::Encoding::UTF_8

  SAME_PROGRAMS = {
    '.*.*=.*' => '.*=.*',
    '.*(?:.*=.*)' => '.*=.*',
    '(?:a.*)(?:.*b)' => 'a.*b',
    '\d*\d+x' => '\d+x',
    '\d+\d*x' => '\d+x',
    '[a-z]*?[a-z]*?x' => '[a-z]*?x',
    '.*.*.*' => '.*',
  }.freeze

  KEPT = {
    '.*(.*)=' => '.*()=',
    'a*\Ka*b' => 'a*\Kb',
    '.*+.*x' => '.*+x',
    '.*.*?x' => '.*x',
    '.{0,3}.*x' => '.{0,3}x',
    '[a-z]*\w*x' => '[a-z]*x',
    '.*(?m:.*)x' => '.*x',
    '.*(?>.*)x' => '.*(?>)x',
  }.freeze

  RESULTS = [
    ['a.*.*=(.*)', 'ab=c=d', [[0, 6], [5, 6]]],
    ['a.*?.*?=(.*)', 'ab=c=d', [[0, 6], [3, 6]]],
    ['(?:a*)a+(a*)b', 'aaab', [[0, 4], [3, 3]]],
    ['(a*)a*(a*)b', 'aaab', [[0, 4], [0, 3], [3, 3]]],
    ['(?<=a.*.*)b', 'axxb', [[3, 4]]],
    ['.*(?:.*=.*)', "x\na=b\nc", [[2, 5]]],
    ['((?:\s|-)*.*(?:.*=.*))', 'math x=xx', [[0, 9], [0, 9]]],
    ['x.*.*y', "x\ny xy", [[4, 6]]],
  ].freeze

  def test_programs
    SAME_PROGRAMS.each do |source, merged|
      assert_equal insns(merged), insns(source), source
    end
    KEPT.each do |source, merged|
      refute_equal insns(merged), insns(source), source
    end
  end

  def test_results
    RESULTS.each do |pattern, string, want|
      %i[backtrack dfa pike].each do |engine|
        regexp = new_regexp(pattern.b, UTF_8)
        regexp.engine = engine
        assert_equal want, regexp.search(string.b, UTF_8, 0)&.to_a, "/#{pattern}/ =~ #{string.inspect} (#{engine})"
      end
    end
  end

  private

  def insns(source) = lower_tree(source.b, Naraku.parse(source.b, UTF_8), UTF_8)[0]
end

NarakuImplementations.test_classes(EngineMergedRepetitionsTest)
