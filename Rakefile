# frozen_string_literal: true

require 'bundler/setup'
require 'etc'
require 'fileutils'
require 'rake/file_utils'
require 'rbconfig'
require 'shellwords'

require_relative 'rakelib/doc_translations'
require_relative 'rakelib/memory_watchdog'
require_relative 'test/ruby/spec_cases'
require_relative 'tools/lib/unicode/version'

UNICODE_VERSION = Unicode::VERSION
UNICODE_OLDER_VERSIONS = Unicode::OLDER_VERSIONS

CONVERTER_RUBY_VERSION = '4.0.10'

# Another major version of clang-format formats some of the C files differently.
CLANG_FORMAT_MAJOR_VERSION = 23

def test_loader(dir) = "Dir.glob(#{"#{dir}/**/*_test.rb".inspect}).sort.each { require File.expand_path(it) }"

ASSERTIONS_FLAG = '-DNARAKU_ASSERTIONS'
TEST_LIBRARY = 'build/test-c/plain/libnaraku.a'

# Not through /bin/sh: macOS drops the DYLD_* variables when running a protected
# binary such as /bin/sh.
def run_c_ext_tests(ext_dir, env = {}, dir: 'test/ruby', libs: [])
  command = [RbConfig.ruby, "-I#{ext_dir}", '-Ilib', *libs.map { "-I#{it}" }, '-e', test_loader(dir), '--',
             *Shellwords.split(ENV.fetch('TESTOPTS', ''))]
  count = Integer(ENV.fetch('JOBS', Etc.nprocessors))
  with_memory_watchdog do |watchdog|
    next run_watched(watchdog, env, *command, label: "the tests of #{dir}") if count <= 1

    log_dir = 'build/test-c-ext'
    queue = File.join(log_dir, 'queue')
    rm_rf queue
    mkdir_p queue
    queue_env = env.merge('NARAKU_TEST_QUEUE' => File.expand_path(queue))
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    logs = Array.new(count) do |i|
      log = File.join(log_dir, "part-#{i}.log")
      watchdog.spawn(queue_env, *command, out: log, err: %i[child out], label: "the tests of #{dir} (#{log})")
      log
    end
    failed = logs.zip(watchdog.wait).count do |log, status|
      puts "---- #{log}", File.read(log)
      !status&.success?
    end
    puts format('%d processes, %.1fs', count, Process.clock_gettime(Process::CLOCK_MONOTONIC) - started)
    # The outputs before the failure, also into a file.
    $stdout.flush
    abort watchdog.report if watchdog.killed?
    abort "#{failed} of the #{count} processes of the tests failed." if failed.positive?
  end
end

# For the tests that do not load Naraku.
def run_ruby_tests(dir)
  command = [RbConfig.ruby, '-e', test_loader(dir), '--', *Shellwords.split(ENV.fetch('TESTOPTS', ''))]
  with_memory_watchdog { |watchdog| run_watched(watchdog, {}, *command, label: "the tests of #{dir}") }
end

def with_memory_watchdog
  watchdog = MemoryWatchdog.new
  yield watchdog
  report = watchdog.report
  puts report if report
end

def run_watched(watchdog, env, *command, **)
  rake_output_message Shellwords.join(command)
  watchdog.spawn(env, *command, **)
  status = watchdog.wait.first
  # On a line of its own, after a line of progress of the tests.
  abort "\n#{watchdog.report}" if watchdog.killed?
  raise "Command failed with status (#{status&.exitstatus}): [#{Shellwords.join(command)}]" unless status&.success?
end

# For a Ruby built without ASan. On Linux, the runtime of the compiler of Ruby,
# which builds the extension.
def asan_preload_env
  if RUBY_PLATFORM.include?('darwin')
    variable = 'DYLD_INSERT_LIBRARIES'
    candidates = [%w[clang libclang_rt.asan_osx_dynamic.dylib]]
  else
    variable = 'LD_PRELOAD'
    cc = RbConfig::CONFIG['CC']
    candidates = [[cc, 'libasan.so'], [cc, "libclang_rt.asan-#{RbConfig::CONFIG['host_cpu']}.so"]]
  end
  runtime = candidates.map { |cc, name| `#{cc} -print-file-name=#{name}`.strip }.find { File.file?(it) }
  runtime ? { variable => runtime } : {}
end

def asan_no_stack_flag
  `#{RbConfig::CONFIG['CC']} --version`.include?('clang') ? '-mllvm -asan-stack=0' : '--param asan-stack=0'
end

