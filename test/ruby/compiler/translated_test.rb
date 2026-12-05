# frozen_string_literal: true

require_relative '../test_helper'
require_relative '../spec_cases'
require_relative '../../../tools/lib/kikyo/ruby_checks'
require_relative '../../../rakelib/translated_files'

# Compares the parts of the compiler translated to C (`Naraku::CompilerC`, the
# C of include/naraku/internal/compiler.h) with their Ruby: the operations of
# the code ranges on random sets, the class sets of random expressions and of
# the patterns of the test cases of the specification, the tables of the case
# folding of the encodings, the names of `\p{...}` and `\N{...}` in them, and
# the nodes of the trees of the patterns that may match the empty string.
#
# The C checks its assertions (the extension of the tests is built with them),
# and the Ruby checks the same and more (tools/lib/kikyo/ruby_checks.rb) while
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
  Nullable = Naraku::Compiler::Nullable
  C = Naraku::CompilerC
  MAX_CODE = CodeRanges::MAX_CODE
  # The kinds of the operations of two sets or more.
  KINDS = %i[union intersection difference symmetric_difference].freeze
  # Each case folding with each charset.
  CASE_FOLD_KEYS = Naraku::CaseFold::MODES.keys.product(Naraku::CaseFold::LOCALES.keys, Naraku::Encoding::MODES.keys)
                                          .map { |mode, locale, charset| [Naraku::CaseFold.new(mode:, locale:), charset] }
                                          .freeze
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

  # The trees whose `Nullable` the compiler makes, while `record_trees` runs.
  module TreeRecorder
    def new(tree)
      Thread.current[:naraku_trees]&.<<(tree)
      super
    end
  end
  Nullable.singleton_class.prepend(TreeRecorder)

  # The Ruby runs with its checks in these tests: a complement without its
  # child reads after the end of the array of the results of the nodes.
  def test_the_ruby_is_checked
    nodes = [ClassSet::Node.new(:complement, 1, [], [], 0, 1)]
    assert_raises(Kikyo::RubyChecks::CheckError) { ClassSet.new(nodes, [], [], false) }
  end

  def test_complement_up_to_the_largest_code
    assert_equal [[6, 9]], C.complement([[0, 5], [10, MAX_CODE]])
    assert_equal [], C.complement([[0, MAX_CODE]])
    assert_equal [[0, MAX_CODE - 1]], C.complement([[MAX_CODE, MAX_CODE]])
    assert_equal [[0, MAX_CODE]], C.complement([])
    [[[0, 5], [10, MAX_CODE]], [[0, MAX_CODE]], [[MAX_CODE, MAX_CODE]], []].each do |set|
      assert_equal CodeRanges.complement(set), C.complement(set)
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
      assert_equal CodeRanges.normalize(a), C.normalize(a), a.inspect
      a = CodeRanges.normalize(a)
      b = CodeRanges.normalize(b)
      check_binary(a, b)
      assert_equal CodeRanges.complement(a), C.complement(a), a.inspect
      [*a.flatten, *a.flatten.map { it + 1 }, random_code(random)].each do |code|
        code = [code, MAX_CODE].min
        assert_equal CodeRanges.include?(a, code), C.include?(a, code), [a, code].inspect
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

  # The trees of the patterns of the test cases of the specification: the
  # nodes of their groups, and whether each node may match the empty string.
  def test_nullable_of_spec_cases
    trees = record_trees { SpecCases.all.flat_map(&:asserts).each { compile(it) } }
    refute_empty trees
    trees.each do |tree|
      nullable = Nullable.new(tree)
      ruby = [tree.groups, Array.new(tree.nodes.size) { nullable.nullable?(it) }]
      assert_equal ruby, C.nullable(tree.nodes), tree.nodes.inspect
    end
  end

  # The tables of the case folding of each encoding, by each case folding and
  # each charset in the same `CaseFolds` (whose tables keep them all), and the
  # codes that fold to sequences of codes.
  def test_case_folds_of_the_encodings
    encodings = Naraku::Encoding.constants.map { Naraku::Encoding.const_get(it) }.grep(Naraku::Encoding)
    refute_empty encodings
    keys = CASE_FOLD_KEYS.map { |case_fold, charset| [case_fold.to_ext, Naraku::Encoding::MODES.fetch(charset)] }
    encodings.each do |enc|
      folds = CaseFolds.new(enc)
      queries = folding_queries(enc)
      expected = CASE_FOLD_KEYS.map do |case_fold, charset|
        [folds.simple_classes(case_fold, charset), folds.multi_folds(case_fold, charset).to_a,
         folds.folded_from_others(case_fold, charset).to_a, folds.classes(case_fold, charset),
         queries.map { folds.folding_to(it, case_fold, charset) }]
      end
      assert_equal [expected, true], C.case_folds(enc, keys, queries), enc.name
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
      names = Names.new(enc)
      NAME_QUERIES.each do |method, written|
        name = encoded_name(enc, written) or next
        Naraku::Encoding::MODES.each_key do |mode|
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
    c_query = query.dup
    c_query[3] = Naraku::Encoding::MODES.fetch(query[3])
    message = [enc.name, method, *query].inspect
    if ruby.is_a?(Naraku::Compiler::PatternError)
      error = assert_raises(Naraku::Compiler::PatternError, message) { C.names(enc, method, c_query) }
      assert_equal [ruby.code, ruby.offset, ruby.length], [error.code, error.offset, error.length], message
    else
      assert_equal ruby, C.names(enc, method, c_query), message
    end
  end

  # The sequences of codes to unfold in an encoding: the case foldings of two
  # codes or more, some of one code, a code that no other code folds to, and
  # a sequence longer than any case folding.
  def folding_queries(enc)
    folded = enc.fold_classes.map(&:first)
    [*folded.select { it.size > 1 }, *folded.select { it.size == 1 }.first(40), [0x30], [0x61] * 4]
  end

  def check_binary(a, b)
    message = [a, b].inspect
    assert_equal CodeRanges.union(a, b), C.union(a, b), message
    assert_equal CodeRanges.intersection(a, b), C.intersection(a, b), message
    assert_equal CodeRanges.difference(a, b), C.difference(a, b), message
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
      codes = Array.new(random.rand(1..3)) { random.rand(0x60) }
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
      error = assert_raises(Naraku::Compiler::PatternError, message) { C.class_set(nodes, keys, fold_classes, ignore_case) }
      assert_equal [ruby.code, ruby.offset, ruby.length], [error.code, error.offset, error.length], message
    else
      assert_equal [ruby.singles, ruby.sequences], C.class_set(nodes, keys, fold_classes, ignore_case), message
    end
  end

  def record_class_sets
    Thread.current[:naraku_class_sets] = []
    yield
    Thread.current[:naraku_class_sets]
  ensure
    Thread.current[:naraku_class_sets] = nil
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
    Naraku::Regexp.new(pattern.bytes, pattern.encoding, fixed_encoding: pattern.fixed_encoding,
                                                        no_encoding: pattern.no_encoding, **pattern.options)
  rescue Naraku::ParseError, Naraku::IncompatibleEncoding, NotImplementedError
    nil
  end
end
