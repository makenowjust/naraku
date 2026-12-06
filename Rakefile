# frozen_string_literal: true

require 'bundler/setup'
require 'etc'
require 'fileutils'
require 'rake/file_utils'
require 'rbconfig'
require 'shellwords'

# The code that only the tasks use is in rakelib/ (required here: Rake loads
# only the files *.rake there by itself), and the libraries that the tasks
# share with the tools are in tools/lib/.
require_relative 'rakelib/generated_files'
require_relative 'rakelib/memory_watchdog'
require_relative 'tools/lib/download_mappings'
require_relative 'tools/lib/unicode/version'

# The version of Unicode and the older versions that the Unicode charset
# answers for (tools/lib/unicode/version.rb).
UNICODE_VERSION = Unicode::VERSION
UNICODE_OLDER_VERSIONS = Unicode::OLDER_VERSIONS
UNICODE_RUBY_SOURCES = FileList['tools/lib/unicode/*.rb'].to_a.freeze

# The charsets and the encodings (COMPAT_CHARSETS, CONSISTENT_CHARSETS,
# ENCODINGS).
require_relative 'tools/lib/encodings'

# The version of Ruby whose converters the mappings of the compat charsets are
# checked against (`tools/check_mappings.rb`). Run with that Ruby, e.g.
# `CONVERTER_RUBY="mise exec ruby@4.0.10 -- ruby" rake lint:mappings`.
CONVERTER_RUBY_VERSION = '4.0.10'

# The command to load the test files in `dir` (the tests run on the Ruby running
# rake).
def test_loader(dir) = "Dir.glob(#{"#{dir}/**/*_test.rb".inspect}).sort.each { require File.expand_path(it) }"

# The inputs of the generators besides their scripts: the libraries they
# require and the data they read (the UCD of each version, the mapping tables).
def ucd_files(*versions) = versions.flat_map { Dir["data/unicode/#{it}/**/*"] }.select { File.file?(it) }.sort

UNICODE_INPUTS = [*UNICODE_RUBY_SOURCES, *ucd_files(UNICODE_VERSION)].freeze
UNICODE_VERSIONS_INPUTS = [*UNICODE_RUBY_SOURCES, *ucd_files(UNICODE_VERSION, *UNICODE_OLDER_VERSIONS)].freeze
# The mapping tables in the repository are the files of data/mappings, out of
# the downloaded ones (DownloadedMappings::DIR).
COMPAT_INPUTS = [
  'tools/lib/compat_charset.rb', 'tools/lib/compat_rules.rb', 'tools/lib/constant_start.rb',
  'tools/lib/string_props_table.rb',
  *FileList['tools/lib/compat/*.rb'],
  *FileList['data/mappings/**/*'].select { File.file?(it) && !it.start_with?("#{DownloadedMappings::DIR}/") },
  *DownloadedMappings::FILES.keys.map { DownloadedMappings.path(it) }, *UNICODE_INPUTS
].freeze

# The public headers (include/naraku.h, include/naraku_prism.h and the headers
# of include/naraku; the internal ones are in include/naraku/internal), and the
# inputs of their documentation (tools/gen_api_doc.rb reads the public headers
# as one translation unit).
API_DOC_INPUTS = [*FileList['include/*.h'].sort, *FileList['include/naraku/*.h'].sort].freeze
API_DOC_HEADERS = API_DOC_INPUTS.map { it.delete_prefix('include/') }.freeze

