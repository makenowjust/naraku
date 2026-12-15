# frozen_string_literal: true

namespace :kikyo do
  desc 'List Ruby methods, generated C functions and imported C calls in build/kikyo.md'
  task :report do
    require_relative 'kikyo/project'
    require_relative 'translated_files'

    translation = CompilerTranslation::PROJECT.compile(CompilerTranslation::FILES)
    mkdir_p 'build'
    File.open('build/kikyo.md', 'w') { translation.report(it) }
    puts 'Wrote build/kikyo.md'
  end
end
