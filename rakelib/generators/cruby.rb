# frozen_string_literal: true

require_relative '../generated_files'
require_relative '../kikyo/project'
require_relative '../../kikyo/lib/kikyo/c_ruby'

module Generators
  module CRuby
    module_function

    def mapping
      @mapping ||= CompilerTranslation::PROJECT.api(header: 'naraku.h', prefix: 'nk', namespace: 'Naraku::C')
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

    def bindings(out)
      preamble(out)
      emitter = Kikyo::CRuby.new(
        mapping,
        inputs: {
          'nk_case_fold_t' => 'naraku_c_case_fold_get', 'nk_scheme_t' => 'naraku_c_scheme', 'uint8_t' => 'naraku_c_byte',
          'nk_error_t' => '(nk_error_t)NUM2INT', 'const nk_encoding_t *' => 'naraku_encoding_get', 'nk_charset_mode_t' => 'naraku_c_charset_mode'
        },
        results: { 'bool' => 'NK_RBOOL', 'nk_error_category_t' => 'INT2FIX' },
        arrays: { 'uint32_t' => 'naraku_c_codes_new' }
      )
      entries = %w[case_fold_valid encoding_fold error_category scheme_can_be_non_first_byte].to_h do |name|
        arity = emitter.function(out, "nk_#{name}", wrapper: "c_#{name}")
        out.puts
        [name, arity]
      end
      init(out, 'bindings')
      entries.each { |name, arity| out.puts %(  rb_define_module_function(mC, "#{name}", c_#{name}, #{arity});) }
      out.puts '}'
    end
  end
end
