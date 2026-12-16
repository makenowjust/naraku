# frozen_string_literal: true

require 'fileutils'
require 'json'
require 'open3'
require 'tmpdir'

def patch(path, pattern, replacement)
  source = File.read(path)
  raise "unexpected Optcarrot source in #{path}" unless source.sub!(pattern, replacement)

  File.write(path, source)
end

def measure(mode, lib, rom, frames)
  script = File.join(__dir__, 'measure.rb')
  output, status = Open3.capture2(RbConfig.ruby, script, mode, lib, rom, frames.to_s)
  raise "Optcarrot failed in #{mode} mode" unless status.success?

  JSON.parse(output, symbolize_names: true)
end

def median(values)
  sorted = values.sort
  (sorted[(sorted.size - 1) / 2] + sorted[sorted.size / 2]) / 2.0
end

root = File.expand_path(ARGV.fetch(0) { abort 'Usage: compare.rb PATH_TO_OPTCARROT [FRAMES] [RUNS]' })
frames = Integer(ARGV.fetch(1, '180'))
runs = Integer(ARGV.fetch(2, '3'))
abort 'FRAMES and RUNS must be positive' unless frames.positive? && runs.positive?
lib = File.join(root, 'lib')
rom = File.join(root, 'examples/Lan_Master.nes')
modes = %w[upstream ruby kikyo]
results = modes.to_h { [it, []] }
reference = nil
$stdout.sync = true
puts "#{RUBY_DESCRIPTION}, #{frames} frames per run"
Dir.mktmpdir('optcarrot') do |dir|
  patched = File.join(dir, 'lib')
  FileUtils.cp_r(lib, patched)
  patch(File.join(patched, 'optcarrot/ppu.rb'), /^    TILE_LUT = .*?^    end$/m, <<~RUBY.rstrip)
    TILE_LUT = [0, 4, 8, 12].map do |attr|
      Array.new(65_536) { |pattern| Kernels.tile(attr, pattern) }
    end
  RUBY
  patch(File.join(patched, 'optcarrot/apu.rb'), /^        sample = \(P_0 \* dac0 .*TND_2 \* dac1\)\)$/, '        sample = Kernels.mix(dac0, dac1)')
  runs.times do |i|
    modes.rotate(i).each do |mode|
      stats = measure(mode, mode == 'upstream' ? lib : patched, rom, frames)
      hashes = stats.slice(:tiles, :video, :audio)
      reference ||= hashes
      hashes.each { |key, hash| raise "#{mode} #{key} mismatch" unless hash == reference.fetch(key) }
      results.fetch(mode) << stats
      puts format('%-8s load %6.1f ms  %6.2f fps', mode, stats[:load] * 1000, stats[:fps])
    end
  end
end
puts "Matched SHA-256: #{reference}"
puts 'Medians'
results.each do |mode, samples|
  puts format('%-8s load %6.1f ms  %6.2f fps', mode, median(samples.map { it[:load] }) * 1000, median(samples.map { it[:fps] }))
end
