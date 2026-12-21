# frozen_string_literal: true

require 'stringio'

require_relative '../generated_files'
require_relative 'c_ext/protocols'
require_relative 'c_ext/ruby_types'
require_relative '../kikyo/project'
require_relative '../../kikyo/lib/kikyo/c_ext'

module Generators
  module CExt
    # The structs that a result gives otherwise than as a Hash of their fields.
    RECORD_OUTPUTS = {
      'nk_group_name_t' => { tuple: true },
      'nk_capture_entry_t' => { rename: { 'name_bytes' => 'name' }, bytes: { 'name_bytes' => 'naraku_c_capture_name' } },
    }.freeze

    # The structs that an argument gives as a Hash of their fields also by a pointer.
    RECORD_INPUTS = {
      'nk_scheme_info_t' => 'naraku_c_scheme_info_get', 'nk_case_map_state_t' => 'naraku_c_case_map_state_get',
      'nk_grapheme_state_t' => 'naraku_c_grapheme_state_get'
    }.freeze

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
      emitter = Kikyo::CExt.new(mapping)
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

    def owners
      @owners ||= mapping.headers.structs.keys.select { mapping.headers.annotations(it).keys.intersect?(%w[free init]) }.to_h do |type|
        [type, "naraku_c_#{type.delete_prefix('nk_').delete_suffix('_t')}"]
      end
    end

    def emitter
      @emitter ||= Kikyo::CExt.new(
        mapping,
        inputs: {
          'nk_pattern_options_t' => 'naraku_c_pattern_options_get', 'nk_parser_options_t' => 'naraku_c_parser_options_get',
          'nk_match_limits_t' => 'naraku_c_match_limits_get', 'nk_pattern_limits_t' => 'naraku_c_pattern_limits_get',
          'nk_match_options_t' => 'naraku_c_match_options_get', 'nk_span_t' => 'naraku_c_span_get', 'uintptr_t' => '(uintptr_t)NUM2ULL',
          'nk_case_fold_t' => 'naraku_c_case_fold_get', 'nk_scheme_t' => 'naraku_c_scheme', 'uint8_t' => 'naraku_c_byte',
          'nk_error_t' => '(nk_error_t)NUM2INT', 'nk_warning_t' => '(nk_warning_t)NUM2INT',
          'const nk_encoding_t *' => 'naraku_encoding_get', 'nk_charset_mode_t' => 'naraku_c_charset_mode',
          'const nk_prism_encoding_t *' => 'naraku_c_prism_encoding_get',
          '_Bool' => 'RTEST', 'bool' => 'RTEST',
          'const nk_parse_result_t *' => 'naraku_c_parse_result_get',
          'nk_char_prop_t' => 'NUM2UINT', 'nk_string_prop_t' => 'NUM2UINT',
          'nk_normalization_form_t' => '(nk_normalization_form_t)NUM2INT',
          'nk_case_map_op_t' => 'naraku_c_case_map_op', 'nk_case_map_locale_t' => '(nk_case_map_locale_t)NUM2INT'
        },
        results: {
          'const nk_case_map_state_t*' => 'naraku_c_case_map_state_new', 'const nk_grapheme_state_t*' => 'naraku_c_grapheme_state_new',
          'bool' => 'NK_RBOOL', 'nk_error_category_t' => 'INT2FIX', 'nk_prop_kind_t' => 'INT2FIX',
          'uint8_t' => 'INT2FIX', 'uint16_t' => 'INT2FIX', 'nk_scheme_flag_t' => 'UINT2NUM',
          'nk_char_prop_t' => 'UINT2NUM', 'nk_string_prop_t' => 'UINT2NUM',
          'const nk_encoding_t*' => 'naraku_encoding_value', 'const nk_execution_settings_t*' => 'naraku_c_execution_settings_new',
          'const nk_match_limits_t*' => 'naraku_c_match_limits_new', 'const nk_pattern_limits_t*' => 'naraku_c_pattern_limits_new',
          'const nk_match_options_t*' => 'naraku_c_match_options_new'
        },
        arrays: { 'uint32_t' => 'naraku_c_codes_new' }, buffers: { 'uint32_t' => 'naraku_c_folded_codes_get' },
        records: RECORD_INPUTS,
        views: { 'const nk_parser_warning_t *' => 'naraku_c_parser_warnings_new' },
        copies: { 'nk_code_ranges_t' => 'naraku_c_code_ranges_new', 'nk_strings_t' => 'naraku_c_strings_new',
                  'nk_fold_classes_t' => 'naraku_c_fold_classes_new' },
        owners:, helpers: { error_details: { 'nk_parser_error_t' => 'naraku_c_check_pattern_error' },
                            check_error: 'naraku_c_check_error', nonempty: 'naraku_c_check_nonempty', position: 'naraku_c_position',
                            freeze_result: 'naraku_c_freeze_value' }
      ).tap do |emitter|
        emitter.retained_input('nk_match_settings_t', storage: 'settings_data_t', convert: 'naraku_c_settings_bind', mark: 'naraku_c_settings_mark')
        RECORD_OUTPUTS.each { |name, options| emitter.record_output(name, **options) }
      end
    end

    def emit_function(out, name, ruby, protocol, arguments)
      emitter.function(out, name, wrapper: "c_#{ruby}", arguments:, &protocol)
    end

    def entries
      protocols = Protocols.new(mapping.headers)
      mapping.headers.functions.keys.sort.filter_map do |name|
        next if mapping.headers.annotations(name).key?('skip')

        protocol, args = protocols.binding_for(mapping.headers.function(name))
        [name, name.delete_prefix('nk_'), protocol, args]
      end
    end

    def ruby_types_builder = @ruby_types_builder ||= RubyTypes.new(mapping, RECORD_OUTPUTS, RECORD_INPUTS.keys)

    def ruby_types
      @ruby_types ||= entries.to_h do |name, ruby, protocol, arguments|
        [ruby, ruby_types_builder.method_type(name, protocol: protocol && Protocols.types_of(protocol), arguments:)]
      end
    end

    # The types of the structs in the types of `ruby_types`: `{name => [struct, type]}`.
    def ruby_type_aliases
      ruby_types
      ruby_types_builder.readers
      ruby_types_builder.aliases
    end

    def reader_type(name, param) = ruby_types_builder.reader_type("nk_#{name}", param)

    def adapters(out)
      out.puts "// #{GeneratedFiles.notice(__FILE__)}", '', '#ifndef NARAKU_ADAPTERS_H', '#define NARAKU_ADAPTERS_H', ''
      emitter.objects.each { it.declarations(out, owners.fetch(it.type)) }
      out.puts '#endif  // NARAKU_ADAPTERS_H'
    end

    def wrapper_head(name, args)
      lines = Kikyo::CCode::Lines.new
      params = ['self', *args].map { Kikyo::CCode::Text.new("VALUE #{it}", Kikyo::CCode::PRIMARY) }
      lines.function_head('static VALUE', Kikyo::CCode::Call.new(name, params), ' {')
      lines.to_s
    end

    def report(out)
      out.puts '', '# Bindings of the C extension', '', '| C function | Ruby method | Conversion |', '| --- | --- | --- |'
      selected = entries.to_h { |name, *binding| [name, binding] }
      mapping.headers.functions.keys.sort.each do |name|
        if (skip = mapping.headers.annotations(name)['skip'])
          out.puts "| `#{name}` | — | Skipped (#{skip.first}) |"
          next
        end
        ruby, protocol, arguments = selected.fetch(name)
        conversion = protocol ? "Generated with `#{protocol.name}` conversions" : 'Generated from prototype'
        begin
          arity = emit_function(StringIO.new, name, ruby, protocol, arguments)
          out.puts "| `#{name}` | `Naraku::C.#{ruby}` (#{arity}) | #{conversion} |"
        rescue Kikyo::CApi::Unsupported => e
          out.puts "| `#{name}` | — | Unsupported (#{e.message}) |"
        end
      end
    end

    def bindings(out)
      preamble(out)
      emitter.objects.each { it.definition(out, owners.fetch(it.type)) }
      %w[case_map_state grapheme_state match_options span].each do |name|
        emitter.record(out, "nk_#{name}_t", prefix: "naraku_c_#{name}", check: 'naraku_c_struct', field: 'NARAKU_C_FIELD')
        out.puts
      end
      %w[parser_options pattern_options].each do |name|
        emitter.record_input(out, "nk_#{name}_t", prefix: "naraku_c_#{name}", check: 'naraku_c_struct', field: 'NARAKU_C_FIELD')
      end
      emitter.array_converter(out, 'nk_parser_warning_t', 'naraku_c_parser_warnings_new')
      emitter.record_converter(out, 'nk_parser_error_t', 'naraku_c_parser_error_new')
      emitter.record_converter(out, 'nk_execution_settings_t', 'naraku_c_execution_settings_new')
      releases = Set.new
      methods = entries.to_h do |name, ruby, protocol, arguments|
        if (cleanup = mapping.headers.annotations(name)['cleanup']) && releases.add?(cleanup.last)
          release = cleanup.last
          type = mapping.headers.function(release).params.first.type.name
          out.puts "static VALUE release_#{release}(VALUE ptr) {", "  #{release}((#{type}*)ptr);", '  return Qnil;', '}', ''
        end
        arity = emit_function(out, name, ruby, protocol, arguments)
        out.puts
        [ruby, arity]
      end
      init(out, 'bindings')
      emitter.enum_constants(out, 'mC', prefix: 'NK_')
      out.puts
      emitter.objects.each { it.register(out, owners.fetch(it.type), 'mC', allocatable: it.type == 'nk_program_t') }
      methods.each { |name, arity| out.puts Kikyo::CExt.registration('mC', name, "c_#{name}", arity) }
      out.puts '}'
    end
  end
end
