# frozen_string_literal: true

require_relative 'cruby'
require_relative 'compiler_c'
require_relative '../translated_files'

module Generators
  # Naraku::Internal exposes only the operations used by the Ruby compiler
  # and tests. Some take batches of queries rather than the raw C arguments.
  module InternalBindings
    module_function

    COMPILER_CALLS = {
      'class_set_init' => %w[class_set_body nodes keys fold_classes ignore_case],
      'case_folds_init' => %w[case_folds_body enc encoding_cache keys queries],
      'nullable_nullable' => %w[nullable_body result],
      'recursion_at_same_position_find' => %w[recursion_body result],
      'inlined_calls_find' => %w[inlined_calls_body result],
      'tree_rewrites_init' => %w[tree_rewrites_body enc encoding_cache result],
      'class_set_reader_init' => %w[class_set_reader_body enc encoding_cache result i],
      'pipeline_check' => %w[check_body enc encoding_cache result warnings],
      'ir_init' => %w[ir_body calls],
      'alphabet_of' => %w[alphabet_body sets strs states builtin_sets enc encoding_cache],
      'first_bytes_init' => %w[first_bytes_body calls enc encoding_cache units],
      'lengths_init' => %w[lengths_body calls enc],
      'automaton_init' => %w[automaton_body calls contents enc encoding_cache max_states],
      'memo_locations_init' => %w[memo_locations_body calls],
      'memo_locations_keys' => %w[memo_keys_body deps look repeats],
      'prefilter_of' => %w[prefilter_body calls enc encoding_cache],
    }.freeze

    # Handwritten conversions for the compiler's intermediate representations
    # and mutable objects. The compiler checks each callback's Ruby arity.
    CUSTOM = {
      'compiler' => {
        'parse_result_flat_nodes' => 1, 'parse_result_flat_class_exprs' => 1, 'pipeline_build' => 4,
        'program_of' => 5, 'onepass_program' => 6, 'program_of_lowering' => 6, 'program_of_tree_lowering' => 5
      },
      'engine' => {
        'pattern_new' => 4, 'program_new' => 3, 'program_t' => 1,
        'program_upgrade' => 2, 'insn_code' => 1, 'search_again' => 7
      },
      'internal' => {
        'encoding_fold_members_cached' => 4, 'encoding_cached_alphabet' => 3,
        'encoding_cache_alphabet' => 4, 'peek_table' => 2
      },
    }.freeze

    def mapping
      @mapping ||= begin
        project = CompilerTranslation::PROJECT
        names = Dir.glob('naraku/internal/*.h', base: project.include_dirs.first)
        modules = %w[ink nk].zip(%w[Internal C]).map { |prefix, mod| Kikyo::CApi.new(['Naraku', mod], nil, prefix, names) }
        Kikyo::CApi::Mapping.new(project.headers(names, %w[ink nk]), modules, project:)
      end
    end

    def headers = mapping.headers

    def emitter
      @emitter ||= Kikyo::CRuby.new(
        mapping,
        inputs: {
          %w[size_t op] => 'opcode_of',
          'const nk_match_state_t *' => 'naraku_c_match_state_get', 'nk_match_state_t *' => 'naraku_c_match_state_get',
          'const ink_program_body_t *' => 'program_body_get',
          'ink_memo_mode_t' => 'memo_mode_get', 'ink_engine_t' => 'engine_get'
        },
        results: { 'bool' => 'NK_RBOOL' }
      )
    end

    def emit(out, group)
      out.puts "// #{GeneratedFiles.notice(__FILE__)}", ''
      methods = CUSTOM.fetch(group).dup
      exported = {}
      case group
      when 'compiler' then exported = compiler(out, methods)
      when 'engine'
        direct(out, methods, %w[insn_count insn_num_operands insn_units insn_operand_slot program_has_nfa program_has_dfa
                                match_state_set_memo_mode match_state_set_engine match_state_memo_visits
                                match_state_absence_reads match_state_engines_used])
        instruction_names(out, methods)
      when 'internal' then direct(out, methods, %w[unicode_is_upper_or_titlecase])
      end
      out.puts "static void register_#{group}_bindings(void) {", '  VALUE mNaraku = rb_define_module("Naraku");',
               '  /* :nodoc: */', '  VALUE mInternal = rb_define_module_under(mNaraku, "Internal");', ''
      methods.sort.each do |name, arity|
        headers.functions.fetch("ink_#{name}") unless name == 'program_t' || exported.key?(name)
        out.puts Kikyo::CRuby.registration('mInternal', name, "c_internal_#{name}", arity)
      end
      out.puts '}'
    end

    def direct(out, methods, names)
      names.each do |name|
        methods[name] = emitter.function(out, "ink_#{name}", wrapper: "c_internal_#{name}")
        out.puts
      end
    end

    def instruction_names(out, methods)
      %w[insn_name insn_operand_kind nfa_op_name].each do |name|
        fn = headers.functions.fetch("ink_#{name}")
        arguments = fn.params.map(&:name)
        methods[name] = emitter.function(out, fn.name, wrapper: "c_internal_#{name}", arguments:) do |_, lines|
          opcode = name == 'nfa_op_name' ? 'NUM2SIZET(op)' : 'opcode_of(op)'
          lines.line("size_t opcode = #{opcode};")
          args = ['opcode']
          if arguments.include?('i')
            lines.line('size_t index = NUM2SIZET(i);')
            lines.line('if (index >= ink_insn_num_operands(opcode)) {')
            lines.indented { lines.line('rb_raise(rb_eArgError, "invalid operand");') }
            lines.line('}')
            args << 'index'
          end
          lines.line("const char* name = #{fn.name}(#{args.join(', ')});")
          lines.line('return name != NULL ? rb_str_new_cstr(name) : Qnil;')
        end
        out.puts
      end
    end

    def compiler(out, methods)
      translation = CompilerC.translate(CompilerTranslation::FILES)
      exported = translation.cext_bindings(
        out, prefix: 'c_internal', runner: 'run_export',
             inputs: { 'uint32_t' => 'code_from_ruby' },
             arena_inputs: { 'ink_range_array_t*' => 'ranges_from_ruby' },
             results: { 'ink_range_array_t*' => 'ranges_to_ruby', 'bool' => 'NK_RBOOL' }
      )
      methods.merge!(exported) { |name| raise "duplicate binding #{name}" }
      %w[prop char_name range_end].each do |op|
        wrapper(out, methods, "names_#{op}", %w[enc query], %(return names(enc, ID2SYM(rb_intern("#{op}")), query);))
      end
      %w[of_node strings check_names ignore_case range named word prop].each do |op|
        wrapper(out, methods, "char_sets_#{op}", %w[enc encoding_cache result args],
                %(return char_sets(enc, encoding_cache, result, ID2SYM(rb_intern("#{op}")), args);))
      end
      COMPILER_CALLS.each do |name, (body, *args)|
        fields = []
        fields << '.encoding_cache = naraku_c_encoding_cache_get(encoding_cache)' if args.include?('encoding_cache')
        fields << ".args = {#{(args - ['encoding_cache']).join(', ')}}"
        init = "call_t call = {#{fields.join(', ')}};"
        init = ['call_t call = {', *fields.map { "  #{it}," }, '};'] if init.size > 118
        wrapper(out, methods, name, args, *init, "return with_compiler(#{body}, &call);")
      end
      exported
    end

    def wrapper(out, methods, name, args, *body)
      raise "duplicate binding #{name}" if methods.key?(name)

      methods[name] = args.size
      out.puts CRuby.wrapper_head("c_internal_#{name}", args)
      body.each { out.puts "  #{it}" }
      out.puts '}', ''
    end
  end
end
