# frozen_string_literal: true

require 'English'
require 'digest'
require 'fileutils'
require 'time'
require 'json'
require 'tmpdir'
require_relative '../../benchmark/cases'

module NarakuBenchmark
  DIRECTORY = File.expand_path('../../benchmark', __dir__)
  SAMPLES = 12
  SIGN_TAIL = 0.025r

  class RunnerError < StandardError
  end

  module_function

  def capture(*command, input: '')
    output = IO.popen(command, 'r+') do |io|
      io.binmode
      io.write(input)
      io.close_write
      io.read
    end

    raise RunnerError, "#{command.first} failed" unless $CHILD_STATUS.success?

    output.strip
  end

  def revision(ref)
    capture('git', 'rev-parse', '--verify', '--end-of-options', "#{ref}^{commit}")
  end

  def build(dir, rebuild: false)
    success = system('make', *(rebuild ? ['-B'] : []), '-C', DIRECTORY, "ROOT=#{File.expand_path(dir)}")
    raise 'Could not run make' if success.nil? || $CHILD_STATUS.signaled?
    return unless success

    File.join(dir, 'build/benchmark-runner')
  end

  def median(sorted)
    middle = sorted.size / 2
    return sorted.fetch(middle) if sorted.size.odd?

    (sorted.fetch(middle - 1) + sorted.fetch(middle)) / 2.0
  end

  def sign_interval_index(n)
    raise ArgumentError, 'A 95% sign interval requires at least six pairs' if n < 6

    limit = SIGN_TAIL * (2**n)
    tail = 1
    combinations = 1
    index = 0
    loop do
      combinations = combinations * (n - index) / (index + 1)
      tail += combinations
      return index if tail > limit

      index += 1
    end
  end

  def compare(base, head)
    raise ArgumentError, 'Unpaired samples' unless base.size == head.size

    ratios = head.zip(base).map { |h, b| h.fdiv(b) }.sort
    ratio = median(ratios)
    index = sign_interval_index(ratios.size)
    low = ratios.fetch(index)
    high = ratios.fetch(-1 - index)
    status = if low > 1 && ratio >= 1.10
               'regression'
             elsif low > 1 && ratio >= 1.05
               'slower'
             elsif high < 1 && ratio <= 0.95
               'faster'
             elsif (ratio - 1).abs >= 0.05
               'inconclusive'
             else
               'small'
             end
    { ratio:, low:, high:, status: }
  end

  def fingerprint(args)
    Digest::SHA256.hexdigest(JSON.generate(args.to_h))
  end

  def sample(runner, args, memory:)
    output = capture(memory ? "#{runner}-memory" : runner, *args.arguments, input: args.input)
    if memory
      values = output.split.map { Integer(it) }
      raise RunnerError, 'Invalid heap measurement' unless values.size == 3 && values.none?(&:negative?)

      values
    else
      time = Float(output)
      raise RunnerError, 'Invalid time measurement' unless time.finite? && time.positive?

      time
    end
  end

  def measure_case(runners, name, args)
    samples = runners.transform_values { [] }
    memory = {}
    result = { fingerprint: fingerprint(args), bytes: args.input.bytesize, pattern_bytes: args.pattern.bytesize }
    (0..SAMPLES).each do |i|
      heap = i == SAMPLES
      order = samples.keys
      order.reverse! if i.odd?
      order.each do |key|
        if heap
          memory[key] = sample(runners.fetch(key), args, memory: true)
        else
          samples[key] << sample(runners.fetch(key), args, memory: false)
        end
      rescue RunnerError, Errno::EPIPE, ArgumentError => e
        raise unless key == :base

        samples.delete(:base)
        result[:base_error] = heap ? 'Base heap measurement failed.' : 'Base time measurement failed.'
        warn "#{name}: #{result[:base_error]} #{e.message}"
      end
    end
    result[:samples_ns] = samples
    result[:median_ns] = samples.transform_values { median(it.sort) }
    %i[peak_bytes allocations baseline_bytes].each_with_index do |metric, index|
      result[metric] = memory.transform_values { it.fetch(index) }
    end
    result.merge!(compare(samples[:base], samples[:head])) if samples.key?(:base)
    result
  end

  def measure(runners, selected)
    selected.to_h do |name, args|
      warn "Measuring #{name}"
      [name, measure_case(runners, name, args)]
    end
  end

  def time_ratio(ratio)
    ratio < 0.01 ? format('%.3g', ratio) : format('%.3f', ratio)
  end

  def times(medians)
    scale, unit = if medians.values.min >= 1_000_000
                    [1_000_000.0, 'ms']
                  elsif medians.values.min >= 1000
                    [1000.0, 'µs']
                  else
                    [1.0, 'ns']
                  end
    medians.transform_values { format('%.2f %s', it / scale, unit) }
  end

  def groups(results)
    results.group_by { |name, _| name.split('/').first(2).join('/') }
  end

  def group_ratio(rows)
    ratios = rows.filter_map { |_, r| r[:ratio] }
    Math.exp(ratios.sum { Math.log(it) } / ratios.size) unless ratios.empty?
  end

  def group_summary(results)
    results = results.reject { |_, r| r[:base_error] }
    return [] if results.empty?

    memory = results.values.first.key?(:peak_bytes)
    lines = ['| Group (cases) | Time ratio | Time regressions |', '|---|---:|---:|']
    if memory
      lines[0] += ' Peak increases |'
      lines[1] += '---:|'
    end
    groups(results).sort.each do |group, rows|
      regressions = rows.count { |_, r| r[:status] == 'regression' }
      label = block_given? ? yield(group) : group
      line = "| #{label} (#{rows.size}) | #{time_ratio(group_ratio(rows))} | #{regressions} |"
      if memory
        increases = rows.count { |_, r| r[:peak_bytes][:head] > r[:peak_bytes][:base] }
        line += " #{increases} |"
      end
      lines << line
    end
    lines
  end

  def peak_ratio(peaks)
    return peaks[:head].zero? ? '—' : 'new' if peaks[:base].zero?

    time_ratio(peaks[:head].fdiv(peaks[:base]))
  end

  def memory_report(results)
    lines = ['', '### Naraku heap per operation', '',
             'Peak is the increase in live bytes above setup during the first operation. Allocations include reallocations.', '']
    if results.values.first.key?(:ratio)
      lines << '| Case | Base peak | Head peak | Peak ratio | Base allocations | Head allocations |' << '|---|---:|---:|---:|---:|---:|'
      results.sort_by { |name, r| [r[:peak_bytes][:base] - r[:peak_bytes][:head], name] }.each do |name, r|
        peaks = r[:peak_bytes]
        counts = r[:allocations]
        lines << "| #{name} | #{peaks[:base]} B | #{peaks[:head]} B | #{peak_ratio(peaks)} | #{counts[:base]} | #{counts[:head]} |"
      end
    else
      lines << '| Case | Peak | Allocations |' << '|---|---:|---:|'
      results.each { |name, r| lines << "| #{name} | #{r[:peak_bytes][:head]} B | #{r[:allocations][:head]} |" }
    end
    lines
  end

  def comparison_warning(reason)
    "**#{reason} Only head was measured. No comparison is available.**"
  end

  def case_warning(failed, total)
    "**Base measurement failed for #{failed} of #{total} cases. Group summaries exclude these cases.**"
  end

  def report(results, base_error: nil)
    lines = ['## Naraku benchmarks', '']
    lines.push(comparison_warning(base_error), '') if base_error
    failed = results.select { |_, r| r[:base_error] }
    unless failed.empty?
      lines << case_warning(failed.size, results.size) << ''
      lines << '| Case | Head time | Head peak | Head allocations | Reason |' << '|---|---:|---:|---:|---|'
      failed.each do |name, r|
        lines << "| #{name} | #{times(r[:median_ns])[:head]} | #{r[:peak_bytes][:head]} B | #{r[:allocations][:head]} | #{r[:base_error]} |"
      end
      lines << ''
      results = results.except(*failed.keys)
      return lines.join("\n") if results.empty?
    end
    if results.values.first.key?(:ratio)
      lines << 'Time ratio = head / base. Base = 1.000. Lower is faster. Times are medians per operation.'
      lines << 'Cases use the median paired ratio. Groups use the geometric mean of their case ratios.'
      lines << ''
      lines.concat(group_summary(results))
      lines << '' << '| Case | Base | Head | Time ratio | Ratio interval | Result |' << '|---|---:|---:|---:|---:|---|'
      results.sort_by { |_, r| -r[:ratio] }.each do |name, r|
        durations = times(r[:median_ns])
        interval = "#{time_ratio(r[:low])} to #{time_ratio(r[:high])}"
        lines << "| #{name} | #{durations[:base]} | #{durations[:head]} | #{time_ratio(r[:ratio])} | #{interval} | #{r[:status]} |"
      end
    else
      lines << '| Case | Median time per operation |' << '|---|---:|'
      results.each { |name, r| lines << "| #{name} | #{times(r[:median_ns])[:head]} |" }
    end
    lines.concat(memory_report(results)) if results.values.first[:peak_bytes]
    "#{lines.join("\n")}\n"
  end

  def run(base: nil)
    selected = cases.select { |name, _| name.include?(ENV.fetch('FILTER', '')) }
    raise 'No benchmark cases match FILTER' if selected.empty?

    metadata = {
      head: revision('HEAD'), platform: RUBY_PLATFORM, measured_at: Time.now.utc.iso8601,
      memory_driver: Digest::SHA256.file(File.join(DIRECTORY, 'src/memory.c')).hexdigest,
      build_rules: Digest::SHA256.file(File.join(DIRECTORY, 'Makefile')).hexdigest,
      driver: Digest::SHA256.file(File.join(DIRECTORY, 'src/main.c')).hexdigest,
      cpu: ENV.fetch('BENCHMARK_CPU', nil), compiler: ENV.fetch('BENCHMARK_COMPILER', nil)
    }
    runners = {}
    Dir.mktmpdir('naraku-benchmark') do |dir|
      if base
        metadata[:base] = revision(base)
        archive = File.join(dir, 'base.tar')
        system('git', 'archive', '--format=tar', '-o', archive, metadata[:base], exception: true)
        system('tar', '-xf', archive, '-C', dir, exception: true)
        if %w[benchmark/src/main.c benchmark/main.c].none? { File.file?(File.join(dir, it)) }
          metadata[:base_error] = 'The base revision has no C runner of the benchmarks.'
        elsif (runner = build(dir))
          runners[:base] = runner
        else
          metadata[:base_error] = 'The base build failed.'
        end
        warn metadata[:base_error] if metadata[:base_error]
      end
      runners[:head] = build('.', rebuild: base) || raise('Head build failed')
      if runners.key?(:base)
        # On macOS the executable path length can change stack alignment and timings.
        runners.each do |revision, path|
          target = File.join(dir, 'build', revision.to_s)
          FileUtils.cp(path, target)
          FileUtils.cp("#{path}-memory", "#{target}-memory")
          runners[revision] = target
        end
      end
      results = measure(runners, selected)
      File.write('build/benchmark.json', "#{JSON.pretty_generate(metadata.merge(results:))}\n")
      summary = report(results, base_error: metadata[:base_error])
      File.write('build/benchmark.md', summary)
      puts summary
    end
  end
end