def run_c_ext_tests_with_asan
  asan = ENV.fetch('ASAN_FLAGS', '-fsanitize=address -fno-omit-frame-pointer')
  sh 'make clean'
  # With the internal assertions, as the tests in C.
  sh({ 'CFLAGS' => "-g #{asan} #{ASSERTIONS_FLAG}" }, 'make build/libnaraku.a')
  mkdir_p 'build/ext-asan/naraku'
  Dir.chdir('build/ext-asan/naraku') do
    rm_f Dir['naraku.{bundle,so,dll}']
    # The stack of the extension is not instrumented: an exception of Ruby
    # leaves its functions by a jump that ASan does not see, so their redzones
    # would stay poisoned. The library, which no exception leaves, is.
    sh(
      { 'NARAKU_EXT_CFLAGS' => "#{asan} #{asan_no_stack_flag} #{ASSERTIONS_FLAG}", 'NARAKU_EXT_LDFLAGS' => asan },
      "#{RbConfig.ruby} ../../../ext/naraku/extconf.rb > /dev/null && make V=0"
    )
  end
  # Ruby does not free all at exit, and ASan would unmap the alternate signal
  # stacks of Ruby's threads as its own. With detect_stack_use_after_return,
  # the local variables of the extension would live in the heap, where the GC
  # of Ruby does not look.
  options = { 'ASAN_OPTIONS' => 'detect_leaks=0:use_sigaltstack=0:detect_stack_use_after_return=0' }
  run_c_ext_tests('build/ext-asan', options.merge(asan_preload_env))
ensure
  # Do not leave the ASan objects for the normal build.
  sh 'make clean'
end

# TESTOPTS is passed to the runner of the tests in C.
def run_c_tests(config, cc)
  runner = "build/test-c/#{config}/naraku_test"
  args = ['make', runner, "TEST_C_CONFIG=#{config}"]
  args << "CC=#{cc}" if cc
  sh(*args)
  jobs = ENV.key?('JOBS') ? ['-j', ENV.fetch('JOBS')] : []
  with_memory_watchdog do |watchdog|
    run_watched(watchdog, {}, runner, *jobs, *Shellwords.split(ENV.fetch('TESTOPTS', '')))
  end
end

def run_cbmc
  args = %w[SCHEMES HARNESSES].filter_map { |name| "#{name}=#{ENV.fetch(name)}" if ENV.key?(name) }
  sh 'make', '-k', '-C', 'verify/cbmc', "-j#{ENV.fetch('JOBS', Etc.nprocessors)}", *args, 'check'
end

FUZZ_DIR = 'verify/fuzz'
FUZZ_BUILD = 'build/fuzz'

def fuzz_targets
  all = FileList["#{FUZZ_DIR}/targets/*.c"].map { File.basename(it, '.c') }.sort
  chosen = ENV.fetch('TARGETS', '').split
  unknown = chosen - all
  abort "Unknown fuzz targets: #{unknown.join(' ')} (the targets: #{all.join(' ')})" unless unknown.empty?
  chosen.empty? ? all : chosen
end

def fuzz_make(*)
  sh('make', '-C', FUZZ_DIR, "-j#{ENV.fetch('JOBS', Etc.nprocessors)}", "TARGETS=#{fuzz_targets.join(' ')}", *)
end

def replay_fuzz_corpus
  fuzz_make(*fuzz_targets.map { "../../#{FUZZ_BUILD}/replay/bin/#{it}" })
  with_memory_watchdog do |watchdog|
    fuzz_targets.each do |target|
      corpus = "#{FUZZ_DIR}/corpus/#{target}"
      run_watched(watchdog, {}, "#{FUZZ_BUILD}/replay/bin/#{target}", corpus) if File.directory?(corpus)
    end
  end
end

def fuzz_env
  tmp = File.expand_path("#{FUZZ_BUILD}/tmp")
  mkdir_p tmp
  { 'TMPDIR' => tmp }
end

def run_fuzz
  fuzz_make
  time = Integer(ENV.fetch('TIME', '30'))
  jobs = Integer(ENV.fetch('JOBS', Etc.nprocessors))
  max_len = Integer(ENV.fetch('MAX_LEN', '4096'))
  failed = fuzz_targets.reject do |target|
    work = "#{FUZZ_BUILD}/corpus/#{target}"
    artifacts = "#{FUZZ_BUILD}/artifacts/#{target}/"
    mkdir_p [work, artifacts]
    inputs = ["#{FUZZ_DIR}/corpus/#{target}", "#{FUZZ_BUILD}/seeds/#{target}"].select { File.directory?(it) }
    system(fuzz_env, "#{FUZZ_BUILD}/libfuzzer/bin/#{target}", work, *inputs, "-fork=#{jobs}",
           "-max_total_time=#{time}", "-max_len=#{max_len}", "-artifact_prefix=#{artifacts}", '-print_final_stats=1')
  end
  abort "The fuzzing of #{failed.join(', ')} found failing inputs (#{FUZZ_BUILD}/artifacts)." unless failed.empty?
