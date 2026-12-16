# frozen_string_literal: true

require 'open3'
require_relative 'tools/translate'

root = OptcarrotExample::UPSTREAM
native = OptcarrotExample::WRAPPER
ruby = [RbConfig.ruby, '--disable=yjit,zjit', '-Ilib']
# An empty --opt-cpu= selects generated code with all CPU optimizations disabled.
matched = ["--opt-cpu=#{OptcarrotExample::CPU_OPTIONS.join(',')}", "--opt-ppu=#{OptcarrotExample::PPU_OPTIONS.join(',')}"]
modes = {}
{ 'Ruby' => nil, 'YJIT' => '--yjit', 'ZJIT' => '--zjit' }.each do |name, flag|
  command = flag ? [*ruby, flag] : ruby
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
  modes["#{name} matched"] = [*command, 'bin/optcarrot', *matched]
end
modes['extension'] = [*ruby, '-r', native, 'bin/optcarrot']
runner = OptcarrotExample::RUNNER
modes['standalone'] = [runner] if File.executable?(runner)
results = modes.transform_values { [] }
checksum = 59_662
runs = Integer(ARGV.fetch(0, '3'))
abort 'Specify a positive odd number of runs' unless runs.positive? && runs.odd?
puts RUBY_DESCRIPTION
runs.times do |index|
  modes.keys.rotate(index).each do |mode|
    args = [*modes.fetch(mode), '--benchmark', 'examples/Lan_Master.nes']
    output, status = Open3.capture2(*args, chdir: root)
    abort "benchmark failed for #{mode}" unless status.success?

    actual = Integer(output[/^checksum: (\d+)$/, 1])
    abort "unexpected checksum #{actual} for #{mode}" unless checksum == actual

    fps = Float(output[/^fps: ([\d.]+)$/, 1])
    results.fetch(mode) << fps
    puts format('%-12s %6.2f fps  checksum %d', mode, fps, actual)
  end
end
results.each do |mode, values|
  puts format('%-12s median %6.2f fps', mode, values.sort.fetch(runs / 2))
end