# The generated headers: target => the generator (`ruby SCRIPT ARGS... > target`),
# its inputs besides the script (`inputs`), and the group of the files
# generated in one process (`group`; by default the file alone). See
# rakelib/generated_files.rb.
GENERATED_HEADER_RULES = {
  'include/naraku/prop_names.h' => {
    script: 'tools/gen_prop_names.rb', args: ['--header', UNICODE_VERSION], inputs: UNICODE_INPUTS
  },
  'src/encoding/generated/name2prop.gen.h' => {
    script: 'tools/gen_prop_names.rb', args: [UNICODE_VERSION], inputs: UNICODE_INPUTS
  },
  'src/encoding/generated/char_names_unicode.gen.h' => {
    script: 'tools/gen_char_names.rb', args: [UNICODE_VERSION], inputs: UNICODE_INPUTS
  },
  'src/encoding/generated/string_props_unicode.gen.h' => {
    script: 'tools/gen_string_props.rb', args: [UNICODE_VERSION], inputs: ['tools/lib/string_props_table.rb', *UNICODE_INPUTS]
  },
  'src/encoding/generated/grapheme_unicode.gen.h' => {
    script: 'tools/gen_grapheme.rb', args: [UNICODE_VERSION], inputs: UNICODE_INPUTS
  },
  'src/encoding/generated/normalization_unicode.gen.h' => {
    script: 'tools/gen_normalization.rb', args: [UNICODE_VERSION], inputs: UNICODE_INPUTS
  },
  # The conformance test of NormalizationTest.txt, as case files of the tests in C.
  'test/cases/normalization_test.txt' => {
    script: 'tools/gen_normalization_test.rb', args: [UNICODE_VERSION], inputs: UNICODE_INPUTS
  },
  'test/cases/normalization_test_unchanged.txt' => {
    script: 'tools/gen_normalization_test.rb', args: ['--unchanged', UNICODE_VERSION], inputs: UNICODE_INPUTS
  },
  # The names of the characters of the UCD, as a case file of the tests in C.
  'test/cases/char_names_ucd.txt' => {
    script: 'tools/gen_char_names_test.rb', args: [UNICODE_VERSION], inputs: UNICODE_INPUTS
  },
  # The expected boundaries of GraphemeBreakTest.txt, as a case file of the tests in C.
  'test/cases/grapheme_break_test.txt' => {
    script: 'tools/gen_grapheme_break_test.rb', args: [UNICODE_VERSION], inputs: UNICODE_INPUTS
  },
  'src/encoding/charset/generated/char_prop_range_unicode.gen.h' => {
    script: 'tools/gen_char_prop_range.rb', args: [UNICODE_VERSION, '--unicode'], inputs: UNICODE_INPUTS
  },
  'src/encoding/charset/generated/ctype_unicode.gen.h' => {
    script: 'tools/gen_char_prop_range.rb', args: [UNICODE_VERSION, '--unicode-ctype'], inputs: UNICODE_INPUTS
  },
  'src/encoding/charset/generated/case_map_unicode.gen.h' => {
    script: 'tools/gen_case_map.rb', args: [UNICODE_VERSION, '--unicode'], inputs: UNICODE_INPUTS
  },
  'src/encoding/generated/case_info_unicode.gen.h' => {
    script: 'tools/gen_case_map.rb', args: [UNICODE_VERSION, '--unicode-lookup'], inputs: UNICODE_INPUTS
  },
  'include/naraku/unicode_versions.h' => {
    script: 'tools/gen_unicode_versions.rb', args: ['--header', UNICODE_VERSION, *UNICODE_OLDER_VERSIONS],
    inputs: UNICODE_VERSIONS_INPUTS
  },
  'src/encoding/charset/generated/upper_or_title_unicode.gen.h' => {
    script: 'tools/gen_unicode_versions.rb', args: [UNICODE_VERSION, *UNICODE_OLDER_VERSIONS],
    inputs: UNICODE_VERSIONS_INPUTS
  },
  'include/naraku/prism_encodings.h' => {
    script: 'tools/gen_prism_encodings.rb', args: ['--header'], inputs: ['tools/lib/prism_encodings.rb']
  },
  **%w[minimal others].to_h do |group|
    [
      "src/prism/generated/prism_encodings_#{group}.gen.h",
      { script: 'tools/gen_prism_encodings.rb', args: ["--#{group}"], inputs: ['tools/lib/prism_encodings.rb'] },
    ]
  end,
  # A compat charset (with its set of the codes that begin a constant name), its
  # case mapping of strings, in sources of their own, and the copy of the set
  # for the encodings for prism.
  **COMPAT_CHARSETS.each_with_object({}) do |(name, (symbol, scheme)), rules|
    {
      "src/encoding/charset/generated/#{symbol.delete_prefix('ink_')}.gen.c" => [],
      "src/prism/generated/constant_start_#{symbol.delete_prefix('ink_charset_')}.gen.c" => ['--constant-start'],
      "src/encoding/charset/generated/case_maps_#{symbol.delete_prefix('ink_charset_')}.gen.c" => ['--case-maps'],
    }.each do |target, option|
      rules[target] = { script: 'tools/gen_compat_charset.rb', args: [*option, UNICODE_VERSION, name, symbol, scheme],
                        inputs: COMPAT_INPUTS, group: "compat #{name}" }
    end
  end,
  **CONSISTENT_CHARSETS.to_h do |name, (symbol, scheme)|
    [
      "src/encoding/charset/generated/#{symbol.delete_prefix('ink_')}.gen.c",
      # It checks the case of the codes of the compat charsets of its encodings (tools/lib/encodings.rb).
      { script: 'tools/gen_consistent_charset.rb', args: [UNICODE_VERSION, name, symbol, scheme],
        inputs: [*COMPAT_INPUTS, 'tools/lib/encodings.rb'] },
    ]
  end,
  # The definition of each encoding in a source of its own, and the declarations
  # of the charsets.
  **ENCODINGS.keys.to_h do |name|
    ["src/encoding/generated/encoding_#{name}.gen.c",
     { script: 'tools/gen_encodings.rb', args: ['--encoding', name], inputs: ['tools/lib/encodings.rb'], group: 'encodings' }]
  end,
  'include/naraku/internal/charsets.h' => {
    script: 'tools/gen_encodings.rb', args: ['--declarations'], inputs: ['tools/lib/encodings.rb'], group: 'encodings'
  },
  # The documentation of the API (docs/api): a page per public header and the
  # index, from the declarations as clang reads them.
  **API_DOC_HEADERS.to_h do |name|
    ["docs/api/#{name.delete_suffix('.h')}.md",
     { script: 'tools/gen_api_doc.rb', args: [name], inputs: API_DOC_INPUTS, group: 'api doc' }]
  end,
  'docs/api/README.md' => {
    script: 'tools/gen_api_doc.rb', args: ['--index'], inputs: API_DOC_INPUTS, group: 'api doc'
  },
}.then do |rules|
  # NK_MAX_UNFOLD_ITEMS, from the Unicode charset and the tables of all the charsets above.
  charset_headers = rules.keys.grep(%r{/generated/charset_}).sort
  # The sources by the encodings (sources.mk), from the sources of src/ (also
  # the generated ones).
  sources = [*FileList['src/**/*.c'], *rules.keys.grep(%r{\Asrc/.*\.c\z})].uniq.sort
  rules.merge(
    'include/naraku/unfold_limit.h' => {
      script: 'tools/gen_unfold_limit.rb', args: [UNICODE_VERSION, *charset_headers],
      inputs: [*UNICODE_INPUTS, *charset_headers]
    },
    'sources.mk' => {
      script: 'tools/gen_encodings.rb', args: ['--sources'], inputs: ['tools/lib/encodings.rb', 'tools/lib/prism_encodings.rb', *sources]
    }
  )
