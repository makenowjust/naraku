# frozen_string_literal: true

require_relative '../../kikyo/lib/kikyo'

module CompilerTranslation
  RANGE = Kikyo::Types::Tuple.new(name: 'Naraku::C::range', c: 'nk_range_t', stem: 'ink_range', fields: %i[first last],
                                  types: [Kikyo::Types::INTS.fetch(:u32)] * 2, doc: [])
  CODES = Kikyo::Types::Array.new(Kikyo::Types::INTS.fetch(:u32))
  BINDINGS = Kikyo::CApi::Bindings.new(
    range: RANGE,
    types: {
      'nk_range_t' => RANGE, 'nk_ranges_t' => Kikyo::Types::Array.new(RANGE),
      'nk_fold_classes_t' => CODES, 'nk_strings_t' => Kikyo::Types::Array.new(CODES)
    },
    lists: { 'nk_ranges_t' => 'ranges', 'nk_fold_classes_t' => 'elements' },
    strings: 'nk_strings_t',
    fixed_outputs: {
      'nk_encoding_fold' => %w[out_codes NK_MAX_FOLD_LEN],
      'nk_encoding_unfold' => %w[out_codes NK_MAX_UNFOLD_LEN],
      'nk_encoding_unfold_prefixes' => %w[out_prefixes NK_MAX_UNFOLD_PREFIXES],
      'ink_peek_table' => %w[out_table INK_PEEK_TABLE_LEN],
    },
    array_field_lengths: { 'nk_char_name_t' => %w[codes codes_len] },
    error: Kikyo::Types::Simple.new(:'Naraku::C::Error', 'nk_error_t'),
    located_error: %w[PatternError]
  )
  COMPILER_RUNTIME = Kikyo::Runtime.external(
    prefix: 'ink', context: 'compiler', parameter: 'compiler',
    header: 'naraku/internal/compiler_runtime.h', assertions_header: 'naraku/internal/assertions.h',
    sort_header: 'naraku/internal/compiler_sort.h',
    errors: Kikyo::Runtime::Errors.new(type: 'nk_error_t', success: 'NK_SUCCESS', memory: 'NK_ERR_MEMORY_ALLOCATION_FAILED',
                                       internal: 'NK_ERR_INTERNAL_ERROR', exception_limit: 200)
  )
  PROJECT = Kikyo::Project.new(
    root: 'Naraku::Compiler', prefix: 'ink', include_dirs: [File.expand_path('../../include', __dir__)],
    runtime: COMPILER_RUNTIME, bindings: BINDINGS, guard: 'NARAKU_INTERNAL_COMPILER_H', import_headers: false,
    description: 'The parts of the compiler translated to C from the Ruby of lib/naraku/compiler.'
  )
end
