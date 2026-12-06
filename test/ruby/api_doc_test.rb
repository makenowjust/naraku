# frozen_string_literal: true

require_relative 'test_helper'
require_relative '../../rakelib/generators/ruby_api_doc'

# The documentation of the API of the extension (docs/api/ruby, by
# rakelib/generators/ruby_api_doc.rb) is of the public API that the extension
# has when it is loaded: the generator reads the sources, and these tests ask
# Ruby.
class ApiDocTest < Minitest::Test
  ROOT = File.expand_path('../..', __dir__)
  MODEL = Generators::RubyApiDoc.read

  # The singleton methods that `Data.define` and `Struct.new` give to a class.
  GIVEN_SINGLETON_METHODS = {
    Data => Data.define.singleton_class.public_instance_methods(false),
    Struct => Struct.new(:member).singleton_class.public_instance_methods(false),
  }.freeze

  # The modules and the classes of `Naraku` that are its public constants.
  def self.modules_in(mod)
    inner = mod.constants(false).map { mod.const_get(it) }.select { it.is_a?(Module) && it.name.start_with?("#{mod.name}::") }
    [mod, *inner.flat_map { modules_in(it) }]
  end

  # The documented ones: not the hidden ones (with `:nodoc:`, or in one with
  # it). A class is in it once, also with another name (`Naraku::Error` of
  # `Naraku::C::Error`).
  MODULES = modules_in(Naraku).uniq.reject { MODEL.namespaces[it.name]&.hidden }.sort_by(&:name).freeze

  def documented(mod) = MODEL.namespaces.fetch(mod.name)

  # The names of the entries of a kind that the sources keep out of the
  # documentation with `:nodoc:`.
  def nodoc(mod, kind) = documented(mod).definitions.values.select { it.kind == kind && it.nodoc }.map(&:name)

  def public_names(names) = names.map(&:to_s).reject { it.start_with?('_') }

  # The public class methods of a module or a class: its own singleton
  # methods, and `new` of a class with its own `initialize` (unless `new` is
  # private).
  def class_methods(mod)
    given = GIVEN_SINGLETON_METHODS.find { |base, _| mod.is_a?(Class) && mod < base }&.last || []
    names = public_names(mod.singleton_class.public_instance_methods(false) - given)
    names << 'new' if mod.is_a?(Class) && mod.private_method_defined?(:initialize, false) && mod.respond_to?(:new)
    (names.uniq - nodoc(mod, :class_method)).sort
  end

  def instance_methods(mod) = (public_names(mod.public_instance_methods(false)) - nodoc(mod, :instance_method)).sort

  # The public constants that are not the modules and the classes in it (a
  # constant that is another name of one is a constant).
  def constants(mod)
    names = mod.constants(false).reject do |name|
      value = mod.const_get(name)
      (MODULES.include?(value) && value.name == "#{mod.name}::#{name}") || MODEL.namespaces.key?("#{mod.name}::#{name}")
    end
    (public_names(names) - nodoc(mod, :constant)).sort
  end

  def test_modules_and_classes
    assert_equal MODULES.map(&:name), MODEL.public_namespaces.map(&:path)
    MODULES.each do |mod|
      assert_equal mod.is_a?(Class) ? :class : :module, documented(mod).kind, mod.name
      next unless mod.is_a?(Class)

      if mod.superclass == Object
        assert_nil documented(mod).superclass, "the superclass of #{mod.name}"
      else
        assert_equal mod.superclass.name, documented(mod).superclass, "the superclass of #{mod.name}"
      end
    end
  end

  def test_class_methods
    MODULES.each do |mod|
      assert_equal class_methods(mod), documented(mod).class_methods.map(&:name), "the class methods of #{mod.name}"
    end
  end

  def test_instance_methods
    MODULES.each do |mod|
      assert_equal instance_methods(mod), documented(mod).instance_methods.map(&:name), "the instance methods of #{mod.name}"
    end
  end

  def test_constants
    MODULES.each do |mod|
      assert_equal constants(mod), documented(mod).constants.map(&:name), "the constants of #{mod.name}"
    end
  end

  # No method of the extension itself (`_name`) and no private method is documented.
  def test_no_hidden_methods
    MODULES.each do |mod|
      entries = [*documented(mod).class_methods, *documented(mod).instance_methods]
      assert_empty entries.map(&:name).grep(/\A_/), mod.name
      assert_empty documented(mod).instance_methods.map { it.name.to_sym } & mod.private_instance_methods(false), mod.name
      assert_empty documented(mod).class_methods.reject { it.origin == :initialize }.map { it.name.to_sym } &
                   mod.singleton_class.private_instance_methods(false), mod.name
    end
  end

  # For example, a private method, a method out of the documentation
  # (`:nodoc:`), a private class method, and a module out of the
  # documentation.
  def test_examples_of_hidden_methods
    assert_includes Naraku::Encoding.private_instance_methods(false), :char_prop
    refute_includes documented(Naraku::Encoding).instance_methods.map(&:name), 'char_prop'
    assert_includes Naraku::Encoding.public_instance_methods(false), :prism_encoding
    refute_includes documented(Naraku::Encoding).instance_methods.map(&:name), 'prism_encoding'
    assert_includes Naraku::ParseError.private_instance_methods(false), :build_message
    refute_includes documented(Naraku::ParseError).instance_methods.map(&:name), 'build_message'
    assert_includes Naraku::Encoding.singleton_class.private_instance_methods(false), :new
    assert_empty(documented(Naraku::Encoding).class_methods.map(&:name) & %w[new])
    assert_includes Naraku.constants, :Internal
    refute_includes MODULES, Naraku::Internal
    refute_includes Naraku.constants, :Parsing
    assert MODEL.namespaces.fetch('Naraku::Parsing').hidden
  end

  # `Naraku::Error` is another name of `Naraku::C::Error`, which Ruby
  # reopens: the page of the class has the methods of both, and the constant
  # is described.
  def test_class_of_c_reopened_in_ruby
    assert_same Naraku::C::Error, Naraku::Error
    error = documented(Naraku::C::Error)
    assert_equal %w[from_code], error.class_methods.map(&:name)
    assert_equal %w[category code], error.instance_methods.map(&:name)
    assert_equal :c, error.definitions.fetch([:instance_method, 'code']).origin
    assert error.definitions.fetch([:instance_method, 'code']).doc
    assert error.doc
    assert documented(Naraku).definitions.fetch([:constant, 'Error']).doc
    assert_equal 'Naraku::C::Error', documented(Naraku::ParseError).superclass
  end

  # A class of `Data` is documented with its members, each with its
  # description.
  def test_members_of_data
    data = MODULES.select { it.is_a?(Class) && it < Data }
    assert_operator data.size, :>, 40
    data.each do |mod|
      members = documented(mod).instance_methods.select { it.origin == :member }
      assert_equal (mod.members.map(&:to_s) & public_names(mod.public_instance_methods(false))).sort, members.map(&:name), mod.name
      members.each { refute_empty it.doc.to_s, "the description of #{mod.name}##{it.name}" }
    end
  end

  # The signature of a method written from its definition is the one of the
  # method: the parameters of a method in Ruby, and the number of the
  # arguments of a method in C.
  def test_signatures
    MODULES.each do |mod|
      [*documented(mod).class_methods, *documented(mod).instance_methods].each do |entry|
        method = if entry.origin == :initialize
                   mod.instance_method(:initialize)
                 else
                   entry.kind == :class_method ? mod.method(entry.name) : mod.instance_method(entry.name)
                 end
        label = "#{mod.name}#{entry.kind == :class_method ? '.' : '#'}#{entry.name}"
        if entry.origin == :c
          assert_equal entry.arity, method.arity, "the number of the arguments of #{label}"
        elsif %i[def initialize].include?(entry.origin) && entry.parameters
          assert_equal entry.parameters, method.parameters, "the parameters of #{label}"
        end
      end
    end
  end

  # The pages in the repository have a section for each public method, and
  # there is a page for each module and class.
  def test_pages
    pages = MODULES.to_h { [it, File.join(ROOT, 'docs/api', Generators::RubyApiDoc.page_path(it.name))] }
    index = File.join(ROOT, 'docs/api/ruby/README.md')
    assert_equal [*pages.values, index].to_set, Dir[File.join(ROOT, 'docs/api/ruby/**/*.md')].to_set
    pages.each do |mod, page|
      expected = class_methods(mod).map { ".#{it}" } + instance_methods(mod).map { "##{it}" }
      assert_equal expected, File.read(page).scan(/^### `([.#][^`]+)`$/).flatten, "the methods of #{page} (run `rake generate`)"
      assert_includes File.read(index), "| [#{mod.name}](", "#{mod.name} in the index (run `rake generate`)"
    end
  end
end
