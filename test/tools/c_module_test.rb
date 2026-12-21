# frozen_string_literal: true

require 'minitest/autorun'
require 'stringio'

require_relative '../../rakelib/generators/internal_bindings'
require_relative '../../rakelib/generators/ruby_api_doc'
require_relative '../../rakelib/translated_files'
require_relative '../../rakelib/kikyo/project'

class CModuleTest < Minitest::Test
  ApiDoc = Generators::ApiDoc
  MODEL = Generators::RubyApiDoc.read

  UNBOUND_VARIABLES = {
    'a table for the inline versions of the functions' => %w[
      nk_scheme_utf_8_trans nk_scheme_utf_8_width nk_scheme_shift_jis_first_bytes nk_scheme_shift_jis_second_bytes
    ],
  }.freeze

  ONIGMO_HEADERS = %w[naraku_onigmo.h naraku_oniguruma.h].freeze

  VARIABLES = {
    'nk_encoding_' => %w[Naraku::C::Encoding define_encoding],
    'nk_prism_encoding_' => %w[Naraku::C::PrismEncoding define_prism_encoding],
  }.freeze

  def self.clang? = system(ApiDoc::CLANG, '--version', out: File::NULL, err: File::NULL)

  def self.declarations(headers)
    @declarations ||= {}
    @declarations[headers] ||= begin
      entries = if headers == 'public'
                  ApiDoc.groups.flat_map(&:entries).reject { ONIGMO_HEADERS.include?(it.file) }
                else
                  tree, macros, = ApiDoc.parse([*ApiDoc.public_headers, *ApiDoc.internal_headers])
                  ApiDoc.entries_of(ApiDoc.public_headers - ONIGMO_HEADERS + ApiDoc.internal_headers, tree, macros)
                end
      by_kind = entries.group_by(&:kind).transform_values { |list| list.map(&:name) }
      enumerations = entries.select { it.kind == :type }.to_h { [it.name, it.fields.select { |_, value, _| value }.map(&:first)] }
      by_kind.merge(enumerations: enumerations.reject { |_, enumerators| enumerators.empty? })
    end
  end

  def setup
    skip "#{ApiDoc::CLANG} is not found (the declarations of the headers are read with it)" unless CModuleTest.clang?
  end

  def declarations = CModuleTest.declarations('public')

  def c = MODEL.namespaces.fetch('Naraku::C')

  # The class methods named as a type read the fields of the type instead.
  def functions = c.class_methods.map(&:name).reject { it.end_with?('_t') }

  def readers = c.class_methods.map(&:name).select { it.end_with?('_t') }

  def test_generated_bindings_match_the_headers
    { adapters: 'h', bindings: 'c', limits: 'c' }.each do |name, extension|
      out = StringIO.new
      Generators::CExt.public_send(name, out)
      assert_equal File.read(File.expand_path("../../ext/naraku/#{name}.#{extension}", __dir__)), out.string
    end
  end

  def test_generated_internal_bindings_match_the_headers
    %w[compiler engine internal].each do |name|
      out = StringIO.new
      Generators::InternalBindings.emit(out, name)
      callbacks = out.string.scan(/rb_define_module_function\(\s*m(?:Compiler|Engine|Runtime|Internal),\s*"\w+",\s*(c_internal_\w+)/).flatten
      definitions = out.string.scan(/^static VALUE\s+(c_internal_\w+)\(/).flatten
      refute_empty callbacks
      assert_empty callbacks - definitions
      assert_equal File.read(File.expand_path("../../ext/naraku/#{name}_bindings.h", __dir__)), out.string
    end
  end

  def test_functions_are_functions_of_the_c_api
    refute_empty functions
    assert_empty(functions.reject { declarations[:function].include?("nk_#{it}") })
    c.class_methods.reject { it.name.end_with?('_t') }.each do |entry|
      assert_includes entry.c_names, "nk_#{entry.name}", "Naraku::C.#{entry.name}"
    end
  end

  def test_readers_are_types_of_the_c_api
    assert_equal %w[encoding_t grapheme_cache_t head_cache_t node_t], readers
    types = declarations[:type].map { it.delete_prefix('struct ').delete_prefix('union ') }
    assert_empty(readers.reject { types.include?("nk_#{it}") })
  end

  def test_constants_are_constants_of_the_c_api
    enumerators = declarations[:enumerations].values.flatten
    names = c.constants.map(&:name)
    assert_operator names.size, :>, 100
    assert_empty(names.reject { declarations[:macro].include?("NK_#{it}") || enumerators.include?("NK_#{it}") })
  end

  def test_enumerations_are_whole
    names = c.constants.map(&:name)
    declarations[:enumerations].each do |type, enumerators|
      bound, unbound = enumerators.partition { names.include?(it.delete_prefix('NK_')) }
      assert_empty unbound, "the enumerators of #{type} that are not in Naraku::C" unless bound.empty?
    end
  end

  def test_all_public_enumerators_are_bound
    constants = c.constants.map(&:name)
    Generators::CExt.mapping.headers.enums.each_value do |enum|
      assert_empty enum.enumerators.keys.map { it.delete_prefix('NK_') } - constants, enum.name
    end
  end

  def test_functions_of_the_c_api_are_bound_or_listed
    headers = Generators::CExt.mapping.headers
    unbound = headers.functions.keys.select { headers.annotations(it).key?('skip') }
    assert_equal functions.sort, Generators::CExt.entries.map { it[1] }.sort
    assert_equal unbound.uniq, unbound
    bound = functions.map { "nk_#{it}" }
    assert_empty unbound & bound, 'the functions that are bound and listed as not bound'
    assert_empty unbound - declarations[:function], 'the listed functions that are not of the C API'
    assert_empty declarations[:function] - bound - unbound,
                 'the functions of the C API that Naraku::C does not have: bind them or use @kikyo skip with the reason'
  end

  def test_variables_of_the_c_api_are_constants_or_listed
    unbound = UNBOUND_VARIABLES.values.flatten
    constants = VARIABLES.flat_map do |prefix, (path, definer)|
      MODEL.namespaces.fetch(path).constants.select { it.family&.definer == definer }.map { "#{prefix}#{it.name.downcase}" }
    end
    assert_empty unbound & constants
    assert_empty constants - declarations[:variable], 'the constants that are not variables of the C API'
    assert_empty declarations[:variable] - constants - unbound,
                 'the variables of the C API that are not constants: define them, or list them in UNBOUND_VARIABLES with the reason'
    assert_empty unbound - declarations[:variable], 'the listed variables that are not of the C API'
  end

  def internal = MODEL.namespaces.fetch('Naraku::Internal')

  def compiler_internal = MODEL.namespaces.fetch('Naraku::Internal::Compiler')
  def engine_internal = MODEL.namespaces.fetch('Naraku::Internal::Engine')
  def runtime = MODEL.namespaces.fetch('Naraku::Compiler::Runtime')

  def c_methods(mod) = mod.definitions.values.select { it.kind == :class_method && it.origin == :c }.map(&:name)

  def internal_names
    [compiler_internal, engine_internal, runtime].flat_map { c_methods(it) }
  end

  def internal_functions = internal_names.reject { it.end_with?('_t') }

  def internal_readers = internal_names.select { it.end_with?('_t') }

  def test_internal_functions_are_functions_of_the_internal_headers
    assert internal.hidden
    assert_empty c_methods(internal)
    assert compiler_internal.hidden
    assert engine_internal.hidden
    assert runtime.hidden
    assert_equal internal_names.uniq, internal_names
    refute_empty internal_functions
    functions = CModuleTest.declarations('internal')[:function]
    assert_empty(internal_functions.reject { functions.include?("ink_#{it}") })
    assert_empty(internal_functions.select { declarations[:function].include?("ink_#{it}") })
  end

  def self.translation
    Dir.chdir(File.expand_path('../..', __dir__)) { Generators::CompilerC.translate(CompilerTranslation::FILES) }
  end

  def test_compiler_bindings_are_only_exposed_to_ruby_callers
    translation = CModuleTest.translation
    refute_includes translation.program.c_modules.map(&:name), compiler_internal.path
    exports = translation.c_ext_exports.map { it.c_name.delete_prefix('ink_') }
    refute_empty exports
    assert_empty (exports + Generators::InternalBindings::COMPILER_CALLS.keys) - c_methods(compiler_internal)
    assert_includes translation.program.c_modules.map(&:name), runtime.path
  end

  def self.compiler_calls
    calls = {}
    Kikyo::IR.walk(translation.functions.map(&:body)) { calls[it.function.name] ||= it.function if it.is_a?(Kikyo::IR::CCall) }
    calls.values
  end

  def self.params_of(entry) = entry.parameters&.map { it.last.to_s }

  def test_functions_of_the_compiler_have_the_shape_of_the_rule
    calls = CModuleTest.compiler_calls
    refute_empty calls
    assert_equal calls.map(&:name).grep(/^ink_/).sort, c_methods(runtime).map { "ink_#{it}" }.sort
    calls.each do |signature|
      name = signature.name
      namespace, prefix = name.start_with?('ink_') ? [runtime, 'ink_'] : [c, 'nk_']
      entry = namespace.definitions.values.find { it.kind == :class_method && it.name == name.delete_prefix(prefix) }
      refute_nil entry, "the function of #{name} in Ruby"
      assert_equal signature.inputs.size, entry.arity, "the arguments of #{name}"
      names = CModuleTest.params_of(entry)
      refute_nil names, "the signature of #{name}"
      signature.inputs.each_with_index do |input, i|
        # A String of bytes is named as its pointer, or as the bytes.
        next if input.kind == :bytes

        assert_equal input.params.first.name, names[i], "the argument #{i} of #{name}"
      end
    end
  end

  def test_internal_readers_are_types_of_the_internal_headers
    assert_equal %w[program_t], internal_readers
    types = CModuleTest.declarations('internal')[:type].map { it.delete_prefix('struct ').delete_prefix('union ') }
    assert_empty(internal_readers.reject { types.include?("ink_#{it}") || types.include?("nk_#{it}") })
  end
end
