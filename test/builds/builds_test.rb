# frozen_string_literal: true

require 'etc'
require 'minitest/autorun'
require 'open3'

# The builds of Naraku that a host may make in its own way: with a part of the
# sources (those for prism, those of some encodings), with the data of the
# other libraries imported, with its allocator, and with the public headers
# alone. Each directory here has a Makefile, which only builds (`make -C
# test/builds/NAME`, into build/builds/NAME), and its programs; the tests make
# each build once, with JOBS processes, and check what it made: that the
# programs run, the symbols of the objects and of the programs, and the
# headers read.
class BuildsTest < Minitest::Test
  ROOT = File.expand_path('../..', __dir__)
  MAKE = ENV.fetch('MAKE', 'make')
  NM = ENV.fetch('NM', 'nm')
  JOBS = Integer(ENV.fetch('JOBS', Etc.nprocessors))

  # The lines of the errors of a make that failed that a failure shows: the
  # first lines, where the first error is, and the last ones.
  FIRST_LINES = 60
  LAST_LINES = 20

  # The statuses of the makes, by the names of the builds.
  @builds = {}
  class << self
    attr_reader :builds
  end

  # The sources for prism (prism_sources/).

  def test_prism_sources_link_alone
    build('prism_sources')
    run_program(output('prism_sources', 'full'))
  end

  def test_prism_minimal_sources_link_alone
    build('prism_sources')
    run_program(output('prism_sources', 'minimal'))
  end

  def test_prism_api_links_on_the_common_sources_and_the_parser
    build('prism_sources')
    run_program(output('prism_sources', 'api'))
  end

  # The sources by the encodings (encoding_sources/).

  def test_each_encoding_links_on_the_common_sources_with_its_sources_alone
    build('encoding_sources')
    failed = encodings.filter_map do |encoding|
      result, status = Open3.capture2e(output('encoding_sources', 'encodings', encoding))
      "#{encoding} (#{status}): #{result}" unless status.success?
    end
    assert_none failed, 'the programs of some encodings fail'
  end

  def test_the_program_of_an_encoding_has_no_other_encoding
    build('encoding_sources')
    programs = encodings.to_h { [output('encoding_sources', 'encodings', it), it] }
    others = symbols(ROOT, programs.keys).filter_map do |program, type, name|
      next unless type&.match?(/\A[SsDdRr]\z/) && name.match?(/\A_?nk_encoding_/)

      encoding = programs.fetch(program)
      "#{encoding} has #{name}" unless name.match?(/\A_?nk_encoding_#{encoding}\z/)
    end
    assert_none others, 'the programs of some encodings have the data of other encodings'
  end

  def test_the_parser_links_on_the_common_sources_with_its_sources_and_those_of_utf8
    build('encoding_sources')
    run_program(output('encoding_sources', 'syntax'))
  end

  def test_sources_mk_lists_the_sources_of_src
    sources, listed = listed_sources
    assert_none sources - listed, 'sources.mk does not list some sources of src/ (rake generate)'
    assert_none listed - sources, 'sources.mk lists sources that are not in src/ (rake generate)'
  end

  def test_sources_mk_lists_a_source_in_one_list
    _, listed = listed_sources
    assert_none listed.tally.select { |_, count| count > 1 }.keys, 'sources.mk lists some sources in two of the lists'
  end

  # The build with NARAKU_SHARED_DATA_IMPORTED (imported_data/).

  def test_imported_data_of_a_base_refer_only_to_the_symbols_of_the_base
    build('imported_data')
    dir = directory('imported_data')
    bases = variables('imported_data', 'ENCODING_BASES').fetch('ENCODING_BASES')
    refute_empty bases
    objects = variables('imported_data', *bases.map { "BASE_OBJECTS_#{it}" }).transform_keys { it.delete_prefix('BASE_OBJECTS_') }
    undefined = names_by_file(symbols(dir, objects.values.flatten.uniq, '-u'))
    defined = names_by_file(symbols(dir, objects.values.flatten.uniq, '-g', '--defined-only'))
    outside = objects.flat_map do |base, files|
      refute_empty files, "the objects of #{base}"
      own = files.flat_map { defined.fetch(it, []) }
      files.flat_map { |file| (undefined.fetch(file, []) - own).map { "#{base}: #{from_root(dir, file)} refers to #{it}" } }
    end
    assert_none outside, 'with NARAKU_SHARED_DATA_IMPORTED, the encodings of some bases point to data of another library'
  end

  def test_imported_data_answer_as_the_default_build
    build('imported_data')
    default = run_program(output('imported_data', 'default'))
    imported = run_program(output('imported_data', 'imported'))
    refute_empty default
    assert_equal default, imported, 'the answers with NARAKU_SHARED_DATA_IMPORTED differ'
  end

  # The build with the allocator of the host (xallocator/).

  def test_xallocator_objects_do_not_call_the_allocator_of_the_c_library
    build('xallocator')
    dir = directory('xallocator')
    objects = variables('xallocator', 'OBJECTS').fetch('OBJECTS')
    refute_empty objects
    direct = symbols(dir, objects, '-u').filter_map do |file, _, name|
      "#{from_root(dir, file)} calls #{name}" if name.match?(/\A_?(malloc|calloc|realloc|free)\z/)
    end
    assert_none direct, 'some objects built with NARAKU_XALLOCATOR call the allocator of the C library'
  end

  def test_xallocator_frees_the_blocks_with_their_sizes
    build('xallocator')
    run_program(output('xallocator', 'xallocator'))
  end

  # The public headers (public_headers/).

  def test_public_headers_do_not_read_the_internal_headers
    build('public_headers')
    read = File.readlines(output('public_headers', 'included.txt'), chomp: true)
    assert(read.any? { it.end_with?('include/naraku.h') }, "the headers read are not listed:\n#{read.join("\n")}")
    assert_none read.grep(%r{include/naraku/internal/}), 'a public header reads an internal header'
  end

  # naraku.h includes every public header but the ones for prism
  # (naraku_prism.h, and naraku/prism_encodings.h, which is a part of it).
  def test_naraku_h_includes_the_public_headers
    included = File.readlines(File.join(ROOT, 'include/naraku.h'), chomp: true)
    headers = Dir.glob('naraku/*.h', base: File.join(ROOT, 'include')).sort - ['naraku/prism_encodings.h']
    refute_empty headers
    assert_none headers.reject { included.include?("#include <#{it}>") }, 'naraku.h does not include some public headers'
  end

  private

  def directory(name) = File.join(__dir__, name)

  def output(name, *path) = File.join(ROOT, 'build/builds', name, *path)

  # A path from the root of the repository, of a path from `dir`.
  def from_root(dir, path) = File.expand_path(path, dir).delete_prefix("#{ROOT}/")

  # Makes the build of the directory (once for all the tests), and fails when
  # the make fails: with its errors (the standard error, without the lines of
  # the progress) in the first test of the build, and without them in the
  # others. The make goes on after an error, so that it prints every error.
  def build(name)
    builds = self.class.builds
    if builds.key?(name)
      return if builds.fetch(name).success?

      flunk "make -C test/builds/#{name} failed (its errors are in the first test of the build that failed)"
    end

    stdout, stderr, status = Open3.capture3(MAKE, "-j#{JOBS}", '-k', '-C', directory(name))
    builds[name] = status
    return if status.success?

    lines = (stderr.empty? ? stdout : stderr).lines
    lines[FIRST_LINES...-LAST_LINES] = "... (#{lines.size - FIRST_LINES - LAST_LINES} lines)\n" if lines.size > FIRST_LINES + LAST_LINES + 1
    flunk "make -C test/builds/#{name} failed (#{status}):\n#{lines.join}"
  end

  # The values of variables of the Makefile of the directory, as make reads
  # them (`make print-NAME`): the name => the words.
  def variables(name, *names)
    stdout, stderr, status = Open3.capture3(MAKE, '--no-print-directory', '-C', directory(name), *names.map { "print-#{it}" })
    assert_predicate status, :success?, "make -C test/builds/#{name} failed (#{status}):\n#{stderr}"
    values = stdout.lines.map(&:split)
    assert_equal names.size, values.size, "the variables of test/builds/#{name}/Makefile"
    names.zip(values).to_h
  end

  def encodings
    variables('encoding_sources', 'NARAKU_ENCODINGS').fetch('NARAKU_ENCODINGS').tap { refute_empty it }
  end

  # The sources of src/ that the Makefiles build, and the sources that the
  # lists of sources.mk name (a source of several encodings once), from the
  # root of the repository.
  def listed_sources
    lists = variables('encoding_sources', 'SOURCES', 'NARAKU_COMMON_SOURCES', 'ENCODING_SOURCES', 'NARAKU_SYNTAX_SOURCES',
                      'NARAKU_PRISM_SOURCES', 'NARAKU_ENGINE_SOURCES', 'NARAKU_COMPILER_SOURCES')
    sources = lists.delete('SOURCES').map { from_root(directory('encoding_sources'), it) }
    refute_empty sources
    [sources, lists.values.flatten]
  end

  # Runs a program, which must succeed; returns its output.
  def run_program(*command, **)
    stdout, stderr, status = Open3.capture3(*command, **)
    assert_predicate status, :success?, "#{command.first.delete_prefix("#{ROOT}/")} failed (#{status}):\n#{stdout}#{stderr}"
    stdout
  end

  # The symbols of the files that nm lists, with the options, run in `dir`:
  # the file, the type (nil in a list of the undefined symbols without it)
  # and the name of each. The lines are `FILE: [VALUE] [TYPE] NAME`.
  def symbols(dir, files, *options)
    run_program(NM, '-A', *options, *files, chdir: dir).each_line(chomp: true).filter_map do |line|
      file, entry = line.split(':', 2)
      *rest, name = entry.to_s.split
      [file, rest.last, name] if name
    end
  end

  def names_by_file(symbols) = symbols.group_by(&:first).transform_values { |entries| entries.map(&:last) }

  def assert_none(items, message)
    assert items.empty?, "#{message}:\n#{items.map { "  #{it}" }.join("\n")}"
  end
end
