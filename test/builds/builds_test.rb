# frozen_string_literal: true

require 'etc'
require 'minitest/autorun'
require 'open3'

# Each directory here has a Makefile that only builds; the tests check what it made.
class BuildsTest < Minitest::Test
  ROOT = File.expand_path('../..', __dir__)
  MAKE = ENV.fetch('MAKE', 'make')
  NM = ENV.fetch('NM', 'nm')
  JOBS = Integer(ENV.fetch('JOBS', Etc.nprocessors))

  FIRST_LINES = 60
  LAST_LINES = 20

  @builds = {}
  class << self
    attr_reader :builds
  end

  def test_prism_sources_link_alone
    build('prism_sources')
    run_program(output('prism_sources', 'full'))
  end

  def test_prism_minimal_sources_link_alone
    build('prism_sources')
    run_program(output('prism_sources', 'minimal'))
  end

  def test_prism_api_links_on_the_common_sources_and_the_light_parser
    build('prism_sources')
    run_program(output('prism_sources', 'api'))
  end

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

  def test_the_onigmo_encoding_of_an_encoding_refers_only_to_it_and_the_api_of_onigmo
    build('encoding_sources')
    dir = directory('encoding_sources')
    objects = variables('encoding_sources', 'ONIGMO_ENCODING_OBJECTS').fetch('ONIGMO_ENCODING_OBJECTS')
    refute_empty objects
    others = symbols(dir, objects, '-u').filter_map do |file, _, name|
      encoding = File.basename(file, '.o').delete_prefix('encoding_')
      next if name.match?(/\A_?(ink_onigmo_\w+|onigenc_ascii_only_case_map|nk_encoding_#{encoding})\z/)

      "#{from_root(dir, file)} refers to #{name}"
    end
    assert_none others, 'the encodings of the API of Onigmo refer to other symbols'
  end

  def test_the_light_parser_links_on_the_common_sources_with_its_sources_and_those_of_utf8
    build('encoding_sources')
    run_program(output('encoding_sources', 'light_parser'))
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

  def test_xallocator_objects_jump_by_the_host
    build('xallocator')
    dir = directory('xallocator')
    objects = variables('xallocator', 'OBJECTS').fetch('OBJECTS')
    undefined = symbols(dir, objects, '-u')
    direct = undefined.filter_map do |file, _, name|
      "#{from_root(dir, file)} calls #{name}" if name.match?(/\A_?(longjmp|_longjmp|siglongjmp)\z/)
    end
    assert_none direct, 'some objects built with NARAKU_XJMP call longjmp of the C library'
    assert(undefined.any? { |_, _, name| name.match?(/\A_?counting_longjmp\z/) }, 'no object jumps by NARAKU_XLONGJMP')
  end

  def test_scheme_objects_do_not_allocate
    dir = directory('xallocator')
    allocating = symbols(dir, scheme_objects, '-u').filter_map do |file, _, name|
      "#{from_root(dir, file)} refers to #{name}" if name.match?(/\A_?(malloc|calloc|realloc|free|counting_\w+)\z/)
    end
    assert_none allocating, 'some objects of the scheme API refer to an allocator'
  end

  def test_scheme_objects_have_no_writable_data
    dir = directory('xallocator')
    writable = symbols(dir, scheme_objects).filter_map do |file, type, name|
      "#{from_root(dir, file)} has #{name} (#{type})" if type&.match?(/\A[BbCDdGg]\z/)
    end
    assert_none writable, 'some objects of the scheme API have writable data'
  end

  def test_xallocator_frees_the_blocks_with_their_sizes
    build('xallocator')
    run_program(output('xallocator', 'xallocator'))
  end

  def test_onigmo_xcheck_stops_the_matchings_by_the_clock_and_the_interrupt_check_of_the_host
    build('onigmo_xcheck')
    run_program(output('onigmo_xcheck', 'onigmo_xcheck'))
  end

  def test_onigmo_programs_run_on_naraku_and_onigmo
    build('onigmo_programs')
    %w[naraku/onigmo_program naraku/oniguruma_program onigmo/onigmo_program].each do |program|
      run_program(output('onigmo_programs', program))
    end
  end

  def test_public_headers_do_not_read_the_internal_headers
    build('public_headers')
    read = File.readlines(output('public_headers', 'included.txt'), chomp: true)
    assert(read.any? { it.end_with?('include/naraku.h') }, "the headers read are not listed:\n#{read.join("\n")}")
    assert_none read.grep(%r{include/naraku/internal/}), 'a public header reads an internal header'
  end

  def test_naraku_h_includes_the_public_headers
    included = File.readlines(File.join(ROOT, 'include/naraku.h'), chomp: true)
    headers = Dir.glob('naraku/*.h', base: File.join(ROOT, 'include')).sort - ['naraku/prism_encodings.h']
    refute_empty headers
    assert_none headers.reject { included.include?("#include <#{it}>") }, 'naraku.h does not include some public headers'
  end

  private

  def directory(name) = File.join(__dir__, name)

  def output(name, *path) = File.join(ROOT, 'build/builds', name, *path)

  def from_root(dir, path) = File.expand_path(path, dir).delete_prefix("#{ROOT}/")

  # Once for all the tests; make goes on after an error, to print every error.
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

  def variables(name, *names)
    stdout, stderr, status = Open3.capture3(MAKE, '--no-print-directory', '-C', directory(name), *names.map { "print-#{it}" })
    assert_predicate status, :success?, "make -C test/builds/#{name} failed (#{status}):\n#{stderr}"
    values = stdout.lines.map(&:split)
    assert_equal names.size, values.size, "the variables of test/builds/#{name}/Makefile"
    names.zip(values).to_h
  end

  def scheme_objects
    build('xallocator')
    variables('xallocator', 'OBJECTS').fetch('OBJECTS').grep(%r{/src/encoding/scheme/}).tap { refute_empty it }
  end

  def encodings
    variables('encoding_sources', 'NARAKU_ENCODINGS').fetch('NARAKU_ENCODINGS').tap { refute_empty it }
  end

  def listed_sources
    lists = variables('encoding_sources', 'SOURCES', 'NARAKU_COMMON_SOURCES', 'ENCODING_SOURCES', 'NARAKU_LIGHT_PARSER_SOURCES',
                      'NARAKU_SYNTAX_SOURCES', 'NARAKU_PRISM_SOURCES', 'NARAKU_ENGINE_SOURCES', 'NARAKU_COMPILER_SOURCES',
                      'NARAKU_ONIGMO_SOURCES', 'ONIGMO_ENCODING_SOURCES')
    sources = lists.delete('SOURCES').map { from_root(directory('encoding_sources'), it) }
    refute_empty sources
    [sources, lists.values.flatten]
  end

  def run_program(*command, **)
    stdout, stderr, status = Open3.capture3(*command, **)
    assert_predicate status, :success?, "#{command.first.delete_prefix("#{ROOT}/")} failed (#{status}):\n#{stdout}#{stderr}"
    stdout
  end

  # The type is nil where nm omits it.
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