end.freeze

GENERATED_HEADERS = GENERATED_HEADER_RULES.keys.freeze

# The generators read the UCD of UNICODE_VERSION and UNICODE_OLDER_VERSIONS
# (`ruby tools/download_ucd.rb VERSION` puts it in data/unicode/VERSION).
# Without it, they stop with an error and write nothing.

def require_ucd
  [UNICODE_VERSION, *UNICODE_OLDER_VERSIONS].each do |version|
    next if File.exist?(File.join("data/unicode/#{version}/ucd", 'UnicodeData.txt'))

    abort "data/unicode/#{version}/ucd is missing: run `ruby tools/download_ucd.rb #{version}` to generate the headers."
  end
end

def generated_jobs
  GENERATED_HEADER_RULES.map do |target, rule|
    GeneratedFiles::Job.new(target:, script: rule[:script], args: rule[:args], inputs: [rule[:script], *rule[:inputs]],
                            group: rule.fetch(:group, target))
  end
end

# Loads the data that most generators share, before the processes of the
# generators fork.
def preload_generator_data
  require_relative 'tools/lib/compat_rules'
  require_relative 'tools/lib/unicode/normalization'
  Unicode::CharPropCatalog.shared(UNICODE_VERSION)
  Unicode::CaseMap.shared(UNICODE_VERSION)
  Unicode::Normalization.shared(UNICODE_VERSION)
