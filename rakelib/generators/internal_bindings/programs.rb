# frozen_string_literal: true

module Generators
  module InternalBindings
    # The program constructors share an output owner supplied by Ruby.
    # Keep conversions that depend on the representation of the IR in C.
    class Programs < CRuby::Protocols
      def initialize(emitter, headers)
        super(headers)
        @emitter = emitter
      end

      def engine(out, methods)
        # Program descriptions use the stricter unsigned conversion for every field.
        records = Kikyo::CRuby.new(InternalBindings.mapping, inputs: {
          'uint32_t' => 'u32_of', 'ink_prefilter_kind_t' => '(ink_prefilter_kind_t)u32_of',
          'ink_prefilter_flag_t' => '(ink_prefilter_flag_t)u32_of'
        })
        records.record(out, 'ink_prefilter_t', prefix: 'prefilter', check: 'naraku_c_struct', field: 'NARAKU_C_FIELD', frozen: false)
        out.puts
        bind(out, methods, 'pattern_new')
        bind(out, methods, 'program_new')
        bind(out, methods, 'program_t', function: 'ink_program_body')
      end

      private

      def bind(out, methods, name, function: "ink_#{name}")
        fn = @headers.functions.fetch(function)
        arguments = fn.params.filter_map do |param|
          case param.name
          when 'prog', 'out' then 'program'
          when 'source_len', /^out_/ then nil
          else param.name
          end
        end
        methods[name] = @emitter.function(out, function, wrapper: "c_internal_#{name}", arguments:, &method(name))
        out.puts
      end

      def pattern_new(fn, lines)
        lines.line('StringValue(source);')
        lines.line('const nk_encoding_t* encoding = naraku_encoding_get(enc);')
        lines.line('nk_pattern_options_t opts = naraku_c_pattern_options_get(options);')
        lines.line('VALUE pattern = naraku_c_pattern_new_owner();')
        lines.line('VALUE program = naraku_c_program_new_owner();')
        lines.line('nk_parser_error_t error = {0};')
        lines.line('nk_parse_result_t* parsed = NULL;')
        lines.line('nk_encoding_cache_t* cache = naraku_c_encoding_cache_get(encoding_cache);')
        call(lines, fn, 'err', 'source' => 'NARAKU_BYTES_PTR(source)', 'source_len' => 'NARAKU_BYTES_LEN(source)',
                               'enc' => 'encoding', 'options' => 'opts', 'encoding_cache' => 'cache',
                               'out_error' => '&error', 'out_pattern' => 'naraku_c_pattern_slot(pattern)',
                               'out_onepass_program' => 'naraku_c_program_slot(program)', 'out_result' => '&parsed')
        lines.line('VALUE result = pattern_result(err, &error, parsed, pattern, program);')
        lines.line('RB_GC_GUARD(source);')
        lines.line('RB_GC_GUARD(encoding_cache);')
        lines.line('return result;')
      end

      def program_new(fn, lines)
        lines.line('const nk_encoding_t* encoding = naraku_encoding_get(enc);')
        lines.line('naraku_internal_program_slot(program);')
        lines.line('VALUE keep = rb_ary_new();')
        lines.line('nk_pattern_limits_t pattern_limits;')
        lines.line('nk_match_limits_t limits;')
        lines.line('nk_match_options_t options;')
        lines.line('ink_program_desc_t d = program_desc_get(desc, keep, &pattern_limits, &limits, &options);')
        # Reading a field can call Ruby, so check the slot again before writing.
        call(lines, fn, 'err', 'enc' => 'encoding', 'desc' => '&d', 'out' => 'naraku_internal_program_slot(program)')
        lines.line('RB_GC_GUARD(keep);')
        lines.line('naraku_c_check_error(err);')
        lines.line('return Qnil;')
      end

      def program_t(fn, lines)
        lines.line('const nk_program_t* prog = naraku_c_program_get(program);')
        lines.line("const ink_program_body_t* body = #{fn.name}(prog);")
        lines.line('VALUE h = body_fields(body);')
        lines.line('SET(h, "upgraded", NK_RBOOL(prog->full_compile_ops != NULL && !body->fast_compile));')
        lines.line('RB_GC_GUARD(program);')
        lines.line('return h;')
      end
    end
  end
end
