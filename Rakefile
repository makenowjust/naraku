# frozen_string_literal: true

require 'bundler/setup'
require 'fileutils'
require 'minitest/test_task'
require 'rake/file_utils'
require 'rbconfig'
require 'shellwords'

UNICODE_VERSION = '17.0.0'
MRUBY_CONFIG = ENV.fetch('MRUBY_CONFIG', '../../build_config.rb')
UNICODE_RUBY_SOURCES = FileList['tools/unicode/*.rb'].to_a.freeze

# Compat charsets (D-7): name => [encoding for the reference Ruby, C symbol, scheme].
# `tools/compat/NAME.txt` is extracted from the reference Ruby (the latest
# release) by `rake naraku:extract_compat`, and checked by `rake naraku:check_compat`.
COMPAT_CHARSETS = {
  'ascii' => %w[US-ASCII nk_charset_ascii NK_SCHEME_US_ASCII],
  'iso_8859_1' => %w[ISO-8859-1 nk_charset_iso_8859_1_compat NK_SCHEME_SINGLE_BYTE],
  'shift_jis' => %w[Shift_JIS nk_charset_shift_jis_compat NK_SCHEME_SHIFT_JIS],
}.freeze

# The reference Ruby (the latest release; see tools/reference_ruby.rb), used to
# extract and check the compat charsets, and to build and test the CRuby extension.
REFERENCE_RUBY = ENV.fetch('REFERENCE_RUBY', 'ruby')

# Runs a command with the reference Ruby outside of this Bundler environment.
def sh_reference(command)
  Bundler.with_unbundled_env { sh command }
end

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
  **COMPAT_CHARSETS.to_h do |name, (_, symbol, scheme)|
    [
      "src/.gen/#{symbol.delete_prefix('nk_')}.gen.h",
      {
        deps: ['tools/gen_compat_charset.rb', "tools/compat/#{name}.txt"],
        command: "ruby tools/gen_compat_charset.rb tools/compat/#{name}.txt #{symbol} #{scheme} " \
                 "> src/.gen/#{symbol.delete_prefix('nk_')}.gen.h",
      },
    ]
  end,
}.freeze

GENERATED_HEADERS = GENERATED_HEADER_RULES.keys.freeze

def ensure_mruby_binary!
  path = 'bin/mruby'

  raise "mruby binary is missing: #{path}. Run `bundle exec rake naraku:build_mruby` first." unless File.exist?(path)

  return unless File.symlink?(path)

  link_target = File.expand_path(File.readlink(path), File.dirname(path))
  return if File.exist?(link_target)

  raise "mruby symlink target is missing: #{link_target}. Rebuild with `bundle exec rake naraku:build_mruby`."
end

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
    Bundler.with_unbundled_env do
      sh(
        { 'NARAKU_EXT_CFLAGS' => asan, 'NARAKU_EXT_LDFLAGS' => asan },
        "#{REFERENCE_RUBY} ../../../ext/naraku/extconf.rb > /dev/null && make V=0"
      )
    end
  end
  env = { 'ASAN_OPTIONS' => 'detect_leaks=0' }
  # On macOS, a Ruby built without ASan needs the ASan runtime to be preloaded.
  env['DYLD_INSERT_LIBRARIES'] = asan_runtime if RUBY_PLATFORM.include?('darwin') && File.exist?(asan_runtime)
  # Run without /bin/sh: macOS drops DYLD_* variables when running a protected binary such as /bin/sh.
  # Also resolve the Ruby binary itself: wrappers such as `mise exec` may drop them, too.
  ruby_binary = Bundler.with_unbundled_env { `#{REFERENCE_RUBY} -e 'print RbConfig.ruby'`.strip }
  command = [
    ruby_binary, '-Ibuild/ext-asan', '-Ilib', '-Itest', '-rtest_helper', '-e',
    'Dir.glob("test/**/*_test.rb").sort.each { require File.expand_path(it) }', '--',
    *Shellwords.split(ENV.fetch('TESTOPTS', ''))
  ]
  Bundler.with_unbundled_env { sh env, *command }
ensure
  # Do not leave the ASan objects for the normal build.
  sh 'make clean'
end

