# frozen_string_literal: true

require 'bundler/setup'
require 'fileutils'
require 'rake/file_utils'
require 'rbconfig'
require 'shellwords'

UNICODE_VERSION = '17.0.0'
UNICODE_RUBY_SOURCES = FileList['tools/unicode/*.rb'].to_a.freeze

# Compat charsets (compat-and-consistent-charsets): name => [C symbol, scheme]. They are made from the
# correct data (the UCD and `tools/compat/mappings`) and the quirks of Onigmo
# kept for compatibility (`tools/compat_rules.rb`).
COMPAT_CHARSETS = {
  'ascii' => %w[nk_charset_ascii NK_SCHEME_US_ASCII],
  'iso_8859_1' => %w[nk_charset_iso_8859_1_compat NK_SCHEME_SINGLE_BYTE],
  'shift_jis' => %w[nk_charset_shift_jis_compat NK_SCHEME_SHIFT_JIS],
  'euc_jp' => %w[nk_charset_euc_jp_compat NK_SCHEME_EUC_JP],
  'windows_31j' => %w[nk_charset_windows_31j_compat NK_SCHEME_SHIFT_JIS],
  # ---- Korean (EUC-KR, CP949): tools/compat/korean.rb

  # ---- Simplified Chinese (GB2312, GB12345, GBK, GB18030): tools/compat/simplified_chinese.rb

  # ---- Traditional Chinese (Big5, CP950, Big5-HKSCS, CP951, Big5-UAO, EUC-TW): tools/compat/traditional_chinese.rb
  'big5' => %w[nk_charset_big5_compat NK_SCHEME_BIG5],
  'big5_hkscs' => %w[nk_charset_big5_hkscs_compat NK_SCHEME_BIG5_HKSCS],
  'big5_uao' => %w[nk_charset_big5_uao_compat NK_SCHEME_BIG5_UAO],
  'euc_tw' => %w[nk_charset_euc_tw_compat NK_SCHEME_EUC_TW],

  # ---- Special (MacJapanese, Emacs-Mule): tools/compat/special.rb

  # ---- Single-byte (the remaining single-byte encodings): tools/compat/single_byte.rb

}.freeze

# Consistent charsets of non-Unicode encodings (consistent-charset-runtime-form-and-cache):
# name => [C symbol, scheme]. They are the table from codes to Unicode of the
# correct data and the case folding restricted to the charset.
CONSISTENT_CHARSETS = {
  'iso_8859_1' => %w[nk_charset_iso_8859_1_consistent NK_SCHEME_SINGLE_BYTE],
  'shift_jis' => %w[nk_charset_shift_jis_consistent NK_SCHEME_SHIFT_JIS],
  'euc_jp' => %w[nk_charset_euc_jp_consistent NK_SCHEME_EUC_JP],
  'windows_31j' => %w[nk_charset_windows_31j_consistent NK_SCHEME_SHIFT_JIS],
  'sjis_docomo' => %w[nk_charset_sjis_docomo_consistent NK_SCHEME_SHIFT_JIS],
  'sjis_kddi' => %w[nk_charset_sjis_kddi_consistent NK_SCHEME_SHIFT_JIS],
  'sjis_softbank' => %w[nk_charset_sjis_softbank_consistent NK_SCHEME_SHIFT_JIS],
  'cp51932' => %w[nk_charset_cp51932_consistent NK_SCHEME_EUC_JP],
  'eucjp_ms' => %w[nk_charset_eucjp_ms_consistent NK_SCHEME_EUC_JP],
  'euc_jis_2004' => %w[nk_charset_euc_jis_2004_consistent NK_SCHEME_EUC_JP],
  'shift_jis_2004' => %w[nk_charset_shift_jis_2004_consistent NK_SCHEME_SHIFT_JIS],
  # ---- Korean (EUC-KR, CP949): tools/compat/korean.rb

  # ---- Simplified Chinese (GB2312, GB12345, GBK, GB18030): tools/compat/simplified_chinese.rb

  # ---- Traditional Chinese (Big5, CP950, Big5-HKSCS, CP951, Big5-UAO, EUC-TW): tools/compat/traditional_chinese.rb
  'big5' => %w[nk_charset_big5_consistent NK_SCHEME_BIG5],
  'cp950' => %w[nk_charset_cp950_consistent NK_SCHEME_BIG5],
  'big5_hkscs' => %w[nk_charset_big5_hkscs_consistent NK_SCHEME_BIG5_HKSCS],
  'cp951' => %w[nk_charset_cp951_consistent NK_SCHEME_BIG5_HKSCS],
  'big5_uao' => %w[nk_charset_big5_uao_consistent NK_SCHEME_BIG5_UAO],
  'euc_tw' => %w[nk_charset_euc_tw_consistent NK_SCHEME_EUC_TW],

  # ---- Special (MacJapanese, Emacs-Mule): tools/compat/special.rb

  # ---- Single-byte (the remaining single-byte encodings): tools/compat/single_byte.rb

}.freeze

