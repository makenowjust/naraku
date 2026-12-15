# frozen_string_literal: true

require 'stringio'

require_relative '../generated_files'
require_relative '../kikyo/project'
require_relative '../../kikyo/lib/kikyo/c_ruby'

module Generators
  module CRuby
    module_function

    def mapping
      @mapping ||= CompilerTranslation::PROJECT.api(header: %w[naraku.h naraku_prism.h], prefix: 'nk', namespace: 'Naraku::C')
    end

    def preamble(out)
      out.puts "// #{GeneratedFiles.notice(__FILE__)}", '', '#include "naraku_ext.h"', ''
    end

    def limits(out)
      preamble(out)
      out.puts '#include <naraku/limits.h>', ''
      emitter = Kikyo::CRuby.new(mapping)
      defaults = {}
      %w[pattern_limits match_limits].each do |name|
        fields = emitter.record(out, "nk_#{name}_t", prefix: "naraku_c_#{name}", check: 'naraku_c_struct', field: 'NARAKU_C_FIELD')
        out.puts
        fields.each do |field, conversion|
          constant = "DEFAULT_#{field.upcase}"
          raise "Missing NK_#{constant}" unless mapping.headers.macro?("NK_#{constant}")

          defaults[constant] = conversion
        end
      end
      init(out, 'limits')
      defaults.each { |name, convert| out.puts %(  rb_define_const(mC, "#{name}", #{convert}(NK_#{name}));) }
      out.puts '}'
    end

    def init(out, name)
      out.puts "void Init_naraku_#{name}(void) {"
      out.puts '  VALUE mNaraku = rb_define_module("Naraku");', '  VALUE mC = rb_define_module_under(mNaraku, "C");', ''
    end

    # Conversions that have to keep state across the call (callbacks,
    # owners, mutable caches and match buffers). The generated header checks
    # the adapter against the C prototype, including the callback types.
    ADAPTERS = {
      'pattern_new' => %w[source enc options encoding_cache],
      'pattern_group_names' => %w[pattern],
      'pattern_group_number' => %w[pattern name match],
      'program_new' => %w[pattern enc encoding_cache],
      'match_state_destroy' => %w[state],
      'search' => %w[program settings state encoding_cache str start],
      'search_exists' => %w[program settings state encoding_cache str start],
      'search_next' => %w[program settings state encoding_cache str previous],
      'search_backward' => %w[program settings state encoding_cache str start],
      'match_at' => %w[program settings state encoding_cache str pos],
      'parse' => %w[pattern_bytes enc options],
      'parse_result_root' => %w[result],
      'parse_result_capture_entries' => %w[result],
      'parse_result_free' => %w[result],
      'parse_light' => %w[pattern_bytes enc options fixed_encoding no_encoding callbacks],
      'parse_fragments' => %w[fragments enc options fixed_encoding no_encoding callbacks],
      'prism_parse_regexp' => %w[pattern_bytes enc options fixed_encoding no_encoding callbacks],
      'prism_parse_regexp_fragments' => %w[fragments enc options fixed_encoding no_encoding callbacks],
      'head_cache_init' => %w[cache bits_cap],
      'scheme_char_head_cached' => %w[s bytes pos cache],
      'scheme_encode' => %w[s code cap],
      'encoding_case_map' => %w[enc m op locale state src cap],
      'encoding_normalize' => %w[enc m form src cap],
      'encoding_grapheme_next' => %w[enc m state bytes],
      'grapheme_cache_init' => %w[cache bits_cap],
      'encoding_grapheme_is_boundary' => %w[enc m bytes pos cache],
      'encoding_grapheme_next_boundary' => %w[enc m bytes pos cache],
      'encoding_grapheme_prev_boundary' => %w[enc m bytes pos cache],
      'search_in_span' => %w[program settings state encoding_cache str start last_start],
      'search_backward_in_span' => %w[program settings state encoding_cache str start last_start],
    }.freeze

    def owners
      @owners ||= mapping.headers.structs.keys.select { mapping.headers.annotations(it)['free'] }.to_h do |type|
        [type, "naraku_c_#{type.delete_prefix('nk_').delete_suffix('_t')}"]
      end
    end

    def emitter
      @emitter ||= Kikyo::CRuby.new(
        mapping,
        inputs: {
          'nk_case_fold_t' => 'naraku_c_case_fold_get', 'nk_scheme_t' => 'naraku_c_scheme', 'uint8_t' => 'naraku_c_byte',
          'nk_error_t' => '(nk_error_t)NUM2INT', 'nk_warning_t' => '(nk_warning_t)NUM2INT',
          'const nk_encoding_t *' => 'naraku_encoding_get', 'nk_charset_mode_t' => 'naraku_c_charset_mode',
          'const nk_prism_encoding_t *' => 'naraku_c_prism_encoding_get',
          '_Bool' => 'RTEST', 'bool' => 'RTEST',
          'const nk_parse_result_t *' => 'naraku_c_parse_result_get', 'const nk_match_state_t *' => 'naraku_c_match_state_get',
          'nk_char_prop_t' => 'NUM2UINT', 'nk_string_prop_t' => 'NUM2UINT',
          'nk_normalization_form_t' => '(nk_normalization_form_t)NUM2INT',
          'nk_case_map_op_t' => 'naraku_c_case_map_op', 'nk_case_map_locale_t' => '(nk_case_map_locale_t)NUM2INT'
        },
        results: {
          'bool' => 'NK_RBOOL', 'nk_error_category_t' => 'INT2FIX', 'nk_prop_kind_t' => 'INT2FIX',
          'uint8_t' => 'INT2FIX', 'uint16_t' => 'INT2FIX', 'nk_scheme_flag_t' => 'UINT2NUM',
          'nk_char_prop_t' => 'UINT2NUM', 'nk_string_prop_t' => 'UINT2NUM',
          'const nk_encoding_t*' => 'naraku_encoding_value', 'const nk_execution_settings_t*' => 'naraku_c_execution_settings_new',
          'const nk_match_limits_t*' => 'naraku_c_match_limits_new', 'const nk_pattern_limits_t*' => 'naraku_c_pattern_limits_new',
          'const nk_match_options_t*' => 'naraku_c_match_options_new'
        },
        arrays: { 'uint32_t' => 'naraku_c_codes_new' }, buffers: { 'uint32_t' => 'naraku_c_folded_codes_get' },
        records: { 'nk_scheme_info_t' => 'naraku_c_scheme_info_get' },
        views: { 'const nk_parser_warning_t *' => 'naraku_c_parser_warnings_new' },
        copies: { 'nk_ranges_t' => 'naraku_c_ranges_new', 'nk_strings_t' => 'naraku_c_strings_new',
                  'nk_fold_classes_t' => 'naraku_c_fold_classes_new' },
        owners:, helpers: { check_error: 'naraku_c_check_error', nonempty: 'naraku_c_check_nonempty', position: 'naraku_c_position',
                            freeze_result: 'naraku_c_freeze_value' }
      )
    end

    SHARED = { 'search_backward_in_span' => 'search_in_span', 'match_at' => 'search' }.freeze

    def entries
      mapping.headers.functions.keys.sort.filter_map do |name|
        next if mapping.headers.annotations(name).key?('skip')

        ruby = name.delete_prefix('nk_')
        args = ADAPTERS[ruby]
        adapter = "naraku_adapt_#{SHARED.fetch(ruby, ruby)}" if args
        [name, ruby, adapter, args]
      end
    end

    def adapters(out)
      out.puts "// #{GeneratedFiles.notice(__FILE__)}", '', '#ifndef NARAKU_ADAPTERS_H', '#define NARAKU_ADAPTERS_H', ''
      emitter.objects.each { it.declarations(out, owners.fetch(it.type)) }
      entries.each do |name, ruby, adapter, arguments|
        next unless adapter && !SHARED.key?(ruby)

        emitter.adapter_declaration(out, name, adapter:, arguments:)
        out.puts
      end
      out.puts '#endif  // NARAKU_ADAPTERS_H'
    end

    def registration(mod, name, function, arity)
      lines = Kikyo::CCode::Lines.new
      args = [mod, %("#{name}"), function, arity.to_s].map { Kikyo::CCode::Text.new(it, Kikyo::CCode::PRIMARY) }
      lines.indented { lines.statement('', Kikyo::CCode::Call.new('rb_define_module_function', args), ';') }
      lines.to_s
    end

    def wrapper_head(name, args)
      lines = Kikyo::CCode::Lines.new
      params = ['self', *args].map { Kikyo::CCode::Text.new("VALUE #{it}", Kikyo::CCode::PRIMARY) }
      lines.function_head('static VALUE', Kikyo::CCode::Call.new(name, params), ' {')
      lines.to_s
    end

    def report(out)
      out.puts '', '# CRuby bindings', '', '| C function | Ruby method | Conversion |', '| --- | --- | --- |'
      selected = entries.to_h { |name, *binding| [name, binding] }
      mapping.headers.functions.keys.sort.each do |name|
        if (skip = mapping.headers.annotations(name)['skip'])
          out.puts "| `#{name}` | — | Skipped (#{skip.first}) |"
          next
        end
        ruby, adapter, arguments = selected.fetch(name)
        conversion = adapter ? "Adapter `#{adapter}`" : 'Generated from prototype'
        begin
          arity = emitter.function(StringIO.new, name, wrapper: "c_#{ruby}", adapter:, arguments:)
          out.puts "| `#{name}` | `Naraku::C.#{ruby}` (#{arity}) | #{conversion} |"
        rescue Kikyo::CApi::Unsupported => e
          out.puts "| `#{name}` | — | Unsupported (#{e.message}) |"
        end
      end
    end

    def bindings(out)
      preamble(out)
      emitter.objects.each { it.definition(out, owners.fetch(it.type)) }
      releases = Set.new
      methods = entries.to_h do |name, ruby, adapter, arguments|
        if (cleanup = mapping.headers.annotations(name)['cleanup']) && releases.add?(cleanup.last)
          release = cleanup.last
          type = mapping.headers.function(release).params.first.type.name
          out.puts "static VALUE release_#{release}(VALUE ptr) {", "  #{release}((#{type}*)ptr);", '  return Qnil;', '}', ''
        end
        arity = emitter.function(out, name, wrapper: "c_#{ruby}", adapter:, arguments:)
        out.puts
        [ruby, arity]
      end
      init(out, 'bindings')
      emitter.objects.each { it.register(out, owners.fetch(it.type), 'mC', allocatable: it.type == 'nk_program_t') }
      methods.each { |name, arity| out.puts registration('mC', name, "c_#{name}", arity) }
      out.puts '}'
    end
  end
end