end

def merge_fuzz_corpus
  fuzz_make
  fuzz_targets.each do |target|
    corpus = "#{FUZZ_DIR}/corpus/#{target}"
    merged = "#{FUZZ_BUILD}/merged/#{target}"
    rm_rf merged
    mkdir_p [merged, corpus]
    inputs = [corpus, "#{FUZZ_BUILD}/corpus/#{target}"].select { File.directory?(it) }
    sh(fuzz_env, "#{FUZZ_BUILD}/libfuzzer/bin/#{target}", '-merge=1', merged, *inputs)
    rm Dir["#{corpus}/*"]
    cp Dir["#{merged}/*"], corpus
    files = Dir["#{corpus}/*"]
    puts format('%s: %d inputs, %d bytes', target, files.size, files.sum { File.size(it) })
  end
end

desc 'Build libnaraku.a'
task :build do
  sh 'make build/libnaraku.a'
end

namespace :build do
  desc 'Build the C extension (ext/naraku), the entry point of the tests in Ruby, with the assertions'
  task :ext do
    sh "make #{TEST_LIBRARY}"
    library = File.expand_path(TEST_LIBRARY)
    mkdir_p 'build/ext/naraku'
    Dir.chdir('build/ext/naraku') do
      # The extension links the library statically; relink it every time.
      rm_f Dir['naraku.{bundle,so,dll}']
      sh(
        { 'NARAKU_LIB' => library, 'NARAKU_EXT_CFLAGS' => ASSERTIONS_FLAG },
        "#{RbConfig.ruby} ../../../ext/naraku/extconf.rb > /dev/null && make V=0"
      )
    end
  end
end

desc 'Clean the build artifacts'
task :clean do
  sh 'make clean'
end

desc 'Run all tests for C, Ruby, Kagura, Kikyo, Optcarrot, tools and builds'
task test: %w[test:c test:ruby test:kagura test:kikyo test:kikyo:optcarrot test:tools test:builds]

namespace :test do
  desc 'Run the tests in C (test/c) built with cc, without Ruby'
  task(:c) { run_c_tests('plain', ENV.fetch('CC', nil)) }

  namespace :c do
    desc 'Run the tests in C with AddressSanitizer and UBSan (CC defaults to clang)'
    task(:asan) { run_c_tests('asan', ENV.fetch('CC', 'clang')) }

    desc 'Run the tests in C with ThreadSanitizer (CC defaults to clang)'
    task(:tsan) { run_c_tests('tsan', ENV.fetch('CC', 'clang')) }

    desc 'Run the tests in C built with Fil-C (FILC_CC: <fil-c>/build/bin/clang of a release, Linux only)'
    task(:filc) { run_c_tests('filc', ENV.fetch('FILC_CC') { abort 'Set FILC_CC to the clang of Fil-C.' }) }
  end

  desc 'Run the tests in Ruby (test/ruby) with the C extension'
  task ruby: %w[build:ext data:mappings] do
    run_c_ext_tests('build/ext')
  end

  namespace :ruby do
    desc 'Run the tests in Ruby with libnaraku.a and the extension built with ASan'
    task asan: 'data:mappings' do
      run_c_ext_tests_with_asan
    end
  end

  desc 'Run the tests of Kagura, the reference implementation (kagura/test), with the C extension'
  task kagura: 'build:ext' do
    run_c_ext_tests('build/ext', dir: 'kagura/test', libs: ['kagura/lib'])
  end

  desc 'Run the tests of Kikyo, the translator of the compiler to C (kikyo/test), with the C extension'
  task kikyo: 'build:ext' do
    run_c_ext_tests('build/ext', dir: 'kikyo/test', libs: ['kikyo/lib'])
  end

  namespace :kikyo do
    desc 'Build and test the Optcarrot example with the C extension and standalone executable'
    task :optcarrot do
      Dir.chdir('kikyo/examples/optcarrot') { ruby '-S', 'rake', 'test' }
    end
  end

  desc 'Run the tests of the libraries of the Rake tasks and of the generators (test/tools), without the C extension'
  task(tools: 'data:unicode') { run_ruby_tests('test/tools') }

  desc "Check the onigmo fields of the test cases of docs/ja/spec against Ruby #{SpecCases::ONIGMO_RUBY_VERSION} " \
       "(test/spec_onigmo; skipped on another Ruby, run it by mise exec ruby@#{SpecCases::ONIGMO_RUBY_VERSION} -- " \
       'bundle exec rake test:spec_onigmo)'
  task(:spec_onigmo) { run_ruby_tests('test/spec_onigmo') }

  desc 'Run the tests of the builds (test/builds): the sources for prism and of each encoding alone, ' \
       'the imported data, the allocator of the host, the checks of the host in the API of Onigmo, ' \
       'the public headers and the programs written for Onigmo ' \
       '(JOBS= processes of make)'
  task(:builds) { run_ruby_tests('test/builds') }
