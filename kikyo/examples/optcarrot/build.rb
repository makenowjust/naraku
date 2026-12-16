# frozen_string_literal: true

require 'fileutils'
require_relative 'tools/core'

build = File.expand_path('../../../build/kikyo-optcarrot', __dir__)
FileUtils.mkdir_p(build)
Dir.chdir(build) do
  Core.generate(extension: true)
  FileUtils.cp(File.join(__dir__, 'ext/extension.c'), '.')
  config = <<~RUBY
    $CFLAGS << ' -O3'
    $defs << '-DNDEBUG'
    $srcs = %w[core.c extension.c]
    create_makefile('optcarrot_native')
  RUBY
  system(RbConfig.ruby, '-rmkmf', '-e', config, exception: true)
  File.open('Makefile', 'a') { it.puts "\nextension.o: bindings.h core.h\ncore.o: core.h" }
  system('make', exception: true)
end
