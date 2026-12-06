# frozen_string_literal: true

require_relative 'test_helper'

# The API of the extension is defined in Ruby (`lib/`) on the functions of
# `Naraku::C`: the modules and the classes of the API have no method in C, and
# no method of a name `_name` (as the methods in C that the methods in Ruby
# wrapped were named). What C defines of them is their data: the classes that
# hold the data of C, how their objects are allocated, and the constants of
# the encodings.
class ApiInRubyTest < Minitest::Test
  LIB = File.expand_path('../../lib', __dir__)

  # The modules and the classes of the API: the ones of `Naraku` out of
  # `Naraku::C` and `Naraku::Internal` (the functions of the C API and of the
  # internal headers, which are defined in C).
  def self.modules_in(mod)
    inner = mod.constants(false).map { mod.const_get(it) }.select { it.is_a?(Module) && it.name.start_with?("#{mod.name}::") }
    [mod, *(inner - [Naraku::C, Naraku::Internal]).flat_map { modules_in(it) }]
  end

  API = modules_in(Naraku).freeze

  # The classes of the API that C defines, to hold the data of C.
  CLASSES_OF_DATA = [Naraku::Encoding, Naraku::Encoding::HeadCache, Naraku::Parser].freeze

  # The methods of a module or a class by themselves, of all the
  # visibilities: `[label, method]` of its singleton methods and of its
  # instance methods.
  def methods_of(mod)
    names = ->(target) { target.instance_methods(false) + target.private_instance_methods(false) }
    names.call(mod.singleton_class).map { ["#{mod.name}.#{it}", mod.method(it)] } +
      names.call(mod).map { ["#{mod.name}##{it}", mod.instance_method(it)] }
  end

  # The methods that `Data.define` gives to a class and to its objects (the
  # members, and the methods of the class as `new` and `members`).
  def given_by_data?(mod, label)
    return false unless mod.is_a?(Class) && mod < Data

    given = Data.define.singleton_class.instance_methods(false).map { "#{mod.name}.#{it}" } + mod.members.map { "#{mod.name}##{it}" }
    given.include?(label)
  end

  def test_modules_and_classes_of_the_api
    assert_equal %w[
      Naraku Naraku::CaseFold Naraku::Encoding Naraku::Encoding::HeadCache Naraku::Error Naraku::ErrorCode
      Naraku::ParseError Naraku::Parser Naraku::WarningCode
    ], API.map(&:name).sort
  end

  def test_no_method_is_defined_in_c
    API.each do |mod|
      methods = methods_of(mod).reject { |label, _| given_by_data?(mod, label) }
      refute_empty methods, mod.name unless [Naraku::ErrorCode, Naraku::WarningCode].include?(mod)
      methods.each do |label, method|
        location = method.source_location
        refute_nil location, "#{label} is defined in C"
        assert location.first.start_with?("#{LIB}/"), "#{label} is defined in #{location.first}"
      end
    end
  end

  def test_no_method_of_an_underscore_name
    API.each do |mod|
      assert_empty methods_of(mod).map(&:first).grep(/[.#]_/), mod.name
    end
  end

  # The constants that C defines in the modules and the classes of the API:
  # the classes of the data, `Naraku::C`, `Naraku::Internal`, and the
  # encodings.
  def test_constants_in_c_are_the_encodings
    in_ruby = ->(mod, name) { mod.const_source_location(name, false).first.to_s.start_with?("#{LIB}/") }
    in_c = API.flat_map do |mod|
      mod.constants(false).reject { in_ruby.call(mod, it) }.map { [mod, it, mod.const_get(it)] }
    end
    encodings, others = in_c.partition { |_, _, value| value.is_a?(Naraku::Encoding) }
    assert_equal [Naraku::C, Naraku::Internal, *CLASSES_OF_DATA].sort_by(&:name), others.map(&:last).sort_by(&:name)
    assert_equal [Naraku::Encoding], encodings.map(&:first).uniq
    assert_operator encodings.size, :>=, 98
    # An encoding has its name, and no other data in Ruby.
    assert_equal [[:@name]], encodings.map { |_, _, encoding| encoding.instance_variables - [:@c_scheme] }.uniq
  end

  # The objects of the classes of the data are allocated in C, and nothing
  # more: `Naraku::Encoding` has no objects but its constants.
  def test_allocation
    assert_raises(TypeError) { Naraku::Encoding.allocate }
    assert_raises(TypeError) { Naraku::Encoding.new }
    assert_instance_of Naraku::Parser, Naraku::Parser.allocate
    assert_instance_of Naraku::Encoding::HeadCache, Naraku::Encoding::HeadCache.allocate
    # An object that only `allocate` made is refused, not read.
    assert_raises(ArgumentError) { Naraku::Parser.allocate.parse }
    cache = Naraku::Encoding::HeadCache.allocate
    assert_equal 0, cache.filled_to
    assert_raises(TypeError) { Naraku::Encoding::SHIFT_JIS.char_head_cached(cache, 0) }
  end
end
