# frozen_string_literal: true

require 'minitest/autorun'
require_relative '../../rakelib/benchmark/run'

class BenchmarkTest < Minitest::Test
  def test_build_uses_driver_from_target_revision
    assert_build_uses_driver_in('benchmark/src')
  end

  def test_build_uses_driver_from_older_revision
    assert_build_uses_driver_in('benchmark')
  end

  def assert_build_uses_driver_in(sources)
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, sources))
      Dir.mkdir(File.join(dir, 'build'))
      File.write(File.join(dir, 'config.mk'), "Q := @\n")
      File.write(File.join(dir, sources, 'main.c'), <<~C)
        #include <stdio.h>
        #ifdef NARAKU_XALLOCATOR
        const char *name(void);
        #else
        const char *name(void) { return "base time"; }
        #endif
        int main(void) { puts(name()); return 0; }
      C
      File.write(File.join(dir, sources, 'memory.c'), 'const char *name(void) { return "base memory"; }')
      runner = NarakuBenchmark.build(dir)
      refute_nil runner
      assert_equal 'base time', NarakuBenchmark.capture(runner)
      assert_equal 'base memory', NarakuBenchmark.capture("#{runner}-memory")
    end
  end

  def test_case_arguments
    cases = NarakuBenchmark.cases
    assert_equal 'exists', cases.fetch('match/exists/year').arguments.first
    assert_equal %w[40000 40000], cases.fetch('match/iter/read-ahead/40000').arguments[3, 2]
    assert_equal '0', cases.fetch('match/groups/at-zero').arguments.last
    assert_equal '-', cases.fetch('match/exists/date/miss').arguments[3]
    assert_equal '1048576', cases.fetch('match/exists/date/long-miss').arguments[2]
    assert_equal 80_000, cases.fetch('parse/fragments/warnings/40000').pattern.bytesize
  end

  def test_group_summary
    slower = { ratio: 1.25, low: 1.2, high: 1.3, status: 'regression', median_ns: { head: 125, base: 100 } }
    faster = { ratio: 0.8, low: 0.7, high: 0.9, status: 'faster', median_ns: { head: 80, base: 100 } }
    report = NarakuBenchmark.report({ 'compile/fast/a' => slower, 'compile/fast/b' => faster, 'compile/full/a' => faster })
    assert_includes report, '| 100.00 ns | 125.00 ns | 1.250 | 1.200 to 1.300 | regression |'
    assert_includes report, '| 100.00 ns | 80.00 ns | 0.800 | 0.700 to 0.900 | faster |'
    assert_includes report, '| compile/fast | 2 | 1.000 | 1 |'
    assert_includes report, '| compile/full | 1 | 0.800 | 0 |'
  end

  def test_peak_ratio
    assert_equal '—', NarakuBenchmark.peak_ratio(base: 0, head: 0)
    assert_equal 'new', NarakuBenchmark.peak_ratio(base: 0, head: 8)
    assert_equal '0', NarakuBenchmark.peak_ratio(base: 8, head: 0)
    assert_equal '0.500', NarakuBenchmark.peak_ratio(base: 16, head: 8)
    assert_equal '1.250', NarakuBenchmark.peak_ratio(base: 16, head: 20)
  end

  def test_single_run_memory
    result = { median_ns: { head: 20 }, peak_bytes: { head: 4096 }, allocations: { head: 3 } }
    assert_includes NarakuBenchmark.report({ 'parse/tree/test' => result }), '| parse/tree/test | 4096 B | 3 |'
  end

  def test_time_units
    assert_equal({ base: '100.00 µs', head: '120.00 µs' }, NarakuBenchmark.times(base: 100_000, head: 120_000))
    assert_equal '1.50 ms', NarakuBenchmark.times(head: 1_500_000)[:head]
    assert_equal '0.00025', NarakuBenchmark.time_ratio(0.00025)
  end

  def test_comparison
    base = [100.0] * 12
    { 111 => 'regression', 106 => 'slower', 94 => 'faster', 102 => 'small' }.each do |time, status|
      assert_equal status, NarakuBenchmark.compare(base, [time] * 12)[:status]
    end
  end

  def test_median_and_sign_interval_by_sample_count
    { 6 => [1, 3.5, 6], 9 => [2, 5, 8], 12 => [3, 6.5, 10], 20 => [6, 10.5, 15] }.each do |count, expected|
      result = NarakuBenchmark.compare([1] * count, (1..count).to_a.reverse)
      assert_equal expected, result.values_at(:low, :ratio, :high)
    end
    assert_raises(ArgumentError) { NarakuBenchmark.compare([1] * 5, [1] * 5) }
    assert_raises(ArgumentError) { NarakuBenchmark.compare([1] * 6, [1] * 7) }
  end

  def test_uncertain_change
    result = NarakuBenchmark.compare([100.0] * 12, ([90.0] * 3) + ([120.0] * 9))
    assert_equal 'inconclusive', result[:status]
    assert_equal 0.9, result[:low]
    assert_equal 1.2, result[:high]
  end

  def test_ratios_preserve_pairing
    base = [10.0, 100.0] * 6
    head = [12.0, 100.0] * 6
    result = NarakuBenchmark.compare(base, head)
    assert_in_delta 1.1, result[:ratio]
    report = NarakuBenchmark.report({ 'case' => result.merge(median_ns: { head: 56, base: 55 }) })
    assert_includes report, '1.100'
  end
end