end

desc 'Run all the lints (lint:ruby, lint:c, lint:downloaded_mappings, lint:generated, lint:mappings)'
task lint: %w[lint:ruby lint:c lint:downloaded_mappings lint:generated lint:mappings]

namespace :lint do
  desc 'Lint Ruby files with RuboCop'
  task :ruby do
    sh 'bundle exec rubocop'
  end

  desc "Check that the C files are formatted (with clang-format #{CLANG_FORMAT_MAJOR_VERSION})"
  task c: :clang_format_version do
    sh 'make check-format'
  end

  task :clang_format_version do
    version = begin
      `clang-format --version`[/version (\d+)\./, 1]
    rescue Errno::ENOENT
      nil
    end
    unless version == CLANG_FORMAT_MAJOR_VERSION.to_s
      abort "clang-format #{CLANG_FORMAT_MAJOR_VERSION} is needed to format the C files and to check their format " \
            "(found #{version ? "clang-format #{version}" : 'none'})."
    end
  end

  desc "Check the mappings of the compat charsets against Ruby #{CONVERTER_RUBY_VERSION}'s converters"
  task mappings: 'data:mappings' do
    # The Ruby of the converters runs outside the bundle of this Rakefile.
    Bundler.with_unbundled_env do
      sh("#{ENV.fetch('CONVERTER_RUBY', 'ruby')} tools/check_mappings.rb #{CONVERTER_RUBY_VERSION}")
    end
  end
end

desc 'Check that docs/ja and docs/en are translations of each other: the pairs, their hashes, the test cases and the links'
task :translations do
  failures = DocTranslations.check(__dir__)
  next puts "The #{DocTranslations::LANGUAGES.map { "docs/#{it}" }.join(' and ')} are in sync." if failures.empty?

  abort [*failures, '', "#{failures.size} differences in the translations.", DocTranslations::NOTICE].join("\n")
end

namespace :translations do
  desc 'Record in a pair of docs/ja and docs/en the hash of each other, once someone has compared them (paths of docs/ja or docs/en)'
  task :stamp, [:path] do |_, args|
    paths = [args[:path], *args.extras].compact
    abort 'Give the paths: rake "translations:stamp[docs/ja/spec/a.md,docs/ja/spec/b.md]"' if paths.empty?
    paths.each { |path| DocTranslations.stamp(__dir__, path).each { puts "Stamped #{it}" } }
  rescue DocTranslations::Error => e
    abort e.message
  end
end

namespace :verify do
  desc 'Prove the scheme API with CBMC and check that no proof holds vacuously (verify/cbmc; SCHEMES=, HARNESSES=, JOBS=)'
  task(:cbmc) { run_cbmc }

  desc 'Fuzz the targets of verify/fuzz with libFuzzer (TARGETS=, TIME= seconds each, JOBS=, MAX_LEN=, CLANG=)'
  task(:fuzz) { run_fuzz }

  namespace :fuzz do
    desc 'Build the fuzz targets with libFuzzer, ASan and UBSan (TARGETS=, CLANG=)'
    task(:build) { fuzz_make }

    desc 'Minimize the corpus of the fuzz targets into verify/fuzz/corpus (TARGETS=)'
    task(:merge) { merge_fuzz_corpus }

    desc 'Run the fuzz targets on their corpus without libFuzzer (TARGETS=, CC=)'
    task(:replay) { replay_fuzz_corpus }

    desc 'Write the seeds of the fuzz targets from test/cases into build/fuzz/seeds'
    task(:seed) { fuzz_make('seeds') }
  end
end

desc 'Format C and Ruby source files'
task format: %w[format:c format:ruby]

namespace :format do
  desc "Format C source files (with clang-format #{CLANG_FORMAT_MAJOR_VERSION})"
  task c: 'lint:clang_format_version' do
    sh 'make format'
  end

  desc 'Auto-correct Ruby files with RuboCop'
  task :ruby do
    sh 'bundle exec rubocop -A'
  end
end

task default: :build
