# frozen_string_literal: true

require 'bundler/setup'
require 'etc'
require 'fileutils'
require 'rake/file_utils'
require 'rbconfig'
require 'shellwords'

# The code that only the tasks use is in rakelib/: the tasks of the generated
# files (generate.rake, with the generators in rakelib/generators/) and of
# the data that the repository does not contain (data.rake), which Rake loads
# after this file, and the libraries that this file requires. The libraries
# that the tasks share with the tests and the tools are in tools/lib/.
require_relative 'rakelib/memory_watchdog'
require_relative 'tools/lib/unicode/version'

# The version of Unicode and the older versions that the Unicode charset
# answers for (tools/lib/unicode/version.rb).
UNICODE_VERSION = Unicode::VERSION
UNICODE_OLDER_VERSIONS = Unicode::OLDER_VERSIONS

# The version of Ruby whose converters the mappings of the compat charsets are
# checked against (`tools/check_mappings.rb`). Run with that Ruby, e.g.
# `CONVERTER_RUBY="mise exec ruby@4.0.10 -- ruby" rake lint:mappings`.
CONVERTER_RUBY_VERSION = '4.0.10'

# The major version of clang-format that the C files are formatted with
# (`rake format:c`, `rake lint:c`): another major version formats some of them
# in another way. The CI installs a release of it (.github/workflows/ci.yml).
CLANG_FORMAT_MAJOR_VERSION = 23

# The command to load the test files in `dir` (the tests run on the Ruby running
# rake).
def test_loader(dir) = "Dir.glob(#{"#{dir}/**/*_test.rb".inspect}).sort.each { require File.expand_path(it) }"

# The define that turns on the assertions of the internal code
# (naraku/internal/assertions.h) in the builds of the tests (ASSERTIONS_FLAGS
# of config.mk).
ASSERTIONS_FLAG = '-DNARAKU_ASSERTIONS'
# The library of the core built with the tests in C (Makefile), with the
# assertions, which the CRuby extension of the tests links.
TEST_LIBRARY = 'build/test-c/plain/libnaraku.a'

# Runs the CRuby tests in `dir` with the extension in `ext_dir`, in JOBS
# processes (by default, one per processor) that take the tests in turn
# (test/ruby/test_helper.rb); the output of each process is printed after all have
# ended. `libs` are more directories to load from. Not through /bin/sh: macOS
# drops DYLD_* variables of `env` when running a protected binary such as
# /bin/sh.
def run_cruby_tests(ext_dir, env = {}, dir: 'test/ruby', libs: [])
  command = [RbConfig.ruby, "-I#{ext_dir}", '-Ilib', *libs.map { "-I#{it}" }, '-e', test_loader(dir), '--',
             *Shellwords.split(ENV.fetch('TESTOPTS', ''))]
  count = Integer(ENV.fetch('JOBS', Etc.nprocessors))
  with_memory_watchdog do |watchdog|
    next run_watched(watchdog, env, *command, label: "the tests of #{dir}") if count <= 1

    log_dir = 'build/test-cruby'
    mkdir_p log_dir
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    logs = Array.new(count) do |i|
      log = File.join(log_dir, "part-#{i}.log")
      shard_env = env.merge('NARAKU_TEST_SHARD' => "#{i}/#{count}")
      watchdog.spawn(shard_env, *command, out: log, err: %i[child out], label: "the tests of #{dir} (#{log})")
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

# Runs the tests in `dir` that do not load Naraku, in one process, under the
# watchdog of the memory (with the processes that the tests run, as the makes
# of the tests of the builds).
def run_ruby_tests(dir)
  command = [RbConfig.ruby, '-e', test_loader(dir), '--', *Shellwords.split(ENV.fetch('TESTOPTS', ''))]
  with_memory_watchdog { |watchdog| run_watched(watchdog, {}, *command, label: "the tests of #{dir}") }
end

# The processes of the tests run under a watchdog of their memory
# (rakelib/memory_watchdog.rb): when a process of the tests takes more than
# MEMORY_LIMIT, the watchdog kills the tests, and the task fails with its
# report. The block spawns the processes with `watchdog.spawn` and waits for
# them; then the peak of their memory is printed.
def with_memory_watchdog
  watchdog = MemoryWatchdog.new
  yield watchdog
  report = watchdog.report
  puts report if report
