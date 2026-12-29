# frozen_string_literal: true

module Generators
  module InternalBindings
    # The program constructors share an output owner supplied by Ruby.
    # Keep conversions that depend on the representation of the IR in C.
    class Programs < CExt::Protocols
      LOWERING_FIELDS = %w[ir repeat_exits num_units num_places prefilter].freeze
      LOWERING_READERS = {
        'ink_usize_array_t' => 'usizes_from_ruby', 'ink_lowering_memoization_t' => 'memo_from_ruby',
        'ink_automaton_nfa_optional_t' => 'nfa_from_ruby', 'ink_automaton_absences_optional_t' => 'absences_from_ruby',
        'ink_insn_array_t' => '*insns_into_room', 'ink_tree_lowering_parts_t' => 'tree_parts_from_ruby'
      }.freeze

      def initialize(emitter, headers)
        super(headers)
        @emitter = emitter
      end

      def engine(out, methods, compiler_methods)
        # Program descriptions use the stricter unsigned conversion for every field.
        records = Kikyo::CExt.new(InternalBindings.mapping, inputs: {
          'uint32_t' => 'u32_of', 'ink_prefilter_kind_t' => '(ink_prefilter_kind_t)u32_of',
          'ink_prefilter_flag_t' => '(ink_prefilter_flag_t)u32_of'
        })
        records.record(out, 'ink_prefilter_t', prefix: 'naraku_internal_prefilter', check: 'naraku_c_struct',
                                               field: 'NARAKU_C_FIELD', frozen: false)
        out.puts
        bind(out, compiler_methods, 'pattern_new')
        bind(out, methods, 'program_new')
        bind(out, methods, 'program_t', function: 'ink_program_body')
      end

      def compiler(out, methods)
        @emitter.record(out, 'ink_absence_t', prefix: 'absence', check: 'naraku_c_struct', field: 'NARAKU_C_FIELD', frozen: false)
        out.puts
        compile_options(out)
        bind(out, methods, 'single_walk_program', function: 'ink_single_walk_program_of_walk')
        bind(out, methods, 'program_of')
        bind(out, methods, 'program_of_lowering', protocol: :lowered)
        bind(out, methods, 'program_of_tree_lowering', protocol: :lowered)
      end

      private

      def bind(out, methods, name, function: "ink_#{name}", protocol: name)
        fn = @headers.functions.fetch(function)
        arguments = fn.params.filter_map do |param|
          case param.name
          when 'prog', 'out', 'out_prog', 'out_program' then 'program'
          when 'compiler', 'source_len', 'block', 'block_size', 'bound', /^out_/ then nil
          else param.name
          end
        end
        callback = if name == 'single_walk_program' || fn.params.first.name == 'compiler'
                     scoped_callback(out, name, fn, arguments, protocol)
                   else
                     method(protocol)
                   end
        methods[name] = @emitter.function(out, function, wrapper: "c_internal_#{name}", arguments:, &callback)
        out.puts
      end

      def scoped_callback(out, name, fn, arguments, protocol)
        single_walk = name == 'single_walk_program'
        body = "c_internal_#{name}_body"
        params = single_walk ? 'VALUE arg' : 'ink_compiler_t* compiler, ink_arena_t* arena, const VALUE* args'
        lines = Kikyo::CCode::Lines.new
        lines.line("static VALUE #{body}(#{params}) {")
        lines.indented do
          if single_walk
            lines.line('single_walk_input_t* input = (single_walk_input_t*)arg;')
            lines.line('const VALUE* args = input->args;')
          end
          arguments.each_with_index { |arg, i| lines.line("VALUE #{arg} = args[#{i}];") }
          send(protocol, fn, lines)
        end
        lines.line('}')
        out.puts lines.to_s, ''
        lambda do |_, wrapper|
          wrapper.line("const VALUE values[] = {#{arguments.join(', ')}};")
          if single_walk
            wrapper.line('single_walk_input_t input = {.args = values};')
            wrapper.line("return rb_ensure(#{body}, (VALUE)&input, free_single_walk_block, (VALUE)&input);")
          else
            wrapper.line("return run_export(#{body}, values);")
          end
        end
      end

      def single_walk_program(fn, lines)
        compile_inputs(lines)
        %w[counts facts].each do |key|
          type = "ink_single_walk_#{key}_t"
          members = @headers.structs.fetch(type).fields.map(&:name)
          lines.line(%(VALUE ruby_#{key} = field(walked, "#{key}");))
          @emitter.object_input(lines, type, variable: key, source: "ruby_#{key}", field: 'field', members:) do |_, member, value|
            "byte_set_from_ruby(#{value})" if member.name == 'ink_first_bytes_byte_set_t'
          end
        end
        lines.line('ink_single_walk_walked_t walk = {.counts = counts, .facts = facts};')
        lines.line('VALUE keep = rb_ary_new();')
        lines.line('ink_single_walk_parts_t data = single_walk_parts_from_ruby(input, encoding, parts, counts, keep);')
        lines.line('const nk_parse_result_t* parsed = naraku_c_parse_result_get(result);')
        lines.line('nk_program_t** slot = naraku_internal_program_slot(program);')
        call(lines, fn, 'err', 'result' => 'parsed', 'enc' => 'encoding', 'options' => '&storage.options',
                               'block' => 'input->block', 'block_size' => 'input->bound.size', 'bound' => '&input->bound',
                               'parts' => '&data', 'walked' => 'walk', 'out_program' => 'slot')
        lines.line('input->block = NULL;  // The callee takes ownership even on error.')
        lines.line('RB_GC_GUARD(keep);')
        lines.line('RB_GC_GUARD(result);')
        lines.line('naraku_c_check_error(err);')
        lines.line('return Qnil;')
      end

      def compile_options(out)
        lines = Kikyo::CCode::Lines.new
        type = 'ink_compile_options_t'
        fields = @headers.structs.fetch(type).fields.map(&:name) - ['program_tail_size']
        optional = %w[match_limits match_options]
        lines.line('static void compile_options_get(VALUE value, compile_options_t* storage) {')
        lines.indented do
          lines.line("VALUE hash = naraku_c_struct(value, #{fields.size});")
          @emitter.object_input(lines, type, variable: 'options', source: 'hash', field: 'NARAKU_C_FIELD', members: fields - optional)
          optional.each do |key|
            lines.line(%(VALUE #{key} = NARAKU_C_FIELD(hash, "#{key}");))
            lines.line("if (!NIL_P(#{key})) {")
            lines.indented do
              lines.line("storage->#{key} = naraku_c_#{key}_get(#{key});")
              lines.line("options.#{key} = &storage->#{key};")
            end
            lines.line('}')
          end
          lines.line('storage->options = options;')
        end
        lines.line('}')
        out.puts lines.to_s, ''
      end

      def compile_inputs(lines)
        lines.line('compile_options_t storage;')
        lines.line('compile_options_get(options, &storage);')
        lines.line('const nk_encoding_t* encoding = naraku_encoding_get(enc);')
      end

      def program_of(fn, lines)
        compile_inputs(lines)
        lines.line('const nk_parse_result_t* parsed = naraku_c_parse_result_get(result);')
        lines.line('nk_encoding_cache_t* cache = naraku_c_encoding_cache_get(encoding_cache);')
        lines.line('nk_program_t** slot = naraku_internal_program_slot(program);')
        call(lines, fn, 'err', 'compiler' => 'compiler', 'result' => 'parsed', 'enc' => 'encoding',
                               'encoding_cache' => 'cache', 'options' => '&storage.options', 'out_prog' => 'slot')
        lines.line('RB_GC_GUARD(result);')
        lines.line('RB_GC_GUARD(encoding_cache);')
        lines.line('check(compiler, err);')
        lines.line('return Qnil;')
      end

      def lowered(fn, lines)
        type = fn.params.find { it.name == 'lowering' }.type.name
        members = LOWERING_FIELDS + (type == 'ink_tree_lowering_t' ? %w[parts] : %w[memo memo_backward nfa absences insns])
        compile_inputs(lines)
        lines.line('VALUE keep = rb_ary_new();')
        lines.line('ink_ir_t ir = {0};')
        lines.line('ir_from_ruby(field(lowering, "ir"), keep, &ir);')
        @emitter.object_input(lines, type, variable: 'data', source: 'lowering', field: 'field', members:) do |key, member, value|
          if key == 'ir'
            '&ir'
          elsif key == 'prefilter'
            "naraku_internal_prefilter_get(#{value})"
          elsif (reader = LOWERING_READERS[member.name])
            "#{reader}(#{value}, keep)"
          end
        end
        lines.line('const nk_parse_result_t* parsed = naraku_c_parse_result_get(result);')
        lines.line('nk_program_t** slot = naraku_internal_program_slot(program);')
        call(lines, fn, 'err', 'result' => 'parsed', 'enc' => 'encoding', 'options' => '&storage.options',
                               'no_backtrack' => 'RTEST(no_backtrack)', 'lowering' => '&data', 'out' => 'slot')
        lines.line('RB_GC_GUARD(result);')
        lines.line('RB_GC_GUARD(keep);')
        lines.line('naraku_c_check_error(err);')
        lines.line('return Qnil;')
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
                               'out_single_walk_program' => 'naraku_c_program_slot(program)', 'out_result' => '&parsed')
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
