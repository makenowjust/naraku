# frozen_string_literal: true

desc 'Measure Naraku in C (FILTER selects cases)'
task :benchmark do
  require_relative '../benchmark/run'
  NarakuBenchmark.run
end

namespace :benchmark do
  desc 'Compare the working tree with BASE (default main)'
  task :compare do
    require_relative '../benchmark/run'
    NarakuBenchmark.run(base: ENV.fetch('BASE', 'main'))
  end
end
