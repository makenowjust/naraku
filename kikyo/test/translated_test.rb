# frozen_string_literal: true

require_relative '../../test/ruby/test_helper'
require_relative '../../test/ruby/spec_cases'
require_relative '../../test/ruby/pattern_generator'
require_relative '../../rakelib/translated_files'
require_relative '../lib/kikyo/ruby_checks'

# Compares the parts of the compiler translated to C (the functions of
# `Naraku::Internal` of ext/naraku/compiler.c, on the C of
# include/naraku/internal/compiler.h) with their Ruby: the operations of
# the code ranges on random sets, the class sets of random expressions and of
# the patterns of the test cases of the specification, the tables of the case
# folding of the encodings, the names of `\p{...}` and `\N{...}` in them, the
# sets of characters of the nodes of the patterns and of random classes (by
# the calls that the compiler makes), the parts of their class sets, the trees
# of the compiler made from the trees of the parser of C, the nodes of the
# trees of the patterns that may match the empty string, the
# calls in them to expand and the first of a recursion at the same position,
# their rewrites, the IRs of the patterns (by the calls of their methods that
# the compiler makes), the alphabets of their automata, the first bytes of
# their blocks, the lengths of their paths, their automata, their memo
# locations, and the programs lowered of them.
#
# The C checks its assertions (the extension of the tests is built with them),
# and the Ruby checks the same and more (kikyo/lib/kikyo/ruby_checks.rb) while
# the tests of this class run.
class TranslatedCompilerTest < Minitest::Test
  def self.run_suite(reporter, options = {})
    return super if filter_runnable_methods(options).empty?

    Kikyo::RubyChecks.with(CompilerTranslation::FILES) { super }
  end

  CodeRanges = Naraku::Compiler::CodeRanges
  ClassSet = Naraku::Compiler::ClassSet
  CaseFolds = Naraku::Compiler::CaseFolds
  Names = Naraku::Compiler::Names
  CharSets = Naraku::Compiler::CharSets
  Tree = Naraku::Compiler::Tree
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
  C = Naraku::Internal
  MAX_CODE = CodeRanges::MAX_CODE
  # The kinds of the operations of two sets or more.
  KINDS = %i[union intersection difference symmetric_difference].freeze
  # Each case folding with each charset.
  CASE_FOLD_KINDS = %i[full simple].freeze
  CASE_FOLD_LOCALES = %i[none turkic lithuanian ascii].freeze
  CHARSET_MODES = %i[compat consistent].freeze
  CASE_FOLD_KEYS = CASE_FOLD_KINDS.product(CASE_FOLD_LOCALES, CHARSET_MODES).map do |kind, locale, charset|
    [Naraku::CaseFold.new(kind:, locale:).to_ext, Tree.c_value(:CHARSET, charset)]
  end.freeze
  # The encodings by those of C that the compiler takes (`Naraku::Encoding#c_encoding`).
  ENCODINGS = Naraku::Encoding.constants.map { Naraku::Encoding.const_get(it) }.grep(Naraku::Encoding)
                              .to_h { [it.c_encoding, it] }.freeze
  # The names that `Names` looks up, by its methods: of properties, of
  # characters and of named character sequences, unknown, out of ASCII (by
  # their codes), invalid, too long, and empty.
  NAME_QUERIES = [
    *%w[Alpha alpha Punct XPosixPunct Newline Latin Hiragana Katakana Han Greek Cyrillic Arabic Emoji RGI_Emoji
        Basic_Emoji Unknown_Property].map { [:prop, it] },
    *%i[char_name range_end].product(['LATIN SMALL LETTER A', 'HIRAGANA LETTER A', 'GRINNING FACE',
                                      'KEYCAP DIGIT ONE', 'NOT A CHARACTER NAME']),
    *%i[prop char_name range_end].product([[0xE9], "\xFF".b, 'a' * 300, '']),
  ].freeze

  # The codes, the names of `\N{...}`, the properties and the POSIX
  # brackets of the random classes.
  CLASS_CODES = %w[a z A Z 0 9 _ - k K s S \x{DF} \x{1E9E} \x{17F} \x{212A} \x{3A3} \x{3C3} \x{3C2} \x{130} \x{131}
                   \x{E9} \x{C9} \x{FB00} \x{3042} \x{1F600} \x{0} \x{7F} \x{80} \x{FF} \x{100} \x{10FFFF}].freeze
  CLASS_NAMES = ['LATIN SMALL LETTER A', 'LATIN CAPITAL LETTER SHARP S', 'GREEK SMALL LETTER FINAL SIGMA',
                 'KEYCAP DIGIT ONE', 'HIRAGANA LETTER A', 'NOT A NAME', 'LATIN SMALL LETTER SHARP S'].freeze
  CLASS_PROPS = %w[Alpha Lu Ll Greek Latin Hiragana ASCII Word Digit Space XDigit Punct Any Assigned Emoji RGI_Emoji
                   Basic_Emoji Unknown_Property].freeze
  POSIX_CLASSES = %w[alnum alpha blank cntrl digit graph lower print punct space upper xdigit ascii word].freeze

  # The class sets that the compiler makes (`ClassSet.new`), with their
  # results or their errors, while `record` runs.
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

  # The calls of the methods of `CharSets` that the compiler makes (not those
  # in them), with their encodings and their results or their errors, while
  # `record_char_sets` runs (in the singleton classes of the instances made
  # then, as the checks of the Ruby define the methods of the class again).
  module CharSetsRecorder
    METHODS = %i[prop word named range of_node strings check_names check_complements ignore_case].freeze

    METHODS.each do |name|
      define_method(name) do |*args|
        calls = Thread.current[:naraku_char_sets]
        return super(*args) if calls.nil? || Thread.current[:naraku_in_char_sets]

        begin
          Thread.current[:naraku_in_char_sets] = true
          calls << [ENCODINGS.fetch(@enc), name, args, super(*args)]
          calls.last[3]
        rescue Naraku::Compiler::PatternError => e
          calls << [ENCODINGS.fetch(@enc), name, args, e]
          raise
        ensure
          Thread.current[:naraku_in_char_sets] = nil
        end
      end
    end
  end

  # The `CharSets` that the compiler makes while `record_char_sets` runs,
  # which record their calls.
  module CharSetsMaker
    def new(...)
      char_sets = super
      Thread.current[:naraku_char_sets] ? char_sets.extend(CharSetsRecorder) : char_sets
    end
  end
  CharSets.singleton_class.prepend(CharSetsMaker)

  # The parts of the class sets that the compiler reads (`ClassSet::Reader`),
  # with their trees, their nodes and their encodings (those of their
  # `Names`), while `record_class_set_readers` runs: the nodes and the keys as
  # Arrays, or the errors.
  module ReaderRecorder
    def new(tree, i, names, *rest)
      enc = ENCODINGS.fetch(names.instance_variable_get(:@enc))
      reader = super
      parts = [reader.nodes.map(&:to_a), reader.keys.map(&:to_a), reader.fold_classes, reader.ignore_case]
      Thread.current[:naraku_readers]&.<<([tree, i, enc, parts])
      reader
    rescue Naraku::Compiler::PatternError => e
      Thread.current[:naraku_readers]&.<<([tree, i, enc, e])
      raise
    end
  end
  ClassSet::Reader.singleton_class.prepend(ReaderRecorder)

  # The trees whose `Nullable` the compiler makes, while `record_trees` runs.
  module TreeRecorder
    def new(tree)
      Thread.current[:naraku_trees]&.<<(tree)
      super
    end
  end
  Nullable.singleton_class.prepend(TreeRecorder)

  # The trees and the encodings of the `TreeRewrites` that the compiler
  # makes, while `record_tree_rewrites` runs.
  module TreeRewritesRecorder
    def new(tree, enc, *rest)
      Thread.current[:naraku_tree_rewrites]&.<<([tree, ENCODINGS.fetch(enc)])
      super
    end
  end
  TreeRewrites.singleton_class.prepend(TreeRewritesRecorder)

  # The methods of an IR, and the writers of its attributes, that the
  # compiler calls: those of an IR made while `record_ir_calls` runs keep
  # their calls (`[name, *args]`, the arguments copied), in its singleton
  # class (the methods of the class are those that the checks of the Ruby
  # define again).
  module IRRecorder
    METHODS = %i[new_block add_op terminate new_region str fold_str fold set group_list new_repeat new_atomic new_look
                 new_shortest_match successors through num_atomics= num_looks= num_shortest_matches= num_captures=
                 current_region=].freeze

    attr_reader :recorded_calls

    METHODS.each do |name|
      define_method(name) do |*args|
        (@recorded_calls ||= []) << [name, *Marshal.load(Marshal.dump(args))]
        super(*args)
      end
    end
  end

  # The IRs that the compiler makes, while `record_ir_calls` runs.
  module IRMaker
    def new(...)
      ir = super
      irs = Thread.current[:naraku_irs]
      irs&.<<(ir.extend(IRRecorder))
      ir
    end
  end
  IR.singleton_class.prepend(IRMaker)

  # The IRs (by their calls, as `IRRecorder` keeps them) and the encodings
  # of the `FirstBytes` that the compiler makes, while `record_first_bytes`
  # runs.
  module FirstBytesRecorder
    def new(ir, enc, encoding_cache)
      Thread.current[:naraku_first_bytes]&.<<([Marshal.load(Marshal.dump(ir.recorded_calls || [])), ENCODINGS.fetch(enc)])
      super
    end
  end
  FirstBytes.singleton_class.prepend(FirstBytesRecorder)

  # The IRs (by their calls) and the encodings of the `Lengths` that the
  # compiler makes, while `record_lengths` runs.
  module LengthsRecorder
    def new(ir, enc)
      Thread.current[:naraku_lengths]&.<<([Marshal.load(Marshal.dump(ir.recorded_calls || [])), ENCODINGS.fetch(enc)])
      super
    end
  end
  Lengths.singleton_class.prepend(LengthsRecorder)

  # The IRs (by their calls, and the contents of their shortest matches,
  # which the builder writes), the encodings and the limits of the
  # `Automaton` that the compiler makes, while `record_automata` runs.
  module AutomatonRecorder
    def new(ir, enc, max_states)
      if (automata = Thread.current[:naraku_automata])
        automata << [*Marshal.load(Marshal.dump([ir.recorded_calls || [], ir.shortest_match_contents])), ENCODINGS.fetch(enc),
                     max_states]
      end
      super
    end
  end
  Automaton.singleton_class.prepend(AutomatonRecorder)

  # The IRs (by their calls) of the `MemoLocations` that the compiler makes,
  # while `record_memo_locations` runs.
  module MemoLocationsRecorder
    def new(ir)
      Thread.current[:naraku_memo_locations]&.<<(Marshal.load(Marshal.dump(ir.recorded_calls || [])))
      super
    end
  end
  MemoLocations.singleton_class.prepend(MemoLocationsRecorder)

  # The IRs (by their calls) and the encodings of the prefilters that the
  # compiler makes, while `record_prefilters` runs.
  module PrefilterRecorder
    def of(ir, enc, first_bytes)
      Thread.current[:naraku_prefilters]&.<<([Marshal.load(Marshal.dump(ir.recorded_calls || [])), ENCODINGS.fetch(enc)])
      super
    end
  end
  Prefilter.singleton_class.prepend(PrefilterRecorder)

  # The pieces of the random patterns of `test_prefilters`: bytes of each
  # rank, characters out of ASCII, sets, strings under `i`, and assertions.
  PREFILTER_ITEMS = ['e', 'zq', 'Q', '7', ',', '#', '\n', '\x01', 'é', 'あ', '[abc]', '[a-z]', '\d', '\s', '[^a]', '.', '(?m:.)',
                     '[ab]', '[éa]', '\p{Lu}', '(?i:ss)', '(?i:k)', '[\q{ab|cde}]', '^', '\A', '\G', '$', '\z', '\Z', '\b',
                     '\K', '\1'].freeze

  # The execution settings that the compiler reads, written at the head of
  # some of the patterns of `test_lowerings_of_the_trees`: an NFA larger than
  # the limit is an error with `(**no_backtrack)` too.
  SETTINGS_PREFIXES = ['(**no_backtrack)', '(**must_be_memoizable)', '(**max_nfa_size=1600)(**no_backtrack)'].freeze

  # The methods of an IR that return nothing (whose values in Ruby are those
  # of their last expressions).
  IR_VOID_METHODS = %i[add_op terminate num_atomics= num_looks= num_shortest_matches= num_captures=
                       current_region=].freeze

  # The Ruby runs with its checks in these tests: a complement without its
  # child reads after the end of the array of the results of the nodes.
  def test_the_ruby_is_checked
    nodes = [ClassSet::Node.new(:complement, 1, [], [], 0, 1)]
    assert_raises(Kikyo::RubyChecks::CheckError) { ClassSet.new(nodes, [], [], false) }
  end

  def test_complement_up_to_the_largest_code
    assert_equal [[6, 9]], C.code_ranges_complement([[0, 5], [10, MAX_CODE]])
    assert_equal [], C.code_ranges_complement([[0, MAX_CODE]])
    assert_equal [[0, MAX_CODE - 1]], C.code_ranges_complement([[MAX_CODE, MAX_CODE]])
    assert_equal [[0, MAX_CODE]], C.code_ranges_complement([])
    [[[0, 5], [10, MAX_CODE]], [[0, MAX_CODE]], [[MAX_CODE, MAX_CODE]], []].each do |set|
      assert_equal CodeRanges.complement(set), C.code_ranges_complement(set)
    end
  end

  def test_ranges_at_the_ends
    sets = [[[0, 0]], [[MAX_CODE, MAX_CODE]], [[0, MAX_CODE]], [[0, 0], [MAX_CODE, MAX_CODE]], []]
    sets.product(sets).each { |a, b| check_binary(a, b) }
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
      [*a.flatten, *a.flatten.map { it + 1 }, random_code(random)].each do |code|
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
      fold_classes = Array.new(random.rand(4)) { Array.new(random.rand(1..3)) { random.rand(0x60) }.uniq.sort }
      check_class_set(nodes, keys, fold_classes, random.rand(2).zero?)
    end
  end

  # The class sets of the patterns of the test cases of the specification.
  def test_class_sets_of_spec_cases
    calls = record_class_sets do
      SpecCases.all.flat_map(&:asserts).each { compile(it) }
    end
    refute_empty calls
    calls.each do |args, ruby|
      check_class_set(*args, ruby:)
    end
  end

  # The class sets of classes of many items: codes in no order, many
  # strings, both in the operations, under `i`, and complements, of strings
  # (an error) and not.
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

  # The sets of characters of the patterns of the test cases of the
  # specification, by the calls of `CharSets` that the compiler makes.
  def test_char_sets_of_spec_cases
    calls = record_char_sets { SpecCases.all.flat_map(&:asserts).each { compile(it) } }
    methods = calls.map { it[1] }.uniq
    assert_empty CharSetsRecorder::METHODS - methods - %i[named]
    check_char_sets(calls)
  end

  # The sets of characters of random classes under random options (and the
  # errors of their ranges, their names and their complements), in several
  # encodings.
  def test_char_sets_of_random_classes
    random = Random.new(20_261_206)
    encodings = [Naraku::Encoding::UTF_8, Naraku::Encoding::EUC_JP, Naraku::Encoding::ASCII_8BIT,
                 Naraku::Encoding::UTF_16LE, Naraku::Encoding::ISO_8859_1]
    calls = record_char_sets do
      Array.new(600) do |i|
        enc = encodings[i % encodings.size]
        source = random.rand(5).zero? ? "\\#{%w[p P].sample(random:)}{#{CLASS_PROPS.sample(random:)}}" : random_class(random, 3)
        ruby_regexp(source.encode(enc.name).b, enc, **random_class_options(random))
      rescue Naraku::ParseError, NotImplementedError
        nil
      end
    end
    assert(calls.any? { it[3].is_a?(Naraku::Compiler::PatternError) })
    assert(calls.any? { it[1] == :ignore_case && !it[3][1].empty? })
    check_char_sets(calls)
  end

  # The sets of characters of classes of many items: codes in no order,
  # ranges that overlap, and those in a nested class and in an
  # intersection.
  def test_char_sets_of_large_classes
    codes = Array.new(2000) { format('\\x{%X}', 0x100 + (2 * ((7 * it) % 2000))) }
    ranges = Array.new(1000) { format('\\x{%X}-\\x{%X}', 0x200 + (3 * it), 0x204 + (3 * it)) }
    sources = ["[#{codes.join}]", "[^#{ranges.join}]", "[#{codes.first(500).join}[#{ranges.first(500).join}]]",
               "[#{codes.join}&&[#{ranges.join}]]"]
    calls = record_char_sets { sources.each { compile_source(it) } }
    assert_equal(sources.size, calls.count { it[1] == :of_node })
    check_char_sets(calls)
  end

  # The parts of the class sets of the patterns of the test cases of the
  # specification.
  def test_class_set_readers_of_spec_cases
    calls = record_class_set_readers { SpecCases.all.flat_map(&:asserts).each { compile(it) } }
    check_class_set_readers(calls)
  end

  # The parts of random classes under `(*class_sets)` and random options (and
  # the errors of their ranges and their names), in several encodings: read
  # from the trees that the compiler makes, as it checks the names and the
  # ranges before it reads the sets.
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
    calls = record_class_set_readers { trees.flatten(1).each { |tree, enc| read_class_sets(tree, enc) } }
    assert(calls.any? { it[3].is_a?(Naraku::Compiler::PatternError) })
    assert(calls.any? { !it[3].is_a?(Naraku::Compiler::PatternError) && !it[3][1].empty? })
    check_class_set_readers(calls)
  end

  # The trees of the patterns of the test cases of the specification: the
  # nodes of their groups, and whether each node may match the empty string.
  def test_nullable_of_spec_cases
    trees = record_trees { SpecCases.all.flat_map(&:asserts).each { compile(it) } }
    refute_empty trees
    trees.each do |tree|
      nullable = Nullable.new(tree)
      ruby = [tree.groups, Array.new(tree.nodes.size) { nullable.nullable?(it) }]
      assert_equal ruby, C.nullable_nullable(tree), tree.nodes.inspect
    end
  end

  # The trees of the compiler made in C from the tree of the parser of C
  # (`ink_tree_of`), and in Ruby from the same tree as Ruby has it (`Tree.of`),
  # of the patterns of the test cases of the specification, of the generator
  # of the comparison with Kagura, and of random patterns of each node and
  # each expression of a class.
  def test_trees_of_the_parser
    trees = parser_patterns.count { |bytes, enc, options| tree_of_checked?(bytes, enc, options) }
    assert_operator trees, :>, 2000
  end

  # The IR of the Builder in C and in Ruby (or the errors of the pattern),
  # with the optimizations and without, of the trees of the patterns of
  # `parser_patterns`.
  def test_builds_of_the_trees
    builds = Hash.new(0)
    parser_patterns.each do |bytes, enc, options|
      result = Naraku.parse(bytes, enc, **options)
    rescue Naraku::ParseError
      next
    else
      tree, = Tree.of(result.tree)
      [true, false].each do |optimize|
        builds[check_build([bytes, enc, options], tree, result.num_capture_groups, optimize)] += 1
      end
    end
    assert_operator builds[:ir], :>, 3000, builds.inspect
    assert_operator builds[:error], :>, 200, builds.inspect
  end

  # The IR of the Builder in C and in Ruby of choices of many branches that
  # read a character each, which are one branch of their union: ranges in no
  # order, next to each other and overlapping, codes under `i`, and runs
  # between other branches.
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
      result = Naraku.parse(source.b, enc)
      tree, = Tree.of(result.tree)
      [true, false].each do |optimize|
        assert_equal :ir, check_build([source.b, enc, {}], tree, result.num_capture_groups, optimize)
      end
    end
  end

  # The arguments of `Naraku::Program.new` (but the encoding) that the
  # compiler in C (with the program of them, which checks them) and the
  # compiler in Ruby lower (`Naraku::Compiler#lower`), with the optimizations
  # and without, of the trees of the patterns of `parser_patterns` that the
  # builder takes; and the errors of the compiler in C and in Ruby
  # (`Naraku::Compiler.compile`) of some of them with the execution settings
  # that the compiler reads.
  def test_lowerings_of_the_trees
    lowerings = Hash.new(0)
    patterns = parser_patterns
    patterns.each do |bytes, enc, options|
      result = Naraku.parse(bytes, enc, **options)
    rescue Naraku::ParseError
      next
    else
      [true, false].each do |optimize|
        lowerings[check_lowering([bytes, enc, options], result, optimize)] += 1
      end
    end
    patterns.each_slice(25).map(&:first).product(SETTINGS_PREFIXES).each do |(source, enc, options), prefix|
      bytes = prefix.b + source
      result = Naraku.parse(bytes, enc, **options)
    rescue Naraku::ParseError
      next
    else
      [true, false].each { |optimize| lowerings[check_settings([bytes, enc, options], result, optimize)] += 1 }
    end
    assert_operator lowerings[:program], :>, 3000, lowerings.inspect
    assert_operator lowerings[:settings_met], :>, 100, lowerings.inspect
    assert_operator lowerings[:settings_error], :>, 100, lowerings.inspect
  end

  # The Lowering in C and in Ruby of choices of many branches, whose stubs
  # share the branches and their first bytes: of words, of branches that
  # begin with distinct bytes, in a loop, where the matching moves backward,
  # and of two branches at the head of a loop (LOOP_PEEK).
  def test_lowerings_of_large_choices
    enc = Naraku::Encoding::UTF_8
    words = Array.new(300) { format('w%04d', it) }
    sources = [words.join('|'), Array.new(300) { "#{[0x100 + it].pack('U')}x" }.join('|'), "(?:#{words.join('|')})*z",
               "(?<=#{words.first(50).join('|')})a", "x(?:#{words.first(50).join('|')}|)y", '(?:ab|cd)*e']
    sources.each do |source|
      result = Naraku.parse(source.b, enc)
      [true, false].each do |optimize|
        assert_equal :program, check_lowering([source.b, enc, {}], result, optimize)
      end
    end
  end

  # The patterns of the test cases of the specification, of the generator of
  # the comparison with Kagura, and random patterns of each node and each
  # expression of a class: `[bytes, enc, options]` of each.
  def parser_patterns
    patterns = SpecCases.all.flat_map(&:asserts).filter_map do |assert|
      pattern = SpecCases::Inputs.pattern_of(assert) { nil }
      pattern && [pattern.bytes, pattern.encoding, pattern.options]
    end
    [PatternGenerator.new(Random.new(3)), PatternGenerator.new(Random.new(4), strings: true)].each do |generator|
      500.times { patterns << [generator.pattern.b, Naraku::Encoding::UTF_8, {}] }
    end
    random = Random.new(20_261_206)
    1500.times do
      enc = [Naraku::Encoding::UTF_8, Naraku::Encoding::EUC_JP, Naraku::Encoding::US_ASCII].sample(random:)
      source = Array.new(random.rand(1..4)) { random_tree_item(random, 3) }.join
      patterns << [source.encode(enc.name).b, enc, random_class_options(random)]
    rescue EncodingError
      next
    end
    patterns
  end

  # The calls to expand in the trees of the patterns of the test cases of the
  # specification.
  def test_inlined_calls_of_spec_cases
    trees = record_trees { SpecCases.all.flat_map(&:asserts).each { compile(it) } }
    assert(trees.any? { |tree| InlinedCalls.new(tree).find.include?(true) })
    trees.each { check_inlined_calls(it) }
  end

  # The calls to expand in random patterns of groups that call each other,
  # with and without recursions and levels, and in patterns whose expansion
  # grows twice as large for each group, around `MAX_ADDED_NODES`.
  def test_inlined_calls_of_patterns_of_calls
    random = Random.new(20_261_207)
    sources = Array.new(300) { random_calls(random, 5) }
    (10..16).each do |n|
      sources << (1..n).reduce(+'(?<g0>x)') { |source, i| source << "(?<g#{i}>\\g<g#{i - 1}>\\g<g#{i - 1}>)" }
    end
    trees = record_trees { sources.each { compile_source(it) } }
    found = trees.map { InlinedCalls.new(it).find.include?(true) }
    assert_includes found, true
    assert_includes found, false
    trees.each { check_inlined_calls(it) }
  end

  # The first calls of the recursions at the same position in the trees of
  # the patterns of the test cases of the specification, and of random
  # patterns of groups that call each other.
  def test_recursions_at_same_position
    random = Random.new(20_261_208)
    sources = Array.new(300) { random_calls(random, 5) }
    trees = record_trees do
      SpecCases.all.flat_map(&:asserts).each { compile(it) }
      sources.each { compile_source(it) }
    end
    found = trees.map { RecursionAtSamePosition.new(it, Nullable.new(it)).find }
    assert_includes found, nil
    assert(found.any?)
    trees.zip(found).each do |tree, call|
      actual = C.recursion_at_same_position_find(tree)
      message = tree.nodes.inspect[0, 2000]
      if call
        assert_equal call, actual, message
      else
        assert_nil actual, message
      end
    end
  end

  # The rewrites of the trees of the patterns of the test cases of the
  # specification, in their encodings, and of random patterns of the
  # constructions that they read in encodings of each kind: for each node,
  # its set of one character, the table of the bytes of a lookahead, the
  # repetition built for a repetition, and whether it may set a group and
  # reach `\K`.
  def test_tree_rewrites
    random = Random.new(20_261_212)
    encodings = [Naraku::Encoding::UTF_8, Naraku::Encoding::EUC_JP, Naraku::Encoding::UTF_16LE,
                 Naraku::Encoding::ASCII_8BIT]
    calls = record_tree_rewrites do
      SpecCases.all.flat_map(&:asserts).each { compile(it) }
      600.times do |i|
        enc = encodings[i % encodings.size]
        ruby_regexp(random_rewrites(random, 4).encode(enc.name).b, enc)
      rescue Naraku::ParseError, Naraku::Compiler::PatternError, NotImplementedError, EncodingError
        nil
      end
    end
    assert_equal encodings, encodings & calls.map(&:last)
    results = calls.map { |tree, enc| check_tree_rewrites(tree, enc) }
    nodes = results.flatten(1)
    [0, 1, 3, 4].each { |k| assert(nodes.any? { it[k] }, k) }
    assert(nodes.any? { |set, _, _, _, _| set.nil? })
    # A repetition built for another (`(?:x+)+` for `x+`).
    assert(results.any? { |tree_nodes| tree_nodes.each_with_index.any? { |node, i| node[2] && node[2][0] != i } })
  end

  # The IRs of the patterns of the test cases of the specification: the calls
  # of the methods that the compiler makes, on a new IR in C and in Ruby,
  # give the same values and the same IRs, whose blocks have the same
  # successors and go through to the same blocks.
  def test_ir_of_spec_cases
    irs = record_ir_calls { SpecCases.all.flat_map(&:asserts).each { compile(it) } }
    refute_empty irs
    irs.each do |calls|
      assert_equal replay_ir(calls), C.ir_init(calls), calls.inspect[0, 2000]
    end
  end

  # The largest upper bound that the host may allow (`max_interval_bound` of
  # `UINT32_MAX`) is a bound in the trees and in the IRs of the C, not none.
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
    trees.each do |tree|
      found = RecursionAtSamePosition.new(tree, Nullable.new(tree)).find
      assert_equal found.inspect, C.recursion_at_same_position_find(tree).inspect, tree.nodes.inspect
    end
    maxes = irs.flat_map do |calls|
      c = C.ir_init(calls)
      assert_equal replay_ir(calls), c, calls.inspect
      c[1][7].map { it[1] }
    end
    assert_includes maxes, largest
    assert_includes maxes, nil
  end

  # The first bytes of the blocks of the IRs of the patterns of the test
  # cases of the specification, in their encodings, and of random patterns
  # of groups that call each other.
  def test_first_bytes
    random = Random.new(20_261_209)
    sources = Array.new(300) { random_calls(random, 5) }
    calls = record_first_bytes do
      SpecCases.all.flat_map(&:asserts).each { compile(it) }
      sources.each { compile_source(it) }
    end
    refute_empty calls
    assert(calls.any? { |_, enc| enc != Naraku::Encoding::UTF_8 })
    calls.each { |ir_calls, enc| check_first_bytes(ir_calls, enc) }
  end

  # The first bytes of the sets of characters at the limits of the lengths
  # of UTF-8, of the invalid characters, and of strings under `i`, in
  # encodings of each kind.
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

  # The lengths of the paths of the IRs of the patterns of the test cases of
  # the specification, in their encodings, and of random patterns of groups
  # that call each other.
  def test_lengths
    random = Random.new(20_261_210)
    sources = Array.new(300) { random_calls(random, 5) }
    calls = record_lengths do
      SpecCases.all.flat_map(&:asserts).each { compile(it) }
      sources.each { compile_source(it) }
    end
    refute_empty calls
    assert(calls.any? { |_, enc| enc != Naraku::Encoding::UTF_8 })
    calls.each { |ir_calls, enc| check_lengths(ir_calls, enc) }
  end

  # The lengths of strings under `i`, sets, repetitions, calls, lookarounds
  # and the ends of the string, in encodings of each kind.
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

  # The bytes of the ways to read the codes of a string under `i` that the
  # encoding has no character of are none.
  def test_lengths_of_codes_without_characters
    [[Naraku::Encoding::UTF_8, [0x61, 0xD800]], [Naraku::Encoding::UTF_8, [0x110000]],
     [Naraku::Encoding::UTF_16LE, [0xDC00, 0x62]], [Naraku::Encoding::ASCII_8BIT, [0x100]]].each do |enc, codes|
      calls = [[:new_block], [:new_block], [:fold_str, codes], [:fold, [0, 0, 0]], [:add_op, 0, IR::StrFold.new(0, 0)],
               [:terminate, 0, IR::Goto.new(1)], [:terminate, 1, IR::Match.new]]
      options = check_lengths(calls, enc)[7][0][0]
      assert(options.flatten(1).any? { |_, bytes| bytes.empty? }, [enc.name, codes, options].inspect)
    end
  end

  # The limits of the automata besides that of the compiler, in states: they
  # cut off (`too_large?`) those of more states.
  AUTOMATON_LIMITS = [0, 3, 16, 64].freeze

  # The automata of the IRs of the patterns of the test cases of the
  # specification, in their encodings, and of random patterns of groups that
  # call each other, at the limit of the compiler and at small ones.
  def test_automata
    random = Random.new(20_261_211)
    sources = Array.new(300) { random_calls(random, 5) }
    calls = record_automata do
      SpecCases.all.flat_map(&:asserts).each { compile(it) }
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

  # The automata of strings under `i`, sets, the ends, repetitions (counted,
  # and those that check whether their iterations are empty, also deep one
  # in another), absence
  # operators (forward, backward, with `\G`, with groups, and large), `\G`,
  # and the constructions that the NFA does not have, in encodings of each
  # kind.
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

  # A string that is not of characters of the encoding has no automaton.
  def test_automata_of_strings_of_invalid_bytes
    [[Naraku::Encoding::UTF_8, "a\xFFb".b], [Naraku::Encoding::UTF_8, "\xE3\x81".b],
     [Naraku::Encoding::EUC_JP, "\xA4".b]].each do |enc, bytes|
      calls = [[:new_block], [:new_block], [:str, bytes], [:add_op, 0, IR::Str.new(0)], [:terminate, 0, IR::Goto.new(1)],
               [:terminate, 1, IR::Match.new]]
      assert_equal [nil, false, nil], check_automaton(calls, [], enc, 100)[0, 3]
    end
  end

  # The atoms and the quantifiers of the random patterns of the memo
  # locations.
  MEMO_ATOMS = ['a', 'b', '.', '(?:)', '\K', '$'].freeze
  MEMO_QUANTIFIERS = ['*', '+', '?', '{2}', '{1,3}', '{0,2}', '{2,}', '*?', '{1,3}?', '*+', '{0,1000}'].freeze

  # The memo locations of the IRs of the patterns of the test cases of the
  # specification, and of random patterns of the constructions that they
  # read (alternations, repetitions, back references, conditions,
  # lookarounds, atomic groups, absence operators and calls), half of them
  # after more than 64 groups.
  def test_memo_locations
    random = Random.new(20_261_214)
    # Groups in a subroutine whose values the keys depend on, and where they
    # were entered, also after 70 groups; and a group that a condition tests
    # after 69.
    fixed = ['\\A(?:a|ab?)(b+\\g<1>?c|d)\\1', '\\A(?:a|ab?)(?=(b+\\g<1>?c|d)\\1)',
             "#{'()' * 70}\\A(?:a|ab?)(b+\\g<71>?c|d)\\71", "#{'()' * 69}\\A(a)?(?:b|bc)(?(70)d|e)"]
    # The most bits of the groups that the conditions test, and one more.
    max_bits = MemoLocations::MAX_GROUP_BITS_OF_LOCATION
    [max_bits, max_bits + 1].each do |n|
      fixed << "\\A#{'(a)?' * n}(?:b|bc)#{(1..n).map { "(?(#{it})d)" }.join}e"
    end
    sources = fixed + Array.new(400) { random_memo_pattern(random) }
    calls = record_memo_locations do
      SpecCases.all.flat_map(&:asserts).each { compile(it) }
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
    assert(deps.any? { |kind, index, _| kind == MemoLocations::GROUP && index >= 64 })
    assert(deps.any? { |kind, index, _| kind == MemoLocations::GROUP_SET && index >= 64 })
    assert(deps.any? { |kind, index, _| kind == MemoLocations::GROUP_ENTERED && index >= 64 })
  end

  # The prefilters of the IRs of the patterns of the test cases of the
  # specification, and of random patterns of the constructions that
  # `Prefilter` reads, in encodings of each kind: of each kind and each flag.
  def test_prefilters
    random = Random.new(20_261_216)
    sources = Array.new(600) { "#{'(*string_escapes)' if random.rand(4).zero?}#{random_prefilter_part(random, 3)}" }
    encodings = [Naraku::Encoding::UTF_8, Naraku::Encoding::EUC_JP, Naraku::Encoding::WINDOWS_31J,
                 Naraku::Encoding::UTF_16LE, Naraku::Encoding::ASCII_8BIT]
    calls = record_prefilters do
      SpecCases.all.flat_map(&:asserts).each { compile(it) }
      sources.each_with_index { |source, i| compile_in(source, encodings[i % encodings.size]) }
    end
    refute_empty calls
    assert_equal encodings, (encodings & calls.map(&:last).uniq)
    fields = calls.map { |ir_calls, enc| check_prefilter(ir_calls, enc) }
    assert_equal (0..5).to_a, fields.map(&:first).uniq.sort
    assert_equal 0x1F, fields.map { it[6] }.reduce(:|)
  end

  # The keys of random locations, of the dependencies of each kind, with
  # large radices: up to the most keys of a location, the product of their
  # keys; above it, a number above it, where the product stops (such a
  # location is not memoized).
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
      remaining = deps.index { it[0] == MemoLocations::REMAINING }
      deps = deps.each_with_index.reject { |dep, i| dep[0] == MemoLocations::REMAINING && i != remaining }.map(&:first)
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

  # A terminator is set once.
  def test_ir_terminates_a_block_once
    calls = [[:new_block], [:terminate, 0, IR::Match.new], [:terminate, 0, IR::Fail.new]]
    assert_raises(ArgumentError) { replay_ir(calls) }
    error = assert_raises(Naraku::Error) { C.ir_init(calls) }
    assert_equal Naraku::ErrorCode::INTERNAL_ERROR, error.code
  end

  # The alphabets of the automata of the patterns of the test cases of the
  # specification.
  def test_alphabets_of_spec_cases
    calls = record_alphabets { SpecCases.all.flat_map(&:asserts).each { compile(it) } }
    refute_empty calls
    assert(calls.any? { |_, _, states| states.any? { it[0] == C::NFA_PEEK } })
    assert(calls.any? { |_, _, states| states.any? { it[0] == C::NFA_END_STRING_LOOSE } })
    calls.each { check_alphabet(*it) }
  end

  # The alphabets of states that read many codes (too many classes for the
  # last), of the bytes of a table of PEEK, of the newline at `\Z`, and of
  # the largest code.
  def test_alphabets_at_the_limits
    codes = ->(count) { Array.new(count) { [C::NFA_CODE, 0x100 + it, 0, 0] } }
    too_many = (1..Alphabet::MAX_CLASSES).bsearch { Alphabet.of(IR.new, codes.call(it)).nil? }
    refute_nil too_many
    check_alphabet([], [], codes.call(too_many - 1))
    check_alphabet([], [], codes.call(too_many))
    # Sets that part the codes into more classes, each a range in the ranges
    # before it.
    nested = ->(count) { Array.new(count) { [[0x100 + it, 0x100 + (2 * count) - it]] } }
    states = ->(count) { Array.new(count) { [C::NFA_SET, it, 0] } }
    too_many = (1..Alphabet::MAX_CLASSES).bsearch do |count|
      ir = IR.new
      ir.sets.concat(nested.call(count))
      Alphabet.of(ir, states.call(count)).nil?
    end
    refute_nil too_many
    check_alphabet(nested.call(too_many - 1), [], states.call(too_many - 1))
    check_alphabet(nested.call(too_many), [], states.call(too_many))
    table = (0..256).map { [0x41, 0x42, 0x61, 0x7F, 256].include?(it) ? 1 : 0 }.pack('C*')
    check_alphabet([], [table], [[C::NFA_PEEK, 0, 0], [C::NFA_END_STRING_LOOSE, 0, 0]])
    check_alphabet([[[0, MAX_CODE]], [[MAX_CODE, MAX_CODE]]], [],
                   [[C::NFA_SET, 0, 0], [C::NFA_SET, 1, 0], [C::NFA_CODE, MAX_CODE, 0]])
    check_alphabet([[[0x0A, 0x0A], [0x20, 0x7E]]], [], [[C::NFA_WORD_BOUNDARY, 0, 0], [C::NFA_BEGIN_LINE, 0, 0]])
  end

  # The tables of the case folding of each encoding, by each case folding and
  # each charset in the same `CaseFolds` (whose tables keep them all), and the
  # codes that fold to sequences of codes.
  def test_case_folds_of_the_encodings
    encodings = Naraku::Encoding.constants.map { Naraku::Encoding.const_get(it) }.grep(Naraku::Encoding)
    refute_empty encodings
    encodings.each do |enc|
      queries = folding_queries(enc)
      expected = with_encoding_cache do |encoding_cache|
        folds = CaseFolds.new(enc.c_encoding, encoding_cache)
        CASE_FOLD_KEYS.map do |case_fold, charset|
          [folds.simple_classes(case_fold, charset), folds.multi_folds(case_fold, charset).to_a,
           queries.map { |codes| codes.map { folds.folded_from_others?(it, case_fold, charset) } },
           folds.classes(case_fold, charset),
           queries.map { folds.folding_to(it, case_fold, charset) }]
        end
      end
      assert_equal [expected, true], C.case_folds_init(enc.c_encoding, CASE_FOLD_KEYS, queries), enc.name
    end
  end

  # The names of `\p{...}` and of `\N{...}` in each encoding, by each method
  # of `Names`, in each charset, with and without `(*class_sets)`: the
  # properties and the characters, or the errors at the names.
  def test_names_of_the_encodings
    encodings = Naraku::Encoding.constants.map { Naraku::Encoding.const_get(it) }.grep(Naraku::Encoding)
    refute_empty encodings
    encodings.each do |enc|
      unit = enc.min_len
      names = Names.new(enc.c_encoding)
      NAME_QUERIES.each do |method, written|
        name = encoded_name(enc, written) or next
        CHARSET_MODES.each do |charset|
          mode = Tree.c_value(:CHARSET, charset)
          # The span of the name in `\p{name}` or `\N{name}`.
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

  # The bytes of the name `written` in `enc`: a String of characters of
  # ASCII, codes (an Array), or bytes; nil if `enc` has no code of it.
  def encoded_name(enc, written)
    case written
    when Array then written.map { enc.encode(it) }.join.b
    else written.ascii_only? ? written.bytes.map { enc.encode(it) }.join.b : written
    end
  rescue Naraku::Error
    nil
  end

  # Compares the result of a method of `Names` (or its error) with that of
  # the C.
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

  # Compares the calls of `CharSets` (each once) with those of the C.
  def check_char_sets(calls)
    refute_empty calls
    empty = Tree.new([], [])
    calls.uniq { |enc, name, args, _| [enc.name, name, *args.map { it.is_a?(Tree) ? [it.nodes, it.exprs] : it }] }
         .each do |enc, name, args, ruby|
      tree, *rest = args.first.is_a?(Tree) ? args : [empty, *args]
      message = [enc.name, name, rest, tree.nodes, tree.exprs].inspect[0, 2000]
      if ruby.is_a?(Naraku::Compiler::PatternError)
        error = assert_raises(Naraku::Compiler::PatternError, message) { C.public_send(:"char_sets_#{name}", enc.c_encoding, tree, rest) }
        assert_equal [ruby.code, ruby.offset, ruby.length], [error.code, error.offset, error.length], message
      elsif ruby.nil?
        assert_nil C.public_send(:"char_sets_#{name}", enc.c_encoding, tree, rest), message
      else
        assert_equal ruby, C.public_send(:"char_sets_#{name}", enc.c_encoding, tree, rest), message
      end
    end
  end

  # Compares the parts of the class sets (each once) with those of the C.
  def check_class_set_readers(calls)
    refute_empty calls
    calls.uniq { |tree, i, enc, _| [enc.name, tree.nodes, tree.exprs, i] }.each do |tree, i, enc, ruby|
      message = [enc.name, i, tree.nodes, tree.exprs].inspect[0, 2000]
      if ruby.is_a?(Naraku::Compiler::PatternError)
        error = assert_raises(Naraku::Compiler::PatternError, message) { C.class_set_reader_init(enc.c_encoding, tree, i) }
        assert_equal [ruby.code, ruby.offset, ruby.length], [error.code, error.offset, error.length], message
      else
        assert_equal ruby, C.class_set_reader_init(enc.c_encoding, tree, i), message
      end
    end
  end

  # Reads the class sets of the nodes of `tree` (its classes and its
  # properties) in `enc`, their errors kept by `record_class_set_readers`.
  def read_class_sets(tree, enc)
    names = Naraku::Compiler::Names.new(enc.c_encoding)
    with_encoding_cache do |encoding_cache|
      folds = Naraku::Compiler::CaseFolds.new(enc.c_encoding, encoding_cache)
      char_sets = CharSets.new(enc.c_encoding, encoding_cache, names, folds)
      tree.nodes.each_with_index do |node, i|
        next unless [Naraku::C::NODE_TYPE_CHAR_CLASS, Naraku::C::NODE_TYPE_CHAR_PROP].include?(node.type)

        begin
          ClassSet::Reader.new(tree, i, names, char_sets, folds)
        rescue Naraku::Compiler::PatternError
          nil
        end
      end
    end
  end

  # The value of the block, given an encoding cache
  # (`Naraku::C::EncodingCache`), which is freed after it.
  def with_encoding_cache
    cache = Naraku::C.encoding_cache_new
    yield cache
  ensure
    Naraku::C.encoding_cache_free(cache) if cache
  end

  # The parts of the class sets that the compiler reads while the block runs.
  def record_class_set_readers
    Thread.current[:naraku_readers] = []
    yield
    Thread.current[:naraku_readers]
  ensure
    Thread.current[:naraku_readers] = nil
  end

  # The calls of `CharSets` that the compiler makes while the block runs.
  def record_char_sets
    Thread.current[:naraku_char_sets] = []
    yield
    Thread.current[:naraku_char_sets]
  ensure
    Thread.current[:naraku_char_sets] = nil
  end

  # A random class: codes, ranges (of codes and names, in either order),
  # character types, POSIX brackets, properties, names, strings, nested
  # classes and complements, and the set operations.
  def random_class(random, depth) = "[#{'^' if random.rand(3).zero?}#{random_class_body(random, depth)}]"

  def random_class_body(random, depth) = Array.new(random.rand(1..3)) { random_class_item(random, depth) }.join

  def random_class_item(random, depth)
    code = -> { CLASS_CODES.sample(random:) }
    name = -> { "\\N{#{CLASS_NAMES.sample(random:)}}" }
    case random.rand(depth.positive? ? 12 : 9)
    when 0, 1 then code.call
    when 2 then "#{random.rand(4).zero? ? name.call : code.call}-#{code.call}"
    when 3 then %w[\w \W \d \D \s \S \h \H].sample(random:)
    when 4 then "[:#{'^' if random.rand(2).zero?}#{POSIX_CLASSES.sample(random:)}:]"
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

  # A random node of a pattern, of `depth` levels of groups at most.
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

  # Compares the tree of the compiler of a pattern made in C with the one
  # made in Ruby (or the errors of parsing it), and returns whether it has a
  # tree.
  def tree_of_checked?(bytes, enc, options)
    begin
      root = Naraku.parse(bytes, enc, **options).tree
    rescue Naraku::ParseError => e
      error = assert_raises(Naraku::ParseError) { C.tree_of(c_root(bytes, enc, options)) }
      assert_equal [e.code, e.offset, e.length], [error.code, error.offset, error.length]
      return false
    end
    tree, = Tree.of(root)
    nodes = tree.nodes.map { it.to_a.tap { |fields| fields[2] = fields[2].b } }
    exprs = tree.exprs.map { it.to_a.tap { |fields| fields[7] = fields[7].b } }
    assert_equal [nodes, exprs], C.tree_of(c_root(bytes, enc, options)), bytes.inspect
    true
  end

  # The root of the tree of C of the pattern `bytes` (`Naraku.parse` of it,
  # `Naraku::ParseResult#c_root`).
  def c_root(bytes, enc, options) = Naraku.parse(bytes, enc, **options).c_root

  # Compares the IR of the build in C of a pattern (with the passes of the
  # tree before it, `Pipeline.build`) with that of the build in Ruby of its
  # tree `tree` (or the errors of the pattern), and returns `:ir` or
  # `:error`.
  def check_build(pattern, tree, num_captures, optimize)
    bytes, enc, options = pattern
    message = [bytes, enc.name, options, optimize].inspect
    begin
      ir = with_encoding_cache { Pipeline.build(tree, enc.c_encoding, it, num_captures, optimize) }
    rescue Naraku::Compiler::PatternError => e
      error = assert_raises(Naraku::Compiler::PatternError, message) do
        C.pipeline_build(c_root(bytes, enc, options), enc.c_encoding, optimize)
      end
      assert_equal [e.code, e.offset, e.length], [error.code, error.offset, error.length], message
      return :error
    end
    assert_equal [ir_state(ir), ir.shortest_match_contents], C.pipeline_build(c_root(bytes, enc, options), enc.c_encoding, optimize), message
    :ir
  end

  # Compares the arguments of `Naraku::Program.new` that the compiler in C
  # lowers of a pattern (of the tree of C that its `Naraku::ParseResult`
  # `result` keeps) with those that the compiler in Ruby lowers of the tree
  # of `result`, and returns `:program`, or `:error` for an error of the
  # builder (which `check_build` compares).
  def check_lowering(pattern, result, optimize)
    bytes, enc, options = pattern
    message = [bytes, enc.name, options, optimize].inspect
    begin
      args = Naraku::Compiler.new(bytes, result, enc, implementation: :ruby, optimize:).lower
    rescue Naraku::ParseError
      assert_raises(Naraku::ParseError, message) { Naraku::Compiler.new(bytes, result, enc, optimize:).lower }
      return :error
    end
    assert_equal args, Naraku::Compiler.new(bytes, result, enc, optimize:).lower, message
    :program
  end

  # Compares the error of the compiler in C of a pattern (of the tree of C
  # that its `Naraku::ParseResult` `result` keeps) with that of the compiler
  # in Ruby of the tree of `result`, or that there is none, and returns
  # `:settings_error` or `:settings_met`.
  def check_settings(pattern, result, optimize)
    bytes, enc, options = pattern
    message = [bytes, enc.name, options, optimize].inspect
    error, c_error = %i[ruby c].map do |implementation|
      Naraku::Compiler.compile(bytes, result, enc, implementation:, optimize:)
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

  # Random options of the parser for the random classes.
  def random_class_options(random)
    kind, locale = CASE_FOLD_KINDS.product(CASE_FOLD_LOCALES).sample(random:)
    { ignore_case: random.rand(2).zero?, case_fold: Naraku::CaseFold.new(kind:, locale:),
      class_sets: random.rand(3).zero?, string_escapes: random.rand(3) != 0, character_names: random.rand(4) != 0,
      unicode_consistent: random.rand(2).zero?, char_type_is_ascii_only: random.rand(2).zero?,
      posix_char_class_is_ascii_only: random.rand(2).zero? }
  end

  # The sequences of codes to unfold in an encoding: the case foldings of two
  # codes or more, some of one code, a code that no other code folds to, and
  # a sequence longer than any case folding.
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

  # Codes near the ends and near the boundaries of the ranges, more than
  # spread over all the codes.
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
      [first, [first + random.rand(0x30), MAX_CODE].min]
    end
  end

  def random_keys(random)
    Array.new(random.rand(5)) do
      codes = Array.new(random.rand(0..3)) { random.rand(0x60) }
      Naraku::Compiler::ClassSet::Key.new(codes, Array.new(random.rand(3)) { random.rand(0x60) }.uniq.sort)
    end
  end

  # Adds the nodes of a random expression in pre-order.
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
    [first, first + random.rand(4)]
  end

  # Compares the class set of the Ruby (or its result `ruby`, a `ClassSet` or
  # a `PatternError`) with the class set of the C.
  def check_class_set(nodes, keys, fold_classes, ignore_case, ruby: nil)
    ruby ||= begin
      ClassSet.new(nodes, keys, fold_classes, ignore_case)
    rescue Naraku::Compiler::PatternError => e
      e
    end
    message = [nodes, keys, fold_classes, ignore_case].inspect
    case ruby
    when Naraku::Compiler::PatternError
      error = assert_raises(Naraku::Compiler::PatternError, message) { C.class_set_init(nodes, keys, fold_classes, ignore_case) }
      assert_equal [ruby.code, ruby.offset, ruby.length], [error.code, error.offset, error.length], message
    else
      assert_equal [ruby.singles, ruby.sequences], C.class_set_init(nodes, keys, fold_classes, ignore_case), message
    end
  end

  def record_class_sets
    Thread.current[:naraku_class_sets] = []
    yield
    Thread.current[:naraku_class_sets]
  ensure
    Thread.current[:naraku_class_sets] = nil
  end

  # The calls of the methods of the IRs that the compiler makes while the
  # block runs, of each IR.
  def record_ir_calls
    Thread.current[:naraku_irs] = []
    yield
    Thread.current[:naraku_irs].map { it.recorded_calls || [] }
  ensure
    Thread.current[:naraku_irs] = nil
  end

  # The calls of `Alphabet.of` while the block runs: `[sets, strs, states]`
  # (the sets and the strings of the IR, and the states).
  def record_alphabets(&)
    calls = []
    trace = TracePoint.new(:call) do |tp|
      ir = tp.binding.local_variable_get(:ir)
      states = tp.binding.local_variable_get(:states)
      calls << Marshal.load(Marshal.dump([ir.sets, ir.strs, states]))
    end
    trace.enable(target: Alphabet.method(:of), &)
    calls
  end

  # The values of the calls on a new IR in Ruby, and the IR after them, as
  # `C.ir_init` gives them.
  def replay_ir(calls)
    ir = IR.new
    results = calls.map do |name, *args|
      value = ir.public_send(name, *args)
      IR_VOID_METHODS.include?(name) ? nil : value
    end
    [results, ir_state(ir)]
  end

  # The parts of an IR, as `C.ir_init` gives them.
  def ir_state(ir)
    blocks = ir.blocks.each_with_index.map do |block, i|
      [block.ops, block.term, block.region, ir.successors(block.term), ir.through(i)]
    end
    regions = ir.regions.map { [it.kind, it.parent, it.entry] }
    [blocks, regions, ir.strs, ir.fold_strs, ir.folds, ir.sets, ir.group_lists, ir.repeats, ir.repeat_sets_groups,
     ir.looks, ir.num_atomics, ir.num_looks, ir.num_shortest_matches, ir.num_captures, ir.current_region]
  end

  # Compares the alphabet of the states of an IR of the sets and the strings
  # with that of the C.
  def check_alphabet(sets, strs, states)
    ir = IR.new
    ir.sets.concat(sets)
    ir.strs.concat(strs)
    expected = Alphabet.of(ir, states)
    message = [sets, strs, states].inspect[0, 2000]
    return assert_nil(C.alphabet_of(sets, strs, states), message) if expected.nil?

    assert_equal expected, C.alphabet_of(sets, strs, states), message
  end

  # Compares `FirstBytes` of the IR of the calls in the encoding with that of
  # the C.
  def check_first_bytes(calls, enc)
    ir = IR.new
    calls.each { |name, *args| ir.public_send(name, *args) }
    blocks = ir.blocks.size
    expected = with_encoding_cache do |encoding_cache|
      first_bytes = FirstBytes.new(ir, enc.c_encoding, encoding_cache)
      [Array.new(blocks) { first_bytes[it] }, Array.new(blocks) { first_bytes.after_ops(it) },
       Array.new(ir.strs.size) { first_bytes.peek_bits(it) }, Array.new(blocks) { FirstBytes.backward?(ir, it) }]
    end
    assert_equal expected, C.first_bytes_init(calls, enc.c_encoding), [enc.name, calls].inspect[0, 2000]
  end

  # The calls of the IRs of the `FirstBytes` that the compiler makes while the
  # block runs, and their encodings.
  def record_first_bytes
    Thread.current[:naraku_irs] = []
    Thread.current[:naraku_first_bytes] = []
    yield
    Thread.current[:naraku_first_bytes]
  ensure
    Thread.current[:naraku_irs] = nil
    Thread.current[:naraku_first_bytes] = nil
  end

  # Compares `Lengths` of the IR of the calls in the encoding with that of the
  # C (`C.lengths_init`), and returns it.
  def check_lengths(calls, enc)
    ir = IR.new
    calls.each { |name, *args| ir.public_send(name, *args) }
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

  # The calls of the IRs of the `Lengths` that the compiler makes while the
  # block runs, and their encodings.
  def record_lengths
    Thread.current[:naraku_irs] = []
    Thread.current[:naraku_lengths] = []
    yield
    Thread.current[:naraku_lengths]
  ensure
    Thread.current[:naraku_irs] = nil
    Thread.current[:naraku_lengths] = nil
  end

  # Compares the calls of the compiler on `Automaton` of the IR of the calls
  # and of the contents of its shortest matches in the encoding, of at most
  # `max_states` states (`to_a`, `too_large?`, and `absences` of an IR with
  # a shortest match), and the IR after them, with those of the C
  # (`C.automaton_init`), and returns them.
  def check_automaton(calls, contents, enc, max_states)
    ir = IR.new
    calls.each { |name, *args| ir.public_send(name, *args) }
    ir.shortest_match_contents.concat(contents.map(&:dup))
    automaton = Automaton.new(ir, enc.c_encoding, max_states)
    nfa = automaton.to_a
    too_large = automaton.too_large?
    absences = ir.num_shortest_matches.positive? ? automaton.absences : nil
    expected = [nfa, too_large, absences, ir_state(ir)]
    actual = C.automaton_init(calls, contents, enc.c_encoding, max_states)
    assert_equal expected, actual, [enc.name, max_states, contents, calls].inspect[0, 2000]
    actual
  end

  # Compares the automata of the IRs (each once) at their limits and at
  # `AUTOMATON_LIMITS`, and returns them.
  def check_automata(calls)
    calls.uniq.flat_map do |ir_calls, contents, enc, max_states|
      [max_states, *AUTOMATON_LIMITS].map { check_automaton(ir_calls, contents, enc, it) }
    end
  end

  # Whether a shortest match of the automata of the absence operators has
  # its automata.
  def absence_dfa?(absences) = absences[0].any? { it[0].anybits?(Automaton::ABSENCE_DFA) }

  # The calls of the IRs of the `Automaton` that the compiler makes while the
  # block runs, their encodings and their limits.
  # Compares `MemoLocations` of the IR of the calls with that of the C
  # (`C.memo_locations_init`), and returns it.
  def check_memo_locations(calls)
    ir = IR.new
    calls.each { |name, *args| ir.public_send(name, *args) }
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

  # The calls of the IRs of the `MemoLocations` that the compiler makes while
  # the block runs.
  def record_memo_locations
    Thread.current[:naraku_irs] = []
    Thread.current[:naraku_memo_locations] = []
    yield
    Thread.current[:naraku_memo_locations]
  ensure
    Thread.current[:naraku_irs] = nil
    Thread.current[:naraku_memo_locations] = nil
  end

  # Compares `Prefilter.of` the IR of the calls in the encoding (with its
  # `FirstBytes`), and the strings of the IR after it, with those of the C
  # (`C.prefilter_of`), and returns the fields of the prefilter.
  def check_prefilter(calls, enc)
    ir = IR.new
    calls.each { |name, *args| ir.public_send(name, *args) }
    fields = with_encoding_cache { Prefilter.of(ir, enc.c_encoding, FirstBytes.new(ir, enc.c_encoding, it)) }
    assert_equal [fields, ir.strs], C.prefilter_of(calls, enc.c_encoding), [enc.name, calls].inspect[0, 2000]
    fields
  end

  # The calls of the IRs of the prefilters that the compiler makes while the
  # block runs, and their encodings.
  def record_prefilters
    Thread.current[:naraku_irs] = []
    Thread.current[:naraku_prefilters] = []
    yield
    Thread.current[:naraku_prefilters]
  ensure
    Thread.current[:naraku_irs] = nil
    Thread.current[:naraku_prefilters] = nil
  end

  # A random pattern of the constructions that `Prefilter` reads: long
  # literals, alternations of many literals, lookarounds, `.*` (also after
  # `^`), loops before a literal, strings of `(*string_escapes)`, and the
  # items above.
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

  # Compiles the pattern in the encoding, if it is one of it.
  # A pattern compiled by the compiler in Ruby, whose calls the recorders
  # record.
  def ruby_regexp(pattern, enc, **) = Naraku::Regexp.new(pattern, enc, implementation: :ruby, **)

  def compile_in(source, enc)
    ruby_regexp(source.encode(enc.name).b, enc)
  rescue EncodingError, Naraku::ParseError, Naraku::Compiler::PatternError, NotImplementedError
    nil
  end

  # A random pattern of the constructions that `MemoLocations` reads, after
  # more than 64 groups or none.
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

  # A random dependency on one of the repetitions `repeats` (each with a
  # lower bound, and an upper one or none), of any kind: those of the
  # iterations left are on a repetition with an upper bound.
  def random_memo_dep(random, repeats)
    k = random.rand(repeats.size)
    case (kind = random.rand(0..9))
    when MemoLocations::COUNT then [kind, k, random.rand(2).zero? ? random.rand(1..9) : random.rand(1..0xFFFF_FFFF)]
    when MemoLocations::GROUP_EMPTY, MemoLocations::GROUP_SET then [kind, random.rand(0..200), 2]
    when MemoLocations::REMAINING
      return [MemoLocations::EMPTY, k, 1] if repeats[k][1].nil?

      [kind, k, random.rand(2).zero? ? 1 : repeats[k][0] + 1]
    when MemoLocations::EMPTY, MemoLocations::EMPTY_SKIP then [kind, k, 1]
    else [kind, random.rand(0..200), 0]
    end
  end

  # The product of the keys of the dependencies of a location, exact.
  def exact_memo_keys(deps, look, repeats)
    empty = deps.count { it[0] == MemoLocations::EMPTY }
    words = (deps.count { it[0] == MemoLocations::ATOMIC } + (look ? 2 : 1)).bit_length
    if (remaining = deps.find { it[0] == MemoLocations::REMAINING })
      min, max, = repeats[remaining[1]]
      words = remaining[2] - 1 + (max - min).bit_length
    end
    radix_kinds = [MemoLocations::COUNT, MemoLocations::GROUP_EMPTY, MemoLocations::GROUP_SET]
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

  # The rewrites of the tree in the encoding (`C.tree_rewrites_init`), in C and in
  # Ruby (or the same error of the pattern), and the results of the Ruby.
  def check_tree_rewrites(tree, enc)
    nullable = Nullable.new(tree)
    ruby = with_encoding_cache do |encoding_cache|
      char_sets = CharSets.new(enc.c_encoding, encoding_cache, Names.new(enc.c_encoding), CaseFolds.new(enc.c_encoding, encoding_cache))
      rewrites = TreeRewrites.new(tree, enc.c_encoding, char_sets, nullable)
      Array.new(tree.nodes.size) do |i|
        type = tree.nodes[i].type
        [rewrites.one_char_set(i), type == Naraku::C::NODE_TYPE_ASSERTION ? rewrites.byte_peek(i) : nil,
         type == Naraku::C::NODE_TYPE_QUANTIFIER ? rewrites.reduce_nested(i) : nil, tree.sets_groups?(i),
         tree.keep_reachable?(i)]
      end
    end
    assert_equal ruby, C.tree_rewrites_init(enc.c_encoding, tree), "#{enc.name}: #{tree.nodes.inspect[0, 2000]}"
    ruby
  rescue Naraku::Compiler::PatternError => e
    error = assert_raises(Naraku::Compiler::PatternError) { C.tree_rewrites_init(enc.c_encoding, tree) }
    assert_equal [e.code, e.offset, e.length], [error.code, error.offset, error.length]
    []
  end

  # A random pattern of what the rewrites read: the nodes of one character
  # (and others), groups around them, alternations, lookarounds, and
  # repetitions of repetitions.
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

  def check_inlined_calls(tree)
    assert_equal InlinedCalls.new(tree).find, C.inlined_calls_find(tree), tree.nodes.inspect[0, 2000]
  end

  # A random pattern of the groups `a` to `d` and the calls of them.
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
    ruby_regexp(source.b, Naraku::Encoding::UTF_8)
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

  def compile(assert)
    pattern = SpecCases::Inputs.pattern_of(assert) { return }
    ruby_regexp(pattern.bytes, pattern.encoding, fixed_encoding: pattern.fixed_encoding,
                                                 no_encoding: pattern.no_encoding, **pattern.options)
  rescue Naraku::ParseError, Naraku::IncompatibleEncoding, NotImplementedError
    nil
  end
end
