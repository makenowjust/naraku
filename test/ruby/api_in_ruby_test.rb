# frozen_string_literal: true

require_relative 'test_helper'

class ApiInRubyTest < Minitest::Test
  LIB = File.expand_path('../../lib', __dir__)

  NARAKU = ObjectSpace.each_object(Module).select { it.name == 'Naraku' || it.name&.start_with?('Naraku::') }.sort_by(&:name).freeze

  IN_C, API = NARAKU.partition { it.name.match?(/\ANaraku::(C|Compiler::Runtime|Internal)(::|\z)/) }.map(&:freeze)

  REOPENED = [Naraku::C::Error].freeze

  def in_lib?(location) = location&.first.to_s.start_with?("#{LIB}/")

  # A constant defined in C is at no line of the extension.
  def in_extension?(location) = location.first.to_s.match?(/naraku\.\w+\z/) && !location.first.end_with?('.rb') && location.last.zero?

  def methods_of(mod)
    names = ->(target) { target.instance_methods(false) + target.private_instance_methods(false) }
    names.call(mod.singleton_class).map { ["#{mod.name}.#{it}", mod.method(it)] } +
      names.call(mod).map { ["#{mod.name}##{it}", mod.instance_method(it)] }
  end

  def given_by_data?(mod, label)
    return false unless mod.is_a?(Class) && (mod < Data || mod < Struct)

    base = mod < Data ? Data.define : Struct.new(:member)
    given = base.singleton_class.instance_methods(false).map { "#{mod.name}.#{it}" } +
            mod.members.flat_map { ["#{mod.name}##{it}", "#{mod.name}##{it}="] }
    given.include?(label)
  end

  def location_of(mod)
    outer, _, name = mod.name.rpartition('::')
    (outer.empty? ? Object : Object.const_get(outer)).const_source_location(name, false)
  end

  def test_modules_and_classes_of_the_api
    assert_equal %w[Naraku::C Naraku::C::Encoding Naraku::C::EncodingCache Naraku::C::Error Naraku::C::GraphemeCache Naraku::C::HeadCache
                    Naraku::C::MatchIter Naraku::C::Node Naraku::C::ParseResult Naraku::C::Pattern Naraku::C::PrismEncoding
                    Naraku::C::Program Naraku::Compiler::Runtime Naraku::Internal Naraku::Internal::Compiler Naraku::Internal::Engine
                    Naraku::Internal::Engine::MatchState], IN_C.map(&:name)
    assert_includes API, Naraku
    assert_operator API.size, :>, 50
    %w[Naraku::Encoding Naraku::Scheme Naraku::Scheme::Char Naraku::Node Naraku::Node::Capture Naraku::ClassExpr::Range Naraku::ParseResult
       Naraku::PatternLimits Naraku::MatchLimits Naraku::ParserWarning Naraku::ParseError Naraku::ErrorCode Naraku::Parsing].each do |name|
      assert_includes API.map(&:name), name
    end
  end

  def test_no_module_or_class_of_the_api_is_defined_in_c
    (API - [Naraku]).each { assert in_lib?(location_of(it)), "#{it.name} is defined at #{location_of(it).inspect}" }
    IN_C.each { assert in_extension?(location_of(it)), "#{it.name} is defined at #{location_of(it).inspect}" }
  end

  def test_no_method_of_the_api_is_defined_in_c
    methods = API.flat_map { |mod| methods_of(mod).reject { |label, _| given_by_data?(mod, label) } }
    assert_operator methods.size, :>, 80
    assert_includes methods.map(&:first), 'Naraku.parse'
    assert_includes methods.map(&:first), 'Naraku::Scheme#next'
    methods.each do |label, method|
      refute_nil method.source_location, "#{label} is defined in C"
      assert in_lib?(method.source_location), "#{label} is defined in #{method.source_location.first}"
    end
  end

  def test_no_method_of_naraku_c_is_defined_in_ruby
    methods = IN_C.flat_map { methods_of(it) }
    assert_operator methods.size, :>, 50
    methods.each do |label, method|
      next if REOPENED.any? { label.start_with?("#{it.name}.", "#{it.name}#") } && in_lib?(method.source_location)

      assert_nil method.source_location, "#{label} is defined in Ruby"
    end
    assert_nil Naraku::C::Error.instance_method(:code).source_location
    assert in_lib?(Naraku::Error.method(:from_code).source_location)
  end

  def test_no_method_of_an_underscore_name
    NARAKU.each do |mod|
      assert_empty methods_of(mod).map(&:first).grep(/[.#]_/), mod.name
    end
  end

  def test_no_constant_of_the_api_is_defined_in_c
    in_c = API.flat_map do |mod|
      mod.constants(false).reject { in_lib?(mod.const_source_location(it, false)) }.map { "#{mod.name}::#{it}" }
    end
    assert_equal %w[Naraku::C Naraku::Compiler::Runtime Naraku::Internal], in_c.sort
    IN_C.each do |mod|
      mod.constants(false).each do |name|
        location = mod.const_source_location(name, false)
        next if REOPENED.include?(mod) && in_lib?(location)

        assert in_extension?(location), "#{mod.name}::#{name} is defined at #{location.inspect}"
      end
    end
  end

  def test_no_class_of_the_api_holds_data_of_c
    API.grep(Class).each do |klass|
      next if klass <= Exception || klass < Data

      assert_equal klass, klass.allocate.class, klass.name
      assert_empty klass.allocate.instance_variables, klass.name
    end
    assert_raises(TypeError) { Naraku::C::Encoding.allocate }
    assert_raises(TypeError) { Naraku::C::PrismEncoding.allocate }
    assert_raises(TypeError) { Naraku::C::Node.allocate }
    assert_raises(TypeError) { Naraku::C::EncodingCache.allocate }
    assert_raises(TypeError) { Naraku::C::ParseResult.allocate }
    assert_instance_of Naraku::C::HeadCache, Naraku::C::HeadCache.allocate
    assert_instance_of Naraku::C::GraphemeCache, Naraku::C::GraphemeCache.allocate
    assert_raises(TypeError) { Naraku::C::Pattern.allocate }
    assert_raises(TypeError) { Naraku::C::MatchIter.allocate }
    assert_raises(TypeError) { Naraku::Internal::Engine::MatchState.allocate }
    assert_instance_of Naraku::C::Program, Naraku::C::Program.allocate
  end

  def test_members_of_true_or_false_are_questions
    members = API.select { it.is_a?(Class) && it < Data }.flat_map(&:members)
    assert_empty members.grep(/\A(is|not)_/)
    assert_equal %i[allows_newline? ascii_only? class_sets? has_depth? has_flags? has_max? has_name? has_named_captures? ignore_case?
                    modified? no_room? positive? string_escapes?], members.grep(/\?\z/).uniq.sort

    utf8 = Naraku::Encoding::UTF_8
    pattern = '(*string_escapes)(?<a>[a\d[:alpha:]\p{L}\q{ab}&&[^b]]\p{L}+?.\w\b\k<a+0>(?(<a>)x|y)\g<a>)(?i:z)'
    result = Naraku.parse(pattern, utf8)
    objects = [result, Naraku.parse_light(pattern, utf8), utf8.case_map(:upcase, 'a'), utf8.normalize(:nfc, 'a')]
    nodes = [result.tree]
    nodes.each { nodes.concat(it.child_nodes) }
    exprs = nodes.grep(Naraku::Node::CharClass).map(&:expr)
    exprs.each { exprs.concat(it.child_exprs) }
    assert_operator (nodes + exprs).map(&:class).uniq.size, :>, 20
    (objects + nodes + exprs).each do |object|
      object.to_h.each do |name, value|
        assert_equal name.end_with?('?'), [true, false].include?(value), "#{object.class}##{name}"
      end
    end
  end

  def test_encodings_wrap_the_encodings_of_c
    names = Naraku::C::Encoding.constants.sort
    assert_operator names.size, :>=, 98
    encodings = Naraku::Encoding.constants.select { Naraku::Encoding.const_get(it).is_a?(Naraku::Encoding) }
    assert_equal names, encodings.sort
    names.each do |name|
      encoding = Naraku::Encoding.const_get(name)
      assert_same Naraku::C::Encoding.const_get(name), encoding.c_encoding, name
      assert_instance_of Naraku::C::Encoding, encoding.c_encoding
      assert_kind_of String, encoding.name
      assert_predicate encoding, :frozen?
    end
    assert_equal names.size, names.map { Naraku::Encoding.const_get(it).name }.uniq.size
    assert_raises(NoMethodError) { Naraku::Encoding.new(Naraku::C::Encoding::UTF_8, 'UTF-8') }
    assert_raises(TypeError) { Naraku::C.encoding_t(Naraku::Encoding::UTF_8) }
  end
end
