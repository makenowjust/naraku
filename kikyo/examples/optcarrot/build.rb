# frozen_string_literal: true

require 'fileutils'
require_relative 'tools/core'

module OptcarrotExample
  def self.build_extension(translation)
    require_relative 'ext/bindings'
    write_bindings(translation)
    FileUtils.cp(%w[extension.c extconf.rb].map { File.join(ROOT, 'ext', it) }, EXTENSION)
    system(RbConfig.ruby, 'extconf.rb', chdir: EXTENSION, exception: true)
    system('make', chdir: EXTENSION, exception: true)
  end

  def self.build_standalone
    FileUtils.cp(File.join(ROOT, 'standalone/main.c'), STANDALONE)
    system(ENV.fetch('CC', 'cc'), '-std=c11', '-O3', '-DNDEBUG', '-I.', 'core.c', 'main.c', '-o', 'optcarrot',
           chdir: STANDALONE, exception: true)
  end

  def self.build(target)
    dirs = case target
           when 'extension' then [EXTENSION]
           when 'standalone' then [STANDALONE]
           when 'all' then [EXTENSION, STANDALONE]
           else abort 'Usage: ruby build.rb [extension|standalone|all]'
           end
    FileUtils.mkdir_p(dirs)
    translation = compile
    write_core(translation, dirs.first)
    FileUtils.cp(%w[core.c core.h].map { File.join(EXTENSION, it) }, STANDALONE) if dirs.size == 2
    build_extension(translation) if dirs.include?(EXTENSION)
    build_standalone if dirs.include?(STANDALONE)
  end
end

OptcarrotExample.build(ARGV.fetch(0, 'extension'))
