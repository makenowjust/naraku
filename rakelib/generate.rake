# frozen_string_literal: true

require 'etc'
require 'fileutils'

require_relative 'generated_files'
require_relative 'translated_files'

# The generated files are in the repository, so that building Naraku needs
# neither Ruby nor the UCD: `rake build` does not generate them. After a change
# to a generator (rakelib/generators/) or to its inputs, run `rake generate`;
# `rake lint:generated` checks that the files in the repository are the output
# of the generators.
#
# The generators read the UCD of UNICODE_VERSION and UNICODE_OLDER_VERSIONS
# (`rake data:unicode` puts it in data/unicode/VERSION) and the mapping tables
# (`rake data:mappings` downloads the ones that the repository does not
# contain). Without them, they stop with an error and write nothing.

# The rules of the generated files (`generated_rules`): target => the
# generator (a method of rakelib/generators/ that writes the target, called as
# `generator.call(out, *args)`), its inputs besides the file of the generator
# (`inputs`: the libraries it requires and the data it reads), and the group
# of the files generated in one process (`group`; by default the file alone).
# See rakelib/generated_files.rb. The generators and the libraries are loaded
# only for the tasks that need the rules.
module GeneratedRules
  module_function

  def all = @all ||= build.freeze

  def ruby_files(*patterns) = patterns.flat_map { FileList[it].to_a }

  # The UCD of the versions.
  def ucd_files(*versions) = versions.flat_map { Dir["data/unicode/#{it}/**/*"] }.select { File.file?(it) }.sort

  def load_generators
    Dir[File.join(__dir__, 'generators', '*.rb')].each { require it }
  end

  # The public headers (include/naraku.h, include/naraku_prism.h and the headers
  # of include/naraku; the internal ones are in include/naraku/internal), the
  # inputs of their documentation (the generator reads the public headers as
  # one translation unit).
  def api_doc_inputs = [*FileList['include/*.h'].sort, *FileList['include/naraku/*.h'].sort]

  def api_doc_headers = api_doc_inputs.map { it.delete_prefix('include/') }

  # Whether the generated sources of the compiler have `#line` directives back
  # to the Ruby, for a debugger (`LINE_DIRECTIVES=1 rake generate`; the files of
  # the repository have none).
  def line_directives? = ENV['LINE_DIRECTIVES'] == '1'

  def build
    load_generators
    unicode_sources = ruby_files('tools/lib/unicode/*.rb')
    unicode = [*unicode_sources, *ucd_files(UNICODE_VERSION)]
    unicode_versions = [*unicode_sources, *ucd_files(UNICODE_VERSION, *UNICODE_OLDER_VERSIONS)]
    # The mapping tables in the repository are the files of data/mappings, out of
    # the downloaded ones (Downloads::Mappings::DIR).
    compat = [
      'tools/lib/compat_rules.rb', *ruby_files('tools/lib/compat/*.rb'),
      *FileList['data/mappings/**/*'].select { File.file?(it) && !it.start_with?("#{Downloads::Mappings::DIR}/") },
      *Downloads::Mappings::FILES.keys.map { Downloads::Mappings.path(it) }, *unicode
    ]
    encodings = ['tools/lib/encodings.rb']
    # Kikyo, the headers of the C API that it reads (but the header that it
    # writes), and the files that it translates (rakelib/translated_files.rb).
    kikyo = [*ruby_files('kikyo/lib/kikyo.rb', 'kikyo/lib/kikyo/*.rb'),
             *(FileList['include/naraku/**/*.h'].sort - ['include/naraku/internal/compiler.h'])]
    translated = CompilerTranslation::FILES
    charsets = 'rakelib/generators/charsets.rb'
    g = Generators

    rules = {
      'include/naraku/prop_names.h' => {
        generator: g::UnicodeTables.method(:prop_names_header), args: [UNICODE_VERSION], inputs: unicode
      },
      generated_source('src/encoding', 'name2prop.h') => {
        generator: g::UnicodeTables.method(:prop_names), args: [UNICODE_VERSION], inputs: unicode
      },
      generated_source('src/encoding', 'char_names_unicode.h') => {
        generator: g::CharNameTable.method(:generate), args: [UNICODE_VERSION], inputs: unicode
      },
      generated_source('src/encoding', 'string_props_unicode.h') => {
        generator: g::UnicodeTables.method(:string_props), args: [UNICODE_VERSION], inputs: unicode
      },
      generated_source('src/encoding', 'grapheme_unicode.h') => {
        generator: g::UnicodeTables.method(:grapheme), args: [UNICODE_VERSION], inputs: unicode
      },
      generated_source('src/encoding', 'normalization_unicode.h') => {
        generator: g::NormalizationTables.method(:generate), args: [UNICODE_VERSION], inputs: unicode
      },
      # The conformance test of NormalizationTest.txt, as case files of the tests in C.
      'test/cases/normalization_test.txt' => {
        generator: g::TestData.method(:normalization_test), args: [UNICODE_VERSION], inputs: unicode
      },
      'test/cases/normalization_test_unchanged.txt' => {
        generator: g::TestData.method(:normalization_unchanged), args: [UNICODE_VERSION], inputs: unicode
      },
      # The names of the characters of the UCD, as a case file of the tests in C.
      'test/cases/char_names_ucd.txt' => {
        generator: g::TestData.method(:char_names), args: [UNICODE_VERSION], inputs: unicode
      },
      # The expected boundaries of GraphemeBreakTest.txt, as a case file of the tests in C.
      'test/cases/grapheme_break_test.txt' => {
        generator: g::TestData.method(:grapheme_breaks), args: [UNICODE_VERSION], inputs: unicode
      },
      generated_source('src/encoding/charset', 'char_prop_range_unicode.h') => {
        generator: g::UnicodeTables.method(:char_prop_ranges), args: [UNICODE_VERSION], inputs: unicode
      },
      generated_source('src/encoding/charset', 'ctype_unicode.h') => {
        generator: g::UnicodeTables.method(:ctype), args: [UNICODE_VERSION], inputs: unicode
      },
      generated_source('src/encoding/charset', 'case_map_unicode.h') => {
        generator: g::CaseMapTables.method(:case_maps), args: [UNICODE_VERSION], inputs: [*unicode, *encodings]
      },
      generated_source('src/encoding', 'case_info_unicode.h') => {
        generator: g::CaseMapTables.method(:case_info_lookup), args: [UNICODE_VERSION], inputs: [*unicode, *encodings]
      },
      'include/naraku/unicode_versions.h' => {
        generator: g::UnicodeTables.method(:unicode_versions_header), args: [UNICODE_VERSION, *UNICODE_OLDER_VERSIONS],
        inputs: unicode_versions
      },
      generated_source('src/encoding/charset', 'upper_or_title_unicode.h') => {
        generator: g::UnicodeTables.method(:upper_or_title), args: [UNICODE_VERSION, *UNICODE_OLDER_VERSIONS],
        inputs: unicode_versions
      },
      # The instructions of the virtual machine of the matching.
      generated_source('src/engine', 'insns.h') => {
        generator: g::EngineInsnsHeader.method(:generate), args: [], inputs: ['tools/lib/engine_insns.rb']
      },
      # The parts of the compiler translated from Ruby to C by Kikyo (kikyo/lib/kikyo.rb):
      # the header, and a source for each translated file (at its path in
      # lib/naraku/compiler).
      CompilerTranslation::HEADER => {
        generator: g::CompilerC.method(:header), args: [translated, CompilerTranslation::HEADER], inputs: [*kikyo, *translated], group: 'compiler'
      },
      **translated.to_h do |path|
        [CompilerTranslation.source(path),
         { generator: g::CompilerC.method(:source), args: [translated, CompilerTranslation::HEADER, path, line_directives?],
           inputs: [*kikyo, *translated], group: 'compiler' }]
      end,
      'include/naraku/prism_encodings.h' => {
        generator: g::Encodings.method(:prism_header), args: [], inputs: encodings
      },
      **%w[minimal others].to_h do |group|
        [
          generated_source('src/prism', "prism_encodings_#{group}.h"),
          { generator: g::Encodings.method(:prism_encodings), args: [group], inputs: encodings },
        ]
      end,
      # A compat charset (with its set of the codes that begin a constant name), its
      # case mapping of strings, in sources of their own, and the copy of the set
      # for the encodings for prism.
      **COMPAT_CHARSETS.each_with_object({}) do |(name, (symbol, scheme)), compat_rules|
        {
          charset_source(symbol.delete_prefix('ink_charset_')) => :compat_charset,
          constant_start_source(symbol) => :prism_constant_start,
          case_maps_source(symbol.delete_prefix('ink_charset_')) => :compat_case_maps,
        }.each do |target, generator|
          compat_rules[target] = { generator: g::Charsets.method(generator), args: [UNICODE_VERSION, name, symbol, scheme],
                                   inputs: compat, group: "compat #{name}" }
        end
      end,
      **CONSISTENT_CHARSETS.to_h do |name, (symbol, scheme)|
        [
          charset_source(symbol.delete_prefix('ink_charset_')),
          # It checks the case of the codes of the compat charsets of its encodings (tools/lib/encodings.rb).
          { generator: g::ConsistentCharset.method(:generate), args: [UNICODE_VERSION, name, symbol, scheme],
            inputs: [*compat, charsets, *encodings] },
        ]
      end,
      # The definition of each encoding in a source of its own, and the declarations
      # of the charsets.
      **ENCODINGS.keys.to_h do |name|
        [encoding_source(name), { generator: g::Encodings.method(:encoding), args: [name], inputs: encodings, group: 'encodings' }]
      end,
      'include/naraku/internal/charsets.h' => {
        generator: g::Encodings.method(:declarations), args: [], inputs: encodings, group: 'encodings'
      },
      # The documentation of the C API (docs/api/c): a page per public header and the
      # index, from the declarations as clang reads them.
      **api_doc_headers.to_h do |name|
        ["docs/api/c/#{name.delete_suffix('.h')}.md",
         { generator: g::ApiDoc.method(:page), args: [name], inputs: api_doc_inputs, group: 'api doc' }]
      end,
      'docs/api/c/README.md' => {
        generator: g::ApiDoc.method(:index), args: [], inputs: api_doc_inputs, group: 'api doc'
      },
      # The documentation of the API of the Ruby extension (docs/api/ruby): a page
      # per module or class and the index, from the sources of the extension in
      # C and in Ruby (with the headers, for the links to the C API).
      **g::RubyApiDoc.namespace_paths.to_h do |path|
        ["docs/api/#{g::RubyApiDoc.page_path(path)}",
         { generator: g::RubyApiDoc.method(:page), args: [path], inputs: g::RubyApiDoc.inputs, group: 'api doc' }]
      end,
      'docs/api/ruby/README.md' => {
        generator: g::RubyApiDoc.method(:index), args: [], inputs: g::RubyApiDoc.inputs, group: 'api doc'
      },
    }
    # NK_MAX_UNFOLD_ITEMS, from the Unicode charset and the tables of all the charsets above.
    charset_files = rules.keys.grep(%r{/generated/charset_}).sort
    # The sources by the encodings (sources.mk), from the sources of src/ (also
    # the generated ones).
    sources = [*FileList['src/**/*.c'], *rules.keys.grep(%r{\Asrc/.*\.c\z})].uniq.sort
    rules.merge(
      'include/naraku/unfold_limit.h' => {
        generator: g::Charsets.method(:unfold_limit), args: [UNICODE_VERSION, *charset_files],
        inputs: [*unicode, *charset_files]
      },
      # The sources that prism compiles (prism_sources.mk), for the builds of
      # prism without Ruby.
      'prism_sources.mk' => {
        generator: g::Encodings.method(:prism_build_sources), args: [], inputs: encodings
      },
      'sources.mk' => {
        generator: g::Encodings.method(:sources), args: [], inputs: [*encodings, *sources]
      }
    )
  end

  # The jobs of the rules (rakelib/generated_files.rb): the inputs of a job
  # are the file of its generator and the inputs of its rule.
  def jobs
    all.map do |target, rule|
      generator = rule[:generator]
      file = GeneratedFiles.source_path(generator.source_location.first)
      GeneratedFiles::Job.new(target:, generator:, args: rule[:args], inputs: [file, *rule[:inputs]],
                              group: rule.fetch(:group, target))
    end
  end