namespace :naraku do
  desc 'Generate Unicode/cprop headers'
  task codegen: GENERATED_HEADERS

  desc 'Extract compat charsets from the reference Ruby (REFERENCE_RUBY)'
  task :extract_compat do
    COMPAT_CHARSETS.each do |name, (encoding, _, _)|
      sh_reference "#{REFERENCE_RUBY} tools/extract_compat_charset.rb #{UNICODE_VERSION} #{encoding} > tools/compat/#{name}.txt"
    end
  end

  desc 'Check compat charsets against the reference Ruby (REFERENCE_RUBY)'
  task :check_compat do
    COMPAT_CHARSETS.each do |name, (encoding, _, _)|
      sh_reference "#{REFERENCE_RUBY} tools/extract_compat_charset.rb #{UNICODE_VERSION} #{encoding} --check tools/compat/#{name}.txt"
    end
    sh_reference "#{REFERENCE_RUBY} tools/extract_compat_charset.rb #{UNICODE_VERSION} ASCII-8BIT --check tools/compat/ascii.txt"
  end

  desc 'Build libnaraku.a (C build)'
  task build_lib: :codegen do
    sh 'make build/libnaraku.a'
  end

  desc 'Build the CRuby extension (ext/naraku) with the reference Ruby (REFERENCE_RUBY)'
  task build_ext: :build_lib do
    mkdir_p 'build/ext/naraku'
    Dir.chdir('build/ext/naraku') do
      # The extension links build/libnaraku.a statically; relink it every time.
      rm_f Dir['naraku.{bundle,so,dll}']
      sh_reference "#{REFERENCE_RUBY} ../../../ext/naraku/extconf.rb > /dev/null && make V=0"
    end
  end

  desc 'Run the CRuby tests with libnaraku.a and the extension built with ASan'
  task :test_cruby_asan do
    run_cruby_tests_with_asan
  end

  desc 'Run the tests with the CRuby extension on the reference Ruby (REFERENCE_RUBY)'
  task test_cruby: :build_ext do
    sh_reference "#{REFERENCE_RUBY} -Ibuild/ext -Ilib -Itest -rtest_helper -e " \
                 "'Dir.glob(\"test/**/*_test.rb\").sort.each { require File.expand_path(it) }' -- #{ENV.fetch('TESTOPTS', '')}"
  end

  desc 'Build mruby integration'
  task build_mruby: :build_lib do
    sh "cd submodules/mruby && rake MRUBY_CONFIG=#{MRUBY_CONFIG}"
  end

  desc 'Build mruby integration with ASan'
  task build_mruby_asan: [:clean_all] do
    sh(
      {
        'CFLAGS' => '-g -fsanitize=address',
        'LD' => 'clang',
        'LDFLAGS' => '-fsanitize=address',
      },
      'rake naraku:build_lib naraku:build_mruby'
    )
  end

  task :ensure_mruby do
    ensure_mruby_binary!
  end

  desc 'Run mruby test suite'
  task test_mruby: :ensure_mruby do
    sh 'bin/mruby test/test_run.rb'
  end

  desc 'Run mruby test suite (verbose)'
  task test_mruby_verbose: :ensure_mruby do
    sh 'bin/mruby test/test_run.rb -v'
  end

  desc 'Format C source files'
  task :format do
    sh 'make format'
  end

  desc 'Clean C build artifacts'
  task :clean do
    sh 'make clean'
  end

  desc 'Clean mruby build artifacts'
  task :clean_mruby do
    sh 'cd submodules/mruby && rake clean'
  end

  desc 'Clean C and mruby build artifacts'
  task clean_all: %i[clean clean_mruby]
end

namespace :ruby_prototype do
  desc 'Run ruby-prototype tests'
  Minitest::TestTask.create(:test) do |t|
    t.libs << 'ruby-prototype/test'
    t.libs << 'ruby-prototype/lib'
    t.test_globs = ['ruby-prototype/test/**/*_test.rb']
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
      task mode.to_sym do
        ruby_bin = RbConfig.ruby
        FileUtils.mkdir_p(BENCHMARK_RESULTS_DIR)
        FileUtils.rm_f("#{BENCHMARK_RESULTS_DIR}/#{mode}.json")

        BENCHMARK_SUITES.each do |suite|
          bench_file = "#{BENCHMARK_DIR}/bench_#{suite}.rb"
          sh([ruby_bin, *flags, bench_file].join(' '))
        end
      end
    end

    # ── レポート生成のみ ──────────────────────────────────────
    desc 'Generate Markdown report from existing JSON results'
    task :report do
      sh "#{RbConfig.ruby} #{BENCHMARK_DIR}/generate_report.rb"
    end

    desc 'Profile DFA matcher hot paths (stackprof + memory_profiler)'
    task :profile do
      sh "#{RbConfig.ruby} #{BENCHMARK_DIR}/profile_dfa.rb"
    end

    # ── 個別スイート用 (追加の柔軟性のため) ──────────────────
    BENCHMARK_SUITES.each do |suite|
      namespace suite.to_sym do
        BENCHMARK_RUBY_FLAGS.each do |mode, flags|
          desc "Run #{suite} benchmark suite with #{mode.upcase}"
          task mode.to_sym do
            ruby_bin = RbConfig.ruby
            FileUtils.mkdir_p(BENCHMARK_RESULTS_DIR)
            sh([ruby_bin, *flags, "#{BENCHMARK_DIR}/bench_#{suite}.rb"].join(' '))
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
