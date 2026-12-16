# frozen_string_literal: true

require 'open3'

root = File.expand_path('../../../build/optcarrot-upstream', __dir__)
native = File.join(__dir__, 'lib/optcarrot_kikyo')
ruby = [RbConfig.ruby, '-Ilib']
modes = { upstream: [*ruby, 'bin/optcarrot'], extension: [*ruby, '-r', native, 'bin/optcarrot'] }
runner = File.expand_path('../kikyo-optcarrot-standalone/optcarrot', root)
modes[:standalone] = [runner] if File.executable?(runner)
results = modes.transform_values { [] }
checksum = nil
runs = Integer(ARGV.fetch(0, '3'))
abort 'Specify a positive odd number of runs' unless runs.positive? && runs.odd?
puts RUBY_DESCRIPTION
runs.times do |index|
  modes.keys.rotate(index).each do |mode|
    args = [*modes.fetch(mode), '--benchmark', 'examples/Lan_Master.nes']
    output, status = Open3.capture2(*args, chdir: root)
    abort "benchmark failed for #{mode}" unless status.success?

    actual = Integer(output[/^checksum: (\d+)$/, 1])
    checksum ||= actual
    abort "unexpected checksum #{actual} for #{mode}" unless checksum == actual

    fps = Float(output[/^fps: ([\d.]+)$/, 1])
    results.fetch(mode) << fps
    puts format('%-10s %6.2f fps  checksum %d', mode, fps, actual)
  end
end
results.each do |mode, values|
  puts format('%-10s median %6.2f fps', mode, values.sort.fetch(runs / 2))
end
