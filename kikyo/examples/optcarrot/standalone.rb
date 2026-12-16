# frozen_string_literal: true

require 'fileutils'
require_relative 'tools/core'

build = File.expand_path('../../../build/kikyo-optcarrot-standalone', __dir__)
FileUtils.mkdir_p(build)
Dir.chdir(build) do
  Core.generate
  FileUtils.cp(File.join(__dir__, 'standalone/main.c'), '.')
  system(ENV.fetch('CC', 'cc'), '-std=c11', '-O3', '-DNDEBUG', '-I.', 'core.c', 'main.c', '-o', 'optcarrot', exception: true)
end
