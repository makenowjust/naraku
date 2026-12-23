# frozen_string_literal: true

require 'minitest/autorun'
require_relative '../../rakelib/benchmark/history'

class BenchmarkHistoryTest < Minitest::Test
  def comparison(base, head, cpu: 'host')
    result = NarakuBenchmark.compare([100.0] * 12, [80.0] * 12)
    result.merge!(fingerprint: 'test', median_ns: { base: 100.0, head: 80.0 })
    {
      base:, head:, cpu:, measured_at: '2026-12-22T08:00:00Z',
      results: { 'match/groups/date' => result, 'compile/single-walk/date' => result }
    }
  end

  def test_report_and_charts
    Dir.mktmpdir do |dir|
      history = NarakuBenchmark::History.new(dir, 'owner/repo')
      history.record(comparison('b', 'c'), 3)
      history.record(comparison('a', 'b'), 1)
      history.record(comparison('a', 'b'), 1)
      readme = File.read(File.join(dir, 'README.md'))
      assert_includes readme, 'owner/repo/compare/b...c'
      assert_equal 2, readme.scan('<details>').size
      assert_equal 2, Dir.glob("#{dir}/results/*.json").size
      assert_equal 3, Dir.glob("#{dir}/charts/*.svg").size
      ratios = File.read(File.join(dir, 'charts/time-ratio.svg'))
      assert_equal 2, ratios.scan('<polyline').size
      assert_equal 4, ratios.scan('<circle').size
      assert_equal 2, ratios.scan('>0.640</text>').size
      assert_equal 2, ratios.scan('>1.000</text></g>').size
      assert_includes readme, '[match/groups](charts/match-groups.svg)'
      assert_includes readme, '[compile/single-walk](charts/compile-single-walk.svg)'
      svg = File.read(File.join(dir, 'charts/match-groups.svg'))
      assert_includes svg, '100.00 ns'
      assert_includes svg, '80.00 ns'
      assert_includes svg, '0.800'
      assert_equal 1, svg.scan('<polyline').size
      report = File.read(File.join(dir, 'report.md'))
      assert_includes report, 'owner/repo/compare/b...c'
      assert_includes report, 'match/groups/date'
    end
  end

  def test_cumulative_ratios
    Dir.mktmpdir do |dir|
      history = NarakuBenchmark::History.new(dir, 'owner/repo')
      slower = comparison('b', 'c', cpu: 'other')
      slower[:results].each_value { it[:ratio] = 1.25 }
      [comparison('a', 'b'), slower].each.with_index(1) { |run, i| history.record(run, i) }
      assert_equal [[[0, 1.0], [1, 0.8], [2, 1.0]]], history.cumulative_ratios('match/groups')
      assert_equal 2, File.read(File.join(dir, 'charts/time-ratio.svg')).scan('>1.250</text></g>').size
      history.record(comparison('x', 'y'), 3)
      assert_equal [[2, 1.0], [3, 0.8]], history.cumulative_ratios('match/groups').last
    end
  end

  def test_head_only_after_a_base_build_failure
    Dir.mktmpdir do |dir|
      history = NarakuBenchmark::History.new(dir, 'owner/repo')
      result = { fingerprint: 'test', median_ns: { head: 80.0 }, peak_bytes: { head: 16 }, allocations: { head: 1 } }
      run = comparison('a', 'b').merge(base_error: 'The base build failed.', results: { 'match/groups/date' => result })
      history.record(run, 1)
      readme = File.read(File.join(dir, 'README.md'))
      assert_includes readme, 'The base build failed'
      refute_includes readme, 'flagged for time regression'
      report = File.read(File.join(dir, 'report.md'))
      assert_includes report, 'Only head was measured'
      assert_includes report, '80.00 ns'
      assert_includes report, '16 B'
      refute_includes report, 'Time ratio'
      Dir.glob("#{dir}/charts/*.svg").each { |path| refute_match(/NaN|Infinity/, File.read(path)) }
      history.record(comparison('b', 'c'), 2)
      assert_equal [80, 80], history.series('match/groups/date', result)
      assert_equal [[[1, 1.0], [2, 0.8]]], history.cumulative_ratios('match/groups')
      assert_raises(RuntimeError) { history.record(run.except(:base_error), 3) }
    end
  end

  def test_partial_base_failure
    Dir.mktmpdir do |dir|
      history = NarakuBenchmark::History.new(dir, 'owner/repo')
      runners = { base: File.join(dir, 'base'), head: File.join(dir, 'head') }
      runners.each_value do |path|
        File.write(path, <<~SH)
          #!/bin/sh
          case "$0:$1" in
            *base:new|*base-memory:heap) exit 1 ;;
            *-memory:*) echo "16 2 4" ;;
            *) echo 100 ;;
          esac
        SH
        File.chmod(0o755, path)
        File.link(path, "#{path}-memory")
      end
      selected = %w[new heap ok].to_h do |mode|
        ["match/groups/#{mode}", NarakuBenchmark::Case.new(mode, 'x', '', nil, 0)]
      end
      results = nil
      capture_io { results = NarakuBenchmark.measure(runners, selected) }
      first, second, last = results.values
      assert_equal 'Base time measurement failed.', first[:base_error]
      assert_equal 'Base heap measurement failed.', second[:base_error]
      [first, second].each do |r|
        assert_equal({ head: [100] * NarakuBenchmark::SAMPLES }, r[:samples_ns])
        assert_equal({ head: 16 }, r[:peak_bytes])
        refute r.key?(:ratio)
      end
      assert_equal 1, last[:ratio]
      previous = results.transform_values { |r| last.merge(fingerprint: r[:fingerprint]) }
      history.record(comparison('a', 'b').merge(results: previous), 1)
      history.record(comparison('b', 'c').merge(results:), 2)
      assert_equal [100, 100, nil, 100], history.series('match/groups/new', first)
      assert_equal [16, 16, nil, 16], history.series('match/groups/heap', second, :peak_bytes)
      assert_equal [100, 100, 100], history.series('match/groups/ok', last)
      assert_includes File.read(File.join(dir, 'README.md')), 'failed for 2 of 3 cases'
      report = File.read(File.join(dir, 'report.md'))
      assert_includes report, '| match/groups (1) | 1.000 | 0 | 0 |'
      assert_includes report, '| match/groups/new | 100.00 ns | 16 B | 2 | Base time measurement failed. |'
      assert_includes NarakuBenchmark.report(results.except('match/groups/ok')), 'failed for 2 of 2 cases'
      assert_raises(NarakuBenchmark::RunnerError) do
        NarakuBenchmark.measure_case({ head: runners[:base] }, 'new', selected.values.first)
      end
    end
  end

  def test_heap_charts
    Dir.mktmpdir do |dir|
      history = NarakuBenchmark::History.new(dir, 'owner/repo')
      history.record(comparison('a', 'b'), 1)
      run = comparison('b', 'c')
      run[:results].each_value { it.merge!(peak_bytes: { base: 0, head: 0 }, allocations: { base: 0, head: 0 }) }
      run[:results]['match/groups/date'] = run[:results]['match/groups/date'].merge(peak_bytes: { base: 0, head: 32 }, allocations: { base: 0, head: 1 })
      history.record(run, 2)
      svg = File.read(File.join(dir, 'charts/compile-single-walk-heap.svg'))
      assert_includes File.read(File.join(dir, 'README.md')), '| [match/groups](charts/match-groups.svg) (1) | 0.800 | 0 | 1 |'
      refute_match(/NaN|Infinity/, svg)
      assert_includes svg, '0 B'
      assert_includes File.read(File.join(dir, 'charts/match-groups-heap.svg')), '32 B'
      assert_includes File.read(File.join(dir, 'report.md')), '| match/groups/date | 0 B | 32 B | new | 0 | 1 |'
      assert_equal [nil, 0, 32], history.series('match/groups/date', run[:results]['match/groups/date'], :peak_bytes)
    end
  end

  def test_missing_and_incompatible_samples
    Dir.mktmpdir do |dir|
      history = NarakuBenchmark::History.new(dir, 'owner/repo')
      history.record(comparison('a', 'b'), 1)
      history.record(comparison('b', 'c', cpu: 'other'), 2)
      history.record(comparison('c', 'd'), 3)
      current = comparison('e', 'f')
      history.record(current, 4)
      result = current[:results]['match/groups/date']
      assert_equal [100, 80, nil, 100, 80, nil, 100, 80], history.series('match/groups/date', result)
      assert_equal [nil] * 4, history.series('match/groups/date', result.merge(fingerprint: 'changed'))
    end
  end
end