end

# Runs a command of the tests as `sh` does (not through /bin/sh), under the
# watchdog of the memory.
def run_watched(watchdog, env, *command, **)
  rake_output_message Shellwords.join(command)
  watchdog.spawn(env, *command, **)
  status = watchdog.wait.first
  # On a line of its own, after a line of progress of the tests.
  abort "\n#{watchdog.report}" if watchdog.killed?
  raise "Command failed with status (#{status&.exitstatus}): [#{Shellwords.join(command)}]" unless status&.success?
end

# Builds libnaraku.a and the CRuby extension with ASan, and runs the CRuby tests.
# The environment that preloads the ASan runtime into a Ruby built without
# ASan: on macOS the runtime of clang, and on Linux the one of the compiler of
# Ruby, which builds the extension (gcc's libasan.so, or clang's).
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

# The flag of the compiler of Ruby, which builds the extension, that keeps
# ASan from instrumenting the stack: no redzones around the local variables.
def asan_no_stack_flag
  `#{RbConfig::CONFIG['CC']} --version`.include?('clang') ? '-mllvm -asan-stack=0' : '--param asan-stack=0'
end

def run_cruby_tests_with_asan
  asan = ENV.fetch('ASAN_FLAGS', '-fsanitize=address -fno-omit-frame-pointer')
  sh 'make clean'
  # With the assertions of the internal code, as the tests in C.
  sh({ 'CFLAGS' => "-g #{asan} #{ASSERTIONS_FLAG}" }, 'make build/libnaraku.a')
  mkdir_p 'build/ext-asan/naraku'
  Dir.chdir('build/ext-asan/naraku') do
    rm_f Dir['naraku.{bundle,so,dll}']
    # The stack of the extension is not instrumented: an exception of Ruby
    # leaves its functions by a jump that ASan does not see (`__builtin_longjmp`
    # in a Ruby built by gcc), so the redzones of their local variables would
    # stay poisoned, and ASan would report the next use of that stack by Ruby.
    # The heap is checked, and the stack of the library (libnaraku.a), which no
    # exception leaves, is instrumented.
    sh(
      { 'NARAKU_EXT_CFLAGS' => "#{asan} #{asan_no_stack_flag} #{ASSERTIONS_FLAG}", 'NARAKU_EXT_LDFLAGS' => asan },
      "#{RbConfig.ruby} ../../../ext/naraku/extconf.rb > /dev/null && make V=0"
    )
  end
  # Ruby does not free all at exit, and it gives its threads alternate signal
  # stacks of its own, which ASan would unmap as its own when a thread ends.
  # ASan must keep the local variables of the extension on the stack
  # (`detect_stack_use_after_return=0`, on by default on Linux): it would put
  # them in frames in the heap, where the GC of a Ruby built without ASan does
  # not look, so an object held only by a local variable would be freed.
  options = { 'ASAN_OPTIONS' => 'detect_leaks=0:use_sigaltstack=0:detect_stack_use_after_return=0' }
  run_cruby_tests('build/ext-asan', options.merge(asan_preload_env))
ensure
  # Do not leave the ASan objects for the normal build.
  sh 'make clean'
end

# Builds and runs the tests in C (test/c), which call the core directly,
# without Ruby: the runner of `make test-c`, under the watchdog of the memory,
# in JOBS worker processes (by default, one per processor). TESTOPTS is passed
# to the runner (`--full`, `--exhaustive`, `-j N`, `--all-failures`, `--list`,
# or patterns of the names of the tests).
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

# Runs the proofs of the scheme API with CBMC and the check that no proof holds
# vacuously (verify/cbmc/README.md). CBMC runs by hand, not on CI.
def run_cbmc
  args = %w[SCHEMES HARNESSES].filter_map { |name| "#{name}=#{ENV.fetch(name)}" if ENV.key?(name) }
  sh 'make', '-k', '-C', 'verify/cbmc', "-j#{ENV.fetch('JOBS', Etc.nprocessors)}", *args, 'check'
end

# The fuzz targets (verify/fuzz/README.md): the files of verify/fuzz/targets,
# or TARGETS. They run by hand, not on CI.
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