end

# Runs `jobs` into `out_of.call(job)` in parallel and records their
# fingerprints (`fingerprints`, with the digests of their outputs). Returns the
# results of `GeneratedFiles.run`.
def run_generators(jobs, fingerprints, digests, out_of:)
  require_ucd unless jobs.empty?
  inputs = jobs.to_h { [it.target, GeneratedFiles.fingerprint(it, digests)] }
  estimates = fingerprints.transform_values { it['seconds'] }.compact
  results = GeneratedFiles.run(jobs, out_of:, estimates:, preload: method(:preload_generator_data),
                                     workers: Integer(ENV.fetch('JOBS', Etc.nprocessors)))
  results.each do |target, result|
    next unless result[:ok]

    fingerprints[target] = {
      'inputs' => inputs.fetch(target), 'output' => GeneratedFiles.file_digest(out_of.call(jobs.find { it.target == target })),
      'seconds' => result[:seconds].round(3)
    }
  end
  results
end

# Whether the generated file is older than an input (when its generation has
# no fingerprint, as in a fresh clone: the files of the repository are taken as
# they are when they are not older than the inputs).
def older_than_inputs?(job)
  !File.exist?(job.target) || job.inputs.any? { File.exist?(it) && File.mtime(it) > File.mtime(job.target) }
end

# Generates the headers whose inputs have changed since their last generation
# (all with `FORCE=1`). A header that the generator of another one reads (the
# charsets for NK_MAX_UNFOLD_ITEMS) is generated before it.
def codegen(only: nil)
  fingerprints = GeneratedFiles.load_fingerprints
  force = ENV['FORCE'] == '1'
  pending = generated_jobs
  pending.select! { only.match?(it.target) } if only
  until pending.empty?
    targets = pending.to_set(&:target)
    ready, pending = pending.partition { |job| job.inputs.none? { targets.include?(it) && it != job.target } }
    digests = {}
    stale = ready.select do |job|
      record = fingerprints[job.target]
      next true if force || !File.exist?(job.target)
      next older_than_inputs?(job) unless record

      record['inputs'] != GeneratedFiles.fingerprint(job, digests) ||
        record['output'] != (digests[job.target] ||= GeneratedFiles.file_digest(job.target))
    end
    stale.each { puts "generating #{it.target}" }
    results = run_generators(stale, fingerprints, digests, out_of: :target.to_proc)
    GeneratedFiles.save_fingerprints(fingerprints)
    abort 'Some generators failed.' unless results.values.all? { it[:ok] }
  end
end

# Generates the documentation of the API (the files of docs/api whose inputs
# have changed), or with INTERNAL=1, the documentation of all the headers
# (with the internal ones) into build/doc-internal, apart from the repository.
def generate_api_doc
  if ENV['INTERNAL'] == '1'
    names = [*API_DOC_HEADERS, *FileList['include/naraku/internal/*.h'].sort.map { it.delete_prefix('include/') }]
    jobs = [*names.map { [it, "#{it.delete_suffix('.h')}.md"] }, ['--index', 'README.md']].map do |arg, out|
      GeneratedFiles::Job.new(target: "build/doc-internal/#{out}", script: 'tools/gen_api_doc.rb',
                              args: ['--internal', arg], inputs: [], group: 'api doc')
    end
    results = GeneratedFiles.run(jobs, out_of: :target.to_proc)
    abort 'Some generators failed.' unless results.values.all? { it[:ok] }
    puts 'The documentation of all the headers is in build/doc-internal/README.md.'
  else
    codegen(only: %r{\Adocs/api/})
    puts 'The documentation of the API is in docs/api/README.md.'
  end
end

