# frozen_string_literal: true

require 'etc'
require 'fileutils'

require_relative 'generated_files'
require_relative 'translated_files'

# The generated files are in the repository, so that building Naraku needs
# neither Ruby nor the UCD.

# The generators and the libraries are loaded only for the tasks that need the rules.
module GeneratedRules
  module_function

  def all = @all ||= build.freeze

  def ruby_files(*patterns) = patterns.flat_map { FileList[it].to_a }

  def ucd_files(*versions) = versions.flat_map { Dir["data/unicode/#{it}/**/*"] }.select { File.file?(it) }.sort

  def load_generators
    Dir[File.join(__dir__, 'generators', '*.rb')].each { require it }
  end

  # The public headers, which the generator reads as one translation unit.
  def api_doc_inputs = [*FileList['include/*.h'].sort, *FileList['include/naraku/*.h'].sort]

  def api_doc_headers = api_doc_inputs.map { it.delete_prefix('include/') }

  API_DOC_DIR = 'docs/api'
  C_API_DOC_DIR = "#{API_DOC_DIR}/c".freeze
  RUBY_API_DOC_DIR = "#{API_DOC_DIR}/ruby".freeze

  def line_directives? = ENV['LINE_DIRECTIVES'] == '1'

  def generated_line(glob) = { glob:, attr: 'linguist-generated' }

  def generated_dir_line(dir) = generated_line("/#{generated_source(dir, '**')}")

  FUZZING_CORPUS_GITATTRIBUTES = [
    { glob: '/verify/fuzz/corpus/**', attr: 'linguist-generated binary' },
  ].freeze

  def gitattributes_line(target, rule)
    line = rule.fetch(:gitattributes) { generated_line("/#{target}") }
    glob = line[:glob]
    unless glob.start_with?('/') && File.fnmatch(glob.delete_prefix('/'), target, File::FNM_DOTMATCH)
      raise "the glob of the line of .gitattributes of #{target} does not match it: #{glob}"
    end

    line
  end

  def build
    load_generators
    unicode_sources = ruby_files('tools/lib/unicode/*.rb')
    unicode = [*unicode_sources, *ucd_files(UNICODE_VERSION)]
    unicode_versions = [*unicode_sources, *ucd_files(UNICODE_VERSION, *UNICODE_OLDER_VERSIONS)]
    compat = [
      'tools/lib/compat_rules.rb', *ruby_files('tools/lib/compat/*.rb'),
      *FileList['data/mappings/**/*'].select { File.file?(it) && !it.start_with?("#{Downloads::Mappings::DIR}/") },
      *Downloads::Mappings::FILES.keys.map { Downloads::Mappings.path(it) }, *unicode
    ]
    encodings = ['tools/lib/encodings.rb']
    kikyo = [*ruby_files('rakelib/generators/cruby/*.rb', 'kikyo/lib/**/*.rb', 'kikyo/runtime_sig/**/*.rbs', 'kikyo/runtime/*.erb', 'rakelib/kikyo/*.rb'),
             'include/naraku.h', 'include/naraku_prism.h', *(FileList['include/naraku/**/*.h'].sort - ['include/naraku/internal/compiler/generated.h'])]
    translated = CompilerTranslation::FILES
    charsets = 'rakelib/generators/charsets.rb'
    g = Generators
    encoding_line = generated_dir_line('src/encoding')
    charset_line = generated_dir_line('src/encoding/charset')
    compiler_line = generated_dir_line('src/compiler')
    prism_line = generated_dir_line('src/prism')
    onigmo_line = generated_dir_line('src/onigmo')
    c_api_doc_line = generated_line("/#{C_API_DOC_DIR}/**")
    ruby_api_doc_line = generated_line("/#{RUBY_API_DOC_DIR}/**")

    rules = {
      **%w[compiler engine internal].to_h do |name|
        ["ext/naraku/#{name}_bindings.h", {
          generator: g::InternalBindings.method(:emit), args: [name],
          inputs: [*kikyo, 'include/naraku/internal/compiler/generated.h', 'rakelib/generators/cruby.rb',
                   *ruby_files('rakelib/generators/internal_bindings/*.rb'),
                   *(name == 'compiler' ? [*translated, 'rakelib/generators/compiler_c.rb', 'rakelib/translated_files.rb'] : [])], group: 'cruby'
        }]
      end,
      'ext/naraku/adapters.h' => { generator: g::CRuby.method(:adapters), args: [], inputs: kikyo, group: 'cruby' },
      **%i[bindings limits].to_h do |name|
        ["ext/naraku/#{name}.c", { generator: g::CRuby.method(name), args: [], inputs: kikyo, group: 'cruby' }]
      end,
      'include/naraku/prop_names.h' => {
        generator: g::UnicodeTables.method(:prop_names_header), args: [UNICODE_VERSION], inputs: unicode
      },
      generated_source('src/encoding', 'name2prop.h') => {
        generator: g::UnicodeTables.method(:prop_names), args: [UNICODE_VERSION], inputs: unicode, gitattributes: encoding_line
      },
      generated_source('src/encoding', 'char_names_unicode.h') => {
        generator: g::CharNameTable.method(:generate), args: [UNICODE_VERSION], inputs: unicode, gitattributes: encoding_line
      },
      generated_source('src/encoding', 'char_names_ascii.h') => {
        generator: g::CharNameTable.method(:generate_ascii), args: [UNICODE_VERSION], inputs: unicode, gitattributes: encoding_line
      },
      generated_source('src/encoding', 'string_props_unicode.h') => {
        generator: g::UnicodeTables.method(:string_props), args: [UNICODE_VERSION], inputs: unicode, gitattributes: encoding_line
      },
      generated_source('src/encoding', 'grapheme_unicode.h') => {
        generator: g::UnicodeTables.method(:grapheme), args: [UNICODE_VERSION], inputs: unicode, gitattributes: encoding_line
      },
      generated_source('src/encoding', 'normalization_unicode.h') => {
        generator: g::NormalizationTables.method(:generate), args: [UNICODE_VERSION], inputs: unicode, gitattributes: encoding_line
      },
      'test/cases/normalization_test.txt' => {
        generator: g::TestData.method(:normalization_test), args: [UNICODE_VERSION], inputs: unicode
      },
      'test/cases/normalization_test_unchanged.txt' => {
        generator: g::TestData.method(:normalization_unchanged), args: [UNICODE_VERSION], inputs: unicode
      },
      'test/cases/char_names_ucd.txt' => {
        generator: g::TestData.method(:char_names), args: [UNICODE_VERSION], inputs: unicode
      },
      'test/cases/grapheme_break_test.txt' => {
        generator: g::TestData.method(:grapheme_breaks), args: [UNICODE_VERSION], inputs: unicode
      },
      generated_source('src/encoding/charset', 'char_prop_range_unicode.h') => {
        generator: g::UnicodeTables.method(:char_prop_ranges), args: [UNICODE_VERSION], inputs: unicode, gitattributes: charset_line
      },
      generated_source('src/encoding/charset', 'ctype_unicode.h') => {
        generator: g::UnicodeTables.method(:ctype), args: [UNICODE_VERSION], inputs: unicode, gitattributes: charset_line
      },
      generated_source('src/encoding/charset', 'case_map_unicode.h') => {
        generator: g::CaseMapTables.method(:case_maps), args: [UNICODE_VERSION], inputs: [*unicode, *encodings], gitattributes: charset_line
      },
      generated_source('src/encoding', 'case_info_unicode.h') => {
        generator: g::CaseMapTables.method(:case_info_lookup), args: [UNICODE_VERSION], inputs: [*unicode, *encodings], gitattributes: encoding_line
      },
      'include/naraku/unicode_versions.h' => {
        generator: g::UnicodeTables.method(:unicode_versions_header), args: [UNICODE_VERSION, *UNICODE_OLDER_VERSIONS],
        inputs: unicode_versions
      },
      generated_source('src/encoding/charset', 'upper_or_title_unicode.h') => {
        generator: g::UnicodeTables.method(:upper_or_title), args: [UNICODE_VERSION, *UNICODE_OLDER_VERSIONS],
        inputs: unicode_versions, gitattributes: charset_line
      },
      'include/naraku/internal/engine/insns.h' => {
        generator: g::EngineInsnsHeader.method(:generate), args: [], inputs: ['tools/lib/engine_insns.rb']
      },
      CompilerTranslation::HEADER => {
        generator: g::CompilerC.method(:header), args: [translated, CompilerTranslation::HEADER], inputs: [*kikyo, *translated], group: 'compiler'
      },
      **CompilerTranslation::SOURCES.to_h do |path|
        [CompilerTranslation.source(path),
         { generator: g::CompilerC.method(:source), args: [translated, CompilerTranslation::HEADER, path, line_directives?],
           inputs: [*kikyo, *translated], group: 'compiler', gitattributes: compiler_line }]
      end,
      CompilerTranslation::UNITY => {
        generator: g::CompilerC.method(:unity), args: [CompilerTranslation::UNITY, CompilerTranslation::PARTS],
        inputs: ['rakelib/translated_files.rb']
      },
      'include/naraku/prism_encodings.h' => {
        generator: g::Encodings.method(:prism_header), args: [], inputs: encodings
      },
      **%w[minimal others].to_h do |group|
        [
          generated_source('src/prism', "prism_encodings_#{group}.h"),
          { generator: g::Encodings.method(:prism_encodings), args: [group], inputs: encodings, gitattributes: prism_line },
        ]
      end,
      **COMPAT_CHARSETS.each_with_object({}) do |(name, (symbol, scheme)), compat_rules|
        {
          charset_source(symbol.delete_prefix('ink_charset_')) => [:compat_charset, charset_line],
          constant_start_source(symbol) => [:prism_constant_start, prism_line],
          case_maps_source(symbol.delete_prefix('ink_charset_')) => [:compat_case_maps, charset_line],
        }.each do |target, (generator, line)|
          compat_rules[target] = { generator: g::Charsets.method(generator), args: [UNICODE_VERSION, name, symbol, scheme],
                                   inputs: compat, group: "compat #{name}", gitattributes: line }
        end
      end,
      **CONSISTENT_CHARSETS.to_h do |name, (symbol, scheme)|
        [
          charset_source(symbol.delete_prefix('ink_charset_')),
          # It checks the case of the codes of the compat charsets of its encodings.
          { generator: g::ConsistentCharset.method(:generate), args: [UNICODE_VERSION, name, symbol, scheme],
            inputs: [*compat, charsets, *encodings], gitattributes: charset_line },
        ]
      end,
      **ENCODINGS.keys.to_h do |name|
        [encoding_source(name),
         { generator: g::Encodings.method(:encoding), args: [name], inputs: encodings, group: 'encodings', gitattributes: encoding_line }]
      end,
      **ENCODINGS.keys.to_h do |name|
        [onigmo_encoding_source(name),
         { generator: g::Encodings.method(:onigmo_structure), args: [name], inputs: encodings, group: 'encodings',
           gitattributes: onigmo_line }]
      end,
      'include/naraku/internal/onigmo_encodings.h' => {
        generator: g::Encodings.method(:onigmo_declarations), args: [], inputs: encodings, group: 'encodings'
      },
      'include/naraku/internal/charsets.h' => {
        generator: g::Encodings.method(:declarations), args: [], inputs: encodings, group: 'encodings'
      },
      **api_doc_headers.to_h do |name|
        ["#{C_API_DOC_DIR}/#{name.delete_suffix('.h')}.md",
         { generator: g::ApiDoc.method(:page), args: [name], inputs: api_doc_inputs, group: 'api doc', gitattributes: c_api_doc_line }]
      end,
      "#{C_API_DOC_DIR}/README.md" => {
        generator: g::ApiDoc.method(:index), args: [], inputs: api_doc_inputs, group: 'api doc', gitattributes: c_api_doc_line
      },
      **g::RubyApiDoc.namespace_paths.to_h do |path|
        ["#{API_DOC_DIR}/#{g::RubyApiDoc.page_path(path)}",
         { generator: g::RubyApiDoc.method(:page), args: [path], inputs: g::RubyApiDoc.inputs, group: 'api doc',
           gitattributes: ruby_api_doc_line }]
      end,
      "#{RUBY_API_DOC_DIR}/README.md" => {
        generator: g::RubyApiDoc.method(:index), args: [], inputs: g::RubyApiDoc.inputs, group: 'api doc',
        gitattributes: ruby_api_doc_line
      },
    }
    charset_files = rules.keys.grep(%r{/generated/charset_}).sort
    sources = [*FileList['src/**/*.c'], *rules.keys.grep(%r{\Asrc/.*\.c\z})].uniq.sort
    rules = rules.merge(
      'include/naraku/unfold_limit.h' => {
        generator: g::Charsets.method(:unfold_limit), args: [UNICODE_VERSION, *charset_files],
        inputs: [*unicode, *charset_files]
      },
      'prism_sources.mk' => {
        generator: g::Encodings.method(:prism_build_sources), args: [], inputs: encodings
      },
      'sources.mk' => {
        generator: g::Encodings.method(:sources), args: [], inputs: [*encodings, *sources]
      },
      '.gitattributes' => {
        generator: g::GitAttributes.method(:generate), inputs: []
      }
    )
    lines = rules.map { |target, rule| gitattributes_line(target, rule) }
    rules['.gitattributes'][:args] = [[*lines, *Downloads::GITATTRIBUTES, *FUZZING_CORPUS_GITATTRIBUTES].uniq]
    rules
  end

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

def preload_generator_data
  Unicode::CharPropCatalog.shared(UNICODE_VERSION)
  Unicode::CaseMap.shared(UNICODE_VERSION)
  Unicode::Normalization.shared(UNICODE_VERSION)
end

# Records the fingerprints of the jobs into `fingerprints`.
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

# Without a fingerprint, as in a fresh clone, a file is kept unless it is older
# than an input.
def older_than_inputs?(job)
  !File.exist?(job.target) || job.inputs.any? { File.exist?(it) && File.mtime(it) > File.mtime(job.target) }
end

# A file that the generator of another one reads is generated before it.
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

def generate_api_doc
  if ENV['INTERNAL'] == '1'
    GeneratedRules.load_generators
    page = Generators::ApiDoc.method(:page)
    index = Generators::ApiDoc.method(:index)
    names = [*GeneratedRules.api_doc_headers, *FileList['include/naraku/internal/**/*.h'].sort.map { it.delete_prefix('include/') }]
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

# The files whose inputs have not changed since they were last checked are
# compared by the digest of their last output.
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
