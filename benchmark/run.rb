# frozen_string_literal: true

require 'English'
require 'digest'
require 'time'
require 'json'
require 'tmpdir'
require_relative 'cases'

module NarakuBenchmark
  SAMPLES = 12
  SIGN_TAIL = 0.025r

  module_function

  def capture(*command, input: '')
    output = IO.popen(command, 'r+') do |io|
      io.binmode
      io.write(input)
      io.close_write
      io.read
    end

    raise "#{command.first} failed" unless $CHILD_STATUS.success?

    output.strip
  end

  def revision(ref)
    capture('git', 'rev-parse', '--verify', '--end-of-options', "#{ref}^{commit}")
  end

  def build(dir, rebuild: false)
    makefile = File.join(__dir__, 'runner.mk')
    target = 'build/benchmark-runner'
    success = system('make', *(rebuild ? ['-B'] : []), '-C', dir, '-f', 'Makefile', '-f', makefile, target, "#{target}-memory")
    raise 'Could not run make' if success.nil? || $CHILD_STATUS.signaled?
    return unless success

    File.join(dir, target)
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

  def measure_memory(runners, args)
    memory = { peak_bytes: {}, allocations: {}, baseline_bytes: {} }
    runners.each do |key, runner|
      output = capture("#{runner}-memory", *args.arguments, input: args.input)
      peak, allocations, baseline = output.split.map { Integer(it) }
      memory[:peak_bytes][key] = peak
      memory[:allocations][key] = allocations
      memory[:baseline_bytes][key] = baseline
    end
    memory
  end

  def measure(runners, selected)
    selected.to_h do |name, args|
      warn "Measuring #{name}"
      samples = runners.transform_values { [] }
      SAMPLES.times do |i|
        order = i.even? ? runners.keys : runners.keys.reverse
        order.each { |key| samples[key] << Float(capture(runners.fetch(key), *args.arguments, input: args.input)) }
      end
      result = {
        fingerprint: fingerprint(args),
        bytes: args.input.bytesize,
        pattern_bytes: args.pattern.bytesize,
        samples_ns: samples,
        median_ns: samples.transform_values { median(it.sort) },
      }
      result.merge!(measure_memory(runners, args))
      result.merge!(compare(samples[:base], samples[:head])) if runners.key?(:base)
      [name, result]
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

  def group_summary(results)
    memory = results.values.first.key?(:peak_bytes)
    lines = ['| Group | Cases | Time ratio | Time regressions |', '|---|---:|---:|---:|']
    if memory
      lines[0] += ' Peak increases |'
      lines[1] += '---:|'
    end
    groups(results).sort.each do |group, rows|
      mean = Math.exp(rows.sum { |_, r| Math.log(r[:ratio]) } / rows.size)
      regressions = rows.count { |_, r| r[:status] == 'regression' }
      label = block_given? ? yield(group) : group
      line = "| #{label} | #{rows.size} | #{time_ratio(mean)} | #{regressions} |"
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

  def report(results, base_error: nil)
    lines = ['## Naraku benchmarks', '']
    lines.push(comparison_warning(base_error), '') if base_error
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
      memory_driver: Digest::SHA256.file(File.join(__dir__, 'memory.c')).hexdigest,
      build_rules: Digest::SHA256.file(File.join(__dir__, 'runner.mk')).hexdigest,
      driver: Digest::SHA256.file(File.join(__dir__, 'main.c')).hexdigest,
      cpu: ENV.fetch('BENCHMARK_CPU', nil), compiler: ENV.fetch('BENCHMARK_COMPILER', nil)
    }
    runners = {}
    Dir.mktmpdir('naraku-benchmark') do |dir|
      if base
        metadata[:base] = revision(base)
        archive = File.join(dir, 'base.tar')
        system('git', 'archive', '--format=tar', '-o', archive, metadata[:base], exception: true)
        system('tar', '-xf', archive, '-C', dir, exception: true)
        if !File.file?(File.join(dir, 'benchmark/main.c'))
          metadata[:base_error] = 'The base revision has no benchmark/main.c.'
        elsif (runner = build(dir))
          runners[:base] = runner
        else
          metadata[:base_error] = 'The base build failed.'
        end
        warn metadata[:base_error] if metadata[:base_error]
      end
      runners[:head] = build('.', rebuild: base) || raise('Head build failed')
      results = measure(runners, selected)
      File.write('build/benchmark.json', "#{JSON.pretty_generate(metadata.merge(results:))}\n")
      summary = report(results, base_error: metadata[:base_error])
      File.write('build/benchmark.md', summary)
      puts summary
    end
  end
end