# Checks that the generated headers are the output of their generators: the
# ones whose inputs have not changed since they were last checked or generated
# are compared by the digest of that output (all are generated again with
# FORCE=1).
def check_generated
  out_dir = 'build/check_generated'
  fingerprints = GeneratedFiles.load_fingerprints
  force = ENV['FORCE'] == '1'
  digests = {}
  jobs = generated_jobs
  to_run = jobs.reject do |job|
    !force && fingerprints.dig(job.target, 'inputs') == GeneratedFiles.fingerprint(job, digests)
  end
  out_of = ->(job) { File.join(out_dir, job.target) }
  to_run.each { FileUtils.rm_f(out_of.call(it)) }
  puts "generating #{to_run.size} of #{jobs.size} files (the others have the same inputs as when last generated)"
  results = run_generators(to_run, fingerprints, digests, out_of:)
  GeneratedFiles.save_fingerprints(fingerprints)
  abort 'Some generators failed.' unless results.values.all? { it[:ok] }
  stale = jobs.filter_map do |job|
    job.target unless fingerprints.dig(job.target, 'output') == GeneratedFiles.file_digest(job.target)
  end
  abort "The generated files differ from the generators: #{stale.join(', ')}" unless stale.empty?
  puts 'The generated files match the generators.'
end

