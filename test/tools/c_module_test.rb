# frozen_string_literal: true

require 'minitest/autorun'

require_relative '../../rakelib/generators/ruby_api_doc'
require_relative '../../rakelib/translated_files'
require_relative '../../kikyo/lib/kikyo'

# `Naraku::C`, the module of the extension for the C API, has the functions
# and the constants of the C API by their names: the ones that the generator
# of the documentation of the extension reads from its sources
# (rakelib/generators/ruby_api_doc.rb; test/ruby/api_doc_test.rb checks them
# against the loaded extension), against the declarations of the public
# headers as clang reads them (rakelib/generators/api_doc.rb).
class CModuleTest < Minitest::Test
  ApiDoc = Generators::ApiDoc
  MODEL = Generators::RubyApiDoc.read

  # The functions of the C API without a function of `Naraku::C`, by the
  # reason. A function of the C API is in `Naraku::C` or here: a new function
  # is bound, or listed with its reason.
  UNBOUND_FUNCTIONS = {
    'an inline version for callers in C, which means nothing in Ruby (its answers are those of the function that it ' \
    'inlines, checked by the tests in C)' => %w[
      nk_scheme_utf_8_next_inline nk_scheme_utf_8_length_inline nk_scheme_next_inline nk_scheme_length_inline
      nk_scheme_char_head_inline nk_encoding_grapheme_next_inline
    ],
    'a part of an inline version for callers in C: the function that `nk_scheme_length_inline` calls for the characters ' \
    'that it does not decide, and the inline part of `nk_encoding_grapheme_next_inline` (their answers are those of ' \
    '`nk_scheme_next` and `nk_encoding_grapheme_next`, checked by the tests in C)' => %w[
      nk_scheme_length nk_encoding_grapheme_next_simple
    ],
    'a default value, which the API in Ruby gives by its own default arguments' => %w[
      nk_case_fold_default nk_parser_options_default nk_pattern_limits_default nk_match_limits_default
      nk_match_options_default
    ],
    'the version without a cache of a function that is bound with a cache' => %w[
      nk_encoding_prop_ranges nk_encoding_string_prop_strings
    ],
    'read for each reference of a tree by `Naraku::C.node_t` (`resolved_capture_nums`)' => %w[
      nk_node_get_resolved_capture_nums
    ],
    'not bound yet: the API in Ruby does not use it' => %w[
      nk_prism_encoding_starts_constant nk_prism_error_message
    ],
  }.freeze

  # The variables of the C API that are not a constant of the extension, by
  # the reason.
  UNBOUND_VARIABLES = {
    'a table for the inline versions of the functions' => %w[
      nk_scheme_utf_8_trans nk_scheme_utf_8_width nk_scheme_shift_jis_first_bytes nk_scheme_shift_jis_second_bytes
    ],
  }.freeze

  # The classes that have the variables of the C API of a prefix (the
  # encodings) as constants, and the functions of the extension that define
  # these constants.
  VARIABLES = {
    'nk_encoding_' => %w[Naraku::C::Encoding define_encoding],
    'nk_prism_encoding_' => %w[Naraku::C::PrismEncoding define_prism_encoding],
  }.freeze

  def self.clang? = system(ApiDoc::CLANG, '--version', out: File::NULL, err: File::NULL)

  # The declarations of the headers (`headers` 'public' or 'internal'), by
  # their kinds: the names of the functions, of the types, of the variables
  # and of the macros, and the enumerators by their types.
  def self.declarations(headers)
    @declarations ||= {}
    @declarations[headers] ||= begin
      names = ApiDoc.header_names(headers)
      tree, macros = ApiDoc.parse(names)
      entries = names.flat_map { ApiDoc.entries_of(it, tree, macros) }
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

  # The functions of `Naraku::C`: the ones of the functions of the C API, and
  # the ones named as a type, which read the fields of the data of the type.
  def functions = c.class_methods.map(&:name).reject { it.end_with?('_t') }

  def readers = c.class_methods.map(&:name).select { it.end_with?('_t') }

  def test_functions_are_functions_of_the_c_api
    refute_empty functions
    assert_empty(functions.reject { declarations[:function].include?("nk_#{it}") })
    # A function calls the function of its name.
    c.class_methods.reject { it.name.end_with?('_t') }.each do |entry|
      assert_includes entry.c_names, "nk_#{entry.name}", "Naraku::C.#{entry.name}"
    end
  end

  def test_readers_are_types_of_the_c_api
    assert_equal %w[encoding_t grapheme_cache_t head_cache_t node_t parser_t], readers
    types = declarations[:type].map { it.delete_prefix('struct ').delete_prefix('union ') }
    assert_empty(readers.reject { types.include?("nk_#{it}") })
  end

  def test_constants_are_constants_of_the_c_api
    enumerators = declarations[:enumerations].values.flatten
    names = c.constants.map(&:name)
    assert_operator names.size, :>, 100
    assert_empty(names.reject { declarations[:macro].include?("NK_#{it}") || enumerators.include?("NK_#{it}") })
  end

  # An enumeration of the C API is in `Naraku::C` with all its enumerators, or
  # with none.
  def test_enumerations_are_whole
    names = c.constants.map(&:name)
    declarations[:enumerations].each do |type, enumerators|
      bound, unbound = enumerators.partition { names.include?(it.delete_prefix('NK_')) }
      assert_empty unbound, "the enumerators of #{type} that are not in Naraku::C" unless bound.empty?
    end
  end

  def test_functions_of_the_c_api_are_bound_or_listed
    unbound = UNBOUND_FUNCTIONS.values.flatten
    assert_equal unbound.uniq, unbound
    bound = functions.map { "nk_#{it}" }
    assert_empty unbound & bound, 'the functions that are bound and listed as not bound'
    assert_empty unbound - declarations[:function], 'the listed functions that are not of the C API'
    assert_empty declarations[:function] - bound - unbound,
                 'the functions of the C API that Naraku::C does not have: bind them, or list them in UNBOUND_FUNCTIONS with the reason'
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

  # The functions of `Naraku::Internal`, as those of `Naraku::C`: the ones of
  # the functions of the internal headers, and the ones named as a type, which
  # read the fields of the data of the type.
  def internal_names = internal.definitions.values.select { it.kind == :class_method }.map(&:name)

  def internal_functions = internal_names.reject { it.end_with?('_t') }

  def internal_readers = internal_names.select { it.end_with?('_t') }

  # `Naraku::Internal`, apart from `Naraku::C` and out of the documentation,
  # has the functions of the internal headers: `Naraku::Internal.NAME` is
  # `ink_NAME`, which is not a function of the public headers.
  def test_internal_functions_are_functions_of_the_internal_headers
    assert internal.hidden
    refute_empty internal_functions
    functions = CModuleTest.declarations('internal')[:function]
    assert_empty(internal_functions.reject { functions.include?("ink_#{it}") })
    assert_empty(internal_functions.select { declarations[:function].include?("ink_#{it}") })
  end

  # The signatures (`Kikyo::CApi::Signature`) of the functions of `Naraku::C`
  # and `Naraku::Internal` that the translated compiler calls, as Kikyo reads
  # them from the headers.
  def self.compiler_calls
    @compiler_calls ||= begin
      _, functions = Dir.chdir(File.expand_path('../..', __dir__)) { Kikyo.translate(CompilerTranslation::FILES) }
      calls = {}
      Kikyo::IR.walk(functions.map(&:body)) { calls[it.function.name] ||= it.function if it.is_a?(Kikyo::IR::CCall) }
      calls.values
    end
  end

  # The parameters and the results of the first line of the call-seq of a
  # function (`name(a, b) -> [x, y]`): the names of the parameters, and the
  # number of the results (0 for `nil`).
  def self.call_seq(entry)
    line = entry.signature&.first
    match = line&.match(/\A\w+(?:\((.*?)\))?\s*->\s*(.*)\z/)
    return nil unless match

    params, result = match.captures
    names = params.to_s.split(',').map(&:strip)
    return [names, 0] if result == 'nil'
    return [names, 1] unless result.start_with?('[')

    depth = 0
    count = 1
    result[1...-1].each_char do |ch|
      depth += 1 if '[{('.include?(ch)
      depth -= 1 if ']})'.include?(ch)
      count += 1 if ch == ',' && depth.zero?
    end
    [names, count]
  end

  # A function that the translated compiler calls has the shape of the rule
  # of `Naraku::C` (ext/naraku/naraku.c) that Kikyo applies: its function in
  # Ruby takes the inputs of the function in C (its parameters but the
  # outputs, a String or an Array for a pointer and its length), by their
  # names, and returns its results (the returned value, but an error code,
  # and the outputs).
  def test_functions_of_the_compiler_have_the_shape_of_the_rule
    calls = CModuleTest.compiler_calls
    refute_empty calls
    calls.each do |signature|
      name = signature.name
      namespace, prefix = name.start_with?('ink_') ? [internal, 'ink_'] : [c, 'nk_']
      entry = namespace.definitions.values.find { it.kind == :class_method && it.name == name.delete_prefix(prefix) }
      refute_nil entry, "the function of #{name} in Ruby"
      assert_equal signature.inputs.size, entry.arity, "the arguments of #{name}"
      names, results = CModuleTest.call_seq(entry)
      refute_nil names, "the call-seq of #{name}"
      assert_equal signature.results.size, results, "the results of #{name}"
      signature.inputs.each_with_index do |input, i|
        # A String of bytes is named as its pointer, or as the bytes.
        next if %i[bytes bytes_end].include?(input.kind)

        assert_equal input.params.first.name, names[i], "the argument #{i} of #{name}"
      end
    end
  end

  def test_internal_readers_are_types_of_the_internal_headers
    assert_equal %w[program_t], internal_readers
    types = CModuleTest.declarations('internal')[:type].map { it.delete_prefix('struct ').delete_prefix('union ') }
    assert_empty(internal_readers.reject { types.include?("ink_#{it}") })
  end
end
