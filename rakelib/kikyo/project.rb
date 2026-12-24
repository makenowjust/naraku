# frozen_string_literal: true

require_relative '../../kikyo/lib/kikyo'

module CompilerTranslation
  CODE_RANGE = Kikyo::Types::Tuple.new(name: 'Naraku::C::code_range', c: 'nk_code_range_t', stem: 'ink_code_range',
                                       fields: %i[first last], types: [Kikyo::Types::INTS.fetch(:u32)] * 2, doc: [])
  CODES = Kikyo::Types::Array.new(Kikyo::Types::INTS.fetch(:u32))
  BINDINGS = Kikyo::CApi::Bindings.new(
    range: CODE_RANGE,
    types: {
      'nk_code_range_t' => CODE_RANGE, 'nk_code_ranges_t' => Kikyo::Types::Array.new(CODE_RANGE),
      'nk_fold_classes_t' => CODES, 'nk_strings_t' => Kikyo::Types::Array.new(CODES)
    },
    lists: { 'nk_code_ranges_t' => 'ranges', 'nk_fold_classes_t' => 'elements' },
    strings: 'nk_strings_t',
    array_field_lengths: { 'nk_char_name_t' => %w[codes codes_len], 'nk_group_name_t' => %w[group_nums num_groups] },
    error: Kikyo::Types::Simple.new(:'Naraku::C::Error', 'nk_error_t'),
    located_error: %w[PatternError]
  )
  COMPILER_RUNTIME = Kikyo::Runtime.external(
    prefix: 'ink', context: 'compiler', parameter: 'compiler',
    header: 'naraku/internal/compiler_runtime/runtime.h', assertions_header: 'naraku/internal/assertions.h',
    attributes_header: 'naraku/internal/attributes.h', sort_header: 'naraku/internal/compiler_runtime/sort.h',
    errors: Kikyo::Runtime::Errors.new(type: 'nk_error_t', success: 'NK_SUCCESS', memory: 'NK_ERR_MEMORY_ALLOCATION_FAILED',
                                       internal: 'NK_ERR_INTERNAL_ERROR', exception_limit: 200)
  )
  PROJECT = Kikyo::Project.new(
    root: 'Naraku::Compiler', prefix: 'ink', include_dirs: [File.expand_path('../../include', __dir__)],
    assume_array_bounds: true,
    runtime: COMPILER_RUNTIME, bindings: BINDINGS, guard: 'NARAKU_INTERNAL_COMPILER_GENERATED_H', import_headers: false,
    description: 'The parts of the compiler translated to C from the Ruby of lib/naraku/compiler.'
  )
end