# Runs the CRuby tests in `dir` with the extension in `ext_dir`, in JOBS
# processes (by default, one per processor) that take the tests in turn
# (test/test_helper.rb); the output of each process is printed after all have
# ended. `libs` are more directories to load from. Not through /bin/sh: macOS
# drops DYLD_* variables of `env` when running a protected binary such as
# /bin/sh.
def run_cruby_tests(ext_dir, env = {}, dir: 'test', libs: [])
  command = [RbConfig.ruby, "-I#{ext_dir}", '-Ilib', *libs.map { "-I#{it}" }, '-Itest', '-e', test_loader(dir), '--',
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

def run_cruby_tests_with_asan
  asan = ENV.fetch('ASAN_FLAGS', '-fsanitize=address -fno-omit-frame-pointer')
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
  # Ruby does not free all at exit, and it gives its threads alternate signal
  # stacks of its own, which ASan would unmap as its own when a thread ends.
  options = { 'ASAN_OPTIONS' => 'detect_leaks=0:use_sigaltstack=0' }
  run_cruby_tests('build/ext-asan', options.merge(asan_preload_env))
ensure
  # Do not leave the ASan objects for the normal build.
  sh 'make clean'
end

# Builds and runs the tests in C (test/c), which call the core directly,
# without Ruby: the runner and the check of the public headers of `make
# test-c`, and the runner under the watchdog of the memory, in JOBS worker
# processes (by default, one per processor). TESTOPTS is passed to the runner
# (`--full`, `--exhaustive`, `-j N`, `--all-failures`, `--list`, or patterns of
# the names of the tests).
def run_c_tests(config, cc)
  runner = "build/test-c/#{config}/naraku_test"
  args = ['make', runner, 'check-public-headers', "TEST_C_CONFIG=#{config}"]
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
  desc 'Build the CRuby extension (ext/naraku), the entry point of the tests in Ruby'
  task ext: :build do
    mkdir_p 'build/ext/naraku'
    Dir.chdir('build/ext/naraku') do
      # The extension links build/libnaraku.a statically; relink it every time.
      rm_f Dir['naraku.{bundle,so,dll}']
      sh "#{RbConfig.ruby} ../../../ext/naraku/extconf.rb > /dev/null && make V=0"
    end
  end
end

desc 'Clean the build artifacts'
task :clean do
  sh 'make clean'
end

# The generated headers are in the repository, so that building Naraku needs
# neither Ruby nor the UCD: `rake build` does not generate them. After a change
# to a generator or to its inputs, run `rake generate`; `rake lint:generated`
# checks that the headers in the repository are the output of the generators.
desc 'Generate the headers whose inputs have changed (all with FORCE=1; JOBS=N processes)'
task(generate: 'data:mappings') { codegen }

desc 'Download the data that are not in the repository (data:unicode and data:mappings)'
task data: %w[data:unicode data:mappings]

namespace :data do
  desc 'Download the UCD of the versions of Unicode that are missing into data/unicode (tools/download_ucd.rb)'
  task :unicode do
    missing = [UNICODE_VERSION, *UNICODE_OLDER_VERSIONS].reject do |version|
      File.exist?("data/unicode/#{version}/ucd/UnicodeData.txt")
    end
    sh 'ruby', 'tools/download_ucd.rb', *missing unless missing.empty?
  end

  # The mapping tables that the repository does not contain (their terms do
  # not allow redistributing them, or state no terms; see COPYRIGHT).
  desc 'Download the mapping tables that are not in the repository into data/mappings/downloaded (tools/download_mappings.rb)'
  task :mappings do
    DownloadedMappings.download_missing
  rescue DownloadedMappings::Error => e
    abort e.message
  end
end

desc 'Generate the documentation of the API (docs/api; INTERNAL=1: all the headers into build/doc-internal)'
task(:doc) { generate_api_doc }

desc 'Run the tests in C, the tests in Ruby and the tests of Kagura'
task test: %w[test:c test:ruby test:kagura]

namespace :test do
  desc 'Run the tests in C (test/c) built with cc, without Ruby'
  task(:c) { run_c_tests('plain', ENV.fetch('CC', nil)) }

  namespace :c do
    desc 'Run the tests in C with AddressSanitizer and UBSan (CC defaults to clang)'
    task(:asan) { run_c_tests('asan', ENV.fetch('CC', 'clang')) }

    desc 'Run the tests in C built with Fil-C (FILC_CC: <fil-c>/build/bin/clang of a release, Linux only)'
    task(:filc) { run_c_tests('filc', ENV.fetch('FILC_CC') { abort 'Set FILC_CC to the clang of Fil-C.' }) }
  end

  desc 'Run the tests in Ruby (test/**/*_test.rb) with the CRuby extension'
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
end

desc 'Run all the lints (lint:ruby, lint:generated, lint:mappings, lint:prism_sources, lint:encoding_sources, ' \
     'lint:headers, lint:xallocator)'
task lint: %w[lint:ruby lint:generated lint:mappings lint:prism_sources lint:encoding_sources lint:headers lint:xallocator]

namespace :lint do
  desc 'Lint Ruby files with RuboCop'
  task :ruby do
    sh 'bundle exec rubocop'
  end

  desc 'Check that the generated headers in the repository match the generators (all with FORCE=1; JOBS=N)'
  task(generated: 'data:mappings') { check_generated }

  desc "Check the mappings of the compat charsets against Ruby #{CONVERTER_RUBY_VERSION}'s converters"
  task mappings: 'data:mappings' do
    # The Ruby of the converters runs outside the bundle of this Rakefile.
    Bundler.with_unbundled_env do
      sh("#{ENV.fetch('CONVERTER_RUBY', 'ruby')} tools/check_mappings.rb #{CONVERTER_RUBY_VERSION}")
    end
  end

  desc 'Check that the sources for prism (tools/prism_encodings.rb --sources, --minimal-sources) build and link alone'
  task(:prism_sources) { sh 'make', 'check-prism-sources' }

  desc 'Check that the sources of each encoding, of the parser and for prism (sources.mk) link alone on the common sources'
  task(:encoding_sources) { sh 'make', "-j#{ENV.fetch('JOBS', Etc.nprocessors)}", 'check-encoding-sources' }

  desc 'Check that the public headers compile without the internal ones (include/naraku/internal; also run by test:c)'
  task(:headers) { sh 'make', 'check-public-headers' }

  desc 'Check that the sources built with NARAKU_XALLOCATOR allocate and free only through it, with the sizes'
  task(:xallocator) { sh 'make', "-j#{ENV.fetch('JOBS', Etc.nprocessors)}", 'check-xallocator' }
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
  desc 'Format C source files'
  task :c do
    sh 'make format'
  end

  desc 'Auto-correct Ruby files with RuboCop'
  task :ruby do
    sh 'bundle exec rubocop -A'
  end
end

task default: :build
