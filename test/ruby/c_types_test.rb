# frozen_string_literal: true

require 'rbs'
require 'rbs/test'
require_relative 'test_helper'
require_relative '../../rakelib/generators/c_ext'

class CTypesTest < Minitest::Test
  PATTERNS = [
    'abc', '(?i)a', '[a-z&&[^b]]', '\w\d\p{Alpha}\N{LATIN SMALL LETTER A}', '.\R\X\K', '(a)\1\g<1>\g<0>',
    '(?<n>b)\k<n>\g<n>\k<n+1>', '(?=a)(?!b)(?<=c)(?<!d)^$\A\z\Z\G\b\B\y\Y', 'a*b+?c{2,3}+d{4}', '(?:x)(?>y)(?~z)',
    '(a)(?(1)a|b)', '(?<n>c)(?(<n>)c|)', 'a|b|', '()', '(?<x>)\g<x>', '[\N{LATIN SMALL LETTER A}-z]',
    '[a-\N{LATIN SMALL LETTER Z}]', '[[:alpha:]\p{L}[^x]\w]', '(*class_sets)[[a-z]--[b]]', '(*class_sets)[[a-z]~~[c]]',
    '(*class_sets)[[a-z]&&[c]]', '[\q{ab|c}]'
  ].freeze

  def setup
    aliases = Generators::CExt.ruby_type_aliases.map { |name, (_, type)| "    type #{name} = #{type}" }
    source = "module Naraku\n  module C\n#{aliases.join("\n")}\n  end\nend\n"
    env = RBS::Environment.from_loader(RBS::EnvironmentLoader.new)
    buffer = RBS::Buffer.new(name: 'naraku_c.rbs', content: source)
    _, directives, declarations = RBS::Parser.parse_signature(buffer)
    env.add_source(RBS::Source::RBS.new(buffer, directives, declarations))
    builder = RBS::DefinitionBuilder.new(env: env.resolve_type_names)
    @check = RBS::Test::TypeCheck.new(self_class: Object, builder:, sample_size: 1 << 20, unchecked_classes: [], instance_class: Object,
                                      class_class: Class)
  end

  def assert_type(name, value)
    assert @check.value(value, RBS::Parser.parse_type("::Naraku::C::#{name}")), "#{value.inspect} is not a #{name}"
  end

  def test_types_of_the_nodes
    enc = Naraku::Encoding::UTF_8
    options = Naraku.const_get(:Parsing).options(enc, character_names: true, string_escapes: true)
    PATTERNS.each do |pattern|
      error, result = Naraku::C.parse(pattern.dup.force_encoding(Encoding::UTF_8), enc.c_encoding, options)
      assert_equal Naraku::C::SUCCESS, error[:error], pattern
      assert_type('node_t', Naraku::C.node_t(Naraku::C.parse_result_root(result)))
    end
    refute @check.value({ type: 0 }, RBS::Parser.parse_type('::Naraku::C::node_t'))
  end

  def test_types_of_the_other_readers
    assert_type('encoding_t', Naraku::C.encoding_t(Naraku::Encoding::UTF_8.c_encoding))
    head_cache = Naraku::C::HeadCache.allocate
    Naraku::C.head_cache_init(head_cache, 4)
    assert_type('head_cache_t', Naraku::C.head_cache_t(head_cache))
    grapheme_cache = Naraku::C::GraphemeCache.allocate
    Naraku::C.grapheme_cache_init(grapheme_cache, 4)
    assert_type('grapheme_cache_t', Naraku::C.grapheme_cache_t(grapheme_cache))
  end
end
