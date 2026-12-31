# frozen_string_literal: true

require_relative '../../test/ruby/test_helper'
require_relative '../../test/ruby/pattern_generator'
require_relative '../../rakelib/translated_files'
require_relative '../../rakelib/kikyo/project'
require_relative '../lib/kikyo/ruby_checks'

class TranslatedCompilerTest < Minitest::Test
  def self.run_suite(reporter, options = {})
    return super if filter_runnable_methods(options).empty?

    Kikyo::RubyChecks.with(CompilerTranslation::FILES, project: CompilerTranslation::PROJECT, root: File.expand_path('../..', __dir__)) { super }
  end

  CodeRanges = Naraku::Compiler::CodeRanges
  ClassSet = Naraku::Compiler::ClassSet
  CaseFolds = Naraku::Compiler::CaseFolds
  Names = Naraku::Compiler::Names
  CharSets = Naraku::Compiler::CharSets
  FlatNodes = Naraku::Compiler::FlatNodes
  Pipeline = Naraku::Compiler::Pipeline
  Nullable = Naraku::Compiler::Nullable
  InlinedCalls = Naraku::Compiler::InlinedCalls
  RecursionAtSamePosition = Naraku::Compiler::RecursionAtSamePosition
  TreeRewrites = Naraku::Compiler::TreeRewrites
  IR = Naraku::Compiler::IR
  Alphabet = Naraku::Compiler::Alphabet
  FirstBytes = Naraku::Compiler::FirstBytes
  Lengths = Naraku::Compiler::Lengths
  Automaton = Naraku::Compiler::Automaton
  MemoLocations = Naraku::Compiler::MemoLocations
  Prefilter = Naraku::Compiler::Prefilter
  C = Naraku::Internal::Compiler
  Runtime = Naraku::Compiler::Runtime
  MAX_CODE = CodeRanges::MAX_CODE
  KINDS = %i[union intersection difference symmetric_difference].freeze
  CASE_FOLD_KINDS = %i[full simple].freeze
  CASE_FOLD_LOCALES = %i[none turkic lithuanian ascii].freeze
  CHARSET_MODES = %i[compat consistent].freeze
  CASE_FOLD_KEYS = CASE_FOLD_KINDS.product(CASE_FOLD_LOCALES, CHARSET_MODES).map do |kind, locale, charset|
    [Naraku::CaseFold.new(kind:, locale:).to_ext, Naraku::C.const_get(:"CHARSET_#{charset.upcase}")]
  end.freeze
  ENCODINGS = Naraku::Encoding.constants.map { Naraku::Encoding.const_get(it) }.grep(Naraku::Encoding)
                              .to_h { [it.c_encoding, it] }.freeze
  NAME_QUERIES = [
    *%w[Alpha alpha Punct XPosixPunct Newline Latin Hiragana Katakana Han Greek Cyrillic Arabic Emoji RGI_Emoji
        Basic_Emoji Unknown_Property].map { [:prop, it] },
    *%i[char_name range_end].product(['LATIN SMALL LETTER A', 'HIRAGANA LETTER A', 'GRINNING FACE',
                                      'KEYCAP DIGIT ONE', 'NOT A CHARACTER NAME']),
    *%i[prop char_name range_end].product([[0xE9], "\xFF".b, 'a' * 300, '']),
  ].freeze

  CLASS_CODES = %w[a z A Z 0 9 _ - k K s S \x{DF} \x{1E9E} \x{17F} \x{212A} \x{3A3} \x{3C3} \x{3C2} \x{130} \x{131}
                   \x{E9} \x{C9} \x{FB00} \x{3042} \x{1F600} \x{0} \x{7F} \x{80} \x{FF} \x{100} \x{10FFFF}].freeze
  CLASS_NAMES = ['LATIN SMALL LETTER A', 'LATIN CAPITAL LETTER SHARP S', 'GREEK SMALL LETTER FINAL SIGMA',
                 'KEYCAP DIGIT ONE', 'HIRAGANA LETTER A', 'NOT A NAME', 'LATIN SMALL LETTER SHARP S'].freeze
  CLASS_PROPS = %w[Alpha Lu Ll Greek Latin Hiragana ASCII Word Digit Space XDigit Punct Any Assigned Emoji RGI_Emoji
                   Basic_Emoji Unknown_Property].freeze
  POSIX_BRACKETES = %w[alnum alpha blank cntrl digit graph lower print punct space upper xdigit ascii word].freeze

  # The parse results of C of the flat nodes that the compiler in Ruby reads.
  PARSED = {}.compare_by_identity

  module ParsedRecorder
    def parse_result_flat_nodes(result)
      super.tap { PARSED[it] = result }
    end
  end
  C.singleton_class.prepend(ParsedRecorder)

  module Recorder
    def new(*args)
      return super unless (calls = Thread.current[:naraku_class_sets])

      calls << [args, super]
      calls.last[1]
    rescue Naraku::Compiler::PatternError => e
      Thread.current[:naraku_class_sets]&.<<([args, e])
      raise
    end
  end
  ClassSet.singleton_class.prepend(Recorder)

  # In the singleton classes, as the checks of the Ruby define the methods of
  # the class again.
  module CharSetsRecorder
    METHODS = %i[prop word named range of_node strings check_names ignore_case].freeze

    METHODS.each do |name|
      define_method(name) do |*args|
        calls = Thread.current[:naraku_char_sets]
        return super(*args) if calls.nil? || Thread.current[:naraku_in_char_sets]

        begin
          Thread.current[:naraku_in_char_sets] = true
          calls << [ENCODINGS.fetch(@enc), name, args, super(*args), @nodes]
          calls.last[3]
        rescue Naraku::Compiler::PatternError => e
          calls << [ENCODINGS.fetch(@enc), name, args, e, @nodes]
          raise
        ensure
          Thread.current[:naraku_in_char_sets] = nil
        end
      end
    end
  end

  module CharSetsMaker
    def new(...)
      char_sets = super
      Thread.current[:naraku_char_sets] ? char_sets.extend(CharSetsRecorder) : char_sets
    end
  end
  CharSets.singleton_class.prepend(CharSetsMaker)

  module ReaderRecorder
    def new(nodes, exprs, i, names, *rest)
      enc = ENCODINGS.fetch(names.instance_variable_get(:@enc))
      reader = super
      parts = [reader.nodes.map(&:to_a), reader.keys.map(&:to_a), reader.fold_classes, reader.fold_members, reader.ignore_case]
      Thread.current[:naraku_readers]&.<<([nodes, i, enc, parts])
      reader
    rescue Naraku::Compiler::PatternError => e
      Thread.current[:naraku_readers]&.<<([nodes, i, enc, e])
      raise
    end
  end
  ClassSet::Reader.singleton_class.prepend(ReaderRecorder)

  module TreeRecorder
    def new(nodes, groups)
      Thread.current[:naraku_trees]&.<<(nodes)
      super
    end
  end
  Nullable.singleton_class.prepend(TreeRecorder)

  module TreeRewritesRecorder
    def new(nodes, groups, enc, *rest)
      Thread.current[:naraku_tree_rewrites]&.<<([nodes, ENCODINGS.fetch(enc)])
      super
    end
  end
  TreeRewrites.singleton_class.prepend(TreeRewritesRecorder)

  def self.call_recorder(methods)
    Module.new do
      attr_accessor :recorded_calls

      methods.each do |name|
        define_method(name) do |*args|
          @recorded_calls << [name, *Marshal.load(Marshal.dump(args))]
          super(*args)
        end
      end
    end
  end

  IRRecorder = call_recorder(%i[new_block add_op terminate new_region str own_str fold_str fold group_list new_repeat new_atomic
                                new_look new_shortest_match successors through num_atomics= num_looks= num_shortest_matches=
                                num_captures= current_region=])
  TABLE_METHODS = %i[register note_builtin].freeze
  CharSetTableRecorder = call_recorder(TABLE_METHODS)

  module IRMaker
    def new(...)
      ir = super
      irs = Thread.current[:naraku_irs]
      if irs
        ir.extend(IRRecorder).recorded_calls = []
        ir.char_sets.extend(CharSetTableRecorder).recorded_calls = ir.recorded_calls
        irs << ir
      end
      ir
    end
  end
  IR.singleton_class.prepend(IRMaker)

  module FirstBytesRecorder
    def new(ir, enc, encoding_cache, units)
      Thread.current[:naraku_first_bytes]&.<<([Marshal.load(Marshal.dump(ir.recorded_calls || [])), ENCODINGS.fetch(enc)]) unless units
      super
    end
  end
  FirstBytes.singleton_class.prepend(FirstBytesRecorder)

  module LengthsRecorder
    def new(ir, enc)
      Thread.current[:naraku_lengths]&.<<([Marshal.load(Marshal.dump(ir.recorded_calls || [])), ENCODINGS.fetch(enc)])
      super
    end
  end
  Lengths.singleton_class.prepend(LengthsRecorder)

  module AutomatonRecorder
    def new(ir, enc, encoding_cache, max_states)
      if (automata = Thread.current[:naraku_automata])
        automata << [*Marshal.load(Marshal.dump([ir.recorded_calls || [], ir.shortest_match_contents])), ENCODINGS.fetch(enc),
                     max_states]
      end
      super
    end
  end
  Automaton.singleton_class.prepend(AutomatonRecorder)

  module MemoLocationsRecorder
    def new(ir)
      Thread.current[:naraku_memo_locations]&.<<(Marshal.load(Marshal.dump(ir.recorded_calls || [])))
      super
    end
  end
  MemoLocations.singleton_class.prepend(MemoLocationsRecorder)

  module PrefilterRecorder
    def of(ir, enc, first_bytes, first_units)
      Thread.current[:naraku_prefilters]&.<<([Marshal.load(Marshal.dump(ir.recorded_calls || [])), ENCODINGS.fetch(enc)])
      super
    end
  end
  Prefilter.singleton_class.prepend(PrefilterRecorder)

  PREFILTER_ITEMS = ['e', 'zq', 'Q', '7', ',', '#', '\n', '\x01', 'é', 'あ', '[abc]', '[a-z]', '\d', '\s', '[^a]', '.', '(?m:.)',
                     '[ab]', '[éa]', '\p{Lu}', '(?i:ss)', '(?i:k)', '[\q{ab|cde}]', '^', '\A', '\G', '$', '\z', '\Z', '\b',
                     '\K', '\1'].freeze

  # An NFA larger than the limit is an error with `(**no_backtrack)` too.
  SETTINGS_PREFIXES = ['(**no_backtrack)', '(**must_be_memoizable)', '(**max_nfa_size=1600)(**no_backtrack)'].freeze

  # `optimize` and `fast_compile`.
  LOWERING_MODES = [[true, false], [false, false], [true, true], [false, true]].freeze

  LOWERING_SOURCES = [
    '', 'abc', 'a\x{E9}\x{3042}', '[a-z]', '[^a-c]', '\d+\s\w', '(?i)k', '(?i)ss', '(?i)[a-z\x{E9}]', '(?i)ab|AC',
    '.', '(?m:.)', '\p{Alpha}', '[\x{3042}-\x{3093}]', '\X', '\R', 'abc|abd|x', 'a|b|c|',
    'a*', 'a+?', 'a*+', 'a?', 'a??', 'a{3}', 'a{2,5}', 'a{2,}?', 'a{0,100}', 'a{2,5}+', '(?:ab)*c', '(?:a|bc)+?d',
    '(?:(?:a?)*)*b', '(?:a{1,3}b){2,4}', '(?:a*)+$', '(a)(b)?', '(?<n>a|b)\k<n>', '(a|b)\1', '(?i)(a)\1',
    '(?>a+)b', '(?=ab)a', '(?!a)b', '(?<=a)b', '(?<!ab)c', 'a\Kb', '(?<a>x)\g<a>', '(?<a>a\g<a>?b)',
    '(?<a>a|\(\g<a>\))', '(?<a>(?:ab|cd){2})\g<a>\g<a>\g<a>', '\Aab\z', '^a$', '\Ga', 'a\Z', '\bab\B',
    '(a)?(?(1)b|c)', '(?<x>a)?(?(<x>)b)', '(?~abc)', '(?~a)b', '(*class_sets)[[a-z]--[aeiou]]',
    '(*string_escapes)[\q{ab|c}]', '(*string_escapes)(*class_sets)[\p{Basic_Emoji}a]',
    '(*class_sets)[\p{Greek}--\p{Lu}]'
  ].freeze

  # A property of strings without the switches it needs.
  BUILD_ERROR_SOURCES = ['\p{Basic_Emoji}', '(*string_escapes)\p{Basic_Emoji}'].freeze

  LOWERING_ENCODINGS = [Naraku::Encoding::UTF_8, Naraku::Encoding::UTF_16LE, Naraku::Encoding::ISO_8859_1,
                        Naraku::Encoding::EUC_JP].freeze

  IR_VOID_METHODS = %i[add_op terminate note_builtin num_atomics= num_looks= num_shortest_matches= num_captures=
                       current_region=].freeze

  # A complement without its child reads after the end of the results.
  def test_the_ruby_is_checked
    nodes = [ClassSet::Node.new(:complement, 1, [], [], 0, 1)]
    assert_raises(Kikyo::RubyChecks::CheckError) { ClassSet.new(nodes, [], [], [], false) }
  end

  def test_complement_up_to_the_largest_code
    assert_equal [6..9], C.code_ranges_complement([0..5, 10..MAX_CODE])
    assert_equal [], C.code_ranges_complement([0..MAX_CODE])
    assert_equal [0..(MAX_CODE - 1)], C.code_ranges_complement([MAX_CODE..MAX_CODE])
    assert_equal [0..MAX_CODE], C.code_ranges_complement([])
    [[0..5, 10..MAX_CODE], [0..MAX_CODE], [MAX_CODE..MAX_CODE], []].each do |set|
      assert_equal CodeRanges.complement(set), C.code_ranges_complement(set)
    end
  end

  def test_peek_table
    first = (1 << 256) | (1 << 63) | 1
    rest = (1 << 256) | (1 << 64)
    table = Runtime.peek_table(first, rest)
    assert_predicate table, :frozen?
    assert_equal Encoding::BINARY, table.encoding
    assert_equal Array.new(257) { |i| first[i] | (rest[i] << 1) }, table.bytes
  end

  def test_ranges_at_the_ends
    sets = [[0..0], [MAX_CODE..MAX_CODE], [0..MAX_CODE], [0..0, MAX_CODE..MAX_CODE], []]
    sets.product(sets).each { |a, b| check_binary(a, b) }
  end

  def test_code_ranges_conversion_errors
    assert_raises(ArgumentError) { C.code_ranges_union([1..2], [3...5]) }
    assert_raises(RangeError) { C.code_ranges_include([1..2], -1) }
    assert_equal [1..5], C.code_ranges_union([1..2], [3..5])
  end

  def test_random_code_ranges
    random = Random.new(20_261_205)
    500.times do
      a = random_ranges(random)
      b = random_ranges(random)
      assert_equal CodeRanges.normalize(a), C.code_ranges_normalize(a), a.inspect
      a = CodeRanges.normalize(a)
      b = CodeRanges.normalize(b)
      check_binary(a, b)
      assert_equal CodeRanges.complement(a), C.code_ranges_complement(a), a.inspect
      ends = a.flat_map { [it.first, it.last] }
      [*ends, *ends.map { it + 1 }, random_code(random)].each do |code|
        code = [code, MAX_CODE].min
        assert_equal CodeRanges.include?(a, code), C.code_ranges_include(a, code), [a, code].inspect
      end
    end
  end

  def test_random_class_sets
    random = Random.new(20_261_206)
    1000.times do
      keys = random_keys(random)
      nodes = []
      random_node(random, nodes, keys.size, 0)
      check_class_set(nodes, keys, *random_fold_tables(random), random.rand(2).zero?)
    end
  end

  def test_class_sets_of_the_inputs
    calls = record_class_sets do
      compile_inputs
    end
    refute_empty calls
    calls.each do |args, ruby|
      check_class_set(*args, ruby:)
    end
  end

  def test_class_sets_of_large_classes
    codes = Array.new(2000) { format('\\x{%X}', 0x100 + (2 * ((7 * it) % 2000))) }
    words = Array.new(1000) { format('w%04d', it) }
    strings = "\\q{#{words.join('|')}}"
    sources = ["[#{codes.join}]", "[#{strings}]", "(?i)[#{strings}ß#{codes.first(500).join}]",
               "[[#{strings}a-z]--[\\q{#{words.first(500).join('|')}}]]",
               "[[#{strings}]&&[\\q{#{words.last(500).join('|')}}x]]",
               "[[#{strings}]~~[#{codes.first(500).join}\\q{w0001}]]", "[a[^#{codes.first(500).join}]]",
               "[a[^\\q{#{words.first(10).join('|')}}]]"].map { "(*class_sets)(*string_escapes)#{it}" }
    calls = record_class_sets { sources.each { compile_source(it) } }
    assert_operator calls.size, :>=, sources.size
    assert(calls.any? { it[1].is_a?(Naraku::Compiler::PatternError) })
    calls.each { |args, ruby| check_class_set(*args, ruby:) }
  end

  def test_char_sets_of_the_inputs
    calls = record_char_sets { compile_inputs }
    methods = calls.map { it[1] }.uniq
    assert_empty CharSetsRecorder::METHODS - methods - %i[named]
    check_char_sets(calls)
  end

  def test_char_sets_of_random_classes
    random = Random.new(20_261_206)
    encodings = [Naraku::Encoding::UTF_8, Naraku::Encoding::EUC_JP, Naraku::Encoding::ASCII_8BIT,
                 Naraku::Encoding::UTF_16LE, Naraku::Encoding::ISO_8859_1]
    calls = record_char_sets do
      Array.new(600) do |i|
        enc = encodings[i % encodings.size]
        source = random.rand(5).zero? ? "\\#{%w[p P].sample(random:)}{#{CLASS_PROPS.sample(random:)}}" : random_class(random, 3)
        ruby_compile(source.encode(enc.name).b, enc, **random_class_options(random))
      rescue Naraku::ParseError, NotImplementedError
        nil
      end
    end
    assert(calls.any? { it[3].is_a?(Naraku::Compiler::PatternError) })
    assert(calls.any? { it[1] == :ignore_case && !it[3][1].empty? })
    check_char_sets(calls)
  end

  def test_char_sets_of_large_classes
    codes = Array.new(2000) { format('\\x{%X}', 0x100 + (2 * ((7 * it) % 2000))) }
    ranges = Array.new(1000) { format('\\x{%X}-\\x{%X}', 0x200 + (3 * it), 0x204 + (3 * it)) }
    sources = ["[#{codes.join}]", "[^#{ranges.join}]", "[#{codes.first(500).join}[#{ranges.first(500).join}]]",
               "[#{codes.join}&&[#{ranges.join}]]"]
    calls = record_char_sets { sources.each { compile_source(it) } }
    assert_equal(sources.size, calls.count { it[1] == :of_node })
    check_char_sets(calls)
  end

  def test_check
    patterns = lowering_patterns.map { |bytes, enc| [bytes, enc, {}] }
    random = Random.new(20_261_208)
    encodings = [Naraku::Encoding::UTF_8, Naraku::Encoding::EUC_JP, Naraku::Encoding::ASCII_8BIT,
                 Naraku::Encoding::UTF_16LE, Naraku::Encoding::US_ASCII]
    600.times do |i|
      enc = encodings[i % encodings.size]
      source = Array.new(random.rand(1..2)) { random_class(random, 3) }.join
      patterns << [source.encode(enc.name).b, enc, random_class_options(random)]
    rescue EncodingError
      nil
    end
    codes = Array.new(2000) { format('\\x{%X}', 0x100 + (2 * ((7 * it) % 1000))) }
    patterns << ["[#{codes.join}]".b, Naraku::Encoding::UTF_8, {}]
    results = patterns.filter_map { |bytes, enc, options| check_check(bytes, enc, options) }
    assert(results.any?(Naraku::Compiler::PatternError))
    assert_operator results.count { it.is_a?(Array) && !it.empty? }, :>, 50
    assert(results.any? { it.is_a?(Array) && it.any? { |w| w[:warning] == Naraku::C::WARN_NEGATED_CLASS_IGNORES_STRINGS } })
  end

  def test_class_set_readers_of_the_inputs
    calls = record_class_set_readers { compile_inputs }
    check_class_set_readers(calls)
  end

  # From the trees of the compiler, which checks the names and the ranges first.
  def test_class_set_readers_of_random_classes
    random = Random.new(20_261_206)
    encodings = [Naraku::Encoding::UTF_8, Naraku::Encoding::EUC_JP, Naraku::Encoding::ASCII_8BIT,
                 Naraku::Encoding::UTF_16LE, Naraku::Encoding::ISO_8859_1]
    trees = Array.new(400) do |i|
      enc = encodings[i % encodings.size]
      source = random.rand(5).zero? ? "\\#{%w[p P].sample(random:)}{#{CLASS_PROPS.sample(random:)}}" : random_class(random, 3)
      options = random_class_options(random)
      options[:class_sets] = true
      found = record_trees do
        ruby_regexp(source.encode(enc.name).b, enc, **options)
      rescue Naraku::ParseError, NotImplementedError
        nil
      end
      found.map { [it, enc] }
    end
    calls = record_class_set_readers { trees.flatten(1).each { |nodes, enc| read_class_sets(nodes, enc) } }
    assert(calls.any? { it[3].is_a?(Naraku::Compiler::PatternError) })
    assert(calls.any? { !it[3].is_a?(Naraku::Compiler::PatternError) && !it[3][1].empty? })
    check_class_set_readers(calls)
  end

  def test_nullable_of_the_inputs
    trees = record_trees { compile_inputs }
    refute_empty trees
    trees.each do |nodes|
      groups = FlatNodes.groups_of(nodes)
      nullable = Nullable.new(nodes, groups)
      ruby = [groups, Array.new(nodes.size) { nullable.nullable?(it) }]
      assert_equal ruby, C.nullable_nullable(PARSED.fetch(nodes)), nodes.inspect
    end
  end

  LOWERING_SOURCES.each_with_index do |source, i|
    define_method(:"test_builds_of_the_trees_#{i}") do
      lowering_patterns_of(source).each do |bytes, enc|
        Naraku.parse(bytes, enc)
      rescue Naraku::ParseError
        next
      else
        [true, false].each { |optimize| check_build([bytes, enc, {}], optimize) }
      end
    end

    define_method(:"test_lowerings_of_the_trees_#{i}") do
      lowering_patterns_of(source).each do |bytes, enc|
        result = Naraku.parse(bytes, enc)
      rescue Naraku::ParseError
        next
      else
        LOWERING_MODES.each do |optimize, fast_compile|
          check_lowering([bytes, enc, {}], result, optimize, fast_compile)
        end
      end
    end
  end

  def test_build_errors
    BUILD_ERROR_SOURCES.each do |source|
      [true, false].each do |optimize|
        assert_equal :error, check_build([source.b, Naraku::Encoding::UTF_8, {}], optimize)
      end
    end
  end

  def test_builds_of_choices_of_characters
    enc = Naraku::Encoding::UTF_8
    ranges = Array.new(300) do |i|
      first = 0x100 + (3 * ((7 * i) % 300))
      format('[\\x{%X}-\\x{%X}]', first, first + (i.even? ? 2 : 4))
    end
    codes = Array.new(300) { format('\\x{%X}', 0x41 + ((11 * it) % 300)) }
    sources = [ranges.join('|'), codes.join('|'), "(?i)#{codes.join('|')}", "(?:#{ranges.join('|')})+",
               "#{codes.first(100).join('|')}|ab|#{ranges.first(100).join('|')}|(c)|#{codes.last(100).join('|')}"]
    sources.each do |source|
      [true, false].each do |optimize|
        assert_equal :ir, check_build([source.b, enc, {}], optimize)
      end
    end
  end

  def test_lowerings_with_settings
    lowerings = Hash.new(0)
    LOWERING_SOURCES.product(SETTINGS_PREFIXES).each do |source, prefix|
      bytes = (prefix + source).b
      result = Naraku.parse(bytes, Naraku::Encoding::UTF_8)
    rescue Naraku::ParseError
      next
    else
      LOWERING_MODES.each do |optimize, fast_compile|
        lowerings[check_settings([bytes, Naraku::Encoding::UTF_8, {}], result, optimize, fast_compile)] += 1
      end
    end
    assert_operator lowerings[:settings_met], :>, 0, lowerings.inspect
    assert_operator lowerings[:settings_error], :>, 0, lowerings.inspect
  end

  def test_lowerings_of_large_choices
    enc = Naraku::Encoding::UTF_8
    words = Array.new(300) { format('w%04d', it) }
    sources = [words.join('|'), Array.new(300) { "#{[0x100 + it].pack('U')}x" }.join('|'), "(?:#{words.join('|')})*z",
               "(?<=#{words.first(50).join('|')})a", "x(?:#{words.first(50).join('|')}|)y", '(?:ab|cd)*e']
    sources.each do |source|
      result = Naraku.parse(source.b, enc)
      LOWERING_MODES.each do |optimize, fast_compile|
        assert_equal :program, check_lowering([source.b, enc, {}], result, optimize, fast_compile)
      end
    end
  end

  def parser_patterns
    patterns = lowering_patterns.map { |bytes, enc| [bytes, enc, {}] }
    [PatternGenerator.new(Random.new(3)), PatternGenerator.new(Random.new(4), strings: true)].each do |generator|
      50.times { patterns << [generator.pattern.b, Naraku::Encoding::UTF_8, {}] }
    end
    random = Random.new(20_261_206)
    150.times do
      enc = [Naraku::Encoding::UTF_8, Naraku::Encoding::EUC_JP, Naraku::Encoding::US_ASCII].sample(random:)
      source = Array.new(random.rand(1..4)) { random_tree_item(random, 3) }.join
      patterns << [source.encode(enc.name).b, enc, random_class_options(random)]
    rescue EncodingError
      next
    end
    patterns
  end

  def lowering_patterns = LOWERING_SOURCES.flat_map { lowering_patterns_of(it) }

  def lowering_patterns_of(source)
    LOWERING_ENCODINGS.filter_map do |enc|
      [source.encode(enc.name).b, enc]
    rescue EncodingError
      nil
    end
  end

  def test_inlined_calls_of_the_inputs
    trees = record_trees { compile_inputs }
    assert(trees.any? { |nodes| InlinedCalls.new(nodes, FlatNodes.groups_of(nodes)).find.include?(true) })
    trees.each { check_inlined_calls(it) }
  end

  # The expansion of some patterns doubles for each group, around `MAX_ADDED_NODES`.
  def test_inlined_calls_of_patterns_of_calls
    random = Random.new(20_261_207)
    sources = Array.new(300) { random_calls(random, 5) }
    (10..16).each do |n|
      sources << (1..n).reduce(+'(?<g0>x)') { |source, i| source << "(?<g#{i}>\\g<g#{i - 1}>\\g<g#{i - 1}>)" }
    end
    trees = record_trees { sources.each { compile_source(it) } }
    found = trees.map { InlinedCalls.new(it, FlatNodes.groups_of(it)).find.include?(true) }
    assert_includes found, true
    assert_includes found, false
    trees.each { check_inlined_calls(it) }
  end

  def test_recursions_at_same_position
    random = Random.new(20_261_208)
    sources = Array.new(300) { random_calls(random, 5) }
    trees = record_trees do
      compile_inputs
      sources.each { compile_source(it) }
    end
    found = trees.map do |nodes|
      groups = FlatNodes.groups_of(nodes)
      RecursionAtSamePosition.new(nodes, groups, Nullable.new(nodes, groups)).find
    end
    assert_includes found, nil
    assert(found.any?)
    trees.zip(found).each do |nodes, call|
      actual = C.recursion_at_same_position_find(PARSED.fetch(nodes))
      message = nodes.inspect[0, 2000]
      if call
        assert_equal call, actual, message
      else
        assert_nil actual, message
      end
    end
  end

  def test_tree_rewrites
    random = Random.new(20_261_212)
    encodings = [Naraku::Encoding::UTF_8, Naraku::Encoding::EUC_JP, Naraku::Encoding::UTF_16LE,
                 Naraku::Encoding::ASCII_8BIT]
    calls = record_tree_rewrites do
      compile_inputs
      600.times do |i|
        enc = encodings[i % encodings.size]
        ruby_regexp(random_rewrites(random, 4).encode(enc.name).b, enc)
      rescue Naraku::ParseError, Naraku::Compiler::PatternError, NotImplementedError, EncodingError
        nil
      end
    end
    assert_equal encodings, encodings & calls.map(&:last)
    results = calls.map { |nodes, enc| check_tree_rewrites(nodes, enc) }
    nodes = results.flatten(1)
    [0, 1, 3, 4].each { |k| assert(nodes.any? { it[k] }, k) }
    assert(nodes.any? { |set, _, _, _, _| set.nil? })
    assert(results.any? { |tree_nodes| tree_nodes.each_with_index.any? { |node, i| node[2] && node[2][0] != i } })
  end

  def test_ir_of_the_inputs
    irs = record_ir_calls { compile_inputs }
    refute_empty irs
    irs.each do |calls|
      assert_equal replay_ir(calls), C.ir_init(calls), calls.inspect[0, 2000]
    end
  end

  # `UINT32_MAX` is a bound, not none.
  def test_largest_upper_bound
    largest = 0xFFFF_FFFF
    sources = ["a{#{largest}}", "(?:ab){2,#{largest}}", "(?<a>a\\g<a>?){0,#{largest}}", "a{#{largest},}"]
    trees = nil
    irs = record_ir_calls do
      trees = record_trees do
        limits = Naraku::PatternLimits.new(max_interval_bound: largest)
        sources.each { ruby_regexp(it.b, Naraku::Encoding::UTF_8, limits:) }
      end
    end
    refute_empty trees
    trees.each do |nodes|
      groups = FlatNodes.groups_of(nodes)
      found = RecursionAtSamePosition.new(nodes, groups, Nullable.new(nodes, groups)).find
      assert_equal found.inspect, C.recursion_at_same_position_find(PARSED.fetch(nodes)).inspect, nodes.inspect
    end
    maxes = irs.flat_map do |calls|
      c = C.ir_init(calls)
      assert_equal replay_ir(calls), c, calls.inspect
      c[1][8].map { it[1] }
    end
    assert_includes maxes, largest
    assert_includes maxes, nil
  end

  def test_first_bytes
    random = Random.new(20_261_209)
    sources = Array.new(300) { random_calls(random, 5) }
    calls = record_first_bytes do
      compile_inputs
      sources.each { compile_source(it) }
    end
    refute_empty calls
    assert(calls.any? { |_, enc| enc != Naraku::Encoding::UTF_8 })
    calls.each { |ir_calls, enc| check_first_bytes(ir_calls, enc) }
  end

  def test_first_bytes_of_sets
    sources = ['[\x{0}-\x{7F}]', '[\x{80}-\x{7FF}]', '[\x{7FF}-\x{800}]', '[\x{FFFF}-\x{10000}]', '[\x{10FFFF}]',
               '[^a]', '\x{0}', '(?i)ss', '(?i)\x{DF}', '(?i)fi', 'a.b', '(?=ab)a', '(?<=a)b', '[a-z]+\d']
    encodings = [Naraku::Encoding::UTF_8, Naraku::Encoding::EUC_JP, Naraku::Encoding::UTF_16LE, Naraku::Encoding::ASCII_8BIT]
    calls = record_first_bytes do
      sources.product(encodings).each do |source, enc|
        ruby_regexp(source.b, enc)
      rescue Naraku::ParseError, Naraku::Compiler::PatternError, NotImplementedError
        nil
      end
    end
    seen = calls.map(&:last).uniq
    assert_includes seen, Naraku::Encoding::UTF_16LE
    assert_includes seen, Naraku::Encoding::ASCII_8BIT
    calls.each { |ir_calls, enc| check_first_bytes(ir_calls, enc) }
  end

  def test_lengths
    random = Random.new(20_261_210)
    sources = Array.new(300) { random_calls(random, 5) }
    calls = record_lengths do
      compile_inputs
      sources.each { compile_source(it) }
    end
    refute_empty calls
    assert(calls.any? { |_, enc| enc != Naraku::Encoding::UTF_8 })
    calls.each { |ir_calls, enc| check_lengths(ir_calls, enc) }
  end

  def test_lengths_in_encodings
    sources = ['(?i)ss', '(?i)\x{DF}k', '(?i)fi+', '[\x{80}-\x{7FF}]\X', 'a.b\z', '(?:ab|c)\Z', '(?:a|bc)*d$', 'x{2,5}y\z',
               '(?<a>a\g<a>?)b', '(?=ab)a\z', '(?<=a)b(?!c)\Z', '(?~abc)', '(a)\1\z', '(?>a+)b', '(?=a\z)a', '\Aab|c\z']
    encodings = [Naraku::Encoding::UTF_8, Naraku::Encoding::EUC_JP, Naraku::Encoding::WINDOWS_31J,
                 Naraku::Encoding::UTF_16LE, Naraku::Encoding::ASCII_8BIT]
    calls = record_lengths do
      sources.product(encodings).each do |source, enc|
        ruby_regexp(source.encode(enc.name).b, enc).program(enc)
      rescue Naraku::ParseError, Naraku::Compiler::PatternError, NotImplementedError
        nil
      end
    end
    assert_equal encodings, encodings & calls.map(&:last)
    results = calls.map { |ir_calls, enc| check_lengths(ir_calls, enc) }
    assert_equal %i[end_string end_string_loose none], results.map { it[2] }.uniq.sort
    assert(results.any? { it[1].nil? })
    assert(results.any? { |result| result[7].flatten(1).compact.any? })
  end

  def test_lengths_of_codes_without_characters
    [[Naraku::Encoding::UTF_8, [0x61, 0xD800]], [Naraku::Encoding::UTF_8, [0x110000]],
     [Naraku::Encoding::UTF_16LE, [0xDC00, 0x62]], [Naraku::Encoding::ASCII_8BIT, [0x100]]].each do |enc, codes|
      calls = [[:new_block], [:new_block], [:fold_str, codes], [:fold, [0, 0, 0]], [:add_op, 0, IR::StrFold.new(0, 0)],
               [:terminate, 0, IR::Goto.new(1)], [:terminate, 1, IR::Match.new]]
      options = check_lengths(calls, enc)[7][0][0]
      assert(options.flatten(1).any? { |_, bytes| bytes.empty? }, [enc.name, codes, options].inspect)
    end
  end

  AUTOMATON_LIMITS = [0, 3, 16, 64].freeze

  def test_compact_automata_with_shared_gotos
    states = [[:goto, 0, 1, 0], [:split, 0, 2, 3], [:goto, 0, 3, 0], [:goto, 0, 4, 0], [:code, 97, 0, 0]]
    automaton = Automaton.allocate
    assert_equal [[[:split, 0, 1, 1], [:code, 97, 0, 0]], 0], automaton.send(:compact, states, 0)

    states[3] = [:goto, 0, 2, 0]
    assert_raises(Automaton::Unsupported) { automaton.send(:compact, states, 0) }
  end

  def test_automata
    random = Random.new(20_261_211)
    sources = Array.new(300) { random_calls(random, 5) }
    calls = record_automata do
      compile_inputs
      sources.each { compile_source(it) }
    end
    refute_empty calls
    assert(calls.any? { |_, _, enc, _| enc != Naraku::Encoding::UTF_8 })
    results = check_automata(calls)
    assert(results.any? { it[0] })
    assert(results.any? { it[1] })
    assert(results.any? { !it[0] && !it[1] })
    assert(results.any? { |_, _, absences, _| absences && absence_dfa?(absences) })
  end

  def test_automata_in_encodings
    sources = ['(?i)ss', '(?i)\x{DF}k', '(?i)fi+', '[\x{80}-\x{7FF}]+\z', 'a.b\Z', '(?m:.)*x$', '^ab|cd\b\B',
               'x{2,5}y', '(?:a?)*b', '(?:a|)+c', '(?:(?:a?){2})*d', '(?:ab){3,}?c', '\Ga', '(?~abc)', '(?~a+)b',
               '(?<=(?~ab))c', '(?~\G)', '(?~(a)\1)', '(a)\1', '(?=a)b', '(?<=a)b', '(?>a+)b', '(?<a>a\g<a>?)b',
               '(?<b>x)(?(<b>)y|z)', '(a|)*', '(?~a{1000})', 'a{1000}', '\X\K\x{3042}',
               '(?:(?:(?:a?){2}b?){0,2}c?){2}d', "#{'(?:a?' * 40}#{')*' * 40}b"]
    encodings = [Naraku::Encoding::UTF_8, Naraku::Encoding::EUC_JP, Naraku::Encoding::WINDOWS_31J,
                 Naraku::Encoding::UTF_16LE, Naraku::Encoding::ASCII_8BIT]
    calls = record_automata do
      sources.product(encodings).each do |source, enc|
        ruby_regexp(source.encode(enc.name).b, enc).program(enc)
      rescue Naraku::ParseError, Naraku::Compiler::PatternError, NotImplementedError
        nil
      end
    end
    assert_equal encodings, encodings & calls.map { it[2] }
    results = check_automata(calls)
    assert(results.any? { |nfa, _, _, _| nfa && nfa[3].empty? })
    assert(results.any? { |nfa, too_large, _, _| nfa.nil? && !too_large })
    assert(results.any? { |_, _, absences, _| absences && absence_dfa?(absences) })
    assert(results.any? { |_, _, absences, _| absences && !absence_dfa?(absences) })
  end

  def test_automata_of_strings_of_invalid_bytes
    [[Naraku::Encoding::UTF_8, "a\xFFb".b], [Naraku::Encoding::UTF_8, "\xE3\x81".b],
     [Naraku::Encoding::EUC_JP, "\xA4".b]].each do |enc, bytes|
      calls = [[:new_block], [:new_block], [:str, bytes], [:add_op, 0, IR::Str.new(0)], [:terminate, 0, IR::Goto.new(1)],
               [:terminate, 1, IR::Match.new]]
      assert_equal [nil, false, nil], check_automaton(calls, [], enc, 100)[0, 3]
    end
  end

  MEMO_ATOMS = ['a', 'b', '.', '(?:)', '\K', '$'].freeze
  MEMO_QUANTIFIERS = ['*', '+', '?', '{2}', '{1,3}', '{0,2}', '{2,}', '*?', '{1,3}?', '*+', '{0,1000}'].freeze

  def test_memo_locations
    random = Random.new(20_261_214)
    fixed = ['\\A(?:a|ab?)(b+\\g<1>?c|d)\\1', '\\A(?:a|ab?)(?=(b+\\g<1>?c|d)\\1)',
             "#{'()' * 70}\\A(?:a|ab?)(b+\\g<71>?c|d)\\71", "#{'()' * 69}\\A(a)?(?:b|bc)(?(70)d|e)"]
    max_bits = MemoLocations::MAX_GROUP_BITS_OF_LOCATION
    [max_bits, max_bits + 1].each do |n|
      fixed << "\\A#{'(a)?' * n}(?:b|bc)#{(1..n).map { "(?(#{it})d)" }.join}e"
    end
    sources = fixed + Array.new(400) { random_memo_pattern(random) }
    calls = record_memo_locations do
      compile_inputs
      sources.each { compile_source(it) }
    end
    refute_empty calls
    results = calls.map { check_memo_locations(it) }
    locations = results.flat_map { it[1] }
    assert(results.any? { it[2] })
    assert(locations.any? { |_, _, look, _, _| look })
    assert(locations.any? { |_, _, _, captures, _| captures })
    deps = locations.flat_map { it[1] }
    assert_equal (0..9).to_a, deps.map(&:first).uniq.sort
    assert(deps.any? { |kind, index, _| kind == Runtime::MEMO_DEP_GROUP && index >= 64 })
    assert(deps.any? { |kind, index, _| kind == Runtime::MEMO_DEP_GROUP_SET && index >= 64 })
    assert(deps.any? { |kind, index, _| kind == Runtime::MEMO_DEP_GROUP_ENTERED && index >= 64 })
  end

  def test_prefilters
    random = Random.new(20_261_216)
    sources = Array.new(600) { "#{'(*string_escapes)' if random.rand(4).zero?}#{random_prefilter_part(random, 3)}" }
    encodings = [Naraku::Encoding::UTF_8, Naraku::Encoding::EUC_JP, Naraku::Encoding::WINDOWS_31J,
                 Naraku::Encoding::UTF_16LE, Naraku::Encoding::ASCII_8BIT]
    calls = record_prefilters do
      compile_inputs
      sources.each_with_index { |source, i| compile_in(source, encodings[i % encodings.size]) }
    end
    refute_empty calls
    assert_equal encodings, (encodings & calls.map(&:last).uniq)
    fields = calls.map { |ir_calls, enc| check_prefilter(ir_calls, enc) }
    assert_equal (0..5).to_a, fields.map { it[:kind] }.uniq.sort
    assert_equal 0xFF, fields.map { it[:flags] }.reduce(:|)
  end

  # Above the most keys, any number above it, as the location is not memoized.
  def test_memo_keys
    random = Random.new(20_261_215)
    max_keys = MemoLocations::MAX_KEYS_OF_LOCATION
    within = Hash.new(0)
    2000.times do
      repeats = Array.new(random.rand(1..4)) do
        min = random.rand(0..5)
        [min, random.rand(3).zero? ? nil : min + random.rand(1..70_000), random.rand(2).zero?]
      end
      deps = Array.new(random.rand(0..8)) { random_memo_dep(random, repeats) }
      remaining = deps.index { it[0] == Runtime::MEMO_DEP_REMAINING }
      deps = deps.each_with_index.reject { |dep, i| dep[0] == Runtime::MEMO_DEP_REMAINING && i != remaining }.map(&:first)
      look = random.rand(2).zero? ? nil : random.rand(0..3)
      keys = MemoLocations.keys(deps, look, repeats)
      message = [deps, look, repeats].inspect
      assert_equal keys, C.memo_locations_keys(deps, look, repeats), message
      exact = exact_memo_keys(deps, look, repeats)
      exact <= max_keys ? assert_equal(exact, keys, message) : assert_operator(keys, :>, max_keys, message)
      within[exact <= max_keys] += 1
    end
    assert_operator within[true], :>, 100
    assert_operator within[false], :>, 100
  end

  def test_ir_part_limit
    ir = IR.new(13)
    ir.num_atomics = Runtime::MAX_PARTS - 1
    assert_equal Runtime::MAX_PARTS - 1, ir.new_atomic
    error = assert_raises(Naraku::Compiler::PatternError) { ir.new_atomic }
    assert_equal [Naraku::C::ERR_PROGRAM_TOO_LARGE, 0, 13], [error.code, error.offset, error.length]

    calls = [[:num_atomics=, Runtime::MAX_PARTS - 1], [:new_atomic]]
    assert_equal replay_ir(calls), C.ir_init(calls)
    error = assert_raises(Naraku::Compiler::PatternError) { C.ir_init(calls + [[:new_atomic]]) }
    assert_equal Naraku::C::ERR_PROGRAM_TOO_LARGE, error.code
  end

  def test_tree_lowering_unit_limit
    enc = Naraku::Encoding::UTF_8
    result = Naraku.parse('a'.b, enc)
    nodes = C.parse_result_flat_nodes(result.c_result)
    exprs = C.parse_result_flat_class_exprs(result.c_result)
    # Simulate a nearly full instruction array without allocating it.
    args = [nodes, exprs, FlatNodes.groups_of(nodes), enc.c_encoding, NARAKU_ENCODING_CACHE, 1]
    lowering = Naraku::Compiler::TreeLowering.new(*args)
    lowering.instance_variable_set(:@num_units, Runtime::MAX_PARTS + 1)
    error = assert_raises(Naraku::Compiler::PatternError) { lowering.lower(0) }
    assert_equal [Naraku::C::ERR_PROGRAM_TOO_LARGE, 0, 1], [error.code, error.offset, error.length]

    [Runtime::MAX_PARTS, Runtime::MAX_PARTS + 1].each do |count|
      lowering = Naraku::Compiler::TreeLowering.new(*args)
      lowering.define_singleton_method(:emit_stubs) do
        super()
        @num_units = count
      end
      if count == Runtime::MAX_PARTS
        lowering.lower(0)
        assert_equal count, lowering.num_units
      else
        error = assert_raises(Naraku::Compiler::PatternError) { lowering.lower(0) }
        assert_equal [Naraku::C::ERR_PROGRAM_TOO_LARGE, 0, 1], [error.code, error.offset, error.length]
      end
    end
  end

  def test_ir_index_limit
    ir = IR.new(17)
    last = 0xFFFF_FFFF
    ir.check_index(last)
    error = assert_raises(Naraku::Compiler::PatternError) { ir.check_index(last + 1) }
    assert_equal [Naraku::C::ERR_PROGRAM_TOO_LARGE, 0, 17], [error.code, error.offset, error.length]

    calls = [[:new_region, IR::PatternRegion.new, nil, 0], [:new_region, IR::LoopRegion.new(nil), last, 0]]
    assert_equal replay_ir(calls), C.ir_init(calls)
    assert_raises(RangeError) { C.ir_init([[:current_region=, last + 1]]) }
  end

  def test_ir_terminates_a_block_once
    calls = [[:new_block], [:terminate, 0, IR::Match.new], [:terminate, 0, IR::Fail.new]]
    assert_raises(ArgumentError) { replay_ir(calls) }
    error = assert_raises(Naraku::Error) { C.ir_init(calls) }
    assert_equal Naraku::ErrorCode::INTERNAL_ERROR, error.code
  end

  def test_alphabets_of_the_inputs
    calls = record_alphabets { compile_inputs }
    refute_empty calls
    assert(calls.any? { |_, _, states| states.any? { it[:op] == Runtime::NFA_PEEK } })
    assert(calls.any? { |_, _, states| states.any? { it[:op] == Runtime::NFA_END_STRING_LOOSE } })
    assert(calls.any? { |_, _, _, builtin_sets| !builtin_sets.empty? })
    calls.each { check_alphabet(*it) }
  end

  def test_alphabets_at_the_most_classes_of_codes
    most = Runtime::MAX_CLASSES - 3
    refute_nil check_alphabet([], [], alphabet_codes(most))
    assert_nil check_alphabet([], [], alphabet_codes(most + 1))
  end

  def test_alphabets_at_the_most_builtins
    [Alphabet::MAX_BUILTINS, Alphabet::MAX_BUILTINS + 1].each do |count|
      check_alphabet(alphabet_nested_sets(count), [], alphabet_set_states(count), alphabet_builtins(count))
      check_alphabet([*alphabet_nested_sets(count), [0..0x100, 0x200..MAX_CODE]], [], alphabet_set_states(count + 1),
                     alphabet_builtins(count + 1))
    end
  end

  def test_alphabets_at_the_limits
    table = (0..256).map { [0x41, 0x42, 0x61, 0x7F, 256].include?(it) ? 1 : 0 }.pack('C*')
    check_alphabet([], [table], [nfa_state(Runtime::NFA_PEEK, 0), nfa_state(Runtime::NFA_END_STRING_LOOSE, 0)])
    check_alphabet([[0..MAX_CODE], [MAX_CODE..MAX_CODE]], [],
                   [nfa_state(Runtime::NFA_SET, 0), nfa_state(Runtime::NFA_SET, 1), nfa_state(Runtime::NFA_CODE, MAX_CODE)])
    check_alphabet([[0x0A..0x0A, 0x20..0x7E]], [], [nfa_state(Runtime::NFA_WORD_BOUNDARY, 0), nfa_state(Runtime::NFA_BEGIN_LINE, 0)])
  end

  def test_case_folds_of_the_encodings
    encodings = Naraku::Encoding.constants.map { Naraku::Encoding.const_get(it) }.grep(Naraku::Encoding)
    refute_empty encodings
    encodings.each do |enc|
      queries = folding_queries(enc)
      folds = CaseFolds.new(enc.c_encoding, NARAKU_ENCODING_CACHE)
      expected = CASE_FOLD_KEYS.map do |case_fold, charset|
        [folds.simple_classes(case_fold, charset), folds.fold_members(case_fold, charset),
         queries.map { |codes| codes.map { folds.folded_from_others?(it, case_fold, charset) } },
         folds.multi_folds(case_fold, charset), folds.multi_fold_chars(case_fold, charset),
         queries.map { folds.folding_to(it, case_fold, charset) }]
      end
      assert_equal [expected, true], C.case_folds_init(enc.c_encoding, NARAKU_ENCODING_CACHE, CASE_FOLD_KEYS, queries), enc.name
    end
  end

  def test_c_ext_queries
    enc = Naraku::Encoding::UTF_8
    parsed = Naraku.parse('[a]'.b, enc).c_result
    assert_raises(TypeError) { C.names_prop(enc.c_encoding, nil) }
    assert_raises(ArgumentError) { C.names_char_name(enc.c_encoding, []) }
    assert_raises(ArgumentError) { C.char_sets_word(enc.c_encoding, NARAKU_ENCODING_CACHE, parsed, []) }
    nodes = C.parse_result_flat_nodes(parsed)
    assert_predicate nodes, :frozen?
    assert_predicate nodes.first, :frozen?
    assert_predicate nodes.first.fetch(:capture_nums), :frozen?
    assert_predicate nodes.first.fetch(:name), :frozen?
    refute nodes.first.key?(:capture_nums_len)
    exprs = C.parse_result_flat_class_exprs(parsed)
    assert_predicate exprs, :frozen?
    assert_predicate exprs.first, :frozen?
  end

  def test_cached_alphabet_arrays
    enc = Naraku::Encoding::UTF_8.c_encoding
    cache = Naraku::C.encoding_cache_new
    key = [1, 2]
    classes = (0...1024).to_a
    assert_equal [], Runtime.encoding_cached_alphabet(enc, cache, key)
    assert_nil Runtime.encoding_cache_alphabet(enc, cache, key, classes)
    copy = Runtime.encoding_cached_alphabet(enc, cache, key)
    assert_equal classes, copy
    assert_predicate copy, :frozen?
    assert_raises(TypeError) { Runtime.encoding_cached_alphabet(enc, cache, nil) }
    assert_raises(TypeError) { Runtime.encoding_cache_alphabet(enc, cache, key, [nil]) }
  ensure
    Naraku::C.encoding_cache_free(cache)
  end

  def test_names_of_the_encodings
    encodings = Naraku::Encoding.constants.map { Naraku::Encoding.const_get(it) }.grep(Naraku::Encoding)
    refute_empty encodings
    encodings.each do |enc|
      unit = enc.scheme.min_len
      names = Names.new(enc.c_encoding)
      NAME_QUERIES.each do |method, written|
        name = encoded_name(enc, written) or next
        CHARSET_MODES.each do |charset|
          mode = Naraku::C.const_get(:"CHARSET_#{charset.upcase}")
          span = [5 + (3 * unit), name.bytesize]
          if method == :prop
            [false, true].product([false, true]).each do |class_sets, string_escapes|
              check_names(names, enc, method, [name, *span, mode, class_sets, string_escapes])
            end
          else
            [false, true].each { check_names(names, enc, method, [name, *span, mode, it]) }
          end
        end
      end
    end
  end

  private

  def encoded_name(enc, written)
    return written unless written.is_a?(Array) || written.ascii_only?

    results = (written.is_a?(Array) ? written : written.bytes).map { enc.scheme.encode(it) }
    results.map(&:bytes).join.b if results.all? { it.status == :ok }
  end

  def check_names(names, enc, method, query)
    ruby =
      begin
        names.public_send(method, *query)
      rescue Naraku::Compiler::PatternError => e
        e
      end
    message = [enc.name, method, *query].inspect
    if ruby.is_a?(Naraku::Compiler::PatternError)
      error = assert_raises(Naraku::Compiler::PatternError, message) { C.public_send(:"names_#{method}", enc.c_encoding, query) }
      assert_equal [ruby.code, ruby.offset, ruby.length], [error.code, error.offset, error.length], message
    else
      assert_equal ruby, C.public_send(:"names_#{method}", enc.c_encoding, query), message
    end
  end

  def check_char_sets(calls)
    refute_empty calls
    calls.uniq { |enc, name, args, _, nodes| [enc.name, name, args, nodes] }.each do |enc, name, args, ruby, nodes|
      result = PARSED.fetch(nodes)
      message = [enc.name, name, args, nodes].inspect[0, 2000]
      if ruby.is_a?(Naraku::Compiler::PatternError)
        error = assert_raises(Naraku::Compiler::PatternError, message) { C.public_send(:"char_sets_#{name}", enc.c_encoding, NARAKU_ENCODING_CACHE, result, args) }
        assert_equal [ruby.code, ruby.offset, ruby.length], [error.code, error.offset, error.length], message
      elsif ruby.nil?
        assert_nil C.public_send(:"char_sets_#{name}", enc.c_encoding, NARAKU_ENCODING_CACHE, result, args), message
      else
        assert_equal ruby, C.public_send(:"char_sets_#{name}", enc.c_encoding, NARAKU_ENCODING_CACHE, result, args), message
      end
    end
  end

  # The warnings in Ruby, or its error; nil for a pattern that is not parsed.
  def check_check(bytes, enc, options)
    result = Naraku.parse(bytes, enc, **options)
  rescue Naraku::ParseError
    nil
  else
    nodes = C.parse_result_flat_nodes(result.c_result)
    exprs = C.parse_result_flat_class_exprs(result.c_result)
    message = [bytes, enc.name, options].inspect
    begin
      ruby = Pipeline.check(nodes, exprs, enc.c_encoding, NARAKU_ENCODING_CACHE, true)
    rescue Naraku::Compiler::PatternError => e
      error = assert_raises(Naraku::Compiler::PatternError, message) { C.pipeline_check(enc.c_encoding, NARAKU_ENCODING_CACHE, result.c_result, true) }
      assert_equal [e.code, e.offset, e.length], [error.code, error.offset, error.length], message
      return e
    end
    assert_equal ruby, C.pipeline_check(enc.c_encoding, NARAKU_ENCODING_CACHE, result.c_result, true), message
    assert_equal [], C.pipeline_check(enc.c_encoding, NARAKU_ENCODING_CACHE, result.c_result, false), message
    ruby
  end

  def check_class_set_readers(calls)
    refute_empty calls
    calls.uniq { |nodes, i, enc, _| [enc.name, nodes, i] }.each do |nodes, i, enc, ruby|
      result = PARSED.fetch(nodes)
      message = [enc.name, i, nodes].inspect[0, 2000]
      if ruby.is_a?(Naraku::Compiler::PatternError)
        error = assert_raises(Naraku::Compiler::PatternError, message) { C.class_set_reader_init(enc.c_encoding, NARAKU_ENCODING_CACHE, result, i) }
        assert_equal [ruby.code, ruby.offset, ruby.length], [error.code, error.offset, error.length], message
      else
        assert_equal ruby, C.class_set_reader_init(enc.c_encoding, NARAKU_ENCODING_CACHE, result, i), message
      end
    end
  end

  def read_class_sets(nodes, enc)
    exprs = C.parse_result_flat_class_exprs(PARSED.fetch(nodes))
    names = Naraku::Compiler::Names.new(enc.c_encoding)
    folds = Naraku::Compiler::CaseFolds.new(enc.c_encoding, NARAKU_ENCODING_CACHE)
    char_sets = CharSets.new(nodes, exprs, enc.c_encoding, NARAKU_ENCODING_CACHE, names, folds)
    nodes.each_with_index do |node, i|
      next unless [Naraku::C::NODE_TYPE_CHAR_CLASS, Naraku::C::NODE_TYPE_CHAR_PROP].include?(node[:type])

      begin
        ClassSet::Reader.new(nodes, exprs, i, names, char_sets, folds)
      rescue Naraku::Compiler::PatternError
        nil
      end
    end
  end

  def record_class_set_readers
    Thread.current[:naraku_readers] = []
    yield
    Thread.current[:naraku_readers]
  ensure
    Thread.current[:naraku_readers] = nil
  end

  def record_char_sets
    Thread.current[:naraku_char_sets] = []
    yield
    Thread.current[:naraku_char_sets]
  ensure
    Thread.current[:naraku_char_sets] = nil
  end

  def random_class(random, depth) = "[#{'^' if random.rand(3).zero?}#{random_class_body(random, depth)}]"

  def random_class_body(random, depth) = Array.new(random.rand(1..3)) { random_class_item(random, depth) }.join

  def random_class_item(random, depth)
    code = -> { CLASS_CODES.sample(random:) }
    name = -> { "\\N{#{CLASS_NAMES.sample(random:)}}" }
    case random.rand(depth.positive? ? 12 : 9)
    when 0, 1 then code.call
    when 2 then "#{random.rand(4).zero? ? name.call : code.call}-#{code.call}"
    when 3 then %w[\w \W \d \D \s \S \h \H].sample(random:)
    when 4 then "[:#{'^' if random.rand(2).zero?}#{POSIX_BRACKETES.sample(random:)}:]"
    when 5 then "\\#{%w[p P].sample(random:)}{#{'^' if random.rand(4).zero?}#{CLASS_PROPS.sample(random:)}}"
    when 6 then name.call
    when 7
      strings = Array.new(random.rand(1..3)) { Array.new(random.rand(4)) { random.rand(5).zero? ? name.call : code.call }.join }
      "\\q{#{strings.join('|')}}"
    when 8 then "\\u{#{Array.new(random.rand(1..3)) { format('%X', [0x61, 0x62, 0xDF, 0x73, 0x3C3].sample(random:)) }.join(' ')}}"
    when 9 then random_class(random, depth - 1)
    when 10 then "#{random_class_body(random, depth - 1)}&&#{random_class_body(random, depth - 1)}"
    else "#{random_class_body(random, depth - 1)}#{%w[-- ~~].sample(random:)}#{random_class_body(random, depth - 1)}"
    end
  end

  def random_tree_item(random, depth)
    inner = -> { Array.new(random.rand(1..3)) { random_tree_item(random, depth - 1) }.join }
    case random.rand(depth.positive? ? 16 : 8)
    when 0 then %w[a bc é ß xyz].sample(random:)
    when 1 then random_class(random, 2)
    when 2 then %w[\w \W \d \D \s \S \h \H . \R \X \K].sample(random:)
    when 3 then "\\#{%w[p P].sample(random:)}{#{'^' if random.rand(4).zero?}#{CLASS_PROPS.sample(random:)}}"
    when 4 then "\\N{#{CLASS_NAMES.sample(random:)}}"
    when 5 then %w[^ $ \A \z \Z \G \b \B \y \Y].sample(random:)
    when 6 then ['\1', '\k<n>', '\k<n+1>', '\k<1-1>', '\2', '\g<1>', '\g<n>', '\g<0>'].sample(random:)
    when 7 then '(?a:\b\w)'
    when 8 then "(#{inner.call})"
    when 9 then "(?<n>#{inner.call})"
    when 10 then "(?#{%w[= ! <= <! > ~ i: m: -i: : a:].sample(random:)}#{inner.call})"
    when 11 then "(?:#{inner.call})#{['*', '+', '?', '{2}', '{1,3}', '{2,}', '*?', '++', '{,4}'].sample(random:)}"
    when 12 then "(?(#{%w[1 <n> <n+0> 2].sample(random:)})#{inner.call}#{"|#{inner.call}" if random.rand(2).zero?})"
    when 13 then "#{inner.call}|#{inner.call}"
    else inner.call
    end
  end

  # The build in Ruby of the flat nodes of the pattern, and the one in C of its parse result.
  def check_build(pattern, optimize)
    bytes, enc, options = pattern
    message = [bytes, enc.name, options, optimize].inspect
    result = Naraku.parse(bytes, enc, **options)
    nodes = C.parse_result_flat_nodes(result.c_result)
    exprs = C.parse_result_flat_class_exprs(result.c_result)
    begin
      ir = Pipeline.build(nodes, exprs, enc.c_encoding, NARAKU_ENCODING_CACHE, result.num_capture_groups, optimize, bytes.bytesize)
    rescue Naraku::Compiler::PatternError => e
      error = assert_raises(Naraku::Compiler::PatternError, message) do
        C.pipeline_build(result.c_result, enc.c_encoding, NARAKU_ENCODING_CACHE, optimize)
      end
      assert_equal [e.code, e.offset, e.length], [error.code, error.offset, error.length], message
      return :error
    end
    c_ir = C.pipeline_build(result.c_result, enc.c_encoding, NARAKU_ENCODING_CACHE, optimize)
    assert_equal [ir_state(ir), ir.shortest_match_contents], c_ir, message
    :ir
  end

  def check_lowering(pattern, result, optimize, fast_compile)
    bytes, enc, options = pattern
    message = [bytes, enc.name, options, optimize, fast_compile].inspect
    modes = { optimize:, fast_compile: }
    begin
      args = Naraku::Compiler.new(bytes, result, enc, NARAKU_ENCODING_CACHE, implementation: :ruby, **modes).compile.args
    rescue Naraku::Error => e
      assert_raises(e.class, message) do
        Naraku::Compiler.new(bytes, result, enc, NARAKU_ENCODING_CACHE, **modes).compile
      end
      return :error
    end
    assert_equal args, Naraku::Compiler.new(bytes, result, enc, NARAKU_ENCODING_CACHE, **modes).compile.args, message
    :program
  end

  def check_settings(pattern, result, optimize, fast_compile)
    bytes, enc, options = pattern
    message = [bytes, enc.name, options, optimize, fast_compile].inspect
    error, c_error = %i[ruby c].map do |implementation|
      Naraku::Compiler.compile(bytes, result, enc, NARAKU_ENCODING_CACHE, implementation:, optimize:, fast_compile:)
      nil
    rescue Naraku::ParseError => e
      [e.code, e.offset, e.length]
    end
    if error.nil?
      assert_nil c_error, message
      return :settings_met
    end
    assert_equal error, c_error, message
    :settings_error
  end

  def random_class_options(random)
    kind, locale = CASE_FOLD_KINDS.product(CASE_FOLD_LOCALES).sample(random:)
    { ignore_case: random.rand(2).zero?, case_fold: Naraku::CaseFold.new(kind:, locale:),
      class_sets: random.rand(3).zero?, string_escapes: random.rand(3) != 0, character_names: random.rand(4) != 0,
      unicode_consistent: random.rand(2).zero?, char_type_is_ascii_only: random.rand(2).zero?,
      posix_bracket_is_ascii_only: random.rand(2).zero? }
  end

  def folding_queries(enc)
    folded = enc.fold_classes.map(&:folded)
    [*folded.select { it.size > 1 }, *folded.select { it.size == 1 }.first(40), [0x30], [0x61] * 4]
  end

  def check_binary(a, b)
    message = [a, b].inspect
    assert_equal CodeRanges.union(a, b), C.code_ranges_union(a, b), message
    assert_equal CodeRanges.intersection(a, b), C.code_ranges_intersection(a, b), message
    assert_equal CodeRanges.difference(a, b), C.code_ranges_difference(a, b), message
  end

  def random_code(random)
    case random.rand(4)
    when 0 then random.rand(0x40)
    when 1 then MAX_CODE - random.rand(0x40)
    when 2 then random.rand(0x200)
    else random.rand(MAX_CODE + 1)
    end
  end

  def random_ranges(random)
    Array.new(random.rand(6)) do
      first = random_code(random)
      first..[first + random.rand(0x30), MAX_CODE].min
    end
  end

  def random_keys(random)
    Array.new(random.rand(5)) do
      codes = Array.new(random.rand(0..3)) { random.rand(0x60) }
      Naraku::Compiler::ClassSet::Key.new(codes, Array.new(random.rand(3)) { random.rand(0x60) }.uniq.sort)
    end
  end

  # In the form of `CaseFolds#fold_classes` and `CaseFolds#fold_members`.
  def random_fold_tables(random)
    codes = (0...0x60).to_a.shuffle(random:)
    classes = []
    members = []
    random.rand(4).times do
      offset = classes.size
      group = codes.shift(random.rand(1..3))
      if random.rand(3).zero?
        classes.push(2, random.rand(0x60), random.rand(0x60), group.size, *group)
      else
        classes.push(1, group[0], group.size - 1, *group.drop(1))
      end
      group.each { members << [it, offset] }
    end
    [classes, members.sort.flatten]
  end

  def random_node(random, nodes, key_count, depth)
    index = nodes.size
    leaf = depth >= 3 || random.rand(3).zero?
    kind =
      if leaf then key_count.positive? && random.rand(3).zero? ? :strings : :ranges
      else random.rand(5).zero? ? :complement : KINDS.sample(random:)
      end
    ranges = kind == :ranges ? CodeRanges.normalize(Array.new(random.rand(3)) { random_small_range(random) }) : []
    keys = kind == :strings ? Array.new(random.rand(1..2)) { random.rand(key_count) }.uniq : []
    nodes << ClassSet::Node.new(kind, index + 1, ranges, keys, random.rand(100), random.rand(1..9))
    (kind == :complement ? 1 : random.rand(2..3)).times { random_node(random, nodes, key_count, depth + 1) } unless leaf
    nodes[index].subtree_end = nodes.size
  end

  def random_small_range(random)
    first = random.rand(0x60)
    first..(first + random.rand(4))
  end

  def check_class_set(nodes, keys, fold_classes, fold_members, ignore_case, ruby: nil)
    ruby ||= begin
      ClassSet.new(nodes, keys, fold_classes, fold_members, ignore_case)
    rescue Naraku::Compiler::PatternError => e
      e
    end
    message = [nodes, keys, fold_classes, fold_members, ignore_case].inspect
    case ruby
    when Naraku::Compiler::PatternError
      error = assert_raises(Naraku::Compiler::PatternError, message) do
        C.class_set_init(nodes, keys, fold_classes, fold_members, ignore_case)
      end
      assert_equal [ruby.code, ruby.offset, ruby.length], [error.code, error.offset, error.length], message
    else
      assert_equal [ruby.singles, ruby.sequences], C.class_set_init(nodes, keys, fold_classes, fold_members, ignore_case), message
    end
  end

  def record_class_sets
    Thread.current[:naraku_class_sets] = []
    yield
    Thread.current[:naraku_class_sets]
  ensure
    Thread.current[:naraku_class_sets] = nil
  end

  def record_ir_calls
    Thread.current[:naraku_irs] = []
    yield
    Thread.current[:naraku_irs].map { it.recorded_calls || [] }
  ensure
    Thread.current[:naraku_irs] = nil
  end

  def record_alphabets(&)
    calls = []
    trace = TracePoint.new(:call) do |tp|
      ir = tp.binding.local_variable_get(:ir)
      states = tp.binding.local_variable_get(:states)
      enc = tp.binding.local_variable_get(:enc)
      calls << [*Marshal.load(Marshal.dump([ir.char_sets.sets, ir.strs, states, ir.char_sets.builtin_sets])), enc]
    end
    trace.enable(target: Alphabet.method(:of), &)
    calls
  end

  def replay_ir_call(ir, name, args)
    receiver = TABLE_METHODS.include?(name) ? ir.char_sets : ir
    receiver.public_send(name, *args)
  end

  def replay_ir(calls)
    ir = IR.new(0)
    results = calls.map do |name, *args|
      value = replay_ir_call(ir, name, args)
      IR_VOID_METHODS.include?(name) ? nil : value
    end
    [results, ir_state(ir)]
  end

  def ir_state(ir)
    blocks = ir.blocks.each_with_index.map do |block, i|
      [block.ops, block.term, block.region, ir.successors(block.term), ir.through(i)]
    end
    regions = ir.regions.map { [it.kind, it.parent, it.entry] }
    [blocks, regions, ir.strs, ir.fold_strs, ir.folds, ir.char_sets.sets, ir.char_sets.builtin_sets, ir.group_lists, ir.repeats, ir.repeat_sets_groups,
     ir.looks, ir.num_atomics, ir.num_looks, ir.num_shortest_matches, ir.num_captures, ir.current_region]
  end

  def alphabet_codes(count) = Array.new(count) { nfa_state(Runtime::NFA_CODE, 0x100 + it) }

  def alphabet_nested_sets(count) = Array.new(count) { [(0x100 + it)..(0x100 + (2 * count) - it)] }

  def alphabet_set_states(count) = Array.new(count) { nfa_state(Runtime::NFA_SET, it) }

  def nfa_state(op, arg) = { op:, arg:, next: 0 }

  def alphabet_builtins(count) = Array.new(count) { [it, it] }

  # The classes kept in the cache of one implementation are those that the
  # other makes, and those without the cache.
  def check_alphabet(sets, strs, states, builtin_sets = [], enc = Naraku::Encoding::UTF_8.c_encoding)
    alphabet = lambda do |builtins, cache|
      ir = IR.new(0)
      ir.char_sets.sets.concat(sets)
      ir.strs.concat(strs)
      ir.char_sets.builtin_sets.concat(builtins)
      Alphabet.of(ir, states, enc, cache)
    end
    ruby_cache = Naraku::C.encoding_cache_new
    c_cache = Naraku::C.encoding_cache_new
    expected = alphabet.call([], ruby_cache)
    message = [sets, strs, states, builtin_sets].inspect[0, 2000]
    [alphabet.call(builtin_sets, ruby_cache), C.alphabet_of(sets, strs, states, builtin_sets, enc, c_cache),
     C.alphabet_of(sets, strs, states, builtin_sets, enc, ruby_cache), alphabet.call(builtin_sets, c_cache)].each do |actual|
      expected.nil? ? assert_nil(actual, message) : assert_equal(expected, actual, message)
    end
    expected
  end

  def check_first_bytes(calls, enc)
    ir = IR.new(0)
    calls.each { |name, *args| replay_ir_call(ir, name, args) }
    blocks = ir.blocks.size
    [false, FirstBytes.units?(enc.c_encoding)].uniq.each do |units|
      first_bytes = FirstBytes.new(ir, enc.c_encoding, NARAKU_ENCODING_CACHE, units)
      expected = [Array.new(blocks) { first_bytes[it] }, Array.new(blocks) { first_bytes.after_ops(it) },
                  Array.new(ir.strs.size) { first_bytes.peek_bits(it) }, Array.new(blocks) { FirstBytes.backward?(ir, it) }]
      assert_equal expected, C.first_bytes_init(calls, enc.c_encoding, NARAKU_ENCODING_CACHE, units),
                   [enc.name, units, calls].inspect[0, 2000]
    end
  end

  def record_first_bytes
    Thread.current[:naraku_irs] = []
    Thread.current[:naraku_first_bytes] = []
    yield
    Thread.current[:naraku_first_bytes]
  ensure
    Thread.current[:naraku_irs] = nil
    Thread.current[:naraku_first_bytes] = nil
  end

  def check_lengths(calls, enc)
    ir = IR.new(0)
    calls.each { |name, *args| replay_ir_call(ir, name, args) }
    lengths = Lengths.new(ir, enc.c_encoding)
    blocks = ir.blocks.size
    op_lengths = ir.blocks.map { |block| block.ops.map { lengths.op_length(it) } }
    fold_options = ir.blocks.map do |block|
      block.ops.map do |op|
        next unless op.is_a?(IR::StrFold) || op.is_a?(IR::StrFoldBack)

        Array.new(ir.fold_strs[op.fold_str].size) { lengths.fold_options(op.fold_str, op.fold, it) }
      end
    end
    expected = [lengths.min, lengths.max, lengths.end_anchor, lengths.required_blocks, Array.new(blocks) { lengths.depth(it) },
                Array.new(blocks) { lengths.distance(it) }, op_lengths, fold_options]
    actual = C.lengths_init(calls, enc.c_encoding)
    assert_equal expected, actual, [enc.name, calls].inspect[0, 2000]
    actual
  end

  def record_lengths
    Thread.current[:naraku_irs] = []
    Thread.current[:naraku_lengths] = []
    yield
    Thread.current[:naraku_lengths]
  ensure
    Thread.current[:naraku_irs] = nil
    Thread.current[:naraku_lengths] = nil
  end

  def check_automaton(calls, contents, enc, max_states)
    ir = IR.new(0)
    calls.each { |name, *args| replay_ir_call(ir, name, args) }
    ir.shortest_match_contents.concat(contents.map(&:dup))
    automaton = Automaton.new(ir, enc.c_encoding, NARAKU_ENCODING_CACHE, max_states)
    nfa = automaton.to_a
    too_large = automaton.too_large?
    absences = ir.num_shortest_matches.positive? ? automaton.absences : nil
    expected = [nfa, too_large, absences, ir_state(ir)]
    actual = C.automaton_init(calls, contents, enc.c_encoding, NARAKU_ENCODING_CACHE, max_states)
    assert_equal expected, actual, [enc.name, max_states, contents, calls].inspect[0, 2000]
    actual
  end

  def check_automata(calls)
    calls.uniq.flat_map do |ir_calls, contents, enc, max_states|
      [max_states, *AUTOMATON_LIMITS].map { check_automaton(ir_calls, contents, enc, it) }
    end
  end

  def absence_dfa?(absences) = absences[0].any? { it[:flags].anybits?(Runtime::ABSENCE_DFA) }

  def check_memo_locations(calls)
    ir = IR.new(0)
    calls.each { |name, *args| replay_ir_call(ir, name, args) }
    memo = MemoLocations.new(ir)
    locations = memo.locations
    expected = [memo.places.keys,
                locations.map do |block, (deps, look, captures)|
                  [block, deps, look, captures, MemoLocations.keys(deps, look, ir.repeats)]
                end,
                memo.backward?(locations)]
    assert_equal expected, C.memo_locations_init(calls), calls.inspect[0, 2000]
    expected
  end

  def record_memo_locations
    Thread.current[:naraku_irs] = []
    Thread.current[:naraku_memo_locations] = []
    yield
    Thread.current[:naraku_memo_locations]
  ensure
    Thread.current[:naraku_irs] = nil
    Thread.current[:naraku_memo_locations] = nil
  end

  def check_prefilter(calls, enc)
    ir = IR.new(0)
    calls.each { |name, *args| replay_ir_call(ir, name, args) }
    first_units = FirstBytes.units?(enc.c_encoding) ? FirstBytes.new(ir, enc.c_encoding, NARAKU_ENCODING_CACHE, true) : nil
    fields = Prefilter.of(ir, enc.c_encoding, FirstBytes.new(ir, enc.c_encoding, NARAKU_ENCODING_CACHE, false), first_units)
    assert_equal [fields, ir.strs], C.prefilter_of(calls, enc.c_encoding, NARAKU_ENCODING_CACHE), [enc.name, calls].inspect[0, 2000]
    fields
  end

  def record_prefilters
    Thread.current[:naraku_irs] = []
    Thread.current[:naraku_prefilters] = []
    yield
    Thread.current[:naraku_prefilters]
  ensure
    Thread.current[:naraku_irs] = nil
    Thread.current[:naraku_prefilters] = nil
  end

  def random_prefilter_part(random, depth)
    Array.new(random.rand(1..4)) do
      inner = -> { random_prefilter_part(random, depth - 1) }
      case depth.zero? ? 0 : random.rand(12)
      when 0, 1, 2 then PREFILTER_ITEMS.sample(random:)
      when 3 then 'xyz' * random.rand(6..40)
      when 4 then "(?:#{Array.new(random.rand(2..70)) { |k| format('w%02d', (k * 7) % 100) }.join('|')})"
      when 5 then "(?#{%w[= ! <= <!].sample(random:)}#{inner.call})"
      when 6 then "#{['', '^'].sample(random:)}#{['.*', '(?m:.*)', '.*?'].sample(random:)}#{inner.call}"
      when 7 then "#{%w[\s \w [a-z] [ab]].sample(random:)}*#{%w[foo q Zk].sample(random:)}"
      when 8 then "(?:#{inner.call}|#{inner.call})"
      when 9 then "(?:#{inner.call})#{%w[* + ? {2} {1,3} {3,}].sample(random:)}"
      when 10 then "(#{inner.call})"
      else ['[\q{ab|abc|x}]', '[\q{qqq|zzz}]', '\u{61 62 63}'].sample(random:)
      end
    end.join
  end

  # With its program for the encoding of the source.
  def ruby_regexp(pattern, enc, **)
    Naraku::Regexp.new(pattern, enc, encoding_cache: NARAKU_ENCODING_CACHE, implementation: :ruby, **).tap(&:program)
  end

  # The compiler alone, which goes on to the errors that `Naraku::Regexp.new`
  # raises before it.
  def ruby_compile(pattern, enc, **)
    Naraku::Compiler.compile(pattern, Naraku.parse(pattern, enc, **), enc, NARAKU_ENCODING_CACHE, implementation: :ruby)
  end

  def compile_in(source, enc)
    ruby_regexp(source.encode(enc.name).b, enc)
  rescue EncodingError, Naraku::ParseError, Naraku::Compiler::PatternError, NotImplementedError
    nil
  end

  def random_memo_pattern(random)
    before = random.rand(2).zero? ? random.rand(64..80) : 0
    ('()' * before) + random_memo_part(random, 4, before + 3)
  end

  def random_memo_part(random, depth, groups)
    if depth.zero? || random.rand(4).zero?
      return random.rand(6).zero? ? "\\#{random.rand(1..groups)}" : MEMO_ATOMS.sample(random:)
    end

    part = -> { random_memo_part(random, depth - 1, groups) }
    case random.rand(12)
    when 0, 1 then "#{part.call}|#{part.call}"
    when 2 then "(#{part.call})"
    when 3 then "(?#{%w[= ! <= <!].sample(random:)}#{part.call})"
    when 4 then "(?>#{part.call})"
    when 5 then "(?~#{part.call})"
    when 6 then "(?(#{random.rand(1..groups)})#{part.call}|#{part.call})"
    when 7 then "(?<r#{depth}>#{part.call}\\g<r#{depth}>?)"
    when 8, 9 then "(?:#{part.call})#{MEMO_QUANTIFIERS.sample(random:)}"
    when 10 then "(#{part.call})#{MEMO_QUANTIFIERS.sample(random:)}"
    else "#{part.call}#{part.call}"
    end
  end

  # Those of the iterations left are on a repetition with an upper bound.
  def random_memo_dep(random, repeats)
    k = random.rand(repeats.size)
    case (kind = random.rand(Runtime::MEMO_DEP_COUNT..Runtime::MEMO_DEP_NEAREST_END))
    when Runtime::MEMO_DEP_COUNT then [kind, k, random.rand(2).zero? ? random.rand(1..9) : random.rand(1..0xFFFF_FFFF)]
    when Runtime::MEMO_DEP_GROUP_EMPTY, Runtime::MEMO_DEP_GROUP_SET then [kind, random.rand(0..200), 2]
    when Runtime::MEMO_DEP_REMAINING
      return [Runtime::MEMO_DEP_EMPTY, k, 1] if repeats[k][1].nil?

      [kind, k, random.rand(2).zero? ? 1 : repeats[k][0] + 1]
    when Runtime::MEMO_DEP_EMPTY, Runtime::MEMO_DEP_EMPTY_SKIP then [kind, k, 1]
    else [kind, random.rand(0..200), 0]
    end
  end

  def exact_memo_keys(deps, look, repeats)
    empty = deps.count { it[0] == Runtime::MEMO_DEP_EMPTY }
    words = (deps.count { it[0] == Runtime::MEMO_DEP_ATOMIC } + (look ? 2 : 1)).bit_length
    if (remaining = deps.find { it[0] == Runtime::MEMO_DEP_REMAINING })
      min, max, = repeats[remaining[1]]
      words = remaining[2] - 1 + (max - min).bit_length
    end
    radix_kinds = [Runtime::MEMO_DEP_COUNT, Runtime::MEMO_DEP_GROUP_EMPTY, Runtime::MEMO_DEP_GROUP_SET]
    deps.select { radix_kinds.include?(it[0]) }.reduce((empty + 1) * words) { |n, (_, _, radix)| n * radix }
  end

  def record_automata
    Thread.current[:naraku_irs] = []
    Thread.current[:naraku_automata] = []
    yield
    Thread.current[:naraku_automata]
  ensure
    Thread.current[:naraku_irs] = nil
    Thread.current[:naraku_automata] = nil
  end

  def check_tree_rewrites(nodes, enc)
    result = PARSED.fetch(nodes)
    exprs = C.parse_result_flat_class_exprs(result)
    groups = FlatNodes.groups_of(nodes)
    nullable = Nullable.new(nodes, groups)
    char_sets = CharSets.new(nodes, exprs, enc.c_encoding, NARAKU_ENCODING_CACHE, Names.new(enc.c_encoding),
                             CaseFolds.new(enc.c_encoding, NARAKU_ENCODING_CACHE))
    rewrites = TreeRewrites.new(nodes, groups, enc.c_encoding, char_sets, nullable, Array.new(nodes.size, false))
    ruby = Array.new(nodes.size) do |i|
      type = nodes[i][:type]
      [rewrites.one_char_set(i), type == Naraku::C::NODE_TYPE_ASSERTION ? rewrites.byte_peek(i) : nil,
       type == Naraku::C::NODE_TYPE_QUANTIFIER ? rewrites.reduce_nested(i) : nil, FlatNodes.sets_groups?(nodes, i),
       FlatNodes.keep_reachable?(nodes, groups, i)]
    end
    assert_equal ruby, C.tree_rewrites_init(enc.c_encoding, NARAKU_ENCODING_CACHE, result), "#{enc.name}: #{nodes.inspect[0, 2000]}"
    ruby
  rescue Naraku::Compiler::PatternError => e
    error = assert_raises(Naraku::Compiler::PatternError) { C.tree_rewrites_init(enc.c_encoding, NARAKU_ENCODING_CACHE, result) }
    assert_equal [e.code, e.offset, e.length], [error.code, error.offset, error.length]
    []
  end

  def random_rewrites(random, depth)
    atoms = ['a', '.', '(?m:.)', '\w', '\d', '[a-c]', '[^a]', '[\x{1}-\x{7F}]', '\p{Alpha}', '\x{3042}', '\x{80}',
             '\x{0}', '(?i:a)', '(*string_escapes)[\q{ab}c]', '(*class_sets)[a]', 'ab', '\K', '$', '(?:)']
    return atoms.sample(random:) if depth.zero? || random.rand(4).zero?

    part = -> { random_rewrites(random, depth - 1) }
    quantifier = -> { ['+', '*', '?', '{0,1}', '{1,}', '{2}', '+?', '*?', '??', '++'].sample(random:) }
    case random.rand(7)
    when 0 then "#{part.call}|#{part.call}"
    when 1 then "(?:#{part.call})"
    when 2 then "(#{part.call})"
    when 3 then "(?#{%w[= ! <= <!].sample(random:)}#{part.call})"
    when 4 then "(?:(?:#{part.call})#{quantifier.call})#{quantifier.call}"
    when 5 then "(?<g>#{part.call})\\g<g>?"
    else "#{part.call}#{quantifier.call}"
    end
  end

  def record_tree_rewrites
    Thread.current[:naraku_tree_rewrites] = []
    yield
    Thread.current[:naraku_tree_rewrites]
  ensure
    Thread.current[:naraku_tree_rewrites] = nil
  end

  def check_inlined_calls(nodes)
    assert_equal InlinedCalls.new(nodes, FlatNodes.groups_of(nodes)).find, C.inlined_calls_find(PARSED.fetch(nodes)), nodes.inspect[0, 2000]
  end

  def random_calls(random, depth)
    leaves = %w[x \g<a> \g<b> \g<c> \g<0> \k<a+0> (?(<b+0>)x|y)]
    return leaves.sample(random:) if depth.zero? || random.rand(4).zero?

    part = -> { random_calls(random, depth - 1) }
    name = %w[a b c d].sample(random:)
    case random.rand(8)
    when 0 then "(?<#{name}>#{part.call})"
    when 1 then "#{part.call}#{part.call}"
    when 2 then "(?:#{part.call}|#{part.call})"
    when 3 then "(?:#{part.call})#{%w[* + ? {2} {0}].sample(random:)}"
    when 4 then "(?#{%w[= ! <= <!].sample(random:)}#{part.call})"
    when 5 then "\\g<#{name}>"
    when 6 then "(?~#{part.call})"
    else "(?<#{name}>#{part.call}\\g<#{%w[a b c d].sample(random:)}>)"
    end
  end

  def compile_source(source)
    ruby_compile(source.b, Naraku::Encoding::UTF_8)
  rescue Naraku::ParseError, NotImplementedError
    nil
  end

  def record_trees
    Thread.current[:naraku_trees] = []
    yield
    Thread.current[:naraku_trees]
  ensure
    Thread.current[:naraku_trees] = nil
  end

  def compile_inputs
    lowering_patterns.each do |bytes, enc|
      ruby_regexp(bytes, enc)
    rescue Naraku::Error, NotImplementedError
      nil
    end
  end
end
