# frozen_string_literal: true

require 'bundler/setup'
require 'fileutils'
require 'rake/file_utils'
require 'rbconfig'
require 'shellwords'

UNICODE_VERSION = '17.0.0'
UNICODE_RUBY_SOURCES = FileList['tools/unicode/*.rb'].to_a.freeze

# Compat charsets (D-7): name => [C symbol, scheme]. They are made at build time
# from `tools/compat/NAME.extracted.txt` (extracted from Ruby once by
# `tools/extract_compat_charset.rb`) and `tools/compat/NAME.fixes.txt`.
COMPAT_CHARSETS = {
  'ascii' => %w[nk_charset_ascii NK_SCHEME_US_ASCII],
  'iso_8859_1' => %w[nk_charset_iso_8859_1_compat NK_SCHEME_SINGLE_BYTE],
  'shift_jis' => %w[nk_charset_shift_jis_compat NK_SCHEME_SHIFT_JIS],
}.freeze

# The command to load the test files (the tests run on the Ruby running rake).
TEST_LOADER = 'Dir.glob("test/**/*_test.rb").sort.each { require File.expand_path(it) }'

GENERATED_HEADER_RULES = {
  'include/naraku_cprop_names.h' => {
    deps: ['tools/gen_cprop_names.rb', *UNICODE_RUBY_SOURCES],
    command: "ruby tools/gen_cprop_names.rb --header #{UNICODE_VERSION} > include/naraku_cprop_names.h",
  },
  'src/.gen/name2cprop.gen.h' => {
    deps: ['tools/gen_cprop_names.rb', *UNICODE_RUBY_SOURCES],
    command: "ruby tools/gen_cprop_names.rb #{UNICODE_VERSION} > src/.gen/name2cprop.gen.h",
  },
  'src/.gen/cprop_range_unicode.gen.h' => {
    deps: ['tools/gen_cprop_range.rb', *UNICODE_RUBY_SOURCES],
    command: "ruby tools/gen_cprop_range.rb #{UNICODE_VERSION} --unicode > src/.gen/cprop_range_unicode.gen.h",
  },
  'src/.gen/case_map_unicode.gen.h' => {
    deps: ['tools/gen_case_map.rb', *UNICODE_RUBY_SOURCES],
    command: "ruby tools/gen_case_map.rb #{UNICODE_VERSION} --unicode > src/.gen/case_map_unicode.gen.h",
  },
  **COMPAT_CHARSETS.to_h do |name, (symbol, scheme)|
    [
      "src/.gen/#{symbol.delete_prefix('nk_')}.gen.h",
      {
        deps: ['tools/gen_compat_charset.rb', 'tools/compat_charset.rb', *FileList["tools/compat/#{name}.*.txt"]],
        command: "ruby tools/gen_compat_charset.rb #{name} #{symbol} #{scheme} " \
                 "> src/.gen/#{symbol.delete_prefix('nk_')}.gen.h",
      },
    ]
  end,
}.freeze

GENERATED_HEADERS = GENERATED_HEADER_RULES.keys.freeze

GENERATED_HEADER_RULES.each do |target, rule|
  file target => rule[:deps] do
    mkdir_p File.dirname(target)
    sh(rule[:command])
  end
end

# Builds libnaraku.a and the CRuby extension with ASan, and runs the CRuby tests.
def run_cruby_tests_with_asan
  asan = ENV.fetch('ASAN_FLAGS', '-fsanitize=address -fno-omit-frame-pointer')
  asan_runtime = `clang -print-file-name=libclang_rt.asan_osx_dynamic.dylib`.strip
  sh 'make clean'
  sh({ 'CFLAGS' => "-g #{asan}" }, 'make build/libnaraku.a')
  mkdir_p 'build/ext-asan/naraku'
  Dir.chdir('build/ext-asan/naraku') do
    rm_f Dir['naraku.{bundle,so,dll}']
    sh(
      { 'NARAKU_EXT_CFLAGS' => asan, 'NARAKU_EXT_LDFLAGS' => asan },
      "#{RbConfig.ruby} ../../../ext/naraku/extconf.rb > /dev/null && make V=0"
    )
  end
  env = { 'ASAN_OPTIONS' => 'detect_leaks=0' }
  # On macOS, a Ruby built without ASan needs the ASan runtime to be preloaded.
  env['DYLD_INSERT_LIBRARIES'] = asan_runtime if RUBY_PLATFORM.include?('darwin') && File.exist?(asan_runtime)
  # Run without /bin/sh: macOS drops DYLD_* variables when running a protected binary such as /bin/sh.
  sh env, RbConfig.ruby, '-Ibuild/ext-asan', '-Ilib', '-Itest', '-e', TEST_LOADER, '--',
     *Shellwords.split(ENV.fetch('TESTOPTS', ''))
