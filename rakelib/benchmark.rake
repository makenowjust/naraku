# frozen_string_literal: true

desc 'Measure Naraku in C (FILTER selects cases)'
task :benchmark do
  require_relative 'benchmark/run'
  NarakuBenchmark.run
end

namespace :benchmark do
  desc 'Compare the working tree with BASE (default main)'
  task :compare do
    require_relative 'benchmark/run'
    NarakuBenchmark.run(base: ENV.fetch('BASE', 'main'))
  end

  desc 'Add build/benchmark.json to the history in DIR and render its README and charts (for the Benchmark workflow)'
  task :history do
    require_relative 'benchmark/history'
    data = NarakuBenchmark::History.read('build/benchmark.json')
    abort 'Unexpected benchmark revision' unless data.fetch(:head) == ENV.fetch('GITHUB_SHA')

    history = NarakuBenchmark::History.new(ENV.fetch('DIR'), ENV.fetch('GITHUB_REPOSITORY'))
    history.record(data, ENV.fetch('GITHUB_RUN_NUMBER'))
  end
end