# The version of Ruby whose converters the mappings of the compat charsets are
# checked against (`tools/check_mappings.rb`). Run with that Ruby, e.g.
# `CONVERTER_RUBY="mise exec ruby@4.0.10 -- ruby" rake naraku:check_mappings`.
CONVERTER_RUBY_VERSION = '4.0.10'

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
  'src/.gen/case_info_unicode.gen.h' => {
    deps: ['tools/gen_case_map.rb', *UNICODE_RUBY_SOURCES],
    command: "ruby tools/gen_case_map.rb #{UNICODE_VERSION} --unicode-lookup > src/.gen/case_info_unicode.gen.h",
  },
  **COMPAT_CHARSETS.to_h do |name, (symbol, scheme)|
    [
      "src/.gen/#{symbol.delete_prefix('nk_')}.gen.h",
      {
        deps: ['tools/gen_compat_charset.rb', 'tools/compat_charset.rb', 'tools/compat_rules.rb', *FileList['tools/compat/*.rb'],
               *FileList['tools/compat/mappings/**/*.{TXT,txt}'], *UNICODE_RUBY_SOURCES],
        command: "ruby tools/gen_compat_charset.rb #{UNICODE_VERSION} #{name} #{symbol} #{scheme} " \
                 "> src/.gen/#{symbol.delete_prefix('nk_')}.gen.h",
      },
    ]
  end,
  **CONSISTENT_CHARSETS.to_h do |name, (symbol, scheme)|
    [
      "src/.gen/#{symbol.delete_prefix('nk_')}.gen.h",
      {
        deps: ['tools/gen_consistent_charset.rb', 'tools/compat_charset.rb', 'tools/compat_rules.rb', *FileList['tools/compat/*.rb'],
               *FileList['tools/compat/mappings/**/*.{TXT,txt}'], *UNICODE_RUBY_SOURCES],
        command: "ruby tools/gen_consistent_charset.rb #{UNICODE_VERSION} #{name} #{symbol} #{scheme} " \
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

  desc "Check the mappings of the compat charsets against Ruby #{CONVERTER_RUBY_VERSION}'s converters"
  task :check_mappings do
    # The Ruby of the converters runs outside the bundle of this Rakefile.
    Bundler.with_unbundled_env do
      sh("#{ENV.fetch('CONVERTER_RUBY', 'ruby')} tools/check_mappings.rb #{CONVERTER_RUBY_VERSION}")
    end
  end

  # The generated headers are in the repository, so that building Naraku does
  # not need Ruby. This task checks that they are the same as the output of the
  # generators.
  desc 'Check that the generated headers in the repository match the generators'
  task :check_generated do
    out_dir = 'build/check_generated'
    rm_rf out_dir
    stale = GENERATED_HEADER_RULES.filter_map do |target, rule|
      out = File.join(out_dir, target)
      mkdir_p File.dirname(out)
      sh(rule[:command].sub(/> #{Regexp.escape(target)}\z/, "> #{out}"))
      target unless FileUtils.compare_file(target, out)
    end
    abort "The generated headers differ from the generators: #{stale.join(', ')}" unless stale.empty?
    puts 'The generated headers match the generators.'
  end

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
