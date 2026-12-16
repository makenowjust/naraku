# frozen_string_literal: true

namespace :kikyo do
  desc 'List Ruby methods, generated C functions and imported C calls in build/kikyo.md'
  task :report do
    require_relative 'generators/cruby'
    require_relative 'translated_files'

    translation = CompilerTranslation::PROJECT.compile(CompilerTranslation::FILES)
    mkdir_p 'build'
    File.open('build/kikyo.md', 'w') do |out|
      translation.report(out)
      Kikyo::Builtins.report(out)
      Generators::CRuby.report(out)
    end
    puts 'Wrote build/kikyo.md'
  end

  namespace :optcarrot do
    load File.expand_path('../kikyo/examples/optcarrot/Rakefile', __dir__)
  end
end
