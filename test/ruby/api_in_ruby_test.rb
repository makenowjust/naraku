# frozen_string_literal: true

require_relative 'test_helper'

# The API of the extension is defined in Ruby (`lib/`) on the functions of
# `Naraku::C`: C defines nothing out of `Naraku::C` and `Naraku::Internal`
# (no module, no class, no method and no constant), and Ruby defines nothing
# in them. The classes that hold the data of C are the ones of `Naraku::C`.
class ApiInRubyTest < Minitest::Test
  LIB = File.expand_path('../../lib', __dir__)

  # The modules and the classes of `Naraku`, the private ones too.
  NARAKU = ObjectSpace.each_object(Module).select { it.name == 'Naraku' || it.name&.start_with?('Naraku::') }.sort_by(&:name).freeze

  # The ones of the functions of the C API and of the internal headers, which
  # C defines, and the ones of the API, which Ruby defines.
  IN_C, API = NARAKU.partition { it.name.match?(/\ANaraku::(C|Internal)(::|\z)/) }.map(&:freeze)

  # The classes of C that Ruby reopens for the API, with the methods and the
  # constants that it adds: `Naraku::C::Error`, the errors that the functions
  # of `Naraku::C` raise, which the API names `Naraku::Error`.
  REOPENED = [Naraku::C::Error].freeze

  def in_lib?(location) = location&.first.to_s.start_with?("#{LIB}/")

  # Whether a constant is defined in C: at no line of the extension.
  def in_extension?(location) = location.first.to_s.match?(/naraku\.\w+\z/) && !location.first.end_with?('.rb') && location.last.zero?

  # The methods of a module or a class by themselves, of all the
  # visibilities: `[label, method]` of its singleton methods and of its
  # instance methods.
  def methods_of(mod)
    names = ->(target) { target.instance_methods(false) + target.private_instance_methods(false) }
    names.call(mod.singleton_class).map { ["#{mod.name}.#{it}", mod.method(it)] } +
      names.call(mod).map { ["#{mod.name}##{it}", mod.instance_method(it)] }
  end

  # The methods that `Data.define` and `Struct.new` give to a class and to
  # its objects (the members, their writers of a Struct, and the methods of
  # the class as `new` and `members`).
  def given_by_data?(mod, label)
    return false unless mod.is_a?(Class) && (mod < Data || mod < Struct)

    base = mod < Data ? Data.define : Struct.new(:member)
    given = base.singleton_class.instance_methods(false).map { "#{mod.name}.#{it}" } +
            mod.members.flat_map { ["#{mod.name}##{it}", "#{mod.name}##{it}="] }
    given.include?(label)
  end

  # Where a module or a class is defined: where its name is, in the module
  # around it.
  def location_of(mod)
    outer, _, name = mod.name.rpartition('::')
    (outer.empty? ? Object : Object.const_get(outer)).const_source_location(name, false)
  end

  def test_modules_and_classes_of_the_api
    assert_equal %w[Naraku::C Naraku::C::Encoding Naraku::C::EncodingCache Naraku::C::Error Naraku::C::GraphemeCache Naraku::C::HeadCache
                    Naraku::C::Node Naraku::C::Parser Naraku::C::PrismEncoding Naraku::Internal Naraku::Internal::MatchingState
                    Naraku::Internal::Program], IN_C.map(&:name)
    assert_includes API, Naraku
    assert_operator API.size, :>, 50
    # For example, an encoding, a node of a tree, an error, and a private module.
    %w[Naraku::Encoding Naraku::Encoding::Char Naraku::Node Naraku::Node::Capture Naraku::ClassExpr::Range Naraku::ParseResult
       Naraku::PatternLimits Naraku::Warning Naraku::ParseError Naraku::ErrorCode Naraku::Parsing].each do |name|
      assert_includes API.map(&:name), name
    end
  end

  def test_no_module_or_class_of_the_api_is_defined_in_c
    (API - [Naraku]).each { assert in_lib?(location_of(it)), "#{it.name} is defined at #{location_of(it).inspect}" }
    # `Naraku` is of both: the extension defines it first, for `Naraku::C`.
    IN_C.each { assert in_extension?(location_of(it)), "#{it.name} is defined at #{location_of(it).inspect}" }
  end

  def test_no_method_of_the_api_is_defined_in_c
    methods = API.flat_map { |mod| methods_of(mod).reject { |label, _| given_by_data?(mod, label) } }
    assert_operator methods.size, :>, 80
    assert_includes methods.map(&:first), 'Naraku.parse'
    assert_includes methods.map(&:first), 'Naraku::Encoding#next_char'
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

  # The constants of the API are defined in Ruby, but `Naraku::C` and
  # `Naraku::Internal` themselves; the ones of `Naraku::C` and of
  # `Naraku::Internal` are defined in C.
  def test_no_constant_of_the_api_is_defined_in_c
    in_c = API.flat_map do |mod|
      mod.constants(false).reject { in_lib?(mod.const_source_location(it, false)) }.map { "#{mod.name}::#{it}" }
    end
    assert_equal %w[Naraku::C Naraku::Internal], in_c.sort
    IN_C.each do |mod|
      mod.constants(false).each do |name|
        location = mod.const_source_location(name, false)
        next if REOPENED.include?(mod) && in_lib?(location)

        assert in_extension?(location), "#{mod.name}::#{name} is defined at #{location.inspect}"
      end
    end
  end

  # No object of the API holds data of C by itself: the classes of the API
  # are the ones of Ruby, and only the classes of `Naraku::C` are the ones of
  # typed data.
  def test_no_class_of_the_api_holds_data_of_c
    API.grep(Class).each do |klass|
      next if klass <= Exception || klass < Data

      # An object of a class of Ruby is a plain object.
      assert_equal klass, klass.allocate.class, klass.name
      assert_empty klass.allocate.instance_variables, klass.name
    end
    assert_raises(TypeError) { Naraku::C::Encoding.allocate }
    assert_raises(TypeError) { Naraku::C::PrismEncoding.allocate }
    assert_raises(TypeError) { Naraku::C::Node.allocate }
    assert_raises(TypeError) { Naraku::C::EncodingCache.allocate }
    assert_instance_of Naraku::C::Parser, Naraku::C::Parser.allocate
    assert_instance_of Naraku::C::HeadCache, Naraku::C::HeadCache.allocate
    assert_instance_of Naraku::C::GraphemeCache, Naraku::C::GraphemeCache.allocate
    assert_instance_of Naraku::Internal::Program, Naraku::Internal::Program.allocate
  end

  # The members of the `Data` of the API that are of true or false are named
  # as questions (`positive?` for `is_positive` of C, `has_max?` for
  # `has_max`), and only they are.
  def test_members_of_true_or_false_are_questions
    members = API.select { it.is_a?(Class) && it < Data }.flat_map(&:members)
    assert_empty members.grep(/\A(is|not)_/)
    assert_equal %i[allows_newline? ascii_only? class_sets? has_depth? has_max? has_name? has_named_captures? ignore_case?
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

  # The encodings of the API are the ones of `Naraku::C`, one of each by the
  # same name, and an encoding has no other data than it and its name.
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
    # There are no other encodings.
    assert_raises(NoMethodError) { Naraku::Encoding.new(Naraku::C::Encoding::UTF_8, 'UTF-8') }
    # An encoding of the API is not an argument of a function of `Naraku::C`.
    assert_raises(TypeError) { Naraku::C.encoding_t(Naraku::Encoding::UTF_8) }
  end
end