# Runs each target on its corpus without libFuzzer, as `make replay` (built
# with CC), under the watchdog of the memory.
def replay_fuzz_corpus
  fuzz_make(*fuzz_targets.map { "../../#{FUZZ_BUILD}/replay/bin/#{it}" })
  with_memory_watchdog do |watchdog|
    fuzz_targets.each do |target|
      corpus = "#{FUZZ_DIR}/corpus/#{target}"
      run_watched(watchdog, {}, "#{FUZZ_BUILD}/replay/bin/#{target}", corpus) if File.directory?(corpus)
    end
  end
end

# The environment of libFuzzer: its temporary files in the build.
def fuzz_env
  tmp = File.expand_path("#{FUZZ_BUILD}/tmp")
  mkdir_p tmp
  { 'TMPDIR' => tmp }
end

# Runs each target for TIME seconds (by default 30) in JOBS processes (libFuzzer's
# -fork), from its corpus and its seeds (`rake verify:fuzz:seed`), into
# build/fuzz/corpus/<target>; a failing input is written to
# build/fuzz/artifacts/<target>/. MAX_LEN is the longest input (by default 4096).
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

# Minimizes the corpus of each target: the inputs of verify/fuzz/corpus/<target>
# and of build/fuzz/corpus/<target> (the runs of `rake verify:fuzz`) that
# reach some coverage not reached by smaller ones (libFuzzer's -merge=1)
# become the new verify/fuzz/corpus/<target>.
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
  # The extension links the library of the objects of the tests in C, which
  # check the assertions of the internal code (naraku/internal/assertions.h),
  # not build/libnaraku.a, which does not.
  desc 'Build the CRuby extension (ext/naraku), the entry point of the tests in Ruby, with the assertions'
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

desc 'Run the tests in C, the tests in Ruby, the tests of Kagura, the tests of Kikyo, the tests of the tools and the tests of the builds'
task test: %w[test:c test:ruby test:kagura test:kikyo test:tools test:builds]

namespace :test do
  desc 'Run the tests in C (test/c) built with cc, without Ruby'
  task(:c) { run_c_tests('plain', ENV.fetch('CC', nil)) }

  namespace :c do
    desc 'Run the tests in C with AddressSanitizer and UBSan (CC defaults to clang)'
    task(:asan) { run_c_tests('asan', ENV.fetch('CC', 'clang')) }

    desc 'Run the tests in C built with Fil-C (FILC_CC: <fil-c>/build/bin/clang of a release, Linux only)'
    task(:filc) { run_c_tests('filc', ENV.fetch('FILC_CC') { abort 'Set FILC_CC to the clang of Fil-C.' }) }
  end

  desc 'Run the tests in Ruby (test/ruby) with the CRuby extension'
  task ruby: %w[build:ext data:mappings] do
    run_cruby_tests('build/ext')
  end

  namespace :ruby do
    desc 'Run the tests in Ruby with libnaraku.a and the extension built with ASan'
    task asan: 'data:mappings' do
      run_cruby_tests_with_asan
    end
  end

  # Kagura (kagura/), the reference implementation, is not a part of Naraku:
  # a plain implementation of the matching on the tree of the parser, which
  # defines the results of a matching.
  desc 'Run the tests of Kagura, the reference implementation (kagura/test), with the CRuby extension'
  task kagura: 'build:ext' do
    run_cruby_tests('build/ext', dir: 'kagura/test', libs: ['kagura/lib'])
  end

  # Kikyo (kikyo/) translates the compiler from Ruby to C: its tests check the
  # C of the constructions, and compare the translated compiler with its Ruby.
  desc 'Run the tests of Kikyo, the translator of the compiler to C (kikyo/test), with the CRuby extension'
  task kikyo: 'build:ext' do
    run_cruby_tests('build/ext', dir: 'kikyo/test', libs: ['kikyo/lib'])
  end

  desc 'Run the tests of the libraries of the Rake tasks and of the generators (test/tools), without the CRuby extension'
  task(tools: 'data:unicode') { run_ruby_tests('test/tools') }

  desc 'Run the tests of the builds (test/builds): the sources for prism and of each encoding alone, ' \
       'the imported data, the allocator of the host and the public headers (JOBS= processes of make)'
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

  # clang-format is of the major version that the C files are formatted with.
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
