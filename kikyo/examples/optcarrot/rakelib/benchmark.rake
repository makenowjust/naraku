# frozen_string_literal: true

require 'open3'
require_relative 'config'

module OptcarrotExample
  BENCHMARK_ROM = 'examples/Lan_Master.nes'
  EXPECTED_CHECKSUM = 59_662
  RUBY_COMMAND = [RbConfig.ruby, '--disable=yjit,zjit'].freeze
  # An empty --opt-cpu= selects generated code with all CPU optimizations disabled.
  MATCHED_OPTIONS = ["--opt-cpu=#{CPU_OPTIONS.join(',')}", "--opt-ppu=#{PPU_OPTIONS.join(',')}"].freeze

  def self.benchmark_modes
    modes = {}
    { 'Ruby' => nil, 'YJIT' => '--yjit', 'ZJIT' => '--zjit' }.each do |name, flag|
      command = [*RUBY_COMMAND, '-Ilib', *flag]
      if flag
        # Ruby can accept a JIT option even when built without that compiler.
        _, _, status = Open3.capture3(*command, '-e', "exit RubyVM::#{name}.enabled?")
        unless status.success?
          warn "Skipping #{name} (unavailable)"
          next
        end
      end
      modes[name] = [*command, 'bin/optcarrot']
      modes["#{name} --opt"] = [*command, 'bin/optcarrot', '--opt']
      modes["#{name} matched"] = [*command, 'bin/optcarrot', *MATCHED_OPTIONS]
    end
    modes['extension'] = [*RUBY_COMMAND, NATIVE]
    modes['standalone'] = [RUNNER]
    modes
  end

  def self.measure(mode, command)
    output, status = Open3.capture2(*command, '--benchmark', BENCHMARK_ROM, chdir: UPSTREAM)
    abort "benchmark failed for #{mode}" unless status.success?

    checksum = Integer(output[/^checksum: (\d+)$/, 1])
    abort "unexpected checksum #{checksum} for #{mode}" unless checksum == EXPECTED_CHECKSUM

    fps = Float(output[/^fps: ([\d.]+)$/, 1])
    puts format('%-12s %6.2f fps  checksum %d', mode, fps, checksum)
    fps
  end

  desc 'Benchmark upstream Optcarrot and both Kikyo builds (RUNS=3)'
  task benchmark: :build do
    runs = Integer(ENV.fetch('RUNS', '3'))
    abort 'Specify a positive odd number of runs' unless runs.positive? && runs.odd?

    puts RUBY_DESCRIPTION
    modes = benchmark_modes
    results = modes.transform_values { [] }
    runs.times do |index|
      modes.keys.rotate(index).each do |mode|
        results.fetch(mode) << measure(mode, modes.fetch(mode))
      end
    end
    results.each do |mode, values|
      puts format('%-12s median %6.2f fps', mode, values.sort.fetch(runs / 2))
    end
  end
end