ensure
  # Do not leave the ASan objects for the normal build.
  sh 'make clean'
end

namespace :naraku do
  desc 'Generate Unicode/cprop headers'
  task codegen: GENERATED_HEADERS

  desc 'Build libnaraku.a (C build)'
  task build_lib: :codegen do
    sh 'make build/libnaraku.a'
  end

  desc 'Build the CRuby extension (ext/naraku), the entry point of the tests'
  task build_ext: :build_lib do
    mkdir_p 'build/ext/naraku'
    Dir.chdir('build/ext/naraku') do
      # The extension links build/libnaraku.a statically; relink it every time.
      rm_f Dir['naraku.{bundle,so,dll}']
      sh "#{RbConfig.ruby} ../../../ext/naraku/extconf.rb > /dev/null && make V=0"
    end
  end

  desc 'Run the CRuby tests with libnaraku.a and the extension built with ASan'
  task :test_cruby_asan do
    run_cruby_tests_with_asan
  end

  desc 'Run the tests with the CRuby extension'
  task test_cruby: :build_ext do
    sh RbConfig.ruby, '-Ibuild/ext', '-Ilib', '-Itest', '-e', TEST_LOADER, '--',
       *Shellwords.split(ENV.fetch('TESTOPTS', ''))
  end

  desc 'Format C source files'
  task :format do
    sh 'make format'
  end

  desc 'Clean C build artifacts'
  task :clean do
    sh 'make clean'
  end
end

namespace :ruby_prototype do
  desc 'Run ruby-prototype tests (with the CRuby extension)'
  task test: 'naraku:build_ext' do
    sh RbConfig.ruby, '-Iruby-prototype/lib', '-Iruby-prototype/test', '-e',
       'Dir.glob("ruby-prototype/test/**/*_test.rb").sort.each { require File.expand_path(it) }'
  end

  BENCHMARK_DIR = 'ruby-prototype/benchmark'
  BENCHMARK_RESULTS_DIR = "#{BENCHMARK_DIR}/results".freeze

  BENCHMARK_RUBY_FLAGS = {
    'plain' => [],
    'yjit' => ['--yjit'],
    'zjit' => ['--zjit'],
  }.freeze

  BENCHMARK_SUITES = %w[synthetic corpus].freeze

  namespace :benchmark do
    # ── JIT モードごとの単独タスク ─────────────────────────────
    BENCHMARK_RUBY_FLAGS.each do |mode, flags|
      desc "Run all benchmark suites with #{mode.upcase}"
      task mode.to_sym => 'naraku:build_ext' do
        FileUtils.mkdir_p(BENCHMARK_RESULTS_DIR)
        FileUtils.rm_f("#{BENCHMARK_RESULTS_DIR}/#{mode}.json")

        BENCHMARK_SUITES.each do |suite|
          sh(RbConfig.ruby, *flags, "#{BENCHMARK_DIR}/bench_#{suite}.rb")
        end
      end
    end

    # ── レポート生成のみ ──────────────────────────────────────
    desc 'Generate Markdown report from existing JSON results'
    task :report do
      sh(RbConfig.ruby, "#{BENCHMARK_DIR}/generate_report.rb")
    end

    desc 'Profile DFA matcher hot paths (stackprof + memory_profiler)'
    task profile: 'naraku:build_ext' do
      sh(RbConfig.ruby, "#{BENCHMARK_DIR}/profile_dfa.rb")
    end

    # ── 個別スイート用 (追加の柔軟性のため) ──────────────────
    BENCHMARK_SUITES.each do |suite|
      namespace suite.to_sym do
        BENCHMARK_RUBY_FLAGS.each do |mode, flags|
          desc "Run #{suite} benchmark suite with #{mode.upcase}"
          task mode.to_sym => 'naraku:build_ext' do
            FileUtils.mkdir_p(BENCHMARK_RESULTS_DIR)
            sh(RbConfig.ruby, *flags, "#{BENCHMARK_DIR}/bench_#{suite}.rb")
          end
        end
      end
    end
  end

  desc 'Run all benchmarks (plain + yjit + zjit) and generate report'
  task benchmark: %w[
    ruby_prototype:benchmark:plain
    ruby_prototype:benchmark:yjit
    ruby_prototype:benchmark:zjit
    ruby_prototype:benchmark:report
  ]
end

namespace :ruby do
  desc 'Lint Ruby files with RuboCop'
  task :lint do
    sh 'bundle exec rubocop'
  end

  desc 'Auto-correct Ruby files with RuboCop'
  task :format do
    sh 'bundle exec rubocop -A'
  end
end

desc 'Lint source files'
task lint: 'ruby:lint'

desc 'Format C and Ruby source files'
task format: ['naraku:format', 'ruby:format']

desc 'Show available Rake tasks'
task :default do
  sh 'rake -T'
end