end

def require_ucd
  [UNICODE_VERSION, *UNICODE_OLDER_VERSIONS].each do |version|
    next if File.exist?(File.join("data/unicode/#{version}/ucd", 'UnicodeData.txt'))

    abort "data/unicode/#{version}/ucd is missing: run `rake data:unicode` to generate the files."
  end
end

# Loads the data that most generators share, before the processes of the
# generators fork.
def preload_generator_data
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

# Generates the files whose inputs have changed since their last generation
# (all with `FORCE=1`). A file that the generator of another one reads (the
# charsets for NK_MAX_UNFOLD_ITEMS) is generated before it.
def codegen(only: nil)
  fingerprints = GeneratedFiles.load_fingerprints
  force = ENV['FORCE'] == '1'
  pending = GeneratedRules.jobs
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
# have changed: the C API and the API of the Ruby extension), or with
# INTERNAL=1, the documentation of all the headers
# (with the internal ones) into build/doc-internal, apart from the repository.
def generate_api_doc
  if ENV['INTERNAL'] == '1'
    GeneratedRules.load_generators
    page = Generators::ApiDoc.method(:page)
    index = Generators::ApiDoc.method(:index)
    names = [*GeneratedRules.api_doc_headers, *FileList['include/naraku/internal/*.h'].sort.map { it.delete_prefix('include/') }]
    pages = names.map { [page, [it, 'internal'], "#{it.delete_suffix('.h')}.md"] }
    jobs = [*pages, [index, ['internal'], 'README.md']].map do |generator, args, out|
      GeneratedFiles::Job.new(target: "build/doc-internal/#{out}", generator:, args:, inputs: [], group: 'api doc')
    end
    results = GeneratedFiles.run(jobs, out_of: :target.to_proc)
    abort 'Some generators failed.' unless results.values.all? { it[:ok] }
    puts 'The documentation of all the headers is in build/doc-internal/README.md.'
  else
    codegen(only: %r{\Adocs/api/})
    puts 'The documentation of the API is in docs/api/README.md.'
  end
end

# Checks that the generated files are the output of their generators: the
# ones whose inputs have not changed since they were last checked or generated
# are compared by the digest of that output (all are generated again with
# FORCE=1).
def check_generated
  out_dir = 'build/check_generated'
  fingerprints = GeneratedFiles.load_fingerprints
  force = ENV['FORCE'] == '1'
  digests = {}
  jobs = GeneratedRules.jobs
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

desc 'Generate the files whose inputs have changed (all with FORCE=1; JOBS=N processes)'
task(generate: 'data:mappings') { codegen }

desc 'Generate the documentation of the API (docs/api; INTERNAL=1: all the headers into build/doc-internal)'
task(:doc) { generate_api_doc }

namespace :lint do
  desc 'Check that the generated files in the repository match the generators (all with FORCE=1; JOBS=N)'
  task(generated: 'data:mappings') { check_generated }
end
